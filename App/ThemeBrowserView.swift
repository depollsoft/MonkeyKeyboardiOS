import SwiftUI

struct ThemeBrowserView: View {
    let themeStore: ThemeStore
    let overrideStore: AppThemeOverrideStore
    let loadPreferences: () -> KeyboardPreferences
    let onPreferencesChanged: (KeyboardPreferences) -> Void

    @Environment(ProStore.self) private var proStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var preferences: KeyboardPreferences
    @State private var showPro = false
    @State private var showPerAppGuide = false
    @State private var editingDarkSlot: Bool = false
    @State private var didInitializeSlot = false
    @State private var filter: ThemeBrightnessFilter = .all
    @State private var searchText = ""

    @State private var liveResults: [ItermColorSchemeMetadata]?
    @State private var isLoadingLive = false
    @State private var liveError: String?
    @State private var browsingAllLive = false
    @State private var liveBrowseLimit = 24
    @State private var liveSearchTask: Task<Void, Never>?

    @State private var previewingScheme: ItermColorSchemeMetadata?
    @State private var previewedTheme: ColorThemeData?
    @State private var knownLiveDarkByID = [String: Bool]()
    @State private var isLoadingPreview = false
    @State private var previewError: String?
    @State private var previewTask: Task<Void, Never>?

    @State private var importingSchemeID: String?
    @State private var importingDestinationStyle: UIUserInterfaceStyle?
    @State private var importTask: Task<Void, Never>?
    @State private var slotSelectionRevision = [UIUserInterfaceStyle: Int]()
    @State private var importError: String?
    @State private var themePendingDelete: ColorThemeData?

    private let liveSearchMinLength = 2
    private let liveSearchLimit = 24
    private let service = ItermColorSchemeService.shared

    enum ThemeBrightnessFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case dark = "Dark"
        case light = "Light"

        var id: String { rawValue }
    }

    init(
        themeStore: ThemeStore = .shared,
        overrideStore: AppThemeOverrideStore = .shared,
        initialPreferences: KeyboardPreferences,
        loadPreferences: @escaping () -> KeyboardPreferences = { KeyboardPreferences.load() },
        onPreferencesChanged: @escaping (KeyboardPreferences) -> Void
    ) {
        self.themeStore = themeStore
        self.overrideStore = overrideStore
        self.loadPreferences = loadPreferences
        self.onPreferencesChanged = onPreferencesChanged
        _preferences = State(initialValue: initialPreferences)
    }

    private var activeSlotStyle: UIUserInterfaceStyle {
        editingDarkSlot ? .dark : .light
    }

    private var selectedThemeID: String? {
        preferences.colorThemeID(for: activeSlotStyle)
    }

    private var resolvedSelectedThemeID: String? {
        selectedThemeID.map(ColorThemes.resolveThemeID)
    }

    private var selectedTheme: ColorThemeData? {
        themeStore.theme(id: selectedThemeID)
    }

    private var lightTheme: ColorThemeData? {
        themeStore.theme(id: preferences.lightThemeID)
    }

    private var darkTheme: ColorThemeData? {
        themeStore.theme(id: preferences.darkThemeID)
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var installedThemeIDs: Set<String> {
        Set(themeStore.allThemes.map(\.id))
    }

    private func matchesFilter(_ theme: ColorThemeData) -> Bool {
        switch filter {
        case .all: break
        case .dark: if !theme.isDark { return false }
        case .light: if theme.isDark { return false }
        }
        return ItermColorSchemeMetadata.matchesSearch(theme.name, query: searchText)
    }

    private var filteredCustomThemes: [ColorThemeData] {
        themeStore.customThemes.filter(matchesFilter)
    }

    private var filteredDarkBuiltIns: [ColorThemeData] {
        ColorThemes.darkThemes.filter(matchesFilter)
    }

    private var filteredLightBuiltIns: [ColorThemeData] {
        ColorThemes.lightThemes.filter(matchesFilter)
    }

    private var showSystemCard: Bool {
        ItermColorSchemeMetadata.matchesSearch("System Default", query: searchText)
    }

    private var hiddenOppositeBrightnessMatchCount: Int {
        guard !trimmedSearch.isEmpty, filter != .all else { return 0 }
        let oppositeDark = (filter == .light)
        return themeStore.allThemes.filter { theme in
            theme.isDark == oppositeDark && ItermColorSchemeMetadata.matchesSearch(theme.name, query: searchText)
        }.count
    }

    private var bannerTheme: ColorThemeData? {
        if let previewedTheme, previewingScheme != nil {
            return previewedTheme
        }
        return selectedTheme
    }

    private var bannerIsDarkContext: Bool {
        bannerTheme?.isDark ?? editingDarkSlot
    }

    private var activeOverride: AppThemeOverride? {
        _ = overrideStore.version
        return overrideStore.activeOverride(for: activeSlotStyle)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    livePreviewBanner
                    if proStore.checkedAccess && proStore.access == nil {
                        proNoticeBanner
                    }
                    if let activeOverride {
                        activeOverrideBanner(activeOverride)
                    }
                    slotAndStyleControls
                    filterBar
                    installedThemesSections
                    livePackSection
                    footerNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search built-in & iTerm2ColorSchemes.com"
            )
            .navigationTitle("Themes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        cancelPendingTasks()
                        dismiss()
                    }
                    .accessibilityIdentifier("themes.done")
                }
            }
            .onAppear {
                AppThemeOverrideNotifier.startObserving()
                themeStore.reload()
                overrideStore.reload()
                preferences = loadPreferences()
                if !didInitializeSlot {
                    editingDarkSlot = colorScheme == .dark
                    filter = editingDarkSlot ? .dark : .light
                    didInitializeSlot = true
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    themeStore.reload()
                    overrideStore.reload()
                    preferences = loadPreferences()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .appThemeOverrideDidChange)) { _ in
                overrideStore.reload()
            }
            .onChange(of: searchText) { _, newValue in
                scheduleLiveSearch(for: newValue)
            }
            .onDisappear {
                cancelPendingTasks()
            }
            .alert(
                "Could not import theme",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { if !$0 { importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog(
                "Delete theme?",
                isPresented: Binding(
                    get: { themePendingDelete != nil },
                    set: { if !$0 { themePendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pending = themePendingDelete {
                    Button("Delete \"\(pending.name)\"", role: .destructive) {
                        deleteCustomTheme(pending)
                    }
                }
            } message: {
                if let pending = themePendingDelete {
                    Text("Remove \"\(pending.name)\" from your saved themes?")
                }
            }
            .sheet(isPresented: $showPro) {
                ProView()
            }
            .sheet(isPresented: $showPerAppGuide) {
                PerAppThemesGuideView()
            }
        }
    }

    private var livePreviewBanner: some View {
        VStack(spacing: 0) {
            MiniKeyboardArtwork(
                theme: bannerTheme,
                style: preferences.theme,
                showsKeyBackgrounds: preferences.keyBackgrounds,
                darkFallback: bannerIsDarkContext,
                compact: false
            )
            .frame(height: 146)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(bannerTheme?.name ?? "System")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let previewingScheme, previewedTheme != nil {
                            Text("Preview")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                                .accessibilityIdentifier("themes.previewBadge")
                                .id(previewingScheme.id)
                        }
                    }
                    Text("\(editingDarkSlot ? "Dark mode" : "Light mode") · \(preferences.theme.rawValue)\(preferences.keyBackgrounds ? "" : " · No key backgrounds")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let scheme = previewingScheme {
                    if isLoadingPreview {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button {
                            importAndSelect(scheme)
                        } label: {
                            if importingSchemeID == scheme.id {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("Import", systemImage: "arrow.down.circle.fill")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(importingSchemeID != nil)
                        .accessibilityIdentifier("themes.importPreview")
                    }
                } else if let theme = bannerTheme {
                    SwatchDotsRow(colors: theme.swatchColors, size: 7)
                } else {
                    SwatchDotsRow(
                        colors: [
                            RGBColor(argb: 0xFF006E63),
                            RGBColor(argb: 0xFF007AFF),
                            RGBColor(argb: 0xFF45D9C2),
                            RGBColor(argb: 0xFF7CFF8A)
                        ],
                        size: 7
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("themes.livePreview")
    }

    private var proNoticeBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("MonkeyBoard Pro")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Try themes free in the practice editor. Pro and Allow Full Access enable them in other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Pro") {
                showPro = true
            }
            .font(.subheadline.bold())
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("MonkeyBoard Pro")
            .accessibilityIdentifier("themes.openPro")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.35), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("themes.proBanner")
    }

    private var slotAndStyleControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                slotCard(
                    title: "Light Mode",
                    symbol: "sun.max",
                    theme: lightTheme,
                    isSelected: !editingDarkSlot,
                    identifier: "themes.slot.light"
                ) {
                    clearLivePreview()
                    editingDarkSlot = false
                    filter = .light
                }
                slotCard(
                    title: "Dark Mode",
                    symbol: "moon",
                    theme: darkTheme,
                    isSelected: editingDarkSlot,
                    identifier: "themes.slot.dark"
                ) {
                    clearLivePreview()
                    editingDarkSlot = true
                    filter = .dark
                }
            }

            VStack(spacing: 0) {
                HStack {
                    Text("Keycap style")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("Keycap style", selection: Binding(
                        get: { preferences.theme },
                        set: { newStyle in
                            updatePreferences { $0.theme = newStyle }
                        }
                    )) {
                        ForEach(KeyboardPreferences.Theme.allCases, id: \.self) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 200)
                    .accessibilityIdentifier("themes.stylePicker")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()
                    .padding(.leading, 14)

                Toggle("Key backgrounds", isOn: Binding(
                    get: { preferences.keyBackgrounds },
                    set: { enabled in
                        updatePreferences { $0.keyBackgrounds = enabled }
                    }
                ))
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .accessibilityIdentifier("themes.keyBackgroundsToggle")
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                showPerAppGuide = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.circle")
                        .font(.body)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Per-App Themes with Shortcuts")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Switch themes automatically when any app opens.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("themes.perAppGuide")
        }
    }

    private func activeOverrideBanner(_ override: AppThemeOverride) -> some View {
        let themeName = override.displayThemeName { themeStore.theme(id: $0) }
        let modeSuffix: String
        switch override.mode {
        case .all: modeSuffix = ""
        case .light: modeSuffix = " · Light only"
        case .dark: modeSuffix = " · Dark only"
        }
        return HStack(spacing: 12) {
            Image(systemName: override.source == .companion ? "terminal" : "bolt.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Active override: \(themeName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("From \(override.displaySourceName)\(modeSuffix)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Clear") {
                switch override.source {
                case .shortcut:
                    overrideStore.clearShortcutOverride()
                case .companion:
                    overrideStore.clearCompanionOverride()
                }
                onPreferencesChanged(preferences)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("themes.clearOverride")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("themes.activeOverrideBanner")
    }

    private func slotCard(
        title: String,
        symbol: String,
        theme: ColorThemeData?,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                Text(theme?.name ?? "System")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let theme {
                    SwatchDotsRow(colors: Array(theme.swatchColors.prefix(5)), size: 6)
                } else {
                    SwatchDotsRow(
                        colors: [
                            RGBColor(argb: 0xFF006E63),
                            RGBColor(argb: 0xFF007AFF),
                            RGBColor(argb: 0xFF8E8E93)
                        ],
                        size: 6
                    )
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.35),
                        lineWidth: isSelected ? 2 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var filterChipAccentRGB: RGBColor {
        let appSurface = colorScheme == .dark ? RGBColor(argb: 0xFF1C1C1E) : RGBColor(argb: 0xFFF2F2F7)
        if let palette = bannerTheme?.keyboardPalette {
            return palette.accentRGB.legible(on: appSurface, minimumContrast: 3.0)
        }
        return colorScheme == .dark ? RGBColor(argb: 0xFF45D9C2) : RGBColor(argb: 0xFF006E63)
    }

    private var filterBar: some View {
        let activeFill = filterChipAccentRGB
        let activeInk = activeFill.readableOnColor
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Installed Themes")
            HStack(spacing: 8) {
                ForEach(ThemeBrightnessFilter.allCases) { option in
                    let active = filter == option
                    Button {
                        filter = option
                    } label: {
                        Text(option.rawValue)
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                active ? Color(uiColor: activeFill.uiColor) : Color(uiColor: .secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .foregroundStyle(active ? Color(uiColor: activeInk.uiColor) : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("themes.filter.\(option.rawValue.lowercased())")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 156), spacing: 12)]
    }

    private var isImportingActiveSlot: Bool {
        importingSchemeID != nil && importingDestinationStyle == activeSlotStyle
    }

    @ViewBuilder
    private var installedThemesSections: some View {
        let primaryBuiltIns = editingDarkSlot ? filteredDarkBuiltIns : filteredLightBuiltIns
        let primaryTitle = editingDarkSlot ? "Dark Themes" : "Light Themes"
        let secondaryBuiltIns = editingDarkSlot ? filteredLightBuiltIns : filteredDarkBuiltIns
        let secondaryTitle = editingDarkSlot ? "Light Themes" : "Dark Themes"
        let cardsDisabled = isImportingActiveSlot

        if showSystemCard {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader("Default")
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ThemePreviewTile(
                        theme: nil,
                        style: preferences.theme,
                        showsKeyBackgrounds: preferences.keyBackgrounds,
                        darkFallback: editingDarkSlot,
                        isSelected: resolvedSelectedThemeID == nil,
                        isCustom: false,
                        isDisabled: cardsDisabled,
                        onSelect: { selectTheme(nil) }
                    )
                    .accessibilityIdentifier("themes.card.system")
                }
            }
        }

        if !filteredCustomThemes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader("Imported Themes")
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(filteredCustomThemes) { theme in
                        ThemePreviewTile(
                            theme: theme,
                            style: preferences.theme,
                            showsKeyBackgrounds: preferences.keyBackgrounds,
                            darkFallback: theme.isDark,
                            isSelected: theme.id == resolvedSelectedThemeID,
                            isCustom: true,
                            isDisabled: cardsDisabled,
                            onSelect: { selectTheme(theme) },
                            onDelete: { themePendingDelete = theme }
                        )
                        .accessibilityIdentifier("themes.card.\(theme.id)")
                    }
                }
            }
        }

        if !primaryBuiltIns.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(primaryTitle)
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(primaryBuiltIns) { theme in
                        ThemePreviewTile(
                            theme: theme,
                            style: preferences.theme,
                            showsKeyBackgrounds: preferences.keyBackgrounds,
                            darkFallback: theme.isDark,
                            isSelected: theme.id == resolvedSelectedThemeID,
                            isCustom: false,
                            isDisabled: cardsDisabled,
                            onSelect: { selectTheme(theme) }
                        )
                        .accessibilityIdentifier("themes.card.\(theme.id)")
                    }
                }
            }
        }

        if !secondaryBuiltIns.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(secondaryTitle)
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(secondaryBuiltIns) { theme in
                        ThemePreviewTile(
                            theme: theme,
                            style: preferences.theme,
                            showsKeyBackgrounds: preferences.keyBackgrounds,
                            darkFallback: theme.isDark,
                            isSelected: theme.id == resolvedSelectedThemeID,
                            isCustom: false,
                            isDisabled: cardsDisabled,
                            onSelect: { selectTheme(theme) }
                        )
                        .accessibilityIdentifier("themes.card.\(theme.id)")
                    }
                }
            }
        }

        if hiddenOppositeBrightnessMatchCount > 0 {
            let oppositeLabel = filter == .dark ? "light" : "dark"
            HStack(spacing: 10) {
                Text("\(hiddenOppositeBrightnessMatchCount) matching \(oppositeLabel) \(hiddenOppositeBrightnessMatchCount == 1 ? "theme" : "themes") hidden by filter")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Show All") {
                    filter = .all
                }
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("themes.filter.showAll")
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder
    private var livePackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                sectionHeader("iTerm2ColorSchemes.com")
                if filter != .all && (browsingAllLive || !trimmedSearch.isEmpty) {
                    Text("Live catalog includes both dark and light schemes. Tap one to preview its colors before importing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }

            if trimmedSearch.isEmpty && !browsingAllLive {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("400+ community color schemes")
                                .font(.subheadline.weight(.semibold))
                            Text("Search above or browse the full iTerm2-Color-Schemes pack to preview and import any palette.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        browsingAllLive = true
                        liveBrowseLimit = 24
                        loadAllLiveSchemes()
                    } label: {
                        Label("Browse Theme Pack", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("themes.browseLivePack")
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if !trimmedSearch.isEmpty && trimmedSearch.count < liveSearchMinLength {
                liveMessageCard(
                    icon: "magnifyingglass",
                    text: "Type at least 2 characters to search iTerm2ColorSchemes.com."
                )
            } else if isLoadingLive {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(trimmedSearch.isEmpty ? "Loading iTerm2ColorSchemes.com..." : "Searching iTerm2ColorSchemes.com...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let liveError {
                VStack(alignment: .leading, spacing: 8) {
                    Label(liveError, systemImage: "icloud.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try Again") {
                        if trimmedSearch.isEmpty {
                            loadAllLiveSchemes()
                        } else {
                            performLiveSearch(query: trimmedSearch)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let liveResults {
                let installed = installedThemeIDs
                let remoteSchemes = liveResults.filter { !installed.contains($0.id) }
                if remoteSchemes.isEmpty {
                    liveMessageCard(
                        icon: "checkmark.circle",
                        text: "No additional live themes found. Matching installed themes are shown above."
                    )
                } else {
                    let cap = trimmedSearch.isEmpty ? liveBrowseLimit : liveSearchLimit
                    let visible = Array(remoteSchemes.prefix(cap))

                    if let previewError, previewingScheme != nil {
                        liveMessageCard(icon: "exclamationmark.triangle", text: previewError)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, scheme in
                            liveSchemeRow(scheme)
                            if index + 1 < visible.count {
                                Divider()
                                    .padding(.leading, 46)
                            }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if remoteSchemes.count > visible.count {
                        if trimmedSearch.isEmpty {
                            Button("Show More (\(remoteSchemes.count - visible.count) remaining)") {
                                liveBrowseLimit += 36
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .buttonStyle(.bordered)
                        } else {
                            liveMessageCard(
                                icon: "text.magnifyingglass",
                                text: "Showing the first \(visible.count) of \(remoteSchemes.count) live matches. Refine your search to narrow results."
                            )
                        }
                    }
                }
            }
        }
    }

    private func liveSchemeRow(_ scheme: ItermColorSchemeMetadata) -> some View {
        let isPreviewing = previewingScheme?.id == scheme.id
        let isImporting = importingSchemeID == scheme.id
        let isBusy = importingSchemeID != nil

        return HStack(spacing: 12) {
            Button {
                previewLiveScheme(scheme)
            } label: {
                HStack(spacing: 12) {
                    if isImporting || (isPreviewing && isLoadingPreview) {
                        ProgressView()
                            .frame(width: 24, height: 24)
                    } else {
                        Image(systemName: isPreviewing ? "eye.fill" : "paintpalette")
                            .foregroundStyle(isPreviewing ? Color.accentColor : .secondary)
                            .frame(width: 24, height: 24)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(scheme.name)
                            .font(.subheadline.weight(isPreviewing ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        let brightnessPrefix = knownLiveDarkByID[scheme.id].map { $0 ? "Dark · " : "Light · " } ?? ""
                        Text(brightnessPrefix + (isPreviewing ? "Preview shown above" : "Tap to preview before importing"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)

            Button {
                importAndSelect(scheme)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityLabel("Import \(scheme.name)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isPreviewing ? Color.accentColor.opacity(0.08) : Color.clear)
    }

    private func liveMessageCard(icon: String, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var footerNote: some View {
        Text(
            proStore.access != nil
                ? "Turn on Allow Full Access in iOS Settings to use your Light, Dark, and imported themes in the installed keyboard."
                : "Try built-in and imported themes free in the practice editor. MonkeyBoard Pro and Allow Full Access enable them in the installed keyboard."
        )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 4)
    }

    private func selectTheme(_ theme: ColorThemeData?) {
        let destinationStyle = activeSlotStyle
        clearLivePreview()
        slotSelectionRevision[destinationStyle, default: 0] += 1
        updatePreferences { $0.setColorThemeID(theme?.id, for: destinationStyle) }
    }

    private func deleteCustomTheme(_ theme: ColorThemeData) {
        themePendingDelete = nil
        themeStore.deleteCustomTheme(id: theme.id)
        var latest = loadPreferences()
        var updated = false
        if latest.lightThemeID == theme.id {
            latest.lightThemeID = nil
            slotSelectionRevision[.light, default: 0] += 1
            updated = true
        }
        if latest.darkThemeID == theme.id {
            latest.darkThemeID = nil
            slotSelectionRevision[.dark, default: 0] += 1
            updated = true
        }
        preferences = latest
        if updated {
            latest.save(syncShared: true)
            onPreferencesChanged(latest)
        }
    }

    private func updatePreferences(_ mutate: (inout KeyboardPreferences) -> Void) {
        var latest = loadPreferences()
        mutate(&latest)
        preferences = latest
        latest.save(syncShared: true)
        onPreferencesChanged(latest)
    }

    private func cancelPendingTasks() {
        liveSearchTask?.cancel()
        liveSearchTask = nil
        previewTask?.cancel()
        previewTask = nil
        importTask?.cancel()
        importTask = nil
        importingSchemeID = nil
        importingDestinationStyle = nil
    }

    private func clearLivePreview() {
        previewTask?.cancel()
        previewTask = nil
        previewingScheme = nil
        previewedTheme = nil
        isLoadingPreview = false
        previewError = nil
    }

    private func scheduleLiveSearch(for value: String) {
        liveSearchTask?.cancel()
        clearLivePreview()
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            liveError = nil
            if browsingAllLive {
                loadAllLiveSchemes()
            } else {
                liveResults = nil
                isLoadingLive = false
            }
            return
        }
        guard query.count >= liveSearchMinLength else {
            liveResults = nil
            liveError = nil
            isLoadingLive = false
            return
        }
        isLoadingLive = true
        liveError = nil
        liveSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            performLiveSearch(query: query)
        }
    }

    private func loadAllLiveSchemes() {
        liveSearchTask?.cancel()
        isLoadingLive = true
        liveError = nil
        liveSearchTask = Task {
            do {
                let schemes = try await service.listSchemes()
                guard !Task.isCancelled else { return }
                liveResults = schemes
                isLoadingLive = false
            } catch {
                guard !Task.isCancelled else { return }
                liveError = error.localizedDescription
                isLoadingLive = false
            }
        }
    }

    private func performLiveSearch(query: String) {
        isLoadingLive = true
        liveError = nil
        liveSearchTask = Task {
            do {
                let schemes = try await service.searchSchemes(query)
                guard !Task.isCancelled else { return }
                liveResults = schemes
                isLoadingLive = false
            } catch {
                guard !Task.isCancelled else { return }
                liveError = error.localizedDescription
                isLoadingLive = false
            }
        }
    }

    private func previewLiveScheme(_ scheme: ItermColorSchemeMetadata) {
        previewTask?.cancel()
        previewingScheme = scheme
        previewedTheme = nil
        previewError = nil
        isLoadingPreview = true
        previewTask = Task {
            do {
                let loaded = try await service.loadTheme(for: scheme)
                guard !Task.isCancelled, previewingScheme?.id == scheme.id else { return }
                knownLiveDarkByID[scheme.id] = loaded.isDark
                previewedTheme = loaded
                isLoadingPreview = false
            } catch {
                guard !Task.isCancelled, previewingScheme?.id == scheme.id else { return }
                previewError = "Could not preview \(scheme.name): \(error.localizedDescription)"
                isLoadingPreview = false
            }
        }
    }

    private func importAndSelect(_ scheme: ItermColorSchemeMetadata) {
        guard importingSchemeID == nil else { return }
        let destinationStyle = activeSlotStyle
        let startRevision = slotSelectionRevision[destinationStyle, default: 0]
        importingSchemeID = scheme.id
        importingDestinationStyle = destinationStyle
        importTask?.cancel()
        importTask = Task {
            defer {
                if importingSchemeID == scheme.id {
                    importingSchemeID = nil
                    importingDestinationStyle = nil
                    importTask = nil
                }
            }
            do {
                let loaded = try await service.loadTheme(for: scheme)
                guard !Task.isCancelled else { return }
                knownLiveDarkByID[scheme.id] = loaded.isDark
                let saved = themeStore.saveCustomTheme(loaded)
                guard !Task.isCancelled else { return }
                clearLivePreview()
                if slotSelectionRevision[destinationStyle, default: 0] == startRevision {
                    updatePreferences { $0.setColorThemeID(saved.id, for: destinationStyle) }
                    if activeSlotStyle == destinationStyle,
                       (filter == .dark && !saved.isDark) || (filter == .light && saved.isDark) {
                        filter = .all
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                importError = error.localizedDescription
            }
        }
    }
}

private struct ThemePreviewTile: View {
    let theme: ColorThemeData?
    let style: KeyboardPreferences.Theme
    let showsKeyBackgrounds: Bool
    let darkFallback: Bool
    let isSelected: Bool
    let isCustom: Bool
    var isDisabled: Bool = false
    let onSelect: () -> Void
    var onDelete: (() -> Void)? = nil

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 0) {
                MiniKeyboardArtwork(
                    theme: theme,
                    style: style,
                    showsKeyBackgrounds: showsKeyBackgrounds,
                    darkFallback: darkFallback,
                    compact: true
                )
                .frame(height: 86)

                HStack(spacing: 5) {
                    Text(theme?.name ?? "System")
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isCustom {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.45),
                        lineWidth: isSelected ? 2 : 0.75
                    )
            )
            .opacity(isDisabled ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            if !isDisabled, let onDelete {
                Button("Delete Theme", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }
}

/// Miniature MonkeyBoard keyboard mockup showing canvas, keycaps, corner hints,
/// held-alternate accent badge, action key, and swatch dots for a theme palette.
private struct MiniKeyboardArtwork: View {
    let theme: ColorThemeData?
    let style: KeyboardPreferences.Theme
    let showsKeyBackgrounds: Bool
    let darkFallback: Bool
    let compact: Bool

    private var palette: KeyboardPalette? {
        theme?.keyboardPalette
    }

    private var canvasColor: Color {
        if let palette {
            return Color(uiColor: style == .adaptive && showsKeyBackgrounds ? palette.adaptiveCanvas : palette.canvas)
        }
        return darkFallback
            ? Color(red: 0.16, green: 0.16, blue: 0.16)
            : Color(red: 0.875, green: 0.885, blue: 0.91)
    }

    private var keyCapColor: Color {
        if let palette {
            return Color(uiColor: palette.keyCap)
        }
        return darkFallback ? Color(white: 0.33) : .white
    }

    private var modifierCapColor: Color {
        if let palette {
            return Color(uiColor: palette.modifierCap)
        }
        return darkFallback ? Color(white: 0.25) : Color(white: 0.82)
    }

    private var spaceCapColor: Color {
        if showsKeyBackgrounds { return keyCapColor }
        if let palette {
            return Color(uiColor: palette.borderlessSpaceCap)
        }
        return darkFallback ? Color.white.opacity(0.13) : Color.black.opacity(0.08)
    }

    private var keyInkColor: Color {
        if let palette {
            return Color(uiColor: showsKeyBackgrounds ? palette.keyText : palette.suggestionText)
        }
        return darkFallback ? .white : .black
    }

    private var hintInkColor: Color {
        if let palette {
            return Color(uiColor: showsKeyBackgrounds ? palette.hintText : palette.panelSecondaryText)
        }
        return darkFallback ? Color.white.opacity(0.62) : Color.black.opacity(0.55)
    }

    private var accentColor: Color {
        if let palette {
            return Color(uiColor: palette.accent)
        }
        return darkFallback
            ? Color(red: 0.27, green: 0.85, blue: 0.76)
            : Color(red: 0, green: 0.43, blue: 0.39)
    }

    private var onAccentColor: Color {
        if let palette {
            return Color(uiColor: palette.onAccent)
        }
        return .white
    }

    private var actionCapColor: Color {
        if let palette {
            return Color(uiColor: palette.actionCap)
        }
        return Color(uiColor: .systemBlue)
    }

    private var actionInkColor: Color {
        if let palette {
            return Color(uiColor: palette.actionText)
        }
        return .white
    }

    var body: some View {
        let gap: CGFloat = compact ? 3 : 5
        let corner: CGFloat = compact ? 4 : 6
        let keyFont: CGFloat = compact ? 9 : 13
        let hintFont: CGFloat = compact ? 5.5 : 7.5

        ZStack {
            canvasColor

            VStack(spacing: compact ? 3.5 : 6) {
                if !compact {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "face.smiling")
                            Image(systemName: "gearshape")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(hintInkColor)
                        Spacer()
                        HStack(spacing: 12) {
                            Text("hello")
                                .foregroundStyle(keyInkColor)
                            Text("help")
                                .fontWeight(.semibold)
                                .foregroundStyle(accentColor)
                            Text("held")
                                .foregroundStyle(keyInkColor)
                        }
                        .font(.system(size: 11))
                        Spacer()
                        Text("?")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(onAccentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .padding(.horizontal, 4)
                }

                HStack(spacing: gap) {
                    miniKey("q", hint: "%", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("w", hint: "\\", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("e", hint: "|", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("r", hint: "=", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("t", hint: "[", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("y", hint: "]", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("u", hint: "<", corner: corner, fontSize: keyFont, hintSize: hintFont)
                }

                HStack(spacing: gap) {
                    miniKey("a", hint: "@", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("s", hint: "#", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("d", hint: "$", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("f", hint: "_", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("g", hint: "&", corner: corner, fontSize: keyFont, hintSize: hintFont)
                    miniKey("h", hint: "-", corner: corner, fontSize: keyFont, hintSize: hintFont)
                }
                .padding(.horizontal, compact ? 6 : 12)

                HStack(spacing: gap) {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(showsKeyBackgrounds ? modifierCapColor : Color.clear)
                        .overlay(
                            Text("123")
                                .font(.system(size: compact ? 7.5 : 10, weight: .medium))
                                .foregroundStyle(keyInkColor)
                        )
                        .frame(width: compact ? 28 : 46)

                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(spaceCapColor)
                        .overlay(
                            Capsule()
                                .fill(accentColor.opacity(0.65))
                                .frame(width: compact ? 20 : 34, height: compact ? 2.5 : 3)
                        )

                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(actionCapColor)
                        .overlay(
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: compact ? 8.5 : 11, weight: .semibold))
                                .foregroundStyle(actionInkColor)
                        )
                        .frame(width: compact ? 32 : 56)
                }
                .frame(height: compact ? 18 : 26)
            }
            .padding(compact ? 7 : 10)
        }
        .accessibilityHidden(true)
    }

    private func miniKey(
        _ glyph: String,
        hint: String,
        corner: CGFloat,
        fontSize: CGFloat,
        hintSize: CGFloat
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            if showsKeyBackgrounds {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(keyCapColor)
            }
            Text(glyph)
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(keyInkColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !compact {
                Text(hint)
                    .font(.system(size: hintSize, weight: .semibold))
                    .foregroundStyle(hintInkColor)
                    .padding(.top, 2)
                    .padding(.trailing, 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SwatchDotsRow: View {
    let colors: [RGBColor]
    let size: CGFloat

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, rgb in
                Circle()
                    .fill(Color(uiColor: rgb.uiColor))
                    .frame(width: size, height: size)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
enum ShortcutsAutomationLauncher {
    static let candidateURLs: [URL] = [
        "shortcuts://create-automation",
        "shortcuts://automations",
        "shortcuts://"
    ].compactMap(URL.init(string:))

    static func openAutomations(
        candidates: [URL] = candidateURLs,
        open: (URL) async -> Bool = { url in
            await UIApplication.shared.open(url)
        }
    ) async -> Bool {
        for url in candidates {
            if await open(url) {
                return true
            }
        }
        return false
    }
}

private struct PerAppThemesGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var shortcutsUnavailable = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(
                        "MonkeyBoard automatically matches MonkeySSH's active theme while MonkeySSH is open.",
                        systemImage: "terminal"
                    )
                } header: {
                    Text("MonkeySSH")
                } footer: {
                    Text("Requires Allow Full Access and MonkeyBoard Pro. No Shortcuts setup needed.")
                }

                Section {
                    step(1, "Tap Open Shortcuts Automations below (or open Shortcuts → Automation and tap +).")
                    step(2, "Choose App, pick an app, select Is Opened and Run Immediately, and turn Notify When Run off.")
                    step(3, "Add MonkeyBoard's Set Keyboard Theme action and choose a theme.")
                    step(4, "Add a matching Is Closed automation with Reset Keyboard Theme to return to your default Light and Dark themes.")

                    Button {
                        Task {
                            let opened = await ShortcutsAutomationLauncher.openAutomations()
                            if !opened {
                                shortcutsUnavailable = true
                            }
                        }
                    } label: {
                        Label("Open Shortcuts Automations", systemImage: "arrow.up.forward.app")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityIdentifier("themes.openShortcuts")
                } header: {
                    Text("Any app via Apple Shortcuts")
                } footer: {
                    Text("iOS does not expose the active app to keyboard extensions or let apps prefill personal automations. Opening Shortcuts takes you to Automations where you pick the app and add Set Keyboard Theme.")
                }
            }
            .navigationTitle("Per-App Themes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("themes.perAppGuide.done")
                }
            }
            .alert("Could not open Shortcuts", isPresented: $shortcutsUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Install or open Apple's Shortcuts app, then go to the Automation tab to add Set Keyboard Theme.")
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label(text, systemImage: "\(number).circle.fill")
            .labelStyle(.titleAndIcon)
    }
}
