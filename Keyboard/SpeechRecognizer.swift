@preconcurrency import AVFoundation
import Foundation
import UIKit
@preconcurrency import Speech

enum SpeechCaptureError: LocalizedError, Equatable, Sendable {
    case setupRequired
    case microphonePermissionDenied
    case speechPermissionDenied
    case recognizerUnavailable
    case audioCaptureRestricted
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .setupRequired:
            "Open MonkeyBoard → Set Up → Enable Dictation, then return to your keyboard."
        case .microphonePermissionDenied:
            "Microphone access is turned off. Allow Microphone for MonkeyBoard in Settings."
        case .speechPermissionDenied:
            "Speech recognition is turned off. Allow Speech Recognition for MonkeyBoard in Settings."
        case .recognizerUnavailable:
            "On-device speech recognition isn't ready yet for this language. Check Dictation Languages in iOS Settings."
        case .audioCaptureRestricted:
            "The microphone is unavailable. Check microphone access and try again."
        case .failed(let message):
            message
        }
    }
}

struct SpeechTranscriptUpdate: Equatable, Sendable {
    enum Source { case independentPhrases, continuous }
    var finalizedText = ""
    var volatileText = ""
    var audioLevel: Float = 0
    var source: Source = .independentPhrases

    var fullText: String {
        DictationSpacing.normalize(combine(volatileText))
    }

    private func combine(_ suffix: String) -> String {
        // DictationTranscriber supplies exact inter-piece whitespace and can
        // split a word or decimal. Separate SFSpeech tasks have no such context.
        switch source {
        case .continuous: return finalizedText + suffix
        case .independentPhrases: return DictationSpacing.join(finalizedText, suffix)
        }
    }

    mutating func record(_ piece: String, isFinal: Bool) {
        let emptyPhrase = source == .independentPhrases && piece.allSatisfy(\.isWhitespace)
        if isFinal {
            finalizedText = combine(emptyPhrase ? volatileText : piece)
            volatileText = ""
        } else if !emptyPhrase {
            // An empty continuous result explicitly revokes the previous hypothesis.
            volatileText = piece
        }
    }
}

@MainActor
protocol SpeechCaptureEngine: AnyObject {
    var onUpdate: ((SpeechTranscriptUpdate) -> Void)? { get set }
    var onError: ((SpeechCaptureError) -> Void)? { get set }
    func setLocale(_ locale: Locale)
    func start(input: SpeechInput) async throws
    func finish() async -> String
    func cancel()
}

extension SpeechCaptureEngine {
    func setLocale(_ locale: Locale) {}
}

enum SpeechInput {
    case app
    case keyboard(microphoneView: UIView, hasFullAccess: Bool)
}

/// Only the containing app can present the initial system consent dialogs.
@MainActor
enum DictationPermissions {
    static var issue: SpeechCaptureError? {
        check(microphone: AVAudioApplication.shared.recordPermission, speech: SFSpeechRecognizer.authorizationStatus())
    }

    static func check(
        microphone: AVAudioApplication.recordPermission, speech: SFSpeechRecognizerAuthorizationStatus
    ) -> SpeechCaptureError? {
        if microphone == .denied { return .microphonePermissionDenied }
        if speech == .denied || speech == .restricted { return .speechPermissionDenied }
        guard microphone == .granted, speech == .authorized else { return .setupRequired }
        return nil
    }

    static func request() async throws {
        let micGranted: Bool
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            micGranted = true
        case .denied:
            micGranted = false
        case .undetermined:
            micGranted = await AVAudioApplication.requestRecordPermission()
        @unknown default:
            micGranted = false
        }
        guard micGranted else { throw SpeechCaptureError.microphonePermissionDenied }

        try Task.checkCancellation()
        let speechStatus = await Self.requestSpeechAuthorization()
        guard speechStatus == .authorized else {
            throw SpeechCaptureError.speechPermissionDenied
        }
    }

    /// Runs outside `@MainActor` so Swift 6 does not assert main-queue execution
    /// when TCC delivers the Objective-C completion block on a background queue.
    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}

/// On-device speech capture and transcription engine.
/// Prefers Apple's iOS 26+ SpeechAnalyzer + DictationTranscriber when its local asset is installed,
/// and automatically falls back to on-device SFSpeechRecognizer on iOS 18-25 or before model install.
@MainActor
final class OnDeviceSpeechEngine: SpeechCaptureEngine {
    var onUpdate: ((SpeechTranscriptUpdate) -> Void)?
    var onError: ((SpeechCaptureError) -> Void)?

    private var locale: Locale
    private var audioEngine: AVAudioEngine?
    private var isListening = false
    private var keyboardMicrophone: KeyboardMicrophone?
    private var audioSessionActive = false
    private var captureGeneration: UInt64 = 0
    private var finishingGeneration: UInt64?

    // SFSpeechRecognizer state
    private var sfRecognizer: SFSpeechRecognizer?
    private let sfRequestBox = LegacyRequestBox()
    private var sfTask: SFSpeechRecognitionTask?
    private var legacySegment: UInt64 = 0
    private var finishContinuation: CheckedContinuation<String, Never>?

    // iOS 26+ SpeechAnalyzer state (stored type-erased for iOS 18 deployment target)
    private var modernSession: AnyObject?
    private var transcript = SpeechTranscriptUpdate()

    init(locale: Locale = Locale(identifier: "en_US")) {
        self.locale = locale
    }

    func setLocale(_ locale: Locale) {
        guard self.locale != locale else { return }
        self.locale = locale
        if sfRecognizer != nil {
            sfRecognizer = nil
        }
    }

    func start(input: SpeechInput) async throws {
        cancel()
        let generation = captureGeneration
        switch input {
        case .app:
            try await DictationPermissions.request()
            try Task.checkCancellation()
            guard captureGeneration == generation else { throw CancellationError() }
            try configureAudioSession()
        case .keyboard(_, let hasFullAccess):
            guard hasFullAccess else { throw SpeechCaptureError.audioCaptureRestricted }
            if let issue = DictationPermissions.issue { throw issue }
        }

        // Both sources feed the same on-device recognizers. Never open a native audio session
        // or request system permissions from the keyboard extension.
        if #available(iOS 26.0, *) {
            await prepareModernTranscriber(generation: generation)
        }
        try Task.checkCancellation()
        guard captureGeneration == generation else { throw CancellationError() }
        if modernSession == nil {
            try startLegacySFSpeechRecognizer(generation: generation)
        }

        let append: @Sendable (AVAudioPCMBuffer) -> Void
        if #available(iOS 26.0, *), let session = modernSession as? ModernSpeechSession {
            append = { [weak session] buffer in session?.append(buffer) }
        } else {
            append = { [sfRequestBox] buffer in sfRequestBox.append(buffer) }
        }
        let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void = { [weak self] buffer in
            append(buffer)
            let level = Self.computeAudioLevel(from: buffer)
            Task { @MainActor [weak self] in
                guard let self, self.isListening, self.captureGeneration == generation else { return }
                self.transcript.audioLevel = self.transcript.audioLevel * 0.45 + level * 0.55
                self.onUpdate?(self.transcript)
            }
        }

        switch input {
        case .app:
            try startNativeMicrophone(onBuffer: onBuffer)
        case .keyboard(let view, _):
            let microphone = KeyboardMicrophone()
            keyboardMicrophone = microphone
            try await microphone.start(in: view, onBuffer: onBuffer) { [weak self] error in
                self?.handleCaptureFailure(error, generation: generation)
            }
            guard captureGeneration == generation else { throw CancellationError() }
        }
        isListening = true
    }

    func finish() async -> String {
        let activeGeneration = captureGeneration
        guard isListening else {
            let result = transcript.fullText
            cancel()
            return result
        }
        isListening = false
        finishingGeneration = activeGeneration

        stopAudioTap()

        if #available(iOS 26.0, *), let modern = modernSession as? ModernSpeechSession {
            modernSession = nil
            await modern.finish()
            guard captureGeneration == activeGeneration else { return "" }
            finishingGeneration = nil
            captureGeneration &+= 1
            let result = transcript.fullText
            transcript = SpeechTranscriptUpdate()
            deactivateAudioSessionIfNeeded()
            return result
        }

        sfRequestBox.endAudio()
        let result: String = await withCheckedContinuation { continuation in
            finishContinuation = continuation
            // Bound wait so a quiet/stalled recognizer never hangs the UI, scoped to this generation.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                self?.resolveFinishContinuation(for: activeGeneration)
            }
        }
        if captureGeneration == activeGeneration {
            finishingGeneration = nil
            captureGeneration &+= 1
            cleanupLegacyRecognizer()
            transcript = SpeechTranscriptUpdate()
            deactivateAudioSessionIfNeeded()
        }
        return result
    }

    // Release the microphone synchronously, even if the extension is about to be suspended.
    func cancel() {
        captureGeneration &+= 1
        isListening = false
        finishingGeneration = nil
        stopAudioTap()
        deactivateAudioSessionIfNeeded()
        if #available(iOS 26.0, *), let modern = modernSession as? ModernSpeechSession {
            modernSession = nil
            Task { await modern.cancel() }
        }
        cleanupLegacyRecognizer()
        resolveFinishContinuation()
        transcript = SpeechTranscriptUpdate()
    }

    private func handleCaptureFailure(_ error: SpeechCaptureError, generation: UInt64) {
        guard captureGeneration == generation else { return }
        cancel()
        onError?(error)
    }

    /// Wraps a buffer callback outside `@MainActor` so Swift 6 never emits a main-actor
    /// executor check when invoked from CoreAudio's realtime IO thread.
    nonisolated static func makeNonIsolatedBufferHandler(
        _ onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) -> @Sendable (AVAudioPCMBuffer) -> Void {
        { buffer in
            onBuffer(buffer)
        }
    }

    /// Installs an audio tap outside `@MainActor` using `format: nil` so Swift 6 never emits
    /// a main-actor executor assertion on CoreAudio's realtime IO thread, and AVAudioEngine
    /// always uses the live hardware format even across Bluetooth/speaker route changes.
    nonisolated private static func installAudioTap(
        on inputNode: AVAudioInputNode,
        bufferSize: AVAudioFrameCount,
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) {
        let handler = makeNonIsolatedBufferHandler(onBuffer)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: nil) { buffer, _ in
            handler(buffer)
        }
    }

    /// Starts an SFSpeechRecognitionTask outside `@MainActor` so Speech's background
    /// callback queue never trips Swift 6 main-actor isolation assertions.
    nonisolated private static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onResult: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onResult(result?.bestTranscription.formattedString, result?.isFinal ?? false, error)
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.duckOthers, .allowBluetoothHFP, .defaultToSpeaker]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            audioSessionActive = true
        } catch let error as NSError {
            let code = error.code
            if code == Int(AVAudioSession.ErrorCode.cannotStartRecording.rawValue)
                || code == 561017449 || code == 561145187 {
                throw SpeechCaptureError.audioCaptureRestricted
            }
            throw SpeechCaptureError.failed(error.localizedDescription)
        }
    }

    private func deactivateAudioSessionIfNeeded() {
        guard audioSessionActive else { return }
        audioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startNativeMicrophone(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechCaptureError.audioCaptureRestricted
        }
        audioEngine = engine
        Self.installAudioTap(on: input, bufferSize: 1024, onBuffer: onBuffer)
        engine.prepare()
        try engine.start()
    }

    private func stopAudioTap() {
        keyboardMicrophone?.stop()
        keyboardMicrophone = nil
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }
        audioEngine = nil
    }

    // MARK: - iOS 26+ SpeechAnalyzer + DictationTranscriber

    @available(iOS 26.0, *)
    private func prepareModernTranscriber(generation: UInt64) async {
        // Never silently fall back to English if DictationTranscriber doesn't support
        // the active keyboard language; fall through to SFSpeechRecognizer for that locale.
        guard let targetLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            return
        }
        guard captureGeneration == generation else { return }

        let transcriber = DictationTranscriber(
            locale: targetLocale,
            contentHints: [],
            transcriptionOptions: [.punctuation],
            // Keep the live hypotheses, but let Speech use later words to
            // revise punctuation before it commits an utterance.
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
        let status = await AssetInventory.status(forModules: [transcriber])
        guard captureGeneration == generation else { return }

        if status == .supported {
            // Start installing the on-device speech asset in the background for next time,
            // while using SFSpeechRecognizer immediately so this dictation has zero wait.
            Task.detached(priority: .utility) {
                if let request = try? await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try? await request.downloadAndInstall()
                }
            }
            return
        }
        guard status == .installed else { return }

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber]
        ), captureGeneration == generation else { return }

        let session = ModernSpeechSession(
            transcriber: transcriber,
            analyzerFormat: analyzerFormat,
            onTranscript: { [weak self] piece, isFinal in
                guard let self, self.captureGeneration == generation else { return }
                self.transcript.source = .continuous
                self.transcript.record(piece, isFinal: isFinal)
                self.onUpdate?(self.transcript)
            },
            onFailure: { [weak self] message in
                Task { @MainActor in
                    self?.handleCaptureFailure(.failed(message), generation: generation)
                }
            }
        )

        do {
            try await session.start()
            guard captureGeneration == generation else {
                await session.cancel()
                return
            }
            modernSession = session
        } catch {
            await session.cancel()
        }
    }

    // MARK: - SFSpeechRecognizer Fallback (iOS 18+ and before DictationTranscriber asset install)

    nonisolated static func resolveSFSpeechLocale(
        for requested: Locale,
        supported: Set<Locale> = SFSpeechRecognizer.supportedLocales()
    ) -> Locale? {
        let normalizedRequested = requested.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        if let exact = supported.first(where: {
            $0.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == normalizedRequested
        }) {
            return exact
        }
        let targetCode = normalizedRequested.split(separator: "-").first.map(String.init) ?? normalizedRequested
        let aliases: Set<String> = switch targetCode {
        case "he", "iw": ["he", "iw"]
        case "id", "in": ["id", "in"]
        default: [targetCode]
        }
        return supported
            .filter { candidate in
                let code = candidate.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
                    .split(separator: "-").first.map(String.init) ?? ""
                return aliases.contains(code)
            }
            .sorted { $0.identifier < $1.identifier }
            .first
    }

    private func startLegacySFSpeechRecognizer(generation: UInt64) throws {
        let resolvedLocale = Self.resolveSFSpeechLocale(for: locale) ?? locale
        guard let recognizer = SFSpeechRecognizer(locale: resolvedLocale),
              recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            throw SpeechCaptureError.recognizerUnavailable
        }
        sfRecognizer = recognizer
        beginLegacyRecognitionSegment(recognizer: recognizer, generation: generation)
    }

    private func beginLegacyRecognitionSegment(recognizer: SFSpeechRecognizer, generation: UInt64) {
        // An earlier task can still call back after a pause starts a new one.
        legacySegment &+= 1
        let segment = legacySegment
        sfTask?.cancel()
        sfTask = nil

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = true
        sfRequestBox.set(request)

        sfTask = Self.startRecognitionTask(recognizer: recognizer, request: request) { [weak self] transcript, isFinal, error in
            Task { @MainActor [weak self] in
                guard let self, self.legacySegment == segment else { return }
                // Only accept callbacks belonging to the active capture or the specific capture being finalized.
                let isFinishingThis = self.finishingGeneration == generation
                let isActive = self.captureGeneration == generation && !isFinishingThis
                guard isActive || isFinishingThis else { return }
                if let transcript {
                    self.transcript.record(transcript, isFinal: isFinal)
                    self.onUpdate?(self.transcript)
                    if isFinal {
                        if isActive {
                            // Restart seamlessly after an automatic finalization pause or limit.
                            self.beginLegacyRecognitionSegment(recognizer: recognizer, generation: generation)
                        } else {
                            self.resolveFinishContinuation(for: generation)
                        }
                        return
                    }
                }
                if let error {
                    let nsError = error as NSError
                    let isCancellation = nsError.domain == "kAFAssistantErrorDomain" && [216, 209, 1110].contains(nsError.code)
                    if isFinishingThis {
                        self.resolveFinishContinuation(for: generation)
                    } else if isActive && !isCancellation {
                        self.handleCaptureFailure(.failed(error.localizedDescription), generation: generation)
                    }
                }
            }
        }
    }

    private func cleanupLegacyRecognizer() {
        sfTask?.cancel()
        sfTask = nil
        sfRequestBox.set(nil)
        sfRecognizer = nil
    }

    private func resolveFinishContinuation(for generation: UInt64? = nil) {
        if let generation, let expected = finishingGeneration, expected != generation {
            return
        }
        guard let continuation = finishContinuation else { return }
        finishContinuation = nil
        continuation.resume(returning: transcript.fullText)
    }

    nonisolated private static func computeAudioLevel(from buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let frames = Int(buffer.frameLength)
        let samples = channelData[0]
        var sumSquares: Float = 0
        let strideStep = max(1, frames / 128)
        var count = 0
        var i = 0
        while i < frames {
            let s = samples[i]
            sumSquares += s * s
            count += 1
            i += strideStep
        }
        guard count > 0 else { return 0 }
        let rms = sqrt(sumSquares / Float(count))
        let db = 20 * log10(max(rms, 0.00001))
        // Map roughly -52 dB .. -10 dB into 0 .. 1 for a lively waveform.
        let normalized = (db + 52) / 42
        return min(1, max(0, normalized))
    }
}

/// Thread-safe holder so CoreAudio's tap thread always appends into the active SFSpeech request,
/// even across seamless segment restarts.
private final class LegacyRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock {
            request = newRequest
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        let active = lock.withLock { request }
        active?.append(buffer)
    }

    func endAudio() {
        let active = lock.withLock { request }
        active?.endAudio()
    }
}

@available(iOS 26.0, *)
private final class ModernSpeechSession: @unchecked Sendable {
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let analyzerFormat: AVAudioFormat
    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let inputStream: AsyncStream<AnalyzerInput>
    private let onTranscript: @MainActor @Sendable (String, Bool) -> Void
    private let onFailure: @Sendable (String) -> Void
    private var resultsTask: Task<Void, Never>?

    init(
        transcriber: DictationTranscriber,
        analyzerFormat: AVAudioFormat,
        onTranscript: @escaping @MainActor @Sendable (String, Bool) -> Void,
        onFailure: @escaping @Sendable (String) -> Void
    ) {
        self.transcriber = transcriber
        self.analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzerFormat = analyzerFormat
        var captured: AsyncStream<AnalyzerInput>.Continuation!
        self.inputStream = AsyncStream<AnalyzerInput>(bufferingPolicy: .bufferingNewest(64)) { continuation in
            captured = continuation
        }
        self.inputContinuation = captured
        self.onTranscript = onTranscript
        self.onFailure = onFailure
    }

    func start() async throws {
        try await analyzer.prepareToAnalyze(in: analyzerFormat)
        try await analyzer.start(inputSequence: inputStream)
        let transcriber = self.transcriber
        resultsTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { break }
                    // Await delivery so a slower partial can never overtake the final.
                    await self.onTranscript(String(result.text.characters), result.isFinal)
                }
            } catch is CancellationError {
                return
            } catch {
                self?.onFailure(error.localizedDescription)
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = convertIfNeeded(buffer) else { return }
        inputContinuation.yield(AnalyzerInput(buffer: converted))
    }

    func finish() async {
        inputContinuation.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        if let task = resultsTask {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await task.value }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(700))
                    task.cancel()
                }
                await group.next()
                group.cancelAll()
            }
        }
        resultsTask?.cancel()
        resultsTask = nil
    }

    func cancel() async {
        inputContinuation.finish()
        resultsTask?.cancel()
        resultsTask = nil
        await analyzer.cancelAndFinishNow()
    }

    private func convertIfNeeded(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == analyzerFormat {
            return copyBuffer(buffer)
        }
        let activeConverter: AVAudioConverter? = converterLock.withLock {
            if let existing = converter, existing.inputFormat == buffer.format {
                return existing
            }
            let created = AVAudioConverter(from: buffer.format, to: analyzerFormat)
            converter = created
            return created
        }
        guard let activeConverter else { return nil }
        let ratio = analyzerFormat.sampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount(max(1, ceil(Double(buffer.frameLength) * ratio) + 16))
        guard let output = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: capacity) else { return nil }
        var provided = false
        var error: NSError?
        let status = activeConverter.convert(to: output, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, status != .error, output.frameLength > 0 else { return nil }
        return output
    }

    private func copyBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        if let src = source.floatChannelData, let dst = copy.floatChannelData {
            let channels = Int(source.format.channelCount)
            let bytes = Int(source.frameLength) * MemoryLayout<Float>.size
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], bytes)
            }
            return copy
        }
        if let src = source.int16ChannelData, let dst = copy.int16ChannelData {
            let channels = Int(source.format.channelCount)
            let bytes = Int(source.frameLength) * MemoryLayout<Int16>.size
            for ch in 0..<channels {
                memcpy(dst[ch], src[ch], bytes)
            }
            return copy
        }
        return source
    }
}
