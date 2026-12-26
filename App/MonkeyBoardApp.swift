import Contacts
import SwiftUI

private enum UITestSupport {
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("-uiTesting")
    static let shouldResetOnLaunch = isEnabled && ProcessInfo.processInfo.arguments.contains("-resetUITestState")

    /// Gives the practice field a keyboard type, for example `-uiTestKeyboardType 7` for email.
    static var keyboardType: UIKeyboardType {
        guard isEnabled else { return .default }
        return UIKeyboardType(rawValue: UserDefaults.standard.integer(forKey: "uiTestKeyboardType")) ?? .default
    }

    /// Starts the practice field with a message, for the App Store screenshots.
    static var startingText: String {
        isEnabled ? ProcessInfo.processInfo.environment["MONKEY_UI_TEST_TEXT"] ?? "" : ""
    }

    /// Simulators can share the Mac's clipboard. With `-uiTestPrivateClipboard`, the practice
    /// keyboard copies to its own instead, so screenshots neither read nor replace what's there.
    @MainActor static let pasteboard: UIPasteboard =
        isEnabled && ProcessInfo.processInfo.arguments.contains("-uiTestPrivateClipboard") ? .withUniqueName() : .general

    @MainActor
    @discardableResult
    static func resetPersistedState() -> KeyboardPreferences {
        let defaults = UserDefaults.standard
        for key in [
            "keyboardHeight", "toolPlacement", "keyboardTheme", "keyBackgrounds", "lightColorTheme", "darkColorTheme", "oneHandedMode",
            "activeLanguage", "enabledLanguages",
            "swipeTyping", "smartDictation", "autoCorrect", "autoCapitalize",
            "doubleSpacePeriod", "numberRow", "symbolHints", "splitKeyboard",
            "keyHaptics", "keyClicks", "keyPreview", "symbolHold",
            "settingsUpdatedAt"
        ] {
            defaults.removeObject(forKey: key)
        }
        // Decode canonical defaults independent of volatile argumentDomain overrides (e.g., -autoCorrect NO)
        // so persisted state resets cleanly while KeyboardPreferences.load() still honors launch arguments.
        let clean = (try? JSONDecoder().decode(KeyboardPreferences.self, from: Data("{}".utf8)))
            ?? KeyboardPreferences(defaults: defaults)
        clean.save(to: defaults, syncShared: true)
        UserDictionary.shared.removeAll()
        ThemeStore.shared.removeAllCustomThemes()
        AppThemeOverrideStore.shared.clearAll()
        try? ClipboardHistory().setEnabled(false)
        // Erase learned phrases between scenarios and restore the default.
        try? PhraseLearning.shared.setEnabled(false)
        try? PhraseLearning.shared.setEnabled(true)
        RecentEmoji().clear()
        pasteboard.items = []
        return clean
    }
}

@main
struct MonkeyBoardApp: App {
    @State private var store = ProStore()
    @Environment(\.scenePhase) private var phase

    init() {
        Task.detached(priority: .utility) { LegacyDictationMigration.run() }
        if UITestSupport.isEnabled {
            UIView.setAnimationsEnabled(false)
        }
        if UITestSupport.shouldResetOnLaunch {
            UITestSupport.resetPersistedState()
        }
    }

    var body: some Scene {
        WindowGroup {
            PlaygroundScene()
                .tint(Color.tealInk)
                .environment(store)
                .task { await store.listen() }
                .task(id: phase) {
                    if phase == .active { await store.refresh() }
                }
                .task(id: store.access?.expiration) {
                    guard let expiration = store.access?.expiration else { return }
                    while !Task.isCancelled {
                        let remaining = expiration.timeIntervalSinceNow
                        if remaining <= 0 { break }
                        try? await Task.sleep(for: .seconds(remaining + 0.05))
                    }
                    if !Task.isCancelled { await store.refresh() }
                }
        }
        .backgroundTask(.appRefresh(ProStore.refreshID)) { [store] in
            await store.refresh()
        }
    }
}

// Each window owns one document. Building the document updates the view graph, so a @State
// default inside Playground ran twice: the keyboard on screen then reported its height to a
// document the body never read. Building it from onAppear runs once per window.
private struct PlaygroundScene: View {
    @State private var sample: SampleDocument?

    var body: some View {
        Group {
            if let sample {
                Playground(sample: sample)
            } else {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()
                    .onAppear {
                        if UITestSupport.isEnabled {
                            UIView.setAnimationsEnabled(false)
                        }
                        sample = SampleDocument()
                    }
            }
        }
    }
}

private extension Color {
    static let tealInk = Color(uiColor: .monkeyTeal)
}

private struct Playground: View {
    private enum ActiveSheet: Identifiable, Equatable {
        case pro
        case setup
        case dictionary
        case themes

        var id: Self { self }
    }

    let sample: SampleDocument
    @State private var activeSheet: ActiveSheet?
    @State private var pendingSheet: ActiveSheet?
    @State private var presentedSheet: ActiveSheet?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    private var activeTint: Color {
        guard let palette = sample.activeAppearance.palette else { return Color.tealInk }
        let appSurface = colorScheme == .dark ? RGBColor(argb: 0xFF1C1C1E) : RGBColor(argb: 0xFFF2F2F7)
        return Color(uiColor: palette.accentRGB.legible(on: appSurface, minimumContrast: 4.5).uiColor)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = verticalSizeClass == .compact
            let wide = geometry.size.width >= 600
            VStack(spacing: compact ? 10 : (wide ? 22 : 14)) {
                headerView(wide: wide, compact: compact)
                VStack(alignment: .leading, spacing: 0) {
                    SampleEditor(document: sample)
                        .padding(.bottom, 10)
                    if !compact && !dynamicTypeSize.isAccessibilitySize {
                        Divider()
                        HStack(spacing: 10) {
                            Image(systemName: "hand.tap")
                                .foregroundStyle(Color.tealInk)
                            Text("Swipe to type or hold for a symbol.")
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            if wide {
                                ForEach(["c", "n", "m"], id: \.self) { key in
                                    HStack(spacing: 5) {
                                        Text(key.uppercased())
                                            .font(.subheadline.weight(.medium))
                                            .frame(width: 28, height: 30)
                                            .background(Color(uiColor: .systemGray6), in: .rect(cornerRadius: 7))
                                        Text(Key.text(key).alternate ?? "")
                                            .font(.headline)
                                            .foregroundStyle(Color.tealInk)
                                    }
                                    .padding(.leading, 6)
                                }
                            }
                        }
                        .font(.subheadline)
                        .padding(.top, 12)
                    }
                }
                .padding(compact ? 10 : (wide ? 22 : 16))
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, wide ? 38 : 18)
            .padding(.vertical, compact ? 10 : 22)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .tint(activeTint)
        .onAppear {
            AppThemeOverrideNotifier.startObserving()
            sample.keyboard.onOpenThemeBrowser = {
                presentSheet(.themes)
            }
            sample.reloadPreferences()
            sample.focus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .appThemeOverrideDidChange)) { _ in
            sample.reloadPreferences()
        }
        .onOpenURL { url in
            if url.scheme?.lowercased() == "monkeyboard", url.host?.lowercased() == "themes" {
                presentSheet(.themes)
            }
        }
        .onChange(of: scenePhase == .active && activeSheet == nil && pendingSheet == nil, initial: true) { _, active in
            sample.setSceneClipboardActive(active, coveredBySheet: activeSheet != nil || pendingSheet != nil)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sample.reloadPreferences() }
            if phase == .inactive { sample.keyboard.cancelDictation(unlessRequestingPermission: true) }
            if phase == .background { sample.keyboard.cancelDictation() }
        }
        .sheet(item: $activeSheet, onDismiss: handleSheetDismiss) { sheet in
            switch sheet {
            case .pro:
                ProView()
            case .setup:
                SetupGuide()
            case .dictionary:
                UserDictionaryView(dictionary: UserDictionary.shared)
            case .themes:
                ThemeBrowserView(
                    themeStore: ThemeStore.shared,
                    initialPreferences: sample.keyboard.preferences
                ) { _ in
                    sample.reloadPreferences()
                }
            }
        }
    }

    @ViewBuilder
    private func headerView(wide: Bool, compact: Bool) -> some View {
        if wide || compact {
            HStack(spacing: 10) {
                brandMark
                headerTitle(wide ? .title : .title3)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Button("Themes", systemImage: "paintpalette") {
                        openThemesSheet()
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .accessibilityIdentifier("openThemes")
                    Button("Dictionary", systemImage: "text.book.closed") {
                        openDictionarySheet()
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .accessibilityIdentifier("openDictionary")
                    if sample.usingSystemKeyboard {
                        Button("Back") { sample.returnToPlayground() }
                            .fixedSize()
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Back to playground")
                    } else {
                        if sample.needsHeaderGlobe {
                            Button(action: sample.useSystemKeyboard) {
                                Label("Use system keyboard", systemImage: "globe")
                                    .labelStyle(.iconOnly)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                        Button("Settings", systemImage: "slider.horizontal.3") {
                            openKeyboardSettings()
                        }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .accessibilityHint("Hold to switch language")
                        .highPriorityGesture(
                            LongPressGesture(minimumDuration: 0.42).onEnded { _ in
                                sample.openLanguagePicker()
                            }
                        )
                    }
                }
                headerActions
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    brandMark
                    headerTitle(.title2)
                    Spacer(minLength: 0)
                    headerActions
                }
                HStack(spacing: 8) {
                    compactActionPill(
                        title: "Themes",
                        systemImage: "paintpalette",
                        identifier: "openThemes",
                        action: openThemesSheet
                    )
                    compactActionPill(
                        title: "Dictionary",
                        systemImage: "text.book.closed",
                        identifier: "openDictionary",
                        action: openDictionarySheet
                    )
                    if sample.usingSystemKeyboard {
                        compactActionPill(
                            title: "Back",
                            systemImage: "keyboard",
                            accessibilityLabel: "Back to playground",
                            action: sample.returnToPlayground
                        )
                    } else {
                        compactActionPill(
                            title: "Settings",
                            systemImage: "slider.horizontal.3",
                            action: openKeyboardSettings
                        )
                        .accessibilityHint("Hold to switch language")
                        .highPriorityGesture(
                            LongPressGesture(minimumDuration: 0.42).onEnded { _ in
                                sample.openLanguagePicker()
                            }
                        )
                        if sample.needsHeaderGlobe {
                            Button(action: sample.useSystemKeyboard) {
                                Label("Use system keyboard", systemImage: "globe")
                                    .labelStyle(.iconOnly)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(activeTint)
                                    .frame(width: 44, height: 40)
                                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func headerTitle(_ font: Font) -> some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Text("MonkeyBoard")
                .font(font.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var brandMark: some View {
        ZStack(alignment: .topLeading) {
            Image("Mark")
                .resizable()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("MonkeyBoard")
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(!dynamicTypeSize.isAccessibilitySize)
            if UITestSupport.isEnabled {
                KeyFrameProbe(document: sample)
                    .frame(width: 2, height: 2)
                    .allowsHitTesting(false)
                Button {
                    pendingSheet = nil
                    activeSheet = nil
                    sample.resetForUITest()
                } label: {
                    Color.black.opacity(0.001)
                        .frame(width: 42, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset UI test state")
                .accessibilityIdentifier("uiTest.reset")
            }
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            Button("Pro") { presentSheet(.pro) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                .accessibilityLabel("MonkeyBoard Pro")
                .accessibilityIdentifier("openPro")
            Button("Set Up") { presentSheet(.setup) }
                .buttonStyle(.bordered)
        }
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .layoutPriority(1)
        .buttonBorderShape(.capsule)
    }

    private func compactActionPill(
        title: String,
        systemImage: String,
        identifier: String? = nil,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let button = Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .foregroundStyle(activeTint)
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(title)
                        .foregroundStyle(.primary)
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel ?? title)
        return Group {
            if let identifier {
                button.accessibilityIdentifier(identifier)
            } else {
                button
            }
        }
    }

    private func presentSheet(_ sheet: ActiveSheet) {
        sample.keyboard.cancelDictation()
        sample.editor.resignFirstResponder()
        if activeSheet == sheet {
            pendingSheet = nil
            return
        }
        if activeSheet != nil {
            pendingSheet = sheet
            activeSheet = nil
        } else {
            pendingSheet = nil
            presentedSheet = sheet
            activeSheet = sheet
        }
    }

    private func handleSheetDismiss() {
        let dismissed = presentedSheet
        presentedSheet = nil
        switch dismissed {
        case .dictionary:
            sample.reloadUserDictionary()
        case .themes:
            sample.reloadPreferences()
        case .pro, .setup, nil:
            break
        }
        if let next = pendingSheet {
            pendingSheet = nil
            presentedSheet = next
            activeSheet = next
        } else {
            sample.focus()
        }
    }

    private func openThemesSheet() {
        presentSheet(.themes)
    }

    private func openDictionarySheet() {
        presentSheet(.dictionary)
    }

    private func openKeyboardSettings() {
        sample.focus()
        sample.keyboard.showSettings()
    }
}

private struct UserDictionaryView: View {
    let dictionary: UserDictionary
    @Environment(\.dismiss) private var dismiss
    @State private var newWord = ""
    @State private var searchText = ""
    @State private var validationMessage: String?
    @State private var editingOriginal: String?
    @State private var editingText = ""
    @State private var isEditingWord = false
    @State private var confirmClear = false

    private var filteredWords: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return dictionary.words }
        return dictionary.words.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("Add a word", text: $newWord)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .accessibilityIdentifier("dictionary.addField")
                            .onSubmit(addWord)
                            .onChange(of: newWord) { _, _ in
                                if validationMessage != nil { validationMessage = nil }
                            }
                        Button("Add", action: addWord)
                            .font(.headline)
                            .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("dictionary.addButton")
                    }
                } footer: {
                    if let validationMessage {
                        Text(validationMessage)
                            .foregroundStyle(.red)
                    } else {
                        Text("Words you keep from the suggestion bar when flagged as misspelled are saved here for future autocompletion.")
                    }
                }

                if dictionary.words.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No saved words",
                            systemImage: "text.book.closed",
                            description: Text("Add a word above, or tap a quoted word in the suggestion bar while typing.")
                        )
                        .listRowBackground(Color.clear)
                    }
                } else if filteredWords.isEmpty {
                    Section {
                        ContentUnavailableView.search(text: searchText)
                            .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(filteredWords, id: \.self) { word in
                            Button {
                                editingOriginal = word
                                editingText = word
                                isEditingWord = true
                            } label: {
                                HStack {
                                    Text(word)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "pencil")
                                        .font(.footnote)
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .accessibilityIdentifier("dictionary.word.\(word)")
                            .accessibilityHint("Tap to edit")
                        }
                        .onDelete { offsets in
                            let selected = offsets.map { filteredWords[$0] }
                            dictionary.remove(selected)
                        }
                    } header: {
                        Text(dictionary.words.count == 1 ? "1 saved word" : "\(dictionary.words.count) saved words")
                    } footer: {
                        Text("Saved words stay on this device and are never sent anywhere. Turn on Allow Full Access in iOS Settings to share them with the installed keyboard.")
                    }

                    if searchText.isEmpty {
                        Section {
                            Button("Clear Dictionary", role: .destructive) {
                                confirmClear = true
                            }
                            .accessibilityIdentifier("dictionary.clearAll")
                        }
                    }
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search words")
            .navigationTitle("Dictionary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !dictionary.words.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        EditButton()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("dictionary.done")
                }
            }
            .alert("Edit word", isPresented: $isEditingWord) {
                TextField("Word", text: $editingText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let original = editingOriginal {
                        dictionary.update(oldWord: original, to: editingText)
                    }
                }
                .disabled(UserDictionary.normalize(editingText) == nil)
            } message: {
                Text("Change the spelling or capitalization.")
            }
            .confirmationDialog("Remove all saved words?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Remove All Words", role: .destructive) {
                    dictionary.removeAll()
                }
            }
            .onAppear {
                dictionary.reload()
            }
        }
    }

    private func addWord() {
        guard let normalized = UserDictionary.normalize(newWord) else {
            validationMessage = "Enter a single word (2 to 35 characters, no spaces, at least one letter)."
            return
        }
        if dictionary.canonicalWord(for: normalized) == normalized {
            validationMessage = "That word is already in your dictionary."
            return
        }
        dictionary.add(normalized)
        newWord = ""
        validationMessage = nil
    }
}

private struct SetupGuide: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var permissionIssue = DictationPermissions.issue
    @State private var contactsStatus = ContactEmails.status
    @State private var showPro = false
    @State private var requesting = false
    private let appVersion = AppVersion.current
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("MonkeyBoard Pro", systemImage: "sparkles") { showPro = true }
                        .accessibilityIdentifier("setup.openPro")
                        .sheet(isPresented: $showPro) { ProView() }
                } footer: {
                    Text("View plans, manage your subscription or restore purchases.")
                }
                Section {
                    step(1, "Open Settings → General → Keyboard → Keyboards.")
                    step(2, "Tap Add New Keyboard and choose MonkeyBoard.")
                    step(3, "In a text field, hold the globe and choose MonkeyBoard.")
                    Button("Open Settings", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                } header: {
                    Text("Use MonkeyBoard in other apps")
                } footer: {
                    Text("Typing works without Full Access. Turn on Allow Full Access for on-device dictation, the Paste key, and syncing settings and your dictionary with this app. Typing and speech stay on your device.")
                }
                Section {
                    if permissionIssue == .setupRequired {
                        Button {
                            requesting = true
                            Task {
                                try? await DictationPermissions.request()
                                permissionIssue = DictationPermissions.issue
                                requesting = false
                            }
                        } label: {
                            Label("Enable Dictation", systemImage: "mic")
                        }
                        .disabled(requesting)
                    } else if let permissionIssue {
                        Text(permissionIssue.localizedDescription)
                        Button("Dictation Settings", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        }
                    } else {
                        Label("Microphone and speech recognition allowed", systemImage: "checkmark.circle")
                    }
                } header: {
                    Text("On-device dictation")
                        .accessibilityIdentifier("setup.dictation")
                } footer: {
                    Text("Allow Microphone and Speech Recognition once. Tap the mic on the keyboard to speak. Insert or Cancel turns it off.")
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        permissionIssue = DictationPermissions.issue
                        contactsStatus = ContactEmails.status
                    }
                }
                contactsSection
                Section("Languages") {
                    NavigationLink {
                        LanguagesSettingsView()
                    } label: {
                        LabeledContent("Active Language") {
                            Text(KeyboardPreferences.load().activeLanguage.nativeName)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("setup.languages")
                }
                Section("Typing tips") {
                    Label("Hold the settings gear to switch among all 20 languages while typing.", systemImage: "globe")
                    Label("Slide across letters and lift to type a word. Tap a suggestion to change it or Delete to undo it.", systemImage: "hand.draw")
                    Label("Tap a quoted word in the suggestion bar to keep a spelling and save it to your dictionary.", systemImage: "text.book.closed")
                    Label("Hold a letter until its symbol appears, then lift. Slide away to cancel.", systemImage: "hand.tap")
                    Label("Tap the gear or hold ?123 for layout, typing and feedback settings, plus themes with Pro.", systemImage: "slider.horizontal.3")
                    Label("Tap the palette button in this app to try Light and Dark themes or import palettes from iTerm2ColorSchemes.com. Pro enables them in other apps.", systemImage: "paintpalette")
                    Label("Tap the microphone to dictate. With Pro, hold it to give writing instructions on supported devices.", systemImage: "mic")
                    Label("Hold comma for / or hold period for a punctuation picker.", systemImage: "ellipsis")
                    Label("Slide along either space bar to move the cursor.", systemImage: "arrow.left.and.right")
                    Label("Swipe left or right across the toolbar for one-handed mode.", systemImage: "keyboard.onehanded.right")
                    Label("Double-tap Shift for Caps Lock.", systemImage: "capslock")
                }
                Section("About") {
                    LabeledContent("Version") {
                        Text(appVersion.version)
                            .monospacedDigit()
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Version")
                    .accessibilityValue(appVersion.version)
                    .accessibilityIdentifier("about.version")
                    LabeledContent("Build") {
                        Text(appVersion.build)
                            .monospacedDigit()
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Build")
                    .accessibilityValue(appVersion.build)
                    .accessibilityIdentifier("about.build")
                    NavigationLink("Data and Licenses") { DataCreditsView() }
                        .accessibilityIdentifier("about.credits")
                }
            }
            .navigationTitle("Set Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var contactsSection: some View {
        Section {
            if contactsStatus == .notDetermined {
                Button("Suggest Contact Emails", systemImage: "person.crop.circle") {
                    Task {
                        await ContactEmails.requestAccess()
                        contactsStatus = ContactEmails.status
                    }
                }
                .accessibilityIdentifier("setup.contacts")
            } else if contactsStatus == .authorized {
                Label("Contacts allowed", systemImage: "checkmark.circle")
            } else {
                // Some or no contacts are shared. Only Settings can change that now.
                if ContactEmails.isAllowed {
                    Label("Selected contacts allowed", systemImage: "checkmark.circle")
                } else {
                    Label("Contacts not allowed", systemImage: "xmark.circle")
                }
                Button("Contacts Settings", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }
        } header: {
            Text("Email suggestions")
        } footer: {
            Text("In email fields, type a name or address to see matches from your contacts. Other apps also need Allow Full Access. Contacts stay on your device.")
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label(text, systemImage: "\(number).circle.fill")
            .labelStyle(.titleAndIcon)
    }
}

// Ask UIKit for the same switch-key policy as the extension. Returning nil lets
// the user try the installed keyboard in the very same document via the globe.
private final class PlaygroundTextView: UITextView {
    var practiceController: UIInputViewController?
    override var inputViewController: UIInputViewController? { practiceController }
}

private final class KeyboardInputView: UIInputView {
    let keyboard: KeyboardView
    var onAttachToWindow: (() -> Void)?
    var onHeaderGlobeChange: ((Bool) -> Void)?
    let dockGlobe = UIButton(type: .system)
    private var heightConstraint: NSLayoutConstraint!
    private var preferences: KeyboardPreferences

    init(keyboard: KeyboardView, preferences: KeyboardPreferences) {
        self.keyboard = keyboard
        self.preferences = preferences
        super.init(frame: .zero, inputViewStyle: .keyboard)
        allowsSelfSizing = true
        // An autoresizing-mask constraint would pin the initial height even
        // after a change to the height setting, number row or display.
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        addSubview(keyboard)
        let symbol = UIImage.SymbolConfiguration(pointSize: 25)
        dockGlobe.setImage(UIImage(systemName: "globe", withConfiguration: symbol), for: .normal)
        dockGlobe.tintColor = .label
        dockGlobe.accessibilityLabel = "Use system keyboard"
        addSubview(dockGlobe)
        heightConstraint = heightAnchor.constraint(equalToConstant: targetHeight())
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (view: KeyboardInputView, _: UITraitCollection) in
            view.updateHeight()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyKeyboardSize(_ preferences: KeyboardPreferences) {
        self.preferences = preferences
        updateHeight()
    }

    func applyKeyboardAppearance(_ appearance: KeyboardAppearance) {
        // Match the installed keyboard extension: let the system Liquid Glass
        // tray show through edge-to-edge without painting a tinted canvas.
        backgroundColor = .clear
        if let palette = appearance.palette {
            dockGlobe.tintColor = palette.toolbarIcon
        } else {
            dockGlobe.tintColor = .label
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            onAttachToWindow?()
            updateHeight()
        }
    }

    private var panelInsets: UIEdgeInsets {
        guard #available(iOS 27.0, *), traitCollection.userInterfaceIdiom == .phone,
              let window else {
            return UIEdgeInsets(top: 0, left: 0, bottom: safeAreaInsets.bottom, right: 0)
        }
        return KeyboardLayout.playgroundInsets(
            display: window.bounds.size, compactHeight: traitCollection.verticalSizeClass == .compact,
            showsGlobe: keyboard.showsGlobe, safeArea: safeAreaInsets
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateHeight()
        let insets = panelInsets
        // UIKit propagates any remaining bottom safe area into KeyboardView.
        keyboard.frame = bounds.inset(by: insets)
        // Compact landscape and fallback layouts have no separate system dock.
        // Keep the switch in the app header there without moving any keys.
        let hasDock = insets.bottom > safeAreaInsets.bottom
        dockGlobe.isHidden = keyboard.showsGlobe || !hasDock
        onHeaderGlobeChange?(!keyboard.showsGlobe && !hasDock)
        dockGlobe.frame = CGRect(x: 8, y: keyboard.frame.maxY, width: 68, height: insets.bottom)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateHeight()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: targetHeight())
    }

    private func targetHeight() -> CGFloat {
        let insets = panelInsets
        let width = bounds.width > 0 ? bounds.width : (window?.bounds.width ?? 390)
        let contentHeight = KeyboardLayout.preferredHeight(
            width: width - insets.left - insets.right,
            compactHeight: traitCollection.verticalSizeClass == .compact,
            height: preferences.height,
            numberRow: preferences.numbers
        )
        return insets.top + contentHeight + insets.bottom
    }

    private func updateHeight() {
        let target = targetHeight()
        if abs(heightConstraint.constant - target) > 0.5 {
            heightConstraint.constant = target
            invalidateIntrinsicContentSize()
        }
    }
}

// The playground uses the extension's real view inside UIInputView, even before it is enabled in Settings.
@MainActor
@Observable
private final class SampleDocument: NSObject, KeyboardHost, UITextViewDelegate {
    let editor = PlaygroundTextView()
    private let inputController = UIInputViewController()
    private(set) var usingSystemKeyboard = false
    private(set) var needsHeaderGlobe = false
    private(set) var activeAppearance: KeyboardAppearance = .defaultAdaptive
    let writingArea = UIView()
    private let placeholder = UILabel()
    private let actions = UIStackView()
    private let copyButton = UIButton(type: .system)
    private var resetCopy: Task<Void, Never>?
    let keyboard = KeyboardView(
        frame: .zero, userDictionary: .shared, phraseLearning: .shared,
        pasteboard: { UITestSupport.pasteboard }, pasteChangeCount: { UITestSupport.pasteboard.changeCount },
        pasteHasImageOnly: { KeyboardView.hasImageOnly(UITestSupport.pasteboard) }
    )
    private let inputView: KeyboardInputView
    let isPreview = true
    let usesSystemKeyboardBackdrop = true
    let hasFullAccess = true
    private var clipboardAllowedByScene = false
    private var applyingEdit = false
    @ObservationIgnored private var lexiconReady = false

    override init() {
        let initialPreferences = KeyboardPreferences.load()
        inputView = KeyboardInputView(keyboard: keyboard, preferences: initialPreferences)
        super.init()
        inputController.inputView = inputView
        inputView.onAttachToWindow = { [weak self] in
            guard let self else { return }
            self.keyboard.showsGlobe = self.inputController.needsInputModeSwitchKey
            self.syncClipboardActivation()
        }
        inputView.onHeaderGlobeChange = { [weak self] needed in
            if self?.needsHeaderGlobe != needed { self?.needsHeaderGlobe = needed }
        }
        configureGlobe(inputView.dockGlobe)
        editor.accessibilityIdentifier = "sample"
        editor.accessibilityLabel = "Try MonkeyBoard"
        editor.font = .preferredFont(forTextStyle: .title2)
        editor.adjustsFontForContentSizeCategory = true
        editor.textContainer.lineFragmentPadding = 0
        editor.textContainerInset = .zero
        editor.backgroundColor = .clear
        editor.practiceController = inputController
        editor.inputAssistantItem.leadingBarButtonGroups = []
        editor.inputAssistantItem.trailingBarButtonGroups = []
        editor.autocorrectionType = .no
        editor.keyboardType = UITestSupport.keyboardType
        editor.smartDashesType = .no
        editor.smartQuotesType = .no
        editor.text = UITestSupport.startingText
        editor.delegate = self
        configureWritingArea()
        keyboard.host = self
        keyboard.startEditing()
        inputView.applyKeyboardSize(keyboard.preferences)
        if UITestSupport.isEnabled {
            Task.detached(priority: .userInitiated) { [weak self] in
                _ = SwipeLexicon.shared
                _ = ContextLanguageModel.shared
                await MainActor.run { self?.lexiconReady = true }
            }
        }
    }

    private func configureWritingArea() {
        let clearButton = UIButton(type: .system)
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearButton.accessibilityLabel = "Clear"
        clearButton.tintColor = .secondaryLabel
        clearButton.addAction(UIAction { [weak self] _ in self?.clear() }, for: .touchUpInside)
        copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copyButton.accessibilityLabel = "Copy"
        copyButton.addAction(UIAction { [weak self] _ in self?.copyText() }, for: .touchUpInside)
        for button in [copyButton, clearButton] {
            actions.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        }
        placeholder.text = "Try holding M for a question mark."
        placeholder.textColor = .label.withAlphaComponent(0.62)
        placeholder.font = editor.font
        placeholder.numberOfLines = 0
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.isUserInteractionEnabled = false
        for view in [editor, placeholder, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            writingArea.addSubview(view)
        }
        NSLayoutConstraint.activate([
            editor.leadingAnchor.constraint(equalTo: writingArea.leadingAnchor),
            editor.trailingAnchor.constraint(equalTo: writingArea.trailingAnchor),
            editor.topAnchor.constraint(equalTo: writingArea.topAnchor),
            editor.bottomAnchor.constraint(equalTo: writingArea.bottomAnchor),
            placeholder.leadingAnchor.constraint(equalTo: writingArea.leadingAnchor, constant: 4),
            placeholder.trailingAnchor.constraint(equalTo: writingArea.trailingAnchor),
            placeholder.topAnchor.constraint(equalTo: writingArea.topAnchor),
            actions.trailingAnchor.constraint(equalTo: writingArea.trailingAnchor),
            actions.topAnchor.constraint(equalTo: writingArea.topAnchor),
            actions.heightAnchor.constraint(equalToConstant: 44)
        ])
        updateEditor()
    }

    private func updateEditor() {
        let empty = editor.textStorage.length == 0
        placeholder.isHidden = !empty
        actions.isHidden = empty
        let inset: CGFloat = empty ? 0 : 90
        if inset != editor.textContainerInset.right { editor.textContainerInset.right = inset }
    }

    private func copyText() {
        guard !editor.text.isEmpty else { return }
        UITestSupport.pasteboard.string = editor.text
        copyButton.setImage(UIImage(systemName: "checkmark"), for: .normal)
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        resetCopy?.cancel()
        guard !UITestSupport.isEnabled else { return }
        resetCopy = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        }
    }

    func focus() {
        DispatchQueue.main.async {
            if !self.editor.isFirstResponder {
                self.editor.becomeFirstResponder()
            }
        }
    }

    func clear() {
        editor.text = ""
        updateEditor()
        keyboard.startEditing()
        focus()
    }

    func resetForUITest() {
        if usingSystemKeyboard { returnToPlayground() }
        resetCopy?.cancel()
        resetCopy = nil
        copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        let clean = UITestSupport.resetPersistedState()
        editor.text = ""
        updateEditor()
        keyboard.startEditing()
        inputView.applyKeyboardSize(clean)
        if !editor.isFirstResponder {
            editor.becomeFirstResponder()
        }
        inputView.layoutIfNeeded()
        keyboard.layoutIfNeeded()
    }

    func keyFramesSnapshot() -> String {
        guard keyboard.window != nil else { return "lexicon\t\(lexiconReady ? 1 : 0)" }
        inputView.layoutIfNeeded()
        keyboard.layoutIfNeeded()
        var entries = [String]()
        entries.append("lexicon\t\(lexiconReady ? 1 : 0)")
        func collect(from view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let id = view.accessibilityIdentifier,
               id.hasPrefix("key.") || id == "pasteText" || id.hasPrefix("completion.") {
                let rect: CGRect
                if let window = view.window {
                    rect = window.convert(view.convert(view.bounds, to: window), to: nil)
                } else {
                    rect = view.convert(view.bounds, to: nil)
                }
                if rect.width > 0, rect.height > 0 {
                    entries.append("\(id)\t\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)")
                }
            }
            for subview in view.subviews {
                collect(from: subview)
            }
        }
        collect(from: keyboard)
        return entries.joined(separator: "\n")
    }

    var beforeCursor: String? {
        guard let start = editor.selectedTextRange?.start else { return nil }
        let from = editor.position(from: start, offset: -100) ?? editor.beginningOfDocument
        return editor.textRange(from: from, to: start).flatMap { editor.text(in: $0) }
    }

    var afterCursor: String? {
        guard let end = editor.selectedTextRange?.end else { return nil }
        let to = editor.position(from: end, offset: 140) ?? editor.endOfDocument
        return editor.textRange(from: end, to: to).flatMap { editor.text(in: $0) }
    }
    var selectedText: String? {
        guard let range = editor.selectedTextRange, !range.isEmpty else { return nil }
        return editor.text(in: range)
    }
    var hasSelection: Bool { editor.selectedRange.length > 0 }

    var capitalization: UITextAutocapitalizationType { .sentences }
    var keyboardType: UIKeyboardType { editor.keyboardType }
    var allowsCorrection: Bool { TypingState.allowsCorrection(keyboardType: keyboardType) }
    var smartPeriod: Bool { editor.selectedRange.length == 0 }
    var returnType: UIReturnKeyType { .default }

    func apply(_ edit: TypingState.Edit) {
        applyingEdit = true
        defer {
            // UIKeyInput edits can bypass UITextViewDelegate callbacks.
            updateEditor()
            applyingEdit = false
        }
        if !editor.isFirstResponder { editor.becomeFirstResponder() }
        switch edit {
        case let .insert(value): editor.insertText(value)
        case .delete: editor.deleteBackward()
        case .replaceSpaceWithPeriod:
            editor.deleteBackward()
            editor.insertText(". ")
        }
    }

    func moveCursor(by offset: Int) {
        guard let start = editor.selectedTextRange?.start,
              let target = editor.position(from: start, offset: offset) else { return }
        editor.selectedTextRange = editor.textRange(from: target, to: target)
    }

    func applyKeyboardSize(_ preferences: KeyboardPreferences) {
        inputView.applyKeyboardSize(preferences)
    }

    func applyKeyboardAppearance(_ appearance: KeyboardAppearance) {
        if activeAppearance != appearance {
            activeAppearance = appearance
        }
        inputView.applyKeyboardAppearance(appearance)
    }

    func reloadPreferences() {
        keyboard.reloadPreferences()
        inputView.applyKeyboardSize(keyboard.preferences)
        applyKeyboardAppearance(keyboard.currentAppearance)
    }

    func reloadUserDictionary() {
        keyboard.reloadUserDictionary()
    }

    func setSceneClipboardActive(_ active: Bool, coveredBySheet: Bool) {
        clipboardAllowedByScene = active && !coveredBySheet
        keyboard.setClipboardActive(clipboardAllowedByScene && !usingSystemKeyboard && keyboard.window != nil,
                                    coveredBySheet: coveredBySheet)
    }

    private func syncClipboardActivation() {
        guard clipboardAllowedByScene, !usingSystemKeyboard, keyboard.window != nil else { return }
        keyboard.setClipboardActive(true)
    }

    func dismissKeyboard() {
        editor.resignFirstResponder()
    }

    func openURL(_ url: URL) -> Bool {
        UIApplication.shared.open(url)
        return true
    }

    func configureGlobe(_ button: UIControl) {
        button.addAction(UIAction { [weak self] _ in self?.useSystemKeyboard() }, for: .touchUpInside)
    }

    func openLanguagePicker() {
        keyboard.showLanguagePicker(withFeedback: true)
    }

    func useSystemKeyboard() {
        keyboard.cancelDictation()
        keyboard.setClipboardActive(false)
        // Begin a fresh system input session so the document proxy gets
        // the text and selection that are already in the practice editor.
        editor.resignFirstResponder()
        usingSystemKeyboard = true
        editor.practiceController = nil
        editor.autocorrectionType = .default
        focus()
    }

    func returnToPlayground() {
        usingSystemKeyboard = false
        editor.practiceController = inputController
        editor.autocorrectionType = .no
        keyboard.startEditing()
        inputView.applyKeyboardSize(keyboard.preferences)
        editor.reloadInputViews()
        focus()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        if !usingSystemKeyboard { keyboard.selectionDidChange(duringKeyboardEdit: applyingEdit) }
    }

    func textViewDidChange(_ textView: UITextView) {
        updateEditor()
        if !applyingEdit && !usingSystemKeyboard { keyboard.sync() }
    }
}

private struct SampleEditor: UIViewRepresentable {
    let document: SampleDocument
    func makeUIView(context: Context) -> UIView { document.writingArea }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private final class KeyFrameProbeView: UIView {
    var provider: () -> String = { "" }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "uiTest.keyFrames"
    }

    required init?(coder: NSCoder) { fatalError() }

    override var accessibilityValue: String? {
        get { provider() }
        set {}
    }
}

private struct KeyFrameProbe: UIViewRepresentable {
    let document: SampleDocument

    func makeUIView(context: Context) -> KeyFrameProbeView {
        let view = KeyFrameProbeView()
        view.provider = { [weak document] in document?.keyFramesSnapshot() ?? "" }
        return view
    }

    func updateUIView(_ uiView: KeyFrameProbeView, context: Context) {
        uiView.provider = { [weak document] in document?.keyFramesSnapshot() ?? "" }
    }
}

private struct LanguagesSettingsView: View {
    @State private var preferences = KeyboardPreferences.load()
    private let packs = LanguagePackManager.shared

    var body: some View {
        List {
            Section {
                ForEach(KeyboardLanguage.allCases) { language in
                    let state = packs.state(for: language)
                    let active = preferences.activeLanguage == language
                    Button {
                        preferences.activeLanguage = language
                        if !preferences.enabledLanguages.contains(language) {
                            preferences.enabledLanguages.append(language)
                        }
                        preferences.save(syncShared: true)
                        if !state.isReady {
                            Task {
                                await packs.ensureDownloaded(language, allowsNetwork: true)
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.nativeName)
                                    .foregroundStyle(.primary)
                                Text(subtitle(for: language, state: state))
                                    .font(.caption)
                                    .foregroundStyle(isFailure(state) ? Color.orange : Color.secondary)
                            }
                            Spacer()
                            packTrailingBadge(for: language, state: state, active: active)
                        }
                    }
                    .accessibilityIdentifier("app.language.\(language.rawValue)")
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if language != .english && state == .installed && !active {
                            Button("Remove Pack", role: .destructive) {
                                packs.releasePack(language)
                            }
                        }
                    }
                }
            } footer: {
                Text("English is bundled in the app. Other language packs (~2 MB each) download on demand through Apple's On-Demand Resources when you select them. Hold the settings gear on the keyboard to switch languages while typing.")
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await packs.refreshAllAvailability()
        }
    }

    private func isFailure(_ state: LanguagePackManager.PackState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func subtitle(for language: KeyboardLanguage, state: LanguagePackManager.PackState) -> String {
        let base = "\(language.englishName) · \(language.layoutName)"
        switch state {
        case .bundled:
            return "\(base) · Built-in"
        case .installed:
            return "\(base) · Downloaded"
        case .downloading(let progress):
            let pct = Int((min(1, max(0, progress)) * 100).rounded())
            return "\(base) · Downloading \(pct)%"
        case .notDownloaded:
            return "\(base) · Tap to download"
        case .failed(let message):
            return "\(base) · \(message)"
        }
    }

    @ViewBuilder
    private func packTrailingBadge(
        for language: KeyboardLanguage,
        state: LanguagePackManager.PackState,
        active: Bool
    ) -> some View {
        switch state {
        case .downloading:
            ProgressView()
                .controlSize(.small)
        case .notDownloaded:
            Image(systemName: "icloud.and.arrow.down")
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "arrow.clockwise.circle")
                .foregroundStyle(.orange)
        case .bundled, .installed:
            if active {
                Image(systemName: "checkmark")
                    .foregroundStyle(Color.tealInk)
                    .fontWeight(.semibold)
            }
        }
    }
}
