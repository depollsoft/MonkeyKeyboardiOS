import AppIntents
import Foundation

struct KeyboardThemeOptionEntity: AppEntity, Equatable, Hashable {
    static let systemID = "__system__"

    let id: String
    let name: String
    let subtitle: String?

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Keyboard Theme")
    }

    var displayRepresentation: DisplayRepresentation {
        if let subtitle {
            return DisplayRepresentation(
                title: LocalizedStringResource(stringLiteral: name),
                subtitle: LocalizedStringResource(stringLiteral: subtitle)
            )
        }
        return DisplayRepresentation(title: LocalizedStringResource(stringLiteral: name))
    }

    static let defaultQuery = KeyboardThemeEntityQuery()

    static let system = KeyboardThemeOptionEntity(
        id: systemID,
        name: "System",
        subtitle: "Default iOS appearance"
    )

    @MainActor
    static func catalog(themeStore: ThemeStore = .shared) -> [KeyboardThemeOptionEntity] {
        themeStore.reload()
        var items = [system]
        items.append(contentsOf: themeStore.customThemes.map { theme in
            KeyboardThemeOptionEntity(
                id: theme.id,
                name: theme.name,
                subtitle: theme.isDark ? "Dark · Imported" : "Light · Imported"
            )
        })
        items.append(contentsOf: ColorThemes.all.map { theme in
            KeyboardThemeOptionEntity(
                id: theme.id,
                name: theme.name,
                subtitle: theme.isDark ? "Dark" : "Light"
            )
        })
        return items
    }

    @MainActor
    static func resolve(identifiers: [String], themeStore: ThemeStore = .shared) -> [KeyboardThemeOptionEntity] {
        let items = catalog(themeStore: themeStore)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var results = [KeyboardThemeOptionEntity]()
        var seen = Set<String>()
        for raw in identifiers {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lookupID: String
            if trimmed.isEmpty || trimmed == systemID || trimmed.lowercased() == "system" {
                lookupID = systemID
            } else {
                lookupID = ColorThemes.resolveThemeID(trimmed)
            }
            if let match = byID[lookupID], seen.insert(match.id).inserted {
                results.append(match)
            }
        }
        return results
    }

    @MainActor
    static func search(matching query: String, themeStore: ThemeStore = .shared) -> [KeyboardThemeOptionEntity] {
        catalog(themeStore: themeStore).filter {
            ItermColorSchemeMetadata.matchesSearch($0.name, query: query)
        }
    }
}

struct KeyboardThemeEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [KeyboardThemeOptionEntity] {
        await MainActor.run {
            KeyboardThemeOptionEntity.resolve(identifiers: identifiers)
        }
    }

    func entities(matching string: String) async throws -> [KeyboardThemeOptionEntity] {
        await MainActor.run {
            KeyboardThemeOptionEntity.search(matching: string)
        }
    }

    func suggestedEntities() async throws -> [KeyboardThemeOptionEntity] {
        await MainActor.run {
            KeyboardThemeOptionEntity.catalog()
        }
    }
}

enum KeyboardKeycapStyleOption: String, AppEnum {
    case unchanged
    case adaptive
    case classic

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Keycap Style")
    }

    static var caseDisplayRepresentations: [KeyboardKeycapStyleOption: DisplayRepresentation] {
        [
            .unchanged: DisplayRepresentation(title: "Keep Current"),
            .adaptive: DisplayRepresentation(title: "Adaptive"),
            .classic: DisplayRepresentation(title: "Classic")
        ]
    }

    var preferenceStyle: KeyboardPreferences.Theme? {
        switch self {
        case .unchanged: nil
        case .adaptive: .adaptive
        case .classic: .classic
        }
    }
}

enum KeyboardThemeModeOption: String, AppEnum {
    case all
    case light
    case dark

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Appearance Mode")
    }

    static var caseDisplayRepresentations: [KeyboardThemeModeOption: DisplayRepresentation] {
        [
            .all: DisplayRepresentation(title: "Light and Dark"),
            .light: DisplayRepresentation(title: "Light Mode Only"),
            .dark: DisplayRepresentation(title: "Dark Mode Only")
        ]
    }

    var appearanceMode: AppThemeOverride.AppearanceMode {
        switch self {
        case .all: .all
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
enum KeyboardThemeIntentHandler {
    @discardableResult
    static func setTheme(
        themeID: String,
        keycapStyle: KeyboardKeycapStyleOption = .unchanged,
        mode: KeyboardThemeModeOption = .all,
        appName: String? = nil,
        overrideStore: AppThemeOverrideStore = .shared,
        themeStore: ThemeStore = .shared
    ) -> AppThemeOverride {
        let trimmed = themeID.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSystem = trimmed.isEmpty
            || trimmed == KeyboardThemeOptionEntity.systemID
            || trimmed.lowercased() == "system"

        let resolvedThemeID: String?
        if isSystem {
            resolvedThemeID = nil
        } else {
            themeStore.reload()
            resolvedThemeID = themeStore.theme(id: trimmed)?.id ?? ColorThemes.resolveThemeID(trimmed)
        }

        let override = AppThemeOverride(
            themeID: resolvedThemeID,
            useSystemTheme: isSystem,
            style: keycapStyle.preferenceStyle,
            mode: mode.appearanceMode,
            appName: appName,
            source: .shortcut
        )
        overrideStore.setShortcutOverride(override)
        return override
    }

    static func resetTheme(
        includeCompanionApp: Bool = false,
        overrideStore: AppThemeOverrideStore = .shared
    ) {
        if includeCompanionApp {
            overrideStore.clearAll()
        } else {
            overrideStore.clearShortcutOverride()
        }
    }
}

struct SetKeyboardThemeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Keyboard Theme"
    static let description = IntentDescription(
        "Temporarily switches MonkeyBoard to a chosen theme, such as when a specific app opens in a Shortcuts automation.",
        categoryName: "Themes"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Theme")
    var theme: KeyboardThemeOptionEntity

    @Parameter(title: "Keycap Style", default: .unchanged)
    var keycapStyle: KeyboardKeycapStyleOption

    @Parameter(title: "Apply In", default: .all)
    var mode: KeyboardThemeModeOption

    @Parameter(
        title: "App Name",
        description: "Optional label shown in MonkeyBoard while this override is active."
    )
    var appName: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Set keyboard theme to \(\.$theme)") {
            \.$keycapStyle
            \.$mode
            \.$appName
        }
    }

    init() {}

    init(
        theme: KeyboardThemeOptionEntity,
        keycapStyle: KeyboardKeycapStyleOption = .unchanged,
        mode: KeyboardThemeModeOption = .all,
        appName: String? = nil
    ) {
        self.theme = theme
        self.keycapStyle = keycapStyle
        self.mode = mode
        self.appName = appName
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            _ = KeyboardThemeIntentHandler.setTheme(
                themeID: theme.id,
                keycapStyle: keycapStyle,
                mode: mode,
                appName: appName
            )
        }
        return .result()
    }
}

struct ResetKeyboardThemeIntent: AppIntent {
    static let title: LocalizedStringResource = "Reset Keyboard Theme"
    static let description = IntentDescription(
        "Clears a temporary per-app keyboard theme override and returns MonkeyBoard to your default Light and Dark themes.",
        categoryName: "Themes"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Also Clear Companion App Theme", default: false)
    var includeCompanionApp: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Reset keyboard theme") {
            \.$includeCompanionApp
        }
    }

    init() {}

    init(includeCompanionApp: Bool = false) {
        self.includeCompanionApp = includeCompanionApp
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            KeyboardThemeIntentHandler.resetTheme(includeCompanionApp: includeCompanionApp)
        }
        return .result()
    }
}

struct MonkeyBoardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetKeyboardThemeIntent(),
            phrases: [
                "Set keyboard theme in \(.applicationName)",
                "Switch keyboard theme in \(.applicationName)"
            ],
            shortTitle: "Set Keyboard Theme",
            systemImageName: "paintpalette"
        )
        AppShortcut(
            intent: ResetKeyboardThemeIntent(),
            phrases: [
                "Reset keyboard theme in \(.applicationName)",
                "Clear keyboard theme override in \(.applicationName)"
            ],
            shortTitle: "Reset Keyboard Theme",
            systemImageName: "arrow.counterclockwise"
        )
    }
}
