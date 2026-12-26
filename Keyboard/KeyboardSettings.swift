import Security
import UIKit

struct KeyboardPreferences: Equatable, Codable {
    enum Height: String, CaseIterable, Codable {
        case short = "Short", standard = "Standard", tall = "Tall"
    }

    enum Haptics: String, CaseIterable, Codable {
        case off = "Off", light = "Light", medium = "Medium", firm = "Firm"

        var impact: UIImpactFeedbackGenerator.FeedbackStyle? {
            switch self {
            case .off: nil
            case .light: .light
            case .medium: .medium
            case .firm: .heavy
            }
        }

        var intensity: CGFloat {
            switch self {
            case .off: 0
            case .light: 0.75
            case .medium: 0.9
            case .firm: 1.0
            }
        }
    }

    enum Hold: String, CaseIterable, Codable {
        case fast = "Fast", normal = "Normal", slow = "Slow"

        var milliseconds: Int {
            switch self {
            case .fast: 200
            case .normal: 300
            case .slow: 450
            }
        }
    }

    enum Theme: String, CaseIterable, Codable {
        case adaptive = "Adaptive", classic = "Classic"

        @MainActor
        var usesAdaptiveMaterial: Bool {
            self == .adaptive && !UIAccessibility.isReduceTransparencyEnabled
        }
    }

    enum OneHanded: String, CaseIterable, Codable {
        case left = "Left", off = "Off", right = "Right"

        /// Moves one notch along the left <-> off <-> right rail (-1 = left, +1 = right).
        func shifted(by direction: Int) -> OneHanded {
            switch (self, direction) {
            case (.off, ..<0): .left
            case (.right, ..<0): .off
            case (.off, 1...): .right
            case (.left, 1...): .off
            default: self
            }
        }
    }

    var height: Height
    var tools: ToolPlacement
    var theme: Theme
    var keyBackgrounds: Bool
    var lightThemeID: String?
    var darkThemeID: String?
    var oneHanded: OneHanded
    var activeLanguage: KeyboardLanguage
    var enabledLanguages: [KeyboardLanguage]
    var swipe: Bool
    var smartDictation: Bool
    var autoCorrect: Bool
    var autoCapitalize: Bool
    var doubleSpace: Bool
    var numbers: Bool
    var hints: Bool
    var split: Bool
    var haptics: Haptics
    var clicks: Bool
    var keyPreview: Bool
    var hold: Hold

    func colorThemeID(for style: UIUserInterfaceStyle) -> String? {
        style == .dark ? darkThemeID : lightThemeID
    }

    mutating func setColorThemeID(_ id: String?, for style: UIUserInterfaceStyle) {
        let normalized = Self.normalizeThemeID(id)
        if style == .dark {
            darkThemeID = normalized
        } else {
            lightThemeID = normalized
        }
    }

    private static func normalizeThemeID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "system" else {
            return nil
        }
        return trimmed
    }

    private static func normalizedEnabledLanguages(_ raw: [KeyboardLanguage], active: KeyboardLanguage) -> [KeyboardLanguage] {
        var result = [KeyboardLanguage]()
        for lang in raw where !result.contains(lang) {
            result.append(lang)
        }
        if !result.contains(active) {
            result.append(active)
        }
        return result.isEmpty ? [.english] : result
    }

    init(defaults: UserDefaults = .standard, preferredLanguages: [String]? = nil) {
        func enabled(_ name: String) -> Bool {
            defaults.object(forKey: name) == nil || defaults.bool(forKey: name)
        }
        let systemLanguages: [String]
        if let preferredLanguages {
            systemLanguages = preferredLanguages
        } else if ProcessInfo.processInfo.arguments.contains("-uiTesting") {
            systemLanguages = ["en-US"]
        } else {
            systemLanguages = Locale.preferredLanguages
        }
        height = Height(rawValue: defaults.string(forKey: "keyboardHeight") ?? "") ?? .standard
        tools = ToolPlacement(rawValue: defaults.string(forKey: "toolPlacement") ?? "") ?? .toolbar
        theme = Theme(rawValue: defaults.string(forKey: "keyboardTheme") ?? "") ?? .adaptive
        keyBackgrounds = enabled("keyBackgrounds")
        lightThemeID = Self.normalizeThemeID(defaults.string(forKey: "lightColorTheme"))
        darkThemeID = Self.normalizeThemeID(defaults.string(forKey: "darkColorTheme"))
        oneHanded = OneHanded(rawValue: defaults.string(forKey: "oneHandedMode") ?? "") ?? .off
        let resolvedActive = defaults.string(forKey: "activeLanguage").flatMap(KeyboardLanguage.init(rawValue:))
            ?? KeyboardLanguage.systemDefault(preferredLanguages: systemLanguages)
        activeLanguage = resolvedActive
        let rawEnabled = (defaults.stringArray(forKey: "enabledLanguages") ?? [])
            .compactMap(KeyboardLanguage.init(rawValue:))
        let defaultEnabled = rawEnabled.isEmpty
            ? KeyboardLanguage.systemEnabledLanguages(preferredLanguages: systemLanguages)
            : rawEnabled
        enabledLanguages = Self.normalizedEnabledLanguages(defaultEnabled, active: resolvedActive)
        swipe = enabled("swipeTyping")
        smartDictation = enabled("smartDictation")
        autoCorrect = enabled("autoCorrect")
        autoCapitalize = enabled("autoCapitalize")
        doubleSpace = enabled("doubleSpacePeriod")
        numbers = enabled("numberRow")
        hints = enabled("symbolHints")
        split = enabled("splitKeyboard")
        haptics = Haptics(rawValue: defaults.string(forKey: "keyHaptics") ?? "") ?? .light
        clicks = enabled("keyClicks")
        keyPreview = enabled("keyPreview")
        hold = Hold(rawValue: defaults.string(forKey: "symbolHold") ?? "") ?? .normal
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        height = try container.decodeIfPresent(Height.self, forKey: .height) ?? .standard
        tools = try container.decodeIfPresent(ToolPlacement.self, forKey: .tools) ?? .toolbar
        theme = try container.decodeIfPresent(Theme.self, forKey: .theme) ?? .adaptive
        keyBackgrounds = try container.decodeIfPresent(Bool.self, forKey: .keyBackgrounds) ?? true
        lightThemeID = Self.normalizeThemeID(try container.decodeIfPresent(String.self, forKey: .lightThemeID))
        darkThemeID = Self.normalizeThemeID(try container.decodeIfPresent(String.self, forKey: .darkThemeID))
        oneHanded = try container.decodeIfPresent(OneHanded.self, forKey: .oneHanded) ?? .off
        let decodedActive = try container.decodeIfPresent(KeyboardLanguage.self, forKey: .activeLanguage) ?? .english
        activeLanguage = decodedActive
        let decodedEnabled = try container.decodeIfPresent([KeyboardLanguage].self, forKey: .enabledLanguages) ?? [decodedActive]
        enabledLanguages = Self.normalizedEnabledLanguages(decodedEnabled, active: decodedActive)
        swipe = try container.decodeIfPresent(Bool.self, forKey: .swipe) ?? true
        smartDictation = try container.decodeIfPresent(Bool.self, forKey: .smartDictation) ?? true
        autoCorrect = try container.decodeIfPresent(Bool.self, forKey: .autoCorrect) ?? true
        autoCapitalize = try container.decodeIfPresent(Bool.self, forKey: .autoCapitalize) ?? true
        doubleSpace = try container.decodeIfPresent(Bool.self, forKey: .doubleSpace) ?? true
        numbers = try container.decodeIfPresent(Bool.self, forKey: .numbers) ?? true
        hints = try container.decodeIfPresent(Bool.self, forKey: .hints) ?? true
        split = try container.decodeIfPresent(Bool.self, forKey: .split) ?? true
        haptics = try container.decodeIfPresent(Haptics.self, forKey: .haptics) ?? .light
        clicks = try container.decodeIfPresent(Bool.self, forKey: .clicks) ?? true
        keyPreview = try container.decodeIfPresent(Bool.self, forKey: .keyPreview) ?? true
        hold = try container.decodeIfPresent(Hold.self, forKey: .hold) ?? .normal
    }

    private static let updatedAtKey = "settingsUpdatedAt"

    func save(to defaults: UserDefaults = .standard, syncShared: Bool = false) {
        defaults.set(height.rawValue, forKey: "keyboardHeight")
        defaults.set(tools.rawValue, forKey: "toolPlacement")
        defaults.set(theme.rawValue, forKey: "keyboardTheme")
        defaults.set(keyBackgrounds, forKey: "keyBackgrounds")
        if let lightThemeID {
            defaults.set(lightThemeID, forKey: "lightColorTheme")
        } else {
            defaults.removeObject(forKey: "lightColorTheme")
        }
        if let darkThemeID {
            defaults.set(darkThemeID, forKey: "darkColorTheme")
        } else {
            defaults.removeObject(forKey: "darkColorTheme")
        }
        defaults.set(oneHanded.rawValue, forKey: "oneHandedMode")
        defaults.set(activeLanguage.rawValue, forKey: "activeLanguage")
        defaults.set(enabledLanguages.map(\.rawValue), forKey: "enabledLanguages")
        defaults.set(swipe, forKey: "swipeTyping")
        defaults.set(smartDictation, forKey: "smartDictation")
        defaults.set(autoCorrect, forKey: "autoCorrect")
        defaults.set(autoCapitalize, forKey: "autoCapitalize")
        defaults.set(doubleSpace, forKey: "doubleSpacePeriod")
        defaults.set(numbers, forKey: "numberRow")
        defaults.set(hints, forKey: "symbolHints")
        defaults.set(split, forKey: "splitKeyboard")
        defaults.set(haptics.rawValue, forKey: "keyHaptics")
        defaults.set(clicks, forKey: "keyClicks")
        defaults.set(keyPreview, forKey: "keyPreview")
        defaults.set(hold.rawValue, forKey: "symbolHold")
        if syncShared {
            let now = Date().timeIntervalSince1970
            defaults.set(now, forKey: Self.updatedAtKey)
            SharedPreferencesStore.write(self, updatedAt: now)
        }
    }

    /// Loads preferences, syncing with the shared keychain store between the companion app
    /// and keyboard extension while preserving launch-argument overrides for testing.
    static func load(defaults: UserDefaults = .standard,
                     arguments: [String: Any]? = nil) -> KeyboardPreferences {
        let local = KeyboardPreferences(defaults: defaults)
        let localUpdated = defaults.double(forKey: updatedAtKey)
        var resolved = local
        if let shared = SharedPreferencesStore.read() {
            if shared.updatedAt > localUpdated {
                resolved = shared.preferences
                resolved.save(to: defaults)
                defaults.set(shared.updatedAt, forKey: updatedAtKey)
            } else if localUpdated > shared.updatedAt {
                SharedPreferencesStore.write(local, updatedAt: localUpdated)
            }
        } else if localUpdated > 0 {
            SharedPreferencesStore.write(local, updatedAt: localUpdated)
        }
        resolved.applyArgumentOverrides(arguments ?? defaults.volatileDomain(forName: UserDefaults.argumentDomain))
        return resolved
    }

    private mutating func applyArgumentOverrides(_ args: [String: Any]) {
        guard !args.isEmpty else { return }
        func boolArg(_ key: String) -> Bool? {
            guard let raw = args[key] else { return nil }
            if let value = raw as? Bool { return value }
            if let value = raw as? NSNumber { return value.boolValue }
            if let value = raw as? String { return (value as NSString).boolValue }
            return nil
        }
        func stringArg(_ key: String) -> String? { args[key] as? String }
        if let v = stringArg("keyboardHeight").flatMap(Height.init(rawValue:)) { height = v }
        if let v = stringArg("toolPlacement").flatMap(ToolPlacement.init(rawValue:)) { tools = v }
        if let v = stringArg("keyboardTheme").flatMap(Theme.init(rawValue:)) { theme = v }
        if let v = boolArg("keyBackgrounds") { keyBackgrounds = v }
        if args["lightColorTheme"] != nil { lightThemeID = Self.normalizeThemeID(stringArg("lightColorTheme")) }
        if args["darkColorTheme"] != nil { darkThemeID = Self.normalizeThemeID(stringArg("darkColorTheme")) }
        if let v = stringArg("oneHandedMode").flatMap(OneHanded.init(rawValue:)) { oneHanded = v }
        if let v = stringArg("activeLanguage").flatMap(KeyboardLanguage.init(rawValue:)) {
            activeLanguage = v
            enabledLanguages = Self.normalizedEnabledLanguages(enabledLanguages, active: v)
        }
        if let rawList = stringArg("enabledLanguages") {
            let parsed = rawList.split(separator: ",").compactMap { KeyboardLanguage(rawValue: String($0).trimmingCharacters(in: .whitespaces)) }
            if !parsed.isEmpty {
                enabledLanguages = Self.normalizedEnabledLanguages(parsed, active: activeLanguage)
            }
        }
        if let v = boolArg("swipeTyping") { swipe = v }
        if let v = boolArg("smartDictation") { smartDictation = v }
        if let v = boolArg("autoCorrect") { autoCorrect = v }
        if let v = boolArg("autoCapitalize") { autoCapitalize = v }
        if let v = boolArg("doubleSpacePeriod") { doubleSpace = v }
        if let v = boolArg("numberRow") { numbers = v }
        if let v = boolArg("symbolHints") { hints = v }
        if let v = boolArg("splitKeyboard") { split = v }
        if let v = stringArg("keyHaptics").flatMap(Haptics.init(rawValue:)) { haptics = v }
        if let v = boolArg("keyClicks") { clicks = v }
        if let v = boolArg("keyPreview") { keyPreview = v }
        if let v = stringArg("symbolHold").flatMap(Hold.init(rawValue:)) { hold = v }
    }
}

/// Syncs preferences between the app and keyboard extension using the shared keychain access group.
private enum SharedPreferencesStore {
    struct Record: Codable {
        let preferences: KeyboardPreferences
        let updatedAt: Double
    }

    private static let service = "xyz.depollsoft.monkeykeyboard.preferences"
    private static let account = "preferences"

    static func read() -> Record? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    static func write(_ preferences: KeyboardPreferences, updatedAt: Double) {
        guard let data = try? JSONEncoder().encode(Record(preferences: preferences, updatedAt: updatedAt)) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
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
}

struct AppVersion: Equatable {
    let version: String
    let build: String

    init(version: String?, build: String?) {
        let trimmedVersion = version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedBuild = build?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.version = trimmedVersion.isEmpty ? "Unknown" : trimmedVersion
        self.build = trimmedBuild.isEmpty ? "Unknown" : trimmedBuild
    }

    init(bundle: Bundle = .main) {
        self.init(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        )
    }

    static var current: AppVersion { AppVersion() }

    var displayString: String {
        switch (version == "Unknown", build == "Unknown") {
        case (false, false): "Version \(version) (\(build))"
        case (false, true): "Version \(version)"
        case (true, false): "Build \(build)"
        case (true, true): "Version Unknown"
        }
    }
}

extension UIColor {
    static let monkeyTeal = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.27, green: 0.85, blue: 0.76, alpha: 1)
            : UIColor(red: 0, green: 0.43, blue: 0.39, alpha: 1)
    }
}

/// Lives in the keyboard itself so installed settings work without Full Access.
final class KeyboardSettings: UIView {
    var onChange: ((KeyboardPreferences) -> Void)?
    var onDone: (() -> Void)?
    var onOpenThemeBrowser: (() -> Void)?
    var onOverrideChange: (() -> Void)?
    private var preferences: KeyboardPreferences
    private let phraseLearning: PhraseLearning
    private let themeStore: ThemeStore
    private let overrideStore: AppThemeOverrideStore
    private let preview: Bool
    private var appearance: KeyboardAppearance
    private let hasProAccess: Bool
    private let tabs: UISegmentedControl
    private let done = UIButton(type: .system)
    private let footnote = UILabel()
    private let versionLabel = UILabel()
    private static let scrollGutter: CGFloat = 12
    private let scroll = UIScrollView()
    private let columns = UIStackView()
    private let first = UIStackView()
    private let second = UIStackView()
    private let themesContainer = UIStackView()
    private var inlineSelectRows = [(row: UIStackView, control: UISegmentedControl)]()
    private var themedPrimaryLabels = [UILabel]()
    private var themedSecondaryLabels = [UILabel]()
    private var themedSwitches = [UISwitch]()
    private var themedSegmentedControls = [UISegmentedControl]()
    private var selectedThemeSlot: UIUserInterfaceStyle?
    private var lastThemeGridColumns = 0

    init(
        preferences: KeyboardPreferences,
        preview: Bool,
        fullAccess: Bool = true,
        hasProAccess: Bool = true,
        phraseLearning: PhraseLearning = .shared,
        themeStore: ThemeStore = .shared,
        overrideStore: AppThemeOverrideStore = .shared,
        appearance: KeyboardAppearance? = nil,
        appVersion: AppVersion = .current
    ) {
        self.preferences = preferences
        self.phraseLearning = phraseLearning
        self.themeStore = themeStore
        self.overrideStore = overrideStore
        self.preview = preview
        self.appearance = appearance ?? KeyboardAppearance(
            style: preferences.theme,
            showsKeyBackgrounds: preferences.keyBackgrounds
        )
        self.hasProAccess = hasProAccess
        self.tabs = UISegmentedControl(
            items: hasProAccess ? ["Layout", "Typing", "Feedback", "Themes"] : ["Layout", "Typing", "Feedback"]
        )
        super.init(frame: .zero)
        tintColor = self.appearance.palette?.accent ?? .monkeyTeal
        accessibilityViewIsModal = true
        done.setTitle("Done", for: .normal)
        done.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        done.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        tabs.selectedSegmentIndex = 0
        tabs.accessibilityIdentifier = "settings.tabs"
        tabs.addAction(UIAction { [weak self] _ in self?.showPage() }, for: .valueChanged)
        tabs.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [tabs, done])
        header.spacing = 10
        header.alignment = .center
        done.setContentCompressionResistancePriority(.required, for: .horizontal)
        done.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        if preview {
            footnote.text = "Changes sync to the installed keyboard when Allow Full Access is on."
        } else if fullAccess {
            footnote.text = "Applies to this keyboard in all apps."
        } else {
            footnote.text = "Applies in all apps. Turn on Allow Full Access in iOS Settings for haptics and app sync."
        }
        footnote.font = .preferredFont(forTextStyle: .footnote)
        footnote.textColor = .label.withAlphaComponent(0.7)
        footnote.numberOfLines = 0
        footnote.textAlignment = .center
        let content = UILayoutGuide()
        addLayoutGuide(content)
        for view in [header, scroll, footnote] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for column in [first, second] {
            column.axis = .vertical
            column.spacing = 2
            columns.addArrangedSubview(column)
        }
        themesContainer.axis = .vertical
        themesContainer.spacing = 8
        themesContainer.isHidden = true
        versionLabel.text = appVersion.displayString
        versionLabel.font = .preferredFont(forTextStyle: .footnote)
        versionLabel.adjustsFontForContentSizeCategory = true
        versionLabel.textColor = .secondaryLabel
        versionLabel.numberOfLines = 0
        versionLabel.textAlignment = .center
        versionLabel.accessibilityIdentifier = "settings.version"
        let scrollContent = UIStackView(arrangedSubviews: [columns, themesContainer, versionLabel])
        scrollContent.axis = .vertical
        scrollContent.spacing = 8
        scrollContent.isLayoutMarginsRelativeArrangement = true
        scrollContent.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        scrollContent.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(scrollContent)
        let width = content.widthAnchor.constraint(equalToConstant: 704)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width,
            content.widthAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor, constant: -32),
            content.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            // Extend into the side margins so the scroll indicator clears the controls.
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: -Self.scrollGutter),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: Self.scrollGutter),
            footnote.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            footnote.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footnote.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            footnote.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            scrollContent.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            scrollContent.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            scrollContent.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: Self.scrollGutter),
            scrollContent.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -Self.scrollGutter),
            scrollContent.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (view: KeyboardSettings, previous: UITraitCollection) in
            if previous.userInterfaceStyle != view.traitCollection.userInterfaceStyle {
                view.selectedThemeSlot = nil
                if view.hasProAccess && view.tabs.selectedSegmentIndex == 3 {
                    view.buildThemesPage()
                }
            }
            view.setNeedsLayout()
        }
        showPage()
        applyAppearance(self.appearance)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languagePackStateDidChange),
            name: .languagePackStateDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func languagePackStateDidChange() {
        if tabs.selectedSegmentIndex == 1 {
            showPage(preserveScrollOffset: true)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        let palette = appearance.palette
        let accent = palette?.accent ?? .monkeyTeal
        tintColor = accent
        done.tintColor = accent
        footnote.textColor = palette?.panelSecondaryText ?? .label.withAlphaComponent(0.7)
        versionLabel.textColor = palette?.panelSecondaryText ?? .secondaryLabel
        applyControlPalette()
        if hasProAccess && tabs.selectedSegmentIndex == 3 {
            buildThemesPage()
        }
    }

    func refreshOverrides() {
        guard hasProAccess, tabs.selectedSegmentIndex == 3 else { return }
        buildThemesPage()
    }

    private func applyControlPalette() {
        let palette = appearance.palette
        let accent = palette?.accent ?? .monkeyTeal
        for label in themedPrimaryLabels {
            label.textColor = palette?.suggestionText ?? .label
        }
        for label in themedSecondaryLabels {
            label.textColor = palette?.panelSecondaryText ?? .secondaryLabel
        }
        for control in themedSwitches {
            control.onTintColor = accent
        }
        for control in [tabs] + themedSegmentedControls {
            if let palette {
                control.backgroundColor = palette.panelPillFill
                control.selectedSegmentTintColor = palette.panelCard
                control.setTitleTextAttributes([.foregroundColor: palette.panelCardText], for: .selected)
                control.setTitleTextAttributes([.foregroundColor: palette.panelPillSecondaryText], for: .normal)
            } else {
                control.backgroundColor = nil
                control.selectedSegmentTintColor = nil
                control.setTitleTextAttributes(nil, for: .selected)
                control.setTitleTextAttributes(nil, for: .normal)
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            flashScrollIndicatorsIfNeeded()
        }
    }

    override func layoutSubviews() {
        let safeWidth = max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right)
        let wide = safeWidth >= 640
        columns.axis = wide ? .horizontal : .vertical
        columns.distribution = wide ? .fillEqually : .fill
        columns.alignment = wide ? .top : .fill
        columns.spacing = wide ? 52 : 2
        let contentWidth = min(704, max(0, safeWidth - 32))
        let columnWidth = wide ? (contentWidth - 52) / 2 : contentWidth
        updateInlineSelectLayout(columnWidth: columnWidth)
        if hasProAccess && tabs.selectedSegmentIndex == 3 {
            let desiredColumns = themeGridColumnCount(for: contentWidth)
            if desiredColumns != lastThemeGridColumns {
                buildThemesPage(columnCount: desiredColumns)
            }
        }
        super.layoutSubviews()
    }

    private func themeGridColumnCount(for contentWidth: CGFloat) -> Int {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            return contentWidth >= 600 ? 2 : 1
        }
        if contentWidth >= 600 { return 4 }
        if contentWidth >= 420 { return 3 }
        return 2
    }

    private func updateInlineSelectLayout(columnWidth: CGFloat) {
        let stackVertically = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || (columnWidth > 0 && columnWidth < 250)
        for entry in inlineSelectRows {
            entry.row.axis = stackVertically ? .vertical : .horizontal
            entry.row.alignment = stackVertically ? .fill : .center
            entry.row.spacing = stackVertically ? 4 : 8
            entry.control.setContentHuggingPriority(
                stackVertically ? .defaultLow : UILayoutPriority(749),
                for: .horizontal
            )
        }
    }

    private func flashScrollIndicatorsIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.layoutIfNeeded()
            if self.scroll.contentSize.height > self.scroll.bounds.height + 1 {
                self.scroll.flashScrollIndicators()
            }
        }
    }

    private func showPage(preserveScrollOffset: Bool = false) {
        let savedOffset = scroll.contentOffset
        for column in [first, second] {
            column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        themesContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        inlineSelectRows.removeAll()
        themedPrimaryLabels.removeAll()
        themedSecondaryLabels.removeAll()
        themedSwitches.removeAll()
        themedSegmentedControls.removeAll()
        selectedThemeSlot = nil
        lastThemeGridColumns = 0
        if !preserveScrollOffset {
            scroll.setContentOffset(.zero, animated: false)
        }
        let isThemesTab = hasProAccess && tabs.selectedSegmentIndex == 3
        columns.isHidden = isThemesTab
        themesContainer.isHidden = !isThemesTab
        switch tabs.selectedSegmentIndex {
        case 0:
            inlineSelect(first, "Height", accessibilityLabel: "Keyboard height", KeyboardPreferences.Height.allCases, \.height)
            inlineSelect(first, "Tools", accessibilityLabel: "Tool placement", ToolPlacement.allCases, \.tools)
            inlineSelect(first, "One-handed", KeyboardPreferences.OneHanded.allCases, \.oneHanded)
            toggle(first, "Split on wide screens", \.split)
            toggle(second, "Number row", \.numbers)
            toggle(second, "Symbol hints", \.hints)
            inlineSelect(second, "Theme", KeyboardPreferences.Theme.allCases, \.theme)
            toggle(second, "Key backgrounds", \.keyBackgrounds)
        case 1:
            toggle(first, "Auto-Correction", \.autoCorrect)
            toggle(first, "Auto-Capitalization", \.autoCapitalize)
            if hasProAccess { toggle(first, "Smart dictation", \.smartDictation) }
            addLanguagePicker(first)
            toggle(second, "Swipe typing", \.swipe)
            toggle(second, "Double-space period", \.doubleSpace)
            addPhraseLearningControl()
        case 2:
            select(first, "Key haptics", KeyboardPreferences.Haptics.allCases, \.haptics)
            toggle(first, "Key preview", \.keyPreview)
            select(second, "Hold for symbols", KeyboardPreferences.Hold.allCases, \.hold)
            toggle(second, "Key clicks", \.clicks)
        case 3 where hasProAccess:
            buildThemesPage()
        default:
            break
        }
        applyControlPalette()
        setNeedsLayout()
        if preserveScrollOffset {
            layoutIfNeeded()
            let maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
            scroll.setContentOffset(CGPoint(x: 0, y: min(max(0, savedOffset.y), maxY)), animated: false)
        } else {
            flashScrollIndicatorsIfNeeded()
        }
    }

    private var effectiveUserInterfaceStyle: UIUserInterfaceStyle {
        overrideUserInterfaceStyle != .unspecified
            ? overrideUserInterfaceStyle
            : traitCollection.userInterfaceStyle
    }

    private var activeThemeSlot: UIUserInterfaceStyle {
        selectedThemeSlot ?? effectiveUserInterfaceStyle
    }

    private func buildThemesPage(columnCount: Int? = nil) {
        themesContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        themedPrimaryLabels.removeAll()
        themedSecondaryLabels.removeAll()
        themedSegmentedControls.removeAll()
        let safeWidth = max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right)
        let contentWidth = min(704, max(0, safeWidth - 32))
        let cols = columnCount ?? themeGridColumnCount(for: contentWidth > 0 ? contentWidth : 340)
        lastThemeGridColumns = cols

        let currentStyle = effectiveUserInterfaceStyle
        let slotStyle = activeThemeSlot
        let isDarkSlot = slotStyle == .dark
        let activeID = preferences.colorThemeID(for: slotStyle)
        let resolvedActiveID = activeID.map(ColorThemes.resolveThemeID)

        let slotControl = UISegmentedControl(items: ["Light", "Dark"])
        slotControl.selectedSegmentIndex = isDarkSlot ? 1 : 0
        slotControl.accessibilityLabel = "Theme mode"
        slotControl.accessibilityIdentifier = "settings.themes.slot"
        slotControl.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        slotControl.addAction(UIAction { [weak self, weak slotControl] _ in
            guard let self, let slotControl else { return }
            self.selectedThemeSlot = slotControl.selectedSegmentIndex == 1 ? .dark : .light
            self.buildThemesPage(columnCount: cols)
        }, for: .valueChanged)
        themedSegmentedControls.append(slotControl)

        let isAccessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let headerRow = UIStackView(arrangedSubviews: [slotControl])
        headerRow.axis = isAccessibilitySize ? .vertical : .horizontal
        headerRow.alignment = isAccessibilitySize ? .fill : .center
        headerRow.spacing = 8
        if !isAccessibilitySize {
            let spacer = UIView()
            spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
            headerRow.addArrangedSubview(spacer)
        }
        if let onOpenThemeBrowser {
            let more = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = "Theme Pack"
            config.image = UIImage(systemName: "paintpalette")
            config.imagePadding = 5
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 4)
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            more.configuration = config
            more.tintColor = appearance.palette?.accent ?? .monkeyTeal
            more.accessibilityIdentifier = "settings.themes.browse"
            more.addAction(UIAction { _ in onOpenThemeBrowser() }, for: .touchUpInside)
            more.setContentHuggingPriority(.required, for: .horizontal)
            headerRow.addArrangedSubview(more)
        }
        themesContainer.addArrangedSubview(headerRow)

        if slotStyle != currentStyle {
            let hint = UILabel()
            hint.text = isDarkSlot
                ? "Applies automatically in Dark Mode."
                : "Applies automatically in Light Mode."
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.adjustsFontForContentSizeCategory = true
            hint.numberOfLines = 0
            hint.textColor = appearance.palette?.panelSecondaryText ?? .secondaryLabel
            hint.accessibilityIdentifier = "settings.themes.slotHint"
            themedSecondaryLabels.append(hint)
            themesContainer.addArrangedSubview(hint)
        }

        themeStore.reload()
        overrideStore.reload()
        if let activeOverride = overrideStore.activeOverride(for: currentStyle) {
            let banner = UIStackView()
            banner.axis = isAccessibilitySize ? .vertical : .horizontal
            banner.alignment = isAccessibilitySize ? .fill : .center
            banner.spacing = 8
            banner.isLayoutMarginsRelativeArrangement = true
            banner.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
            banner.layer.cornerRadius = 10
            banner.layer.cornerCurve = .continuous
            banner.backgroundColor = appearance.palette?.panelPillFill ?? .secondarySystemFill
            banner.accessibilityIdentifier = "settings.themes.overrideBanner"

            let themeName = activeOverride.displayThemeName { themeStore.theme(id: $0) }
            let info = UILabel()
            info.text = "Active override: \(themeName) (\(activeOverride.displaySourceName))"
            info.font = .preferredFont(forTextStyle: .footnote)
            info.adjustsFontForContentSizeCategory = true
            info.numberOfLines = 0
            info.textColor = appearance.palette?.panelPillText ?? .label
            banner.addArrangedSubview(info)

            let reset = UIButton(type: .system)
            var resetConfig = UIButton.Configuration.plain()
            resetConfig.title = "Reset"
            resetConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 4)
            reset.configuration = resetConfig
            reset.tintColor = appearance.palette?.accent ?? .monkeyTeal
            reset.accessibilityIdentifier = "settings.themes.clearOverride"
            reset.setContentHuggingPriority(.required, for: .horizontal)
            reset.setContentCompressionResistancePriority(.required, for: .horizontal)
            reset.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                switch activeOverride.source {
                case .shortcut:
                    self.overrideStore.clearShortcutOverride()
                case .companion:
                    self.overrideStore.clearCompanionOverride()
                }
                self.onOverrideChange?()
                self.buildThemesPage(columnCount: cols)
            }, for: .touchUpInside)
            banner.addArrangedSubview(reset)
            themesContainer.addArrangedSubview(banner)
        }
        let matchingCustom = themeStore.customThemes.filter { $0.isDark == isDarkSlot }
        let matchingBuiltIns = isDarkSlot ? ColorThemes.darkThemes : ColorThemes.lightThemes
        var orderedItems: [ColorThemeData?] = [nil]
        if let resolvedActiveID,
           let currentTheme = themeStore.theme(id: resolvedActiveID),
           currentTheme.isDark != isDarkSlot {
            orderedItems.append(currentTheme)
        }
        orderedItems.append(contentsOf: matchingCustom)
        orderedItems.append(contentsOf: matchingBuiltIns)
        for start in stride(from: 0, to: orderedItems.count, by: cols) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for offset in 0..<cols {
                let index = start + offset
                if index < orderedItems.count {
                    let theme = orderedItems[index]
                    let isSelected = theme == nil
                        ? resolvedActiveID == nil
                        : (theme?.id == resolvedActiveID)
                    let card = ThemeSwatchButton(
                        theme: theme,
                        darkSlot: isDarkSlot,
                        isSelected: isSelected,
                        accentColor: appearance.palette?.accent ?? .monkeyTeal,
                        chromePalette: appearance.palette
                    )
                    card.addAction(UIAction { [weak self] _ in
                        guard let self else { return }
                        self.preferences.setColorThemeID(theme?.id, for: slotStyle)
                        self.onChange?(self.preferences)
                        self.buildThemesPage(columnCount: cols)
                    }, for: .touchUpInside)
                    row.addArrangedSubview(card)
                } else {
                    let spacer = UIView()
                    spacer.isUserInteractionEnabled = false
                    row.addArrangedSubview(spacer)
                }
            }
            themesContainer.addArrangedSubview(row)
        }
        applyControlPalette()
    }

    private func label(_ text: String) -> UILabel {
        let title = UILabel()
        title.text = text
        title.numberOfLines = 0
        title.font = .preferredFont(forTextStyle: .body)
        title.textColor = appearance.palette?.suggestionText ?? .label
        themedPrimaryLabels.append(title)
        return title
    }

    private func addLanguagePicker(_ column: UIStackView) {
        let header = label("Languages")
        let detail = UILabel()
        detail.text = "Tap a language to switch. Hold the settings gear to switch while typing."
        detail.numberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = appearance.palette?.panelSecondaryText ?? .secondaryLabel
        themedSecondaryLabels.append(detail)

        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        let all = KeyboardLanguage.allCases
        for start in stride(from: 0, to: all.count, by: 2) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 6
            for offset in 0..<2 {
                let idx = start + offset
                if idx < all.count {
                    let lang = all[idx]
                    let active = preferences.activeLanguage == lang
                    let packState = LanguagePackManager.shared.state(for: lang)
                    let button = UIButton(type: .system)
                    var config = UIButton.Configuration.filled()
                    config.title = lang.nativeName
                    config.subtitle = LanguagePackManager.shared.statusSubtitle(for: lang)
                    config.titleAlignment = .leading
                    config.cornerStyle = .medium
                    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
                    let accent = appearance.palette?.accent ?? .monkeyTeal
                    config.baseBackgroundColor = active
                        ? accent
                        : (appearance.palette?.panelPillFill ?? .secondarySystemFill)
                    config.baseForegroundColor = active
                        ? (appearance.palette?.actionText ?? .white)
                        : (appearance.palette?.suggestionText ?? .label)
                    if !packState.isReady {
                        let symbolName: String
                        switch packState {
                        case .downloading: symbolName = "arrow.down.circle"
                        case .failed: symbolName = "exclamationmark.triangle"
                        default: symbolName = "icloud.and.arrow.down"
                        }
                        config.image = UIImage(
                            systemName: symbolName,
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                        )
                        config.imagePlacement = .trailing
                        config.imagePadding = 4
                    }
                    button.configuration = config
                    button.contentHorizontalAlignment = .leading
                    button.accessibilityIdentifier = "settings.language.\(lang.rawValue)"
                    button.accessibilityLabel = "\(lang.englishName), \(lang.layoutName)"
                    button.accessibilityTraits = active ? [.button, .selected] : [.button]
                    button.addAction(UIAction { [weak self] _ in
                        guard let self else { return }
                        self.preferences.activeLanguage = lang
                        if !self.preferences.enabledLanguages.contains(lang) {
                            self.preferences.enabledLanguages.append(lang)
                        }
                        self.onChange?(self.preferences)
                        self.showPage()
                    }, for: .touchUpInside)
                    row.addArrangedSubview(button)
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            grid.addArrangedSubview(row)
        }

        let group = UIStackView(arrangedSubviews: [header, detail, grid])
        group.axis = .vertical
        group.spacing = 6
        group.isLayoutMarginsRelativeArrangement = true
        group.directionalLayoutMargins = .init(top: 6, leading: 0, bottom: 4, trailing: 0)
        column.addArrangedSubview(group)
    }

    private func addPhraseLearningControl() {
        let control = UISwitch()
        let title = "Learn phrases"
        control.accessibilityLabel = title
        control.isOn = phraseLearning.enabled
        control.onTintColor = appearance.palette?.accent ?? .monkeyTeal
        themedSwitches.append(control)
        let explanation = preview
            ? "Save repeated phrases on this device for practice suggestions only. Turning this off erases them."
            : "Save repeated phrases on this device for suggestions across apps. Turning this off erases them."
        let detail = UILabel()
        detail.text = explanation
        detail.numberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = appearance.palette?.panelSecondaryText ?? .secondaryLabel
        themedSecondaryLabels.append(detail)
        control.addAction(UIAction { [weak self, weak control, weak detail] _ in
            guard let self, let control else { return }
            do {
                try self.phraseLearning.setEnabled(control.isOn)
                detail?.text = explanation
            } catch {
                control.isOn = self.phraseLearning.enabled
                detail?.text = "Couldn’t change phrase learning. Try again."
                UIAccessibility.post(notification: .announcement, argument: detail?.text)
            }
        }, for: .valueChanged)
        addToggle(second, title, control)
        second.addArrangedSubview(detail)
    }

    private func toggle(_ column: UIStackView, _ name: String, _ path: WritableKeyPath<KeyboardPreferences, Bool>) {
        let control = UISwitch()
        control.accessibilityLabel = name
        control.isOn = preferences[keyPath: path]
        control.onTintColor = appearance.palette?.accent ?? .monkeyTeal
        themedSwitches.append(control)
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, let control else { return }
            self.preferences[keyPath: path] = control.isOn
            self.onChange?(self.preferences)
        }, for: .valueChanged)
        addToggle(column, name, control)
    }

    private func addToggle(_ column: UIStackView, _ name: String, _ control: UISwitch) {
        let row = UIStackView(arrangedSubviews: [label(name), control])
        row.alignment = .center
        row.spacing = 8
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        column.addArrangedSubview(row)
    }

    private func makeSegmentedControl<Option: RawRepresentable & Equatable>(
        _ name: String, _ options: [Option], _ path: WritableKeyPath<KeyboardPreferences, Option>
    ) -> UISegmentedControl where Option.RawValue == String {
        let control = UISegmentedControl(items: options.map(\.rawValue))
        control.accessibilityLabel = name
        control.selectedSegmentIndex = options.firstIndex(of: preferences[keyPath: path]) ?? 0
        themedSegmentedControls.append(control)
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, let control, options.indices.contains(control.selectedSegmentIndex) else { return }
            self.preferences[keyPath: path] = options[control.selectedSegmentIndex]
            self.onChange?(self.preferences)
        }, for: .valueChanged)
        return control
    }

    private func select<Option: RawRepresentable & Equatable>(
        _ column: UIStackView, _ name: String, _ options: [Option], _ path: WritableKeyPath<KeyboardPreferences, Option>
    ) where Option.RawValue == String {
        let control = makeSegmentedControl(name, options, path)
        let group = UIStackView(arrangedSubviews: [label(name), control])
        group.axis = .vertical
        group.spacing = 4
        group.isLayoutMarginsRelativeArrangement = true
        group.directionalLayoutMargins = .init(top: 2, leading: 0, bottom: 4, trailing: 0)
        column.addArrangedSubview(group)
    }

    private func inlineSelect<Option: RawRepresentable & Equatable>(
        _ column: UIStackView, _ name: String, accessibilityLabel: String? = nil,
        _ options: [Option], _ path: WritableKeyPath<KeyboardPreferences, Option>
    ) where Option.RawValue == String {
        let title = label(name)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let control = makeSegmentedControl(accessibilityLabel ?? name, options, path)
        control.setContentHuggingPriority(UILayoutPriority(749), for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [title, control])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        inlineSelectRows.append((row: row, control: control))
        column.addArrangedSubview(row)
    }
}

/// Compact keyboard-hosted swatch card for switching palettes from inside the keyboard settings panel.
private final class ThemeSwatchButton: UIControl {
    init(
        theme: ColorThemeData?,
        darkSlot: Bool,
        isSelected: Bool,
        accentColor: UIColor,
        chromePalette: KeyboardPalette?
    ) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        accessibilityLabel = theme?.name ?? "System"
        accessibilityIdentifier = "settings.theme.\(theme?.id ?? "system")"

        layer.cornerCurve = .continuous
        layer.cornerRadius = 11
        layer.borderWidth = isSelected ? 2 : 0.75
        layer.borderColor = isSelected
            ? accentColor.cgColor
            : (chromePalette?.pickerBorder ?? UIColor.separator.withAlphaComponent(0.5)).cgColor

        let palette = theme?.keyboardPalette
        backgroundColor = palette?.canvas ?? chromePalette?.panelCard ?? .secondarySystemBackground

        let title = UILabel()
        title.text = theme?.name ?? "System"
        title.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .medium)
        title.textColor = palette?.suggestionText ?? chromePalette?.panelCardText ?? .label
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let dots = UIStackView()
        dots.axis = .horizontal
        dots.spacing = 3
        dots.alignment = .center
        dots.isUserInteractionEnabled = false
        let previewColors: [UIColor]
        if let theme {
            previewColors = [
                theme.keyboardPalette.keyCap,
                theme.keyboardPalette.accent,
                theme.green.uiColor,
                theme.magenta.uiColor
            ]
        } else if darkSlot {
            previewColors = [UIColor(white: 0.36, alpha: 1), .monkeyTeal, .systemBlue, UIColor(white: 0.18, alpha: 1)]
        } else {
            previewColors = [.white, .monkeyTeal, .systemBlue, UIColor(white: 0.85, alpha: 1)]
        }
        for color in previewColors {
            let dot = UIView()
            dot.backgroundColor = color
            dot.layer.cornerRadius = 4
            dot.layer.borderWidth = 0.5
            dot.layer.borderColor = UIColor.label.withAlphaComponent(0.18).cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 8),
                dot.heightAnchor.constraint(equalToConstant: 8)
            ])
            dots.addArrangedSubview(dot)
        }

        let topRow = UIStackView(arrangedSubviews: [dots, UIView()])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.isUserInteractionEnabled = false
        if isSelected {
            let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
            check.tintColor = palette?.accent ?? accentColor
            check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            check.setContentHuggingPriority(.required, for: .horizontal)
            topRow.addArrangedSubview(check)
        }

        let stack = UIStackView(arrangedSubviews: [topRow, title])
        stack.axis = .vertical
        stack.spacing = 4
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.65 : 1 }
    }
}
