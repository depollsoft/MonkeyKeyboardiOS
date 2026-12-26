import Security
import UIKit

/// Older versions put short-lived transcripts and cursor context in the shared Keychain.
/// Delete just that retired service. Retry on the next app launch if the device was locked.
enum LegacyDictationMigration {
    static func run(
        defaults: UserDefaults = .standard,
        delete: ([String: Any]) -> OSStatus = { SecItemDelete($0 as CFDictionary) }
    ) {
        let completed = "removedLegacyDictationRelay"
        guard !defaults.bool(forKey: completed) else { return }
        let status = delete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "xyz.depollsoft.monkeykeyboard.dictation"
        ])
        if status == errSecSuccess || status == errSecItemNotFound {
            defaults.set(true, forKey: completed)
        }
    }
}

/// Each microphone tap owns one recording. Cursor context and transcripts stay on device.
@MainActor
final class DictationController {
    enum ErrorAction: Equatable {
        case retry
        case retryPrompt
        case openSettings
        case dismiss
    }

    enum State: Equatable {
        case idle
        case starting
        case listening(SpeechTranscriptUpdate)
        case cleaning(raw: String)
        case generating(prompt: String, draft: String)
        case error(title: String, message: String, action: ErrorAction)
    }

    struct Delivery: Equatable {
        let cleanedText: String
        let rawText: String
        let mode: DictationCleanupMode
        let usedLocalLLM: Bool
        let replacedSelection: String?
        let promptPreset: PromptContextPreset
        let capturedBefore: String?
        let capturedAfter: String?

        var usedSmartCleanup: Bool { mode == .smart }
        var usedPromptGeneration: Bool { mode == .prompt }

        init(
            cleanedText: String,
            rawText: String,
            mode: DictationCleanupMode,
            usedLocalLLM: Bool,
            replacedSelection: String? = nil,
            promptPreset: PromptContextPreset = .auto,
            capturedBefore: String? = nil,
            capturedAfter: String? = nil
        ) {
            self.cleanedText = cleanedText
            self.rawText = rawText
            self.mode = mode
            self.usedLocalLLM = usedLocalLLM
            self.replacedSelection = replacedSelection
            self.promptPreset = promptPreset
            self.capturedBefore = capturedBefore
            self.capturedAfter = capturedAfter
        }

        init(
            cleanedText: String,
            rawText: String,
            usedSmartCleanup: Bool,
            usedLocalLLM: Bool
        ) {
            self.init(
                cleanedText: cleanedText,
                rawText: rawText,
                mode: usedSmartCleanup ? .smart : .verbatim,
                usedLocalLLM: usedLocalLLM
            )
        }

        /// Formats cleaned and raw text against the live cursor context right at insertion time.
        @MainActor
        func formatted(
            for context: DictationCleanupContext,
            isReplacingSelection: Bool? = nil
        ) -> (inserted: String, raw: String) {
            let replacing = isReplacingSelection ?? (replacedSelection != nil)
            let preserveCase: Bool
            if mode == .prompt {
                let plan = PromptContextResolver.resolve(rawPrompt: rawText, context: context)
                preserveCase = cleanedText.contains("\n") || plan.register == .aiPrompt
            } else {
                preserveCase = false
            }
            let formattedCleaned = DictationInsertionFormatter.format(
                cleanedText,
                context: context,
                preserveLeadingCase: preserveCase,
                isReplacingSelection: replacing
            )
            let formattedRaw = DictationInsertionFormatter.format(
                RuleBasedDictationCleaner.cleanVerbatim(
                    rawText, sentenceStart: context.isSentenceStart, language: context.language
                ),
                context: context,
                isReplacingSelection: replacing
            )
            return (formattedCleaned, formattedRaw)
        }
    }

    var onStateChange: ((State) -> Void)?
    var onDeliver: ((Delivery) -> Void)?

    private(set) var state: State = .idle {
        didSet {
            if state != oldValue {
                onStateChange?(state)
            }
        }
    }

    private(set) var mode: DictationCleanupMode = .smart
    private let engine: SpeechCaptureEngine
    private let cleaner: DictationTextRefining
    private var work: Task<Void, Never>?
    private var context = DictationCleanupContext()
    private var testTranscript: String?
    private var isAppPreview = false
    private var lastPrompt: (raw: String, context: DictationCleanupContext, variation: Bool)?
    private var generationToken: UInt64 = 0

    init(
        engine: SpeechCaptureEngine = OnDeviceSpeechEngine(),
        cleaner: DictationTextRefining = DictationCleaner.shared
    ) {
        self.engine = engine
        self.cleaner = cleaner
        engine.onUpdate = { [weak self] update in
            guard let self else { return }
            switch self.state {
            case .starting, .listening:
                self.state = .listening(update)
            default:
                break
            }
        }
        engine.onError = { [weak self] error in self?.fail(error) }
    }

    func setLanguage(_ language: KeyboardLanguage) {
        engine.setLocale(language.speechLocale)
    }

    func setSmartCleanup(_ enabled: Bool) {
        setMode(enabled ? .smart : .verbatim)
    }

    func setMode(_ newMode: DictationCleanupMode) {
        mode = newMode
        switch state {
        case .starting, .listening:
            if newMode == .prompt {
                if let blocker = promptPrecheckError(for: context) {
                    failPrompt(blocker)
                    return
                }
                cleaner.prewarm(for: .prompt, context: context)
            } else if newMode == .smart {
                cleaner.prewarm(for: .smart, context: context)
            }
        default:
            break
        }
    }

    func setPromptContext(_ newContext: DictationCleanupContext) {
        context = newContext
        if mode == .prompt {
            switch state {
            case .starting, .listening:
                cleaner.prewarm(for: .prompt, context: newContext)
            default:
                break
            }
        }
    }

    func start(input: SpeechInput, smartCleanup: Bool, context: DictationCleanupContext) {
        start(input: input, mode: smartCleanup ? .smart : .verbatim, context: context)
    }

    func start(input: SpeechInput, mode: DictationCleanupMode, context: DictationCleanupContext) {
        if state != .idle { cancel() }
        self.lastPrompt = nil
        self.mode = mode
        self.context = context
        if case .app = input {
            isAppPreview = true
        } else {
            isAppPreview = false
        }

        if case .keyboard(_, false) = input {
            state = .error(
                title: "Turn on Full Access",
                message: "In Settings, open Keyboards → MonkeyBoard and turn on Allow Full Access.",
                action: .openSettings
            )
            return
        }

        if mode == .prompt, let blocker = promptPrecheckError(for: context) {
            failPrompt(blocker)
            return
        }

        if case .app = input,
           let simulated = ProcessInfo.processInfo.environment["MONKEY_DICTATION_TEST_TRANSCRIPT"],
           !simulated.isEmpty {
            testTranscript = simulated
            state = .listening(SpeechTranscriptUpdate(volatileText: simulated, audioLevel: 0.45))
            return
        }

        state = .starting
        work = Task { [weak self, engine] in
            guard !Task.isCancelled else { return }
            do {
                try await engine.start(input: input)
                guard !Task.isCancelled, let self else { return }
                if case .starting = self.state {
                    self.state = .listening(SpeechTranscriptUpdate())
                }
                self.cleaner.prewarm(for: self.mode, context: self.context)
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error as? SpeechCaptureError ?? .failed(error.localizedDescription))
            }
        }
    }

    func finish(context liveContext: DictationCleanupContext? = nil) {
        guard case let .listening(update) = state else { return }
        let activeMode = mode
        let simulated = testTranscript
        testTranscript = nil
        work?.cancel()
        let capturedContext = liveContext ?? context

        if activeMode == .prompt {
            if let blocker = promptPrecheckError(for: capturedContext) {
                failPrompt(blocker)
                return
            }
            state = .generating(prompt: update.fullText, draft: "")
            work = Task { [weak self, engine] in
                guard !Task.isCancelled else { return }
                let raw: String
                if let simulated {
                    raw = simulated
                } else {
                    raw = await engine.finish()
                }
                guard !Task.isCancelled, let self else { return }
                self.context = DictationCleanupContext()
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    self.state = .idle
                    return
                }
                self.lastPrompt = (raw: trimmed, context: capturedContext, variation: false)
                await self.executePromptGeneration(raw: trimmed, context: capturedContext, variation: false)
            }
            return
        }

        state = .cleaning(raw: update.fullText)
        // An injected UI-test transcript should be repeatable regardless of installed model assets.
        let refiner: DictationTextRefining = simulated == nil ? cleaner : RuleBasedDictationCleaner()
        work = Task { [weak self, engine] in
            guard !Task.isCancelled else { return }
            let raw: String
            if let simulated {
                raw = simulated
            } else {
                raw = await engine.finish()
            }
            guard !Task.isCancelled else { return }
            self?.context = DictationCleanupContext()
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                self?.state = .idle
                return
            }
            // The final recognition pass can revise the last words and punctuation.
            self?.state = .cleaning(raw: trimmed)
            let result = await refiner.clean(trimmed, mode: activeMode, context: capturedContext)
            guard !Task.isCancelled, let self else { return }
            self.state = .idle
            let text = result.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            self.onDeliver?(Delivery(
                cleanedText: text, rawText: result.raw, mode: activeMode,
                usedLocalLLM: result.usedLocalLLM
            ))
        }
    }

    func retryPrompt() {
        guard let saved = lastPrompt else { return }
        regenerate(rawPrompt: saved.raw, context: saved.context, isAppPreview: isAppPreview, variation: saved.variation)
    }

    func regenerate(
        rawPrompt: String,
        context: DictationCleanupContext,
        isAppPreview: Bool = false,
        variation: Bool = true
    ) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        work?.cancel()
        work = nil
        engine.cancel()
        self.mode = .prompt
        self.isAppPreview = isAppPreview
        self.context = DictationCleanupContext()
        self.testTranscript = nil
        self.lastPrompt = (raw: trimmed, context: context, variation: variation)

        if let blocker = promptPrecheckError(for: context) {
            failPrompt(blocker)
            return
        }

        generationToken &+= 1
        let token = generationToken
        state = .generating(prompt: trimmed, draft: "")

        work = Task { [weak self] in
            guard !Task.isCancelled, let self, self.generationToken == token else { return }
            await self.executePromptGeneration(raw: trimmed, context: context, variation: variation, token: token)
        }
    }

    private func promptPrecheckError(for context: DictationCleanupContext) -> DictationPromptError? {
        if context.fieldTraits.isSensitive {
            return .sensitiveField
        }
        if PromptContextResolver.previewOperation(for: context) == .editSelection,
           (context.selectedText?.count ?? 0) > PromptContextResolver.maxEditableSelectionCharacters {
            return .selectionTooLong
        }
        let availability = effectivePromptAvailability(isAppPreview: isAppPreview)
        guard availability == .available else {
            return .modelUnavailable(availability)
        }
        return nil
    }

    func cancel() {
        generationToken &+= 1
        work?.cancel()
        work = nil
        context = DictationCleanupContext()
        testTranscript = nil
        lastPrompt = nil
        engine.cancel()
        cleaner.releasePrewarmedSession()
        state = .idle
    }

    private func effectivePromptAvailability(isAppPreview: Bool) -> LocalLanguageModelAvailability {
        if isAppPreview, simulatedPromptResponse(variation: false) != nil {
            return .available
        }
        return cleaner.promptModelAvailability
    }

    private func simulatedPromptResponse(variation: Bool) -> String? {
        let env = ProcessInfo.processInfo.environment
        if variation, let rewrite = env["MONKEY_DICTATION_TEST_PROMPT_REWRITE_RESPONSE"], !rewrite.isEmpty {
            return rewrite
        }
        if let response = env["MONKEY_DICTATION_TEST_PROMPT_RESPONSE"], !response.isEmpty {
            return response
        }
        return nil
    }

    private func executePromptGeneration(
        raw: String,
        context: DictationCleanupContext,
        variation: Bool,
        token existingToken: UInt64? = nil
    ) async {
        guard !Task.isCancelled else { return }
        let token: UInt64
        if let existingToken {
            guard generationToken == existingToken else { return }
            token = existingToken
        } else {
            generationToken &+= 1
            token = generationToken
        }
        state = .generating(prompt: raw, draft: "")

        let replaced = context.selectedText.flatMap { $0.isEmpty ? nil : $0 }
        let capturedBefore = String((context.beforeCursor ?? "").suffix(40))
        let capturedAfter = String((context.afterCursor ?? "").prefix(20))

        if isAppPreview, let simulated = simulatedPromptResponse(variation: variation) {
            let formatted = PromptResponseFormatter.format(simulated)
            guard !Task.isCancelled, generationToken == token else { return }
            guard !formatted.isEmpty else {
                failPrompt(.emptyOutput)
                return
            }
            state = .idle
            onDeliver?(Delivery(
                cleanedText: formatted,
                rawText: raw,
                mode: .prompt,
                usedLocalLLM: true,
                replacedSelection: replaced,
                promptPreset: context.explicitPreset,
                capturedBefore: capturedBefore,
                capturedAfter: capturedAfter
            ))
            return
        }

        do {
            let result = try await cleaner.generate(
                fromPrompt: raw,
                context: context,
                variation: variation
            ) { [weak self] partial in
                Task { @MainActor [weak self] in
                    guard let self, self.generationToken == token,
                          case .generating(let activePrompt, _) = self.state else { return }
                    self.state = .generating(prompt: activePrompt, draft: partial)
                }
            }
            guard !Task.isCancelled, generationToken == token else { return }
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                failPrompt(.emptyOutput)
                return
            }
            state = .idle
            onDeliver?(Delivery(
                cleanedText: text,
                rawText: result.raw,
                mode: .prompt,
                usedLocalLLM: result.usedLocalLLM,
                replacedSelection: replaced,
                promptPreset: context.explicitPreset,
                capturedBefore: capturedBefore,
                capturedAfter: capturedAfter
            ))
        } catch is CancellationError {
            return
        } catch let error as DictationPromptError {
            guard !Task.isCancelled, generationToken == token else { return }
            failPrompt(error)
        } catch {
            guard !Task.isCancelled, generationToken == token else { return }
            failPrompt(.failed(error.localizedDescription))
        }
    }

    private func fail(_ error: SpeechCaptureError) {
        generationToken &+= 1
        work?.cancel()
        work = nil
        context = DictationCleanupContext()
        engine.cancel()
        let title: String
        let action: ErrorAction
        switch error {
        case .setupRequired:
            title = "Set up dictation"
            action = .dismiss
        case .microphonePermissionDenied:
            title = "Allow Microphone"
            action = .openSettings
        case .speechPermissionDenied:
            title = "Allow Speech Recognition"
            action = .openSettings
        case .recognizerUnavailable:
            title = "Speech model unavailable"
            action = .retry
        case .audioCaptureRestricted, .failed:
            title = "Dictation stopped"
            action = .retry
        }
        state = .error(title: title, message: error.localizedDescription, action: action)
    }

    private func failPrompt(_ error: DictationPromptError) {
        generationToken &+= 1
        work?.cancel()
        work = nil
        context = DictationCleanupContext()
        engine.cancel()
        let title: String
        let action: ErrorAction
        switch error {
        case .modelUnavailable(let availability):
            title = availability.title
            switch availability {
            case .appleIntelligenceDisabled:
                action = .openSettings
            case .modelNotReady:
                action = lastPrompt != nil ? .retryPrompt : .retry
            case .available, .requiresNewerOS, .deviceNotEligible, .unavailable:
                action = .dismiss
            }
        case .sensitiveField:
            title = "Prompt mode unavailable"
            action = .dismiss
        case .selectionTooLong:
            title = "Selection too long"
            action = .dismiss
        case .refused:
            title = "Couldn't write that"
            action = .retry
        case .contextTooLong:
            title = "Prompt too long"
            action = .retry
        case .timedOut:
            title = "Writing timed out"
            action = lastPrompt != nil ? .retryPrompt : .retry
        case .emptyOutput, .failed:
            title = "Couldn't write text"
            action = lastPrompt != nil ? .retryPrompt : .retry
        }
        state = .error(title: title, message: error.localizedDescription, action: action)
    }
}
