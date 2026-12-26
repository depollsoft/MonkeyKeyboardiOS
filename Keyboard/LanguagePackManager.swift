import Foundation
import Observation

extension Notification.Name {
    static let languagePackStateDidChange = Notification.Name("xyz.depollsoft.monkeyboard.languagePackStateDidChange")
}

/// Manages Apple On-Demand Resources (NSBundleResourceRequest) for non-English language packs.
/// English stays bundled directly in the app and keyboard extension so basic offline typing
/// works immediately; the 19 additional languages are fetched on demand by tag (`lang-<code>`).
@MainActor
@Observable
final class LanguagePackManager {
    enum PackState: Equatable, Sendable {
        /// Always present in the main bundle (English).
        case bundled
        /// On-demand asset pack is downloaded and pinned for immediate reading.
        case installed
        /// Currently downloading from App Store / Xcode ODR host (0.0...1.0).
        case downloading(Double)
        /// Not yet downloaded on this device.
        case notDownloaded
        /// Download failed or requires Allow Full Access in the keyboard extension.
        case failed(String)

        var isReady: Bool {
            self == .bundled || self == .installed
        }
    }

    static let shared = LanguagePackManager()

    private let bundle: Bundle
    private(set) var states: [KeyboardLanguage: PackState] = [:]
    @ObservationIgnored private var activeRequests: [KeyboardLanguage: NSBundleResourceRequest] = [:]
    @ObservationIgnored private var progressObservations: [KeyboardLanguage: NSKeyValueObservation] = [:]
    @ObservationIgnored private var inFlightTasks: [KeyboardLanguage: Task<Bool, Never>] = [:]
    @ObservationIgnored var onPackReady: ((KeyboardLanguage) -> Void)?

    init(bundle: Bundle = KeyboardLanguage.hostAppBundle(from: Bundle(for: LanguagePackBundleAnchor.self))) {
        self.bundle = bundle
        for language in KeyboardLanguage.allCases {
            if language == .english {
                states[language] = .bundled
            } else if Self.hasLocalResource(for: language, in: bundle) {
                states[language] = .installed
            } else {
                states[language] = .notDownloaded
            }
        }
    }

    static func tag(for language: KeyboardLanguage) -> String {
        "lang-\(language.rawValue)"
    }

    private static func hasLocalResource(for language: KeyboardLanguage, in bundle: Bundle) -> Bool {
        KeyboardLanguage.resourceURL(
            forResource: language.vocabularyResource,
            withExtension: "txt",
            in: bundle
        ) != nil
    }

    func state(for language: KeyboardLanguage) -> PackState {
        states[language] ?? (language == .english ? .bundled : .notDownloaded)
    }

    func statusSubtitle(for language: KeyboardLanguage) -> String {
        switch state(for: language) {
        case .bundled, .installed:
            return language.layoutName
        case .downloading(let progress):
            let pct = Int((min(1, max(0, progress)) * 100).rounded())
            return "Downloading \(pct)%"
        case .notDownloaded:
            return "\(language.layoutName) · Download"
        case .failed:
            return "\(language.layoutName) · Retry"
        }
    }

    private func setState(_ newState: PackState, for language: KeyboardLanguage) {
        guard states[language] != newState else { return }
        states[language] = newState
        NotificationCenter.default.post(name: .languagePackStateDidChange, object: language)
    }

    /// Non-blocking check of whether a language pack is already available locally (bundled or cached by ODR).
    func refreshAvailability(for language: KeyboardLanguage) async -> Bool {
        if language == .english {
            setState(.bundled, for: language)
            return true
        }
        if activeRequests[language] != nil || Self.hasLocalResource(for: language, in: bundle) {
            setState(.installed, for: language)
            return true
        }
        let request = NSBundleResourceRequest(tags: [Self.tag(for: language)], bundle: bundle)
        let available = await withCheckedContinuation { continuation in
            request.conditionallyBeginAccessingResources { ok in
                continuation.resume(returning: ok)
            }
        }
        if available {
            activeRequests[language] = request
            bundle.setPreservationPriority(0.8, forTags: [Self.tag(for: language)])
            setState(.installed, for: language)
            return true
        }
        if case .downloading = states[language] {
            return false
        }
        setState(.notDownloaded, for: language)
        return false
    }

    /// Refreshes local availability for all languages without triggering network downloads.
    func refreshAllAvailability() async {
        for language in KeyboardLanguage.allCases where language != .english {
            _ = await refreshAvailability(for: language)
        }
    }

    /// Ensures the language pack is downloaded and pinned via On-Demand Resources.
    /// In the keyboard extension, network fetches require Allow Full Access; already-cached packs
    /// still open offline without Full Access.
    @discardableResult
    func ensureDownloaded(_ language: KeyboardLanguage, allowsNetwork: Bool = true) async -> Bool {
        if language == .english {
            setState(.bundled, for: language)
            return true
        }
        if activeRequests[language] != nil || Self.hasLocalResource(for: language, in: bundle) {
            setState(.installed, for: language)
            return true
        }
        if let existing = inFlightTasks[language] {
            return await existing.value
        }

        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer {
                self.progressObservations.removeValue(forKey: language)?.invalidate()
                self.inFlightTasks.removeValue(forKey: language)
            }

            let tag = Self.tag(for: language)
            let request = NSBundleResourceRequest(tags: [tag], bundle: self.bundle)
            request.loadingPriority = NSBundleResourceRequestLoadingPriorityUrgent

            // Always try the local ODR cache first (works offline and without Full Access).
            let cached = await withCheckedContinuation { continuation in
                request.conditionallyBeginAccessingResources { ok in
                    continuation.resume(returning: ok)
                }
            }
            if cached {
                self.activeRequests[language] = request
                self.bundle.setPreservationPriority(1.0, forTags: [tag])
                self.setState(.installed, for: language)
                self.onPackReady?(language)
                return true
            }

            guard allowsNetwork else {
                self.setState(.failed("Download in MonkeyBoard → Set Up → Languages, or turn on Allow Full Access."), for: language)
                return false
            }

            self.setState(.downloading(0), for: language)
            self.progressObservations[language] = request.progress.observe(\.fractionCompleted, options: [.new]) {
                [weak self] progress, _ in
                let fraction = min(1, max(0, progress.fractionCompleted))
                Task { @MainActor [weak self] in
                    guard let self, case .downloading = self.states[language] else { return }
                    self.setState(.downloading(fraction), for: language)
                }
            }

            let errorMessage: String? = await withCheckedContinuation { continuation in
                request.beginAccessingResources { error in
                    continuation.resume(returning: error?.localizedDescription)
                }
            }
            if let errorMessage {
                // Re-check local bundle in case the app ran without ODR slicing (e.g. simulator/tests).
                if Self.hasLocalResource(for: language, in: self.bundle) {
                    self.setState(.installed, for: language)
                    self.onPackReady?(language)
                    return true
                }
                self.setState(.failed(errorMessage), for: language)
                return false
            }

            self.activeRequests[language] = request
            self.bundle.setPreservationPriority(1.0, forTags: [tag])
            self.setState(.installed, for: language)
            self.onPackReady?(language)
            return true
        }

        inFlightTasks[language] = task
        return await task.value
    }

    /// Releases an unused language pack's pin and lowers its OS preservation priority so iOS can
    /// reclaim storage when needed.
    func releasePack(_ language: KeyboardLanguage) {
        guard language != .english else { return }
        inFlightTasks.removeValue(forKey: language)?.cancel()
        progressObservations.removeValue(forKey: language)?.invalidate()
        if let request = activeRequests.removeValue(forKey: language) {
            request.endAccessingResources()
        }
        bundle.setPreservationPriority(0.0, forTags: [Self.tag(for: language)])
        setState(Self.hasLocalResource(for: language, in: bundle) ? .installed : .notDownloaded, for: language)
    }
}

private final class LanguagePackBundleAnchor: NSObject {}
