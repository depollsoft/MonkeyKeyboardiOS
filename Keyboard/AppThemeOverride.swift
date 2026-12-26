import CoreFoundation
import Foundation
import Observation
import Security
import UIKit

extension Notification.Name {
    static let appThemeOverrideDidChange = Notification.Name("xyz.depollsoft.monkeykeyboard.appThemeOverrideDidChange")
}

/// Bridges cross-process Darwin notifications when a Shortcuts App Intent or
/// companion app updates the shared Keychain theme override.
enum AppThemeOverrideNotifier {
    static let darwinNotificationName = "xyz.depollsoft.monkeykeyboard.theme-override-changed"

    @MainActor private static var isObservingDarwin = false

    @MainActor
    static func startObserving() {
        guard !isObservingDarwin else { return }
        isObservingDarwin = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .appThemeOverrideDidChange, object: nil)
                }
            },
            darwinNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    static func post() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(darwinNotificationName as CFString),
            nil,
            nil,
            true
        )
    }
}

/// Temporary per-app theme override synced through the shared Keychain access group
/// (`$(AppIdentifierPrefix)xyz.depollsoft.monkeykeyboard`) without mutating the user's
/// saved Light/Dark default themes in `KeyboardPreferences`.
///
/// Two independent channels are supported under Keychain service
/// `"xyz.depollsoft.monkeykeyboard.theme-override"`:
/// - Account `"shortcut"`: written by MonkeyBoard's App Intents for iOS Shortcuts
///   Personal Automations ("When [App] is Opened" / "When [App] is Closed").
/// - Account `"companion"`: written by same-team companion apps (such as MonkeySSH)
///   that share the `$(AppIdentifierPrefix)xyz.depollsoft.monkeykeyboard` Keychain
///   access group. A companion app writes JSON with `themeID` (built-in ID, MonkeySSH
///   alias, or imported theme ID) and/or an inline `customTheme` palette plus `appName`
///   and `updatedAt` on foreground, deletes the item on background, and optionally posts
///   the Darwin notification `"xyz.depollsoft.monkeykeyboard.theme-override-changed"`.
struct AppThemeOverride: Equatable, Codable, Sendable {
    enum Source: String, Codable, Sendable {
        case shortcut
        case companion
    }

    enum AppearanceMode: String, Codable, Sendable {
        case all
        case light
        case dark

        func matches(_ style: UIUserInterfaceStyle) -> Bool {
            switch self {
            case .all: true
            case .light: style != .dark
            case .dark: style == .dark
            }
        }
    }

    let themeID: String?
    let useSystemTheme: Bool
    let customTheme: ColorThemeData?
    let style: KeyboardPreferences.Theme?
    let mode: AppearanceMode
    let appName: String?
    let source: Source
    let updatedAt: Double
    let expiresAt: Double?

    init(
        themeID: String? = nil,
        useSystemTheme: Bool = false,
        customTheme: ColorThemeData? = nil,
        style: KeyboardPreferences.Theme? = nil,
        mode: AppearanceMode = .all,
        appName: String? = nil,
        source: Source,
        updatedAt: Double = Date().timeIntervalSince1970,
        expiresAt: Double? = nil
    ) {
        let normalized = Self.normalizeThemeChoice(
            rawThemeID: themeID,
            explicitSystem: useSystemTheme,
            customTheme: customTheme
        )
        self.themeID = normalized.themeID
        self.useSystemTheme = normalized.useSystemTheme
        self.customTheme = customTheme
        self.style = style
        self.mode = mode
        let trimmedApp = appName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = (trimmedApp?.isEmpty == false) ? trimmedApp : nil
        self.source = source
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case themeID
        case themeId
        case useSystemTheme
        case customTheme
        case style
        case mode
        case appName
        case source
        case updatedAt
        case expiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawThemeID = try container.decodeIfPresent(String.self, forKey: .themeID)
            ?? container.decodeIfPresent(String.self, forKey: .themeId)
        let explicitSystem = try container.decodeIfPresent(Bool.self, forKey: .useSystemTheme) ?? false
        let customTheme = try container.decodeIfPresent(ColorThemeData.self, forKey: .customTheme)
        let style = try container.decodeIfPresent(KeyboardPreferences.Theme.self, forKey: .style)
        let mode = try container.decodeIfPresent(AppearanceMode.self, forKey: .mode) ?? .all
        let appName = try container.decodeIfPresent(String.self, forKey: .appName)
        let source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .companion
        let updatedAt = try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
        let expiresAt = try container.decodeIfPresent(Double.self, forKey: .expiresAt)
        self.init(
            themeID: rawThemeID,
            useSystemTheme: explicitSystem,
            customTheme: customTheme,
            style: style,
            mode: mode,
            appName: appName,
            source: source,
            updatedAt: updatedAt,
            expiresAt: expiresAt
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(themeID, forKey: .themeID)
        try container.encode(useSystemTheme, forKey: .useSystemTheme)
        try container.encodeIfPresent(customTheme, forKey: .customTheme)
        try container.encodeIfPresent(style, forKey: .style)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(appName, forKey: .appName)
        try container.encode(source, forKey: .source)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(expiresAt, forKey: .expiresAt)
    }

    func withSource(_ newSource: Source) -> AppThemeOverride {
        guard source != newSource else { return self }
        return AppThemeOverride(
            themeID: themeID,
            useSystemTheme: useSystemTheme,
            customTheme: customTheme,
            style: style,
            mode: mode,
            appName: appName,
            source: newSource,
            updatedAt: updatedAt,
            expiresAt: expiresAt
        )
    }

    var isEffective: Bool {
        useSystemTheme || themeID != nil || customTheme != nil || style != nil
    }

    func isActive(at date: Date = .now) -> Bool {
        guard isEffective else { return false }
        if let expiresAt, date.timeIntervalSince1970 >= expiresAt {
            return false
        }
        return true
    }

    func applies(to interfaceStyle: UIUserInterfaceStyle, at date: Date = .now) -> Bool {
        isActive(at: date) && mode.matches(interfaceStyle)
    }

    var displaySourceName: String {
        if let appName, !appName.isEmpty {
            return appName
        }
        return source == .companion ? "Companion App" : "Shortcuts"
    }

    func displayThemeName(lookup: (String) -> ColorThemeData?) -> String {
        if useSystemTheme {
            return "System"
        }
        if let customTheme {
            return customTheme.name
        }
        if let themeID {
            return lookup(themeID)?.name ?? themeID
        }
        if let style {
            return style.rawValue
        }
        return "Custom"
    }

    private static func normalizeThemeChoice(
        rawThemeID: String?,
        explicitSystem: Bool,
        customTheme: ColorThemeData?
    ) -> (themeID: String?, useSystemTheme: Bool) {
        if explicitSystem {
            return (nil, true)
        }
        guard let rawThemeID else {
            return (nil, false)
        }
        let trimmed = rawThemeID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "system" {
            return customTheme == nil ? (nil, true) : (nil, false)
        }
        return (trimmed, false)
    }
}

/// Backing store for syncing temporary per-app theme overrides between Shortcuts intents,
/// same-team companion apps (e.g. MonkeySSH), the companion app, and the keyboard extension.
protocol AppThemeOverrideSharedStore: AnyObject {
    func read(source: AppThemeOverride.Source) -> AppThemeOverride?
    func write(_ override: AppThemeOverride, source: AppThemeOverride.Source)
    func clear(source: AppThemeOverride.Source)
}

@MainActor
@Observable
final class AppThemeOverrideStore {
    static let shared = AppThemeOverrideStore()

    private let sharedStore: AppThemeOverrideSharedStore
    private let postsDarwinNotifications: Bool

    private(set) var shortcutOverride: AppThemeOverride?
    private(set) var companionOverride: AppThemeOverride?
    private(set) var version: Int = 0
    @ObservationIgnored private var expirationTask: Task<Void, Never>?

    init(
        sharedStore: AppThemeOverrideSharedStore? = nil,
        postsDarwinNotifications: Bool? = nil
    ) {
        let usesKeychain = sharedStore == nil
        self.sharedStore = sharedStore ?? KeychainAppThemeOverrideStore()
        self.postsDarwinNotifications = postsDarwinNotifications ?? usesKeychain
        reload()
    }

    func reload() {
        let nextShortcut = sharedStore.read(source: .shortcut)?.withSource(.shortcut)
        let nextCompanion = sharedStore.read(source: .companion)?.withSource(.companion)
        let changed = nextShortcut != shortcutOverride || nextCompanion != companionOverride
        shortcutOverride = nextShortcut
        companionOverride = nextCompanion
        if changed {
            version += 1
        }
        rescheduleExpirationRefresh()
    }

    func suspendExpirationTimer() {
        expirationTask?.cancel()
        expirationTask = nil
    }

    func setShortcutOverride(_ override: AppThemeOverride) {
        let normalized = override.withSource(.shortcut)
        sharedStore.write(normalized, source: .shortcut)
        shortcutOverride = normalized
        version += 1
        rescheduleExpirationRefresh()
        notifyChange()
    }

    func setCompanionOverride(_ override: AppThemeOverride) {
        let normalized = override.withSource(.companion)
        sharedStore.write(normalized, source: .companion)
        companionOverride = normalized
        version += 1
        rescheduleExpirationRefresh()
        notifyChange()
    }

    func clearShortcutOverride() {
        sharedStore.clear(source: .shortcut)
        if shortcutOverride != nil {
            shortcutOverride = nil
            version += 1
        }
        rescheduleExpirationRefresh()
        notifyChange()
    }

    func clearCompanionOverride() {
        sharedStore.clear(source: .companion)
        if companionOverride != nil {
            companionOverride = nil
            version += 1
        }
        rescheduleExpirationRefresh()
        notifyChange()
    }

    func clearAll() {
        sharedStore.clear(source: .shortcut)
        sharedStore.clear(source: .companion)
        if shortcutOverride != nil || companionOverride != nil {
            shortcutOverride = nil
            companionOverride = nil
            version += 1
        }
        rescheduleExpirationRefresh()
        notifyChange()
    }

    func nextExpirationDate(after date: Date = .now) -> Date? {
        let threshold = date.timeIntervalSince1970
        let upcoming = [shortcutOverride, companionOverride]
            .compactMap { override -> Double? in
                guard let override, override.isEffective, let expiresAt = override.expiresAt,
                      expiresAt > threshold else {
                    return nil
                }
                return expiresAt
            }
            .min()
        return upcoming.map(Date.init(timeIntervalSince1970:))
    }

    private func rescheduleExpirationRefresh(now: Date = .now) {
        expirationTask?.cancel()
        expirationTask = nil
        guard let nextExpiration = nextExpirationDate(after: now) else { return }
        expirationTask = Task { [weak self] in
            while !Task.isCancelled {
                let remaining = nextExpiration.timeIntervalSinceNow
                if remaining <= 0 { break }
                try? await Task.sleep(for: .seconds(remaining + 0.05))
            }
            guard !Task.isCancelled else { return }
            self?.handleScheduledExpiration()
        }
    }

    private func handleScheduledExpiration() {
        expirationTask = nil
        version += 1
        rescheduleExpirationRefresh()
        NotificationCenter.default.post(name: .appThemeOverrideDidChange, object: nil)
    }

    func activeOverride(
        for interfaceStyle: UIUserInterfaceStyle? = nil,
        at date: Date = .now
    ) -> AppThemeOverride? {
        func matches(_ override: AppThemeOverride?) -> AppThemeOverride? {
            guard let override, override.isActive(at: date) else { return nil }
            if let interfaceStyle, !override.mode.matches(interfaceStyle) {
                return nil
            }
            return override
        }

        let shortcut = matches(shortcutOverride)
        let companion = matches(companionOverride)
        switch (shortcut, companion) {
        case let (s?, c?):
            return c.updatedAt >= s.updatedAt ? c : s
        case let (s?, nil):
            return s
        case let (nil, c?):
            return c
        case (nil, nil):
            return nil
        }
    }

    func resolveAppearance(
        preferences: KeyboardPreferences,
        interfaceStyle: UIUserInterfaceStyle,
        hasProAccess: Bool,
        themeStore: ThemeStore,
        systemBackdropIsDark: Bool? = nil,
        at date: Date = .now
    ) -> KeyboardAppearance {
        let override = activeOverride(
            for: interfaceStyle,
            at: date
        )
        let style = override?.style ?? preferences.theme
        guard hasProAccess else {
            return KeyboardAppearance(
                style: style,
                colorTheme: nil,
                showsKeyBackgrounds: preferences.keyBackgrounds,
                systemBackdropIsDark: systemBackdropIsDark
            )
        }
        let defaultTheme = themeStore.theme(id: preferences.colorThemeID(for: interfaceStyle))
        let colorTheme: ColorThemeData?
        if let override {
            if override.useSystemTheme {
                colorTheme = nil
            } else if let custom = override.customTheme {
                colorTheme = custom
            } else if let themeID = override.themeID {
                colorTheme = themeStore.theme(id: themeID) ?? defaultTheme
            } else {
                colorTheme = defaultTheme
            }
        } else {
            colorTheme = defaultTheme
        }
        return KeyboardAppearance(
            style: style,
            colorTheme: colorTheme,
            showsKeyBackgrounds: preferences.keyBackgrounds,
            systemBackdropIsDark: systemBackdropIsDark
        )
    }

    private func notifyChange() {
        if postsDarwinNotifications {
            AppThemeOverrideNotifier.post()
        }
        NotificationCenter.default.post(name: .appThemeOverrideDidChange, object: nil)
    }
}

final class KeychainAppThemeOverrideStore: AppThemeOverrideSharedStore {
    static let service = "xyz.depollsoft.monkeykeyboard.theme-override"

    func read(source: AppThemeOverride.Source) -> AppThemeOverride? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: source.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AppThemeOverride.self, from: data).withSource(source)
    }

    func write(_ override: AppThemeOverride, source: AppThemeOverride.Source) {
        guard let data = try? JSONEncoder().encode(override.withSource(source)) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: source.rawValue
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { _, new in new }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    func clear(source: AppThemeOverride.Source) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: source.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }
}
