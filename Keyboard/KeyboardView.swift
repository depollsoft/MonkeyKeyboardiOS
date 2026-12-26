import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
protocol KeyboardHost: AnyObject {
    var documentIdentifier: UUID? { get }
    var beforeCursor: String? { get }
    var afterCursor: String? { get }
    var selectedText: String? { get }
    var hasSelection: Bool { get }
    var capitalization: UITextAutocapitalizationType { get }
    var smartPeriod: Bool { get }
    var allowsCorrection: Bool { get }
    var returnType: UIReturnKeyType { get }
    var keyboardType: UIKeyboardType { get }
    var contentType: UITextContentType? { get }
    var isSensitiveField: Bool { get }
    var conversationContext: ConversationSnapshot? { get }
    var isPreview: Bool { get }
    var hasProAccess: Bool { get }
    var usesSystemKeyboardBackdrop: Bool { get }
    var hasFullAccess: Bool { get }
    var allowsClipboardHistory: Bool { get }
    func applyKeyboardSize(_ preferences: KeyboardPreferences)
    func applyKeyboardAppearance(_ appearance: KeyboardAppearance)
    func refreshProAccess()
    func openURL(_ url: URL) -> Bool
    func dismissKeyboard()
    func apply(_ edit: TypingState.Edit)
    func moveCursor(by offset: Int)
    func configureGlobe(_ button: UIControl)
}

extension KeyboardHost {
    var documentIdentifier: UUID? { nil }
    var selectedText: String? { nil }
    var keyboardType: UIKeyboardType { .default }
    var contentType: UITextContentType? { nil }
    var isSensitiveField: Bool { false }
    var conversationContext: ConversationSnapshot? { nil }
    var hasProAccess: Bool { isPreview }
    var usesSystemKeyboardBackdrop: Bool { !isPreview }
    var allowsClipboardHistory: Bool { isPreview || hasFullAccess }
    func applyKeyboardAppearance(_ appearance: KeyboardAppearance) {}
    func refreshProAccess() {}
    func openURL(_ url: URL) -> Bool { false }
}

final class KeyboardView: UIView, UIInputViewAudioFeedback, UIGestureRecognizerDelegate {
    weak var host: KeyboardHost? {
        didSet {
            lastSyncedDocumentID = host?.documentIdentifier
            fieldDocumentID = lastSyncedDocumentID
            hasPausedHistory = !hasProAccess && clipboard.enabled
            phraseRun = nil
            applyTheme()
            refreshPasteButton(force: false)
        }
    }
    var enableInputClicksWhenVisible: Bool { preferences.clicks }
    var showsGlobe = false {
        didSet { if oldValue != showsGlobe { setNeedsLayout() } }
    }

    private static let classicBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.16, alpha: 1)
            : UIColor(red: 0.875, green: 0.885, blue: 0.91, alpha: 1)
    }

    private(set) var preferences: KeyboardPreferences
    private(set) var currentAppearance: KeyboardAppearance = .defaultAdaptive
    var persistsPreferences = true
    var onOpenThemeBrowser: (() -> Void)?
    private let loadPreferences: () -> KeyboardPreferences
    private let userDictionary: UserDictionary
    private let themeStore: ThemeStore
    private let overrideStore: AppThemeOverrideStore
    private(set) var backdropView: UIVisualEffectView?
    private var impact: UIImpactFeedbackGenerator?
    private let trail = SwipeTrail()
    private var decoder: SwipeDecoder?
    private var keyMap: KeyboardKeyMap?
    private var tapTrace = [(character: Character, point: CGPoint)]()
    private var tapTraceContext: (before: String, after: String)?
    private var swipeInsertion: SwipeInsertion?
    private struct DictationInsertion {
        let inserted: String
        var alternate: String?
        let showingCleaned: Bool
        var promptRaw: String?
        let promptPreset: PromptContextPreset
        let replacedSelection: String?
        let beforeInsertion: String
        let context: String
        let following: String
    }
    private var dictationInsertion: DictationInsertion?
    private var correction: WordCorrection?
    private let dictation: DictationController
    private var dictationDocumentID: UUID?
    private var lastSyncedDocumentID: UUID?
    /// The last document UIKit named. It can briefly report none while the same field stays focused.
    private var fieldDocumentID: UUID?
    private var promptPreset: PromptContextPreset = .auto
    private var pendingRewrite: DictationInsertion?
    private weak var dictationPanel: DictationPanel?
    // Only a continuous run of our own letter/space taps can revise an
    // earlier word. Never infer eligibility from text loaded from the host.
    private struct TypedRun {
        let text: String
        let document: UUID?
        // Compare the entire visible edit location without retaining host text.
        // A host replacement can keep the same document ID and typed suffix.
        let expectedBeforeHash: Int

        func matches(before: String?, document: UUID?) -> Bool {
            guard self.document == document, let before else { return false }
            return before.hasSuffix(text) && before.hashValue == expectedBeforeHash
        }
    }
    private var typedRun: TypedRun?
    // Learning also works with Auto-Correction off and includes accepted
    // suggestions and swipes. It never authorizes a previous-word edit.
    private let phraseLearning: PhraseLearning
    private struct PhraseRun {
        let input: PhraseLearning.Input
        let document: UUID?
        let beforeHash: Int
        let generation: Int

        func matches(before: String?, document: UUID?, generation: Int) -> Bool {
            self.document == document && self.generation == generation && before?.hashValue == beforeHash
        }
    }
    private var phraseRun: PhraseRun?

    // A visible suggestion can outlive a text or focus change. Preserve its
    // identity only across verified keystrokes in the same editing session.
    private struct CompletionRun {
        let id: UUID
        let document: UUID?
        var beforeHash: Int
        let afterHash: Int

        func matches(before: String?, after: String?, document: UUID?) -> Bool {
            self.document == document && beforeHash == (before ?? "").hashValue &&
                afterHash == (after ?? "").hashValue
        }
    }
    private var completionRun: CompletionRun?
    /// Tests replace this to avoid reading the simulator's address book.
    var emailContacts: @Sendable () async -> [EmailSuggester.Contact] = { await ContactEmails.load() }
    private var emailSuggester = EmailSuggester()
    private(set) var emailContactsTask: Task<Void, Never>?
    private var keepSpellingContext: (before: String, after: String)?
    private var keepSpelling: Bool {
        guard let kept = keepSpellingContext, let host, !host.hasSelection else { return false }
        return (host.beforeCursor ?? "").suffix(20) == kept.before
            && (host.afterCursor ?? "").prefix(20) == kept.after
    }
    private let suggestions: SuggestionBar
    private let settingsButton = ToolbarActionButton(systemImage: "gearshape", label: "Keyboard settings")
    private let emojiButton = ToolbarActionButton(systemImage: "face.smiling", label: "Emoji", identifier: "key.emoji")
    private let clipboard: ClipboardHistory
    private let pasteboard: () -> UIPasteboard
    private let pasteChangeCount: () -> Int
    private let pasteHasImageOnly: () -> Bool
    private let pasteMonitorInterval: Duration
    private let pasteHintDuration: Duration
    private var clipboardActive = false
    private var coveredChangeCount: Int?
    private var lastPasteChangeCount: Int?
    private var hasImageOnlyClipboard = false
    private var pasteMonitorTask: Task<Void, Never>?
    private var clipboardPanelAllowed = false
    private var toolDocumentID: UUID?
    private var toolbarButtons: [ToolbarActionButton] { [settingsButton, emojiButton, dismissButton] }
    private let dismissButton = ToolbarActionButton(systemImage: "keyboard.chevron.compact.down", label: "Hide keyboard", identifier: "key.dismiss")
    private let oneHandedExpandButton = ToolbarActionButton(
        systemImage: "arrow.left.and.right",
        label: "Full-width keyboard",
        identifier: "key.oneHanded.expand",
        maxIconPointSize: 19
    )
    private let oneHandedSwitchButton = ToolbarActionButton(
        systemImage: "arrow.right.to.line",
        label: "Move keyboard to right",
        identifier: "key.oneHanded.switch",
        maxIconPointSize: 19
    )
    private var oneHandedButtons: [ToolbarActionButton] { [oneHandedExpandButton, oneHandedSwitchButton] }
    private(set) var toolbarSwipeRecognizer: ToolbarSwipeGestureRecognizer!
    private var toolbarSwipeHandled = false
    private(set) var pinchRecognizer: SplitPinchGestureRecognizer!
    private var pinchStartDistance: CGFloat = 0
    private var pinchHandled = false
    private var pinchBlockedByActiveSwipe = false
    private var autoSpaceContext: String?
    private var panel: UIView?
    private var emojiSearch: EmojiPanel? {
        guard let picker = panel as? EmojiPanel, picker.searching else { return nil }
        return picker
    }
    private var gridVisible: Bool { panel == nil || emojiSearch != nil }
    private var gridState: TypingState { emojiSearch?.typingState ?? state }
    private var state = TypingState()
    private var buttons = [KeyButton]()
    private struct HitTestGrid {
        let gridButtons: [KeyButton]
        let bottomRowButtons: [KeyButton]
        let spaces: [KeyButton]
        let keyGridMinY: CGFloat
        let bottomRowMinY: CGFloat
        let bottomRowMaxY: CGFloat
        let leftClusterMaxX: CGFloat
        let rightClusterMinX: CGFloat
    }
    private struct ButtonReuseKey: Hashable {
        let key: Key
        let inToolbar: Bool
        let hold: Key.Hold?
    }
    private var hitTestGrid: HitTestGrid?
    private var lastLayout: KeyboardLayout?
    private var needsPasteRebuild = false
    private var warmupTask: Task<Void, Never>?
    private var lastReturnType = UIReturnKeyType.default
    private var letterTop: CGFloat = 0
    private var toolbarBottom: CGFloat = 0
    private var keyPitch: CGFloat = 44
    private var keyRowHeight: CGFloat = 44
    private var lastSwipeCommittedAt: TimeInterval = -.infinity
    private var tapsSinceLastSwipe = 0
    private var nextStrokeSequence = 0
    private var strokeStartSequences = [ObjectIdentifier: Int]()
    private struct ActiveSwipeStroke {
        var points: [CGPoint]
        weak var touch: UITouch?
        let startSequence: Int
    }
    private struct PendingSwipeEnding {
        let startSequence: Int
        let points: [CGPoint]
        let fallbackKey: Key?
        let originFrame: CGRect?
    }
    private var activeSwipeStrokes = [ObjectIdentifier: ActiveSwipeStroke]()
    private var pendingSwipeEndings = [PendingSwipeEnding]()
    private struct GapStroke {
        weak var touch: UITouch?
        let start: TimeInterval
        var points: [CGPoint]
        var swiping: Bool
        let sequence: Int
    }
    private var activeGapStrokes = [ObjectIdentifier: GapStroke]()
    /// A touch on the keys or the gaps between them, and the view its finger pressed. UIKit keeps
    /// sending a touch to the first view it hit, even once a different finger is reporting through it.
    private struct Contact {
        weak var touch: UITouch?
        weak var owner: UIView?
        /// When the finger landed, even if UIKit reported it through an older touch. `order` breaks ties.
        var start: TimeInterval
        let order: Int
        var activity: TouchActivity
    }
    private var contacts = [ObjectIdentifier: Contact]()
    private var nextContactOrder = 0

    init(frame: CGRect, userDictionary: UserDictionary, dictation: DictationController = DictationController(),
         clipboard: ClipboardHistory = ClipboardHistory(), phraseLearning: PhraseLearning = PhraseLearning(),
         themeStore: ThemeStore = .shared,
         overrideStore: AppThemeOverrideStore = .shared,
         pasteboard: @escaping () -> UIPasteboard = { .general },
         pasteChangeCount: @escaping () -> Int = { UIPasteboard.general.changeCount },
         pasteHasImageOnly: @escaping () -> Bool = { KeyboardView.hasImageOnly(.general) },
         pasteMonitorInterval: Duration = .milliseconds(600),
         pasteHintDuration: Duration = .seconds(3.2),
         loadPreferences: @escaping () -> KeyboardPreferences = { KeyboardPreferences.load() }) {
        self.pasteboard = pasteboard
        self.pasteChangeCount = pasteChangeCount
        self.pasteHasImageOnly = pasteHasImageOnly
        self.pasteMonitorInterval = pasteMonitorInterval
        self.pasteHintDuration = pasteHintDuration
        self.clipboard = clipboard
        self.dictation = dictation
        self.themeStore = themeStore
        self.overrideStore = overrideStore
        self.loadPreferences = loadPreferences
        self.preferences = loadPreferences()
        self.userDictionary = userDictionary
        self.phraseLearning = phraseLearning
        self.suggestions = SuggestionBar(frame: .zero, userDictionary: userDictionary, phraseLearning: phraseLearning)
        super.init(frame: frame)
        state.language = preferences.activeLanguage
        SwipeLexicon.setActiveLanguage(preferences.activeLanguage)
        dictation.setLanguage(preferences.activeLanguage)
        isMultipleTouchEnabled = true
        for button in toolbarButtons + oneHandedButtons {
            button.onFeedback = { [weak self] in self?.keyFeedback() }
            addSubview(button)
        }
        oneHandedButtons.forEach { $0.isHidden = true }
        settingsButton.onTap = { [weak self] in self?.showSettings() }
        settingsButton.onHold = { [weak self] in self?.showLanguagePicker() }
        emojiButton.onTap = { [weak self] in self?.showEmoji() }
        dismissButton.onTap = { [weak self] in self?.host?.dismissKeyboard() }
        oneHandedExpandButton.onTap = { [weak self] in self?.setOneHanded(.off, animated: true) }
        oneHandedSwitchButton.onTap = { [weak self] in
            guard let self else { return }
            let opposite: KeyboardPreferences.OneHanded = self.preferences.oneHanded == .left ? .right : .left
            self.setOneHanded(opposite, animated: true)
        }
        let toolbarSwipe = ToolbarSwipeGestureRecognizer(target: self, action: #selector(toolbarSwipeRecognized(_:)))
        toolbarSwipe.cancelsTouchesInView = true
        toolbarSwipe.delaysTouchesBegan = false
        toolbarSwipe.delaysTouchesEnded = false
        toolbarSwipe.delegate = self
        toolbarSwipe.canShift = { [weak self] direction in
            guard let self, self.allowsOneHandedSwipe else { return false }
            return self.preferences.oneHanded.shifted(by: direction) != self.preferences.oneHanded
        }
        toolbarSwipe.shouldYieldToSwipe = { [weak self] points in
            guard let self else { return false }
            if !self.activeSwipeStrokes.isEmpty { return true }
            guard self.gridState.layer == .letters, self.preferences.swipe, self.gridVisible,
                  let first = points.first else {
                return false
            }
            let layout = self.lastLayout ?? self.makeLayout()
            guard first.y >= layout.keyGridTop else { return false }
            if layout.activeOneHanded != .off, layout.oneHandedGutterFrame.contains(first) {
                return self.strokeEnteredLetters(points)
            }
            return self.isSwipeEligible(points) || self.strokeEnteredLetters(points)
        }
        addGestureRecognizer(toolbarSwipe)
        toolbarSwipeRecognizer = toolbarSwipe
        let pinch = SplitPinchGestureRecognizer(target: self, action: #selector(pinchRecognized(_:)))
        pinch.cancelsTouchesInView = true
        pinch.delaysTouchesBegan = false
        pinch.delaysTouchesEnded = false
        pinch.delegate = self
        pinch.shouldBlockForActiveSwipe = { [weak self] in
            self?.hasActiveSwipeBlockingPinch ?? false
        }
        pinch.canApply = { [weak self] scale, distanceDelta in
            self?.canApplyPinch(scale: scale, distanceDelta: distanceDelta) ?? false
        }
        addGestureRecognizer(pinch)
        pinchRecognizer = pinch
        // UIKit's paste control snapshots its colors and size when it is created.
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (view: KeyboardView, _: UITraitCollection) in
            view.needsPasteRebuild = true
            view.applyTheme()
            view.lastLayout = nil
            view.setNeedsLayout()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reduceTransparencyChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(pasteboardDidChange), name: UIPasteboard.changedNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(pasteboardDidChange), name: UIPasteboard.removedNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(languagePackStateDidChange(_:)), name: .languagePackStateDidChange, object: nil
        )
        addSubview(suggestions)
        suggestions.onChoose = { [weak self] context, word, isLiteral in
            self?.choose(context, word: word, isLiteral: isLiteral)
        }
        dictation.onStateChange = { [weak self] state in self?.handleDictationState(state) }
        dictation.onDeliver = { [weak self] delivery in self?.insertDictation(delivery) }
        tintColor = .monkeyTeal
        layer.cornerCurve = .continuous
        layer.cornerRadius = 30
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        applyTheme()
    }

    override convenience init(frame: CGRect) {
        self.init(frame: frame, userDictionary: .shared)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func reduceTransparencyChanged() {
        applyTheme()
        needsPasteRebuild = true
        lastLayout = nil
        setNeedsLayout()
    }

    private var effectiveUserInterfaceStyle: UIUserInterfaceStyle {
        overrideUserInterfaceStyle != .unspecified
            ? overrideUserInterfaceStyle
            : traitCollection.userInterfaceStyle
    }

    private func resolvedAppearance(for preferences: KeyboardPreferences) -> KeyboardAppearance {
        let usesSystemBackdrop = host?.usesSystemKeyboardBackdrop == true
        return overrideStore.resolveAppearance(
            preferences: preferences,
            interfaceStyle: effectiveUserInterfaceStyle,
            hasProAccess: hasProAccess,
            themeStore: themeStore,
            systemBackdropIsDark: usesSystemBackdrop ? (effectiveUserInterfaceStyle == .dark) : nil
        )
    }

    func applyTheme(_ theme: KeyboardPreferences.Theme? = nil) {
        if let theme { preferences.theme = theme }
        let usesSystemBackdrop = host?.usesSystemKeyboardBackdrop == true
        let appearance = resolvedAppearance(for: preferences)
        currentAppearance = appearance

        let palette = appearance.palette
        if usesSystemBackdrop {
            backdropView?.removeFromSuperview()
            backdropView = nil
            // Keep the system keyboard tray continuous edge-to-edge; iOS clips
            // keyboard extensions to the inner key area.
            backgroundColor = .clear
        } else if appearance.usesAdaptiveMaterial {
            backgroundColor = .clear
            if backdropView == nil {
                let effectView: UIVisualEffectView
                if #available(iOS 26.0, *) {
                    effectView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
                    effectView.cornerConfiguration = .uniformTopRadius(.fixed(30))
                } else {
                    effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
                    effectView.clipsToBounds = true
                    effectView.layer.cornerCurve = .continuous
                    effectView.layer.cornerRadius = 30
                    effectView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                }
                effectView.isUserInteractionEnabled = false
                effectView.frame = bounds
                insertSubview(effectView, at: 0)
                backdropView = effectView
            }
            backdropView?.contentView.backgroundColor = palette?.adaptiveCanvas ?? .clear
        } else {
            backdropView?.removeFromSuperview()
            backdropView = nil
            backgroundColor = palette?.canvas ?? Self.classicBackgroundColor
        }
        tintColor = palette?.accent ?? .monkeyTeal
        trail.applyAppearance(appearance)
        if buttons.contains(where: { $0.key == .paste && $0.appearance != appearance }) {
            needsPasteRebuild = true
            setNeedsLayout()
        }
        for button in buttons {
            button.applyAppearance(appearance)
        }
        toolbarButtons.forEach { $0.applyAppearance(appearance) }
        oneHandedButtons.forEach { $0.applyAppearance(appearance) }
        suggestions.applyAppearance(appearance)
        applyAppearanceToCurrentPanel(appearance)
        host?.applyKeyboardAppearance(appearance)
    }

    private func applyAppearanceToCurrentPanel(_ appearance: KeyboardAppearance) {
        if let settings = panel as? KeyboardSettings {
            settings.applyAppearance(appearance)
        } else if let picker = panel as? LanguageSwitcherPanel {
            picker.applyAppearance(appearance)
        } else if let emoji = panel as? EmojiPanel {
            emoji.applyAppearance(appearance)
        } else if let clipboard = panel as? ClipboardPanel {
            clipboard.applyAppearance(appearance)
        } else if let dictation = panel as? DictationPanel {
            dictation.applyAppearance(appearance)
        } else if let message = panel as? MessagePanel {
            message.applyAppearance(appearance)
        }
    }

    private var bottomPadding: CGFloat {
        host?.usesSystemKeyboardBackdrop == false ? 16 : safeAreaInsets.bottom
    }

    private var panelFrame: CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - bottomPadding))
    }

    func proAccessDidChange() {
        hasPausedHistory = !hasProAccess && clipboard.enabled
        if let dictationPanel, hasProAccess || dictation.mode == .verbatim {
            dictationPanel.updateProAccess(hasProAccess)
        } else if panel is DictationPanel || panel is ClipboardPanel || panel is KeyboardSettings {
            dismissPanel()
        }
        if !hasProAccess {
            // A cancelled rewrite leaves the previous draft in the field.
            // Keep its Undo record, but discard the paid follow-up actions.
            cancelPendingRewrite()
            dictationInsertion?.promptRaw = nil
            dictationInsertion?.alternate = nil
        }
        if hasProAccess {
            themeStore.reload()
        }
        overrideStore.reload()
        applyTheme()
        if dictationInsertion != nil {
            sync()
            showDictationPostActions()
        }
        lastLayout = nil
        setNeedsLayout()
    }

    private var hasProAccess: Bool { host?.hasProAccess == true }
    // Keep the erase control available after expiration without checking the
    // filesystem on every layout or keystroke.
    private var hasPausedHistory = false
    private var showsHistory: Bool { hasProAccess || hasPausedHistory }

    private func makeLayout() -> KeyboardLayout {
        KeyboardLayout(
            size: bounds.size,
            layer: gridState.layer,
            showsGlobe: showsGlobe,
            language: preferences.activeLanguage,
            shifted: gridState.shift != .off,
            tools: preferences.tools,
            safeInset: max(safeAreaInsets.left, safeAreaInsets.right),
            leftSafeInset: safeAreaInsets.left,
            rightSafeInset: safeAreaInsets.right,
            splitEnabled: preferences.split,
            numberRow: preferences.numbers,
            bottomPadding: bottomPadding,
            emojiSearch: emojiSearch != nil,
            oneHanded: preferences.oneHanded,
            field: gridState.field
        )
    }

    private func frame(for panel: UIView, in layout: KeyboardLayout) -> CGRect {
        if layout.emojiSearch {
            return CGRect(x: layout.contentFrame.minX, y: 0, width: layout.contentFrame.width, height: layout.keyGridTop)
        }
        if panel is EmojiPanel, layout.activeOneHanded != .off {
            return CGRect(x: layout.contentFrame.minX, y: 0, width: layout.contentFrame.width, height: panelFrame.height)
        }
        return panelFrame
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView?.frame = bounds
        guard bounds.width > 0, bounds.height > 10 else { return }
        let layout = makeLayout()
        if let panel {
            panel.frame = frame(for: panel, in: layout)
            if panel is EmojiPanel {
                panel.accessibilityViewIsModal = !layout.emojiSearch && layout.activeOneHanded == .off
            }
        }
        toolbarButtons.forEach { $0.isHidden = panel != nil }
        let showsOneHandedRail = panel == nil || panel is EmojiPanel
        if showsOneHandedRail, let rail = layout.oneHandedRailFrames {
            oneHandedExpandButton.isHidden = false
            oneHandedSwitchButton.isHidden = false
            oneHandedExpandButton.frame = rail.expand
            oneHandedSwitchButton.frame = rail.switchSide
            if layout.activeOneHanded == .left {
                oneHandedSwitchButton.update(systemImage: "arrow.right.to.line", label: "Move keyboard to right")
            } else {
                oneHandedSwitchButton.update(systemImage: "arrow.left.to.line", label: "Move keyboard to left")
            }
            oneHandedButtons.forEach { bringSubviewToFront($0) }
        } else {
            oneHandedButtons.forEach { $0.isHidden = true }
        }
        emojiButton.frame = layout.emojiFrame
        settingsButton.frame = layout.settingsFrame
        dismissButton.frame = layout.dismissFrame
        suggestions.frame = layout.suggestionFrame
        let rebuild = buttons.isEmpty || needsPasteRebuild
            || lastLayout?.size.width != bounds.width || lastLayout?.safeInset != layout.safeInset
            || lastLayout?.leftSafeInset != layout.leftSafeInset || lastLayout?.rightSafeInset != layout.rightSafeInset
            || preferences.tools != lastLayout?.tools || layout.split != lastLayout?.split
            || layout.atEdges != lastLayout?.atEdges
            || layout.usesToolbarTools != lastLayout?.usesToolbarTools
            || layout.numberRow != lastLayout?.numberRow
            || layout.layer != lastLayout?.layer || layout.showsGlobe != lastLayout?.showsGlobe
            || layout.emojiSearch != lastLayout?.emojiSearch || layout.field != lastLayout?.field
            || layout.language != lastLayout?.language
            || (layout.language.shiftedLetterRows != nil && layout.shifted != lastLayout?.shifted)
        guard rebuild || lastLayout?.size != bounds.size || lastLayout?.bottomPadding != layout.bottomPadding
            || lastLayout?.activeOneHanded != layout.activeOneHanded else { return }
        lastLayout = layout
        let placements = layout.placements()
        toolbarBottom = layout.suggestionFrame.maxY
        let gridPlacements = placements.filter { $0.frame.minY >= 16 }
        let bottomRowMinY = gridPlacements.map(\.frame.minY).max() ?? bounds.maxY
        let standardRowTextPlacements = gridPlacements.filter { placement in
            guard placement.frame.minY < bottomRowMinY - 4, case .text = placement.key else { return false }
            return true
        }
        let activeLanguage = layout.language
        let letterPlacements = placements.filter { $0.key.isLetter(in: activeLanguage) }
        letterTop = letterPlacements.map(\.frame.minY).min() ?? toolbarBottom
        keyPitch = standardRowTextPlacements.first?.frame.width ?? max(32, bounds.width / 10)
        keyRowHeight = standardRowTextPlacements.map(\.frame.height).max() ?? 44
        resetStrokes()
        clearTapTrace()
        if layout.layer == .letters {
            let letterPlacements: [(String, CGRect)] = placements.compactMap { placement in
                guard case .text(let label) = placement.key, placement.key.isLetter(in: activeLanguage) else { return nil }
                return (label, placement.frame)
            }
            decoder = SwipeDecoder(keys: letterPlacements, language: activeLanguage)
            let pitch = letterPlacements.first?.1.width ?? max(32, bounds.width / CGFloat(activeLanguage.columnCount))
            let rowHeight = letterPlacements.first?.1.height ?? 42
            let mapKeys: [(Character, CGPoint)] = placements.compactMap { placement in
                guard case .text(let label) = placement.key,
                      placement.key.isLetter(in: activeLanguage) || placement.key.isNumber,
                      let ch = activeLanguage.lowercased(label).first else { return nil }
                return (ch, CGPoint(x: placement.frame.midX, y: placement.frame.midY))
            }
            let spaceFrames = placements.filter { $0.key == .space }.map(\.frame)
            keyMap = KeyboardKeyMap(pitch: pitch, rowHeight: rowHeight, keys: mapKeys, spaceFrames: spaceFrames)
        } else {
            decoder = nil
            keyMap = nil
        }
        if rebuild {
            let rebuildPaste = needsPasteRebuild
            needsPasteRebuild = false
            var reusable = [ButtonReuseKey: [KeyButton]]()
            reusable.reserveCapacity(buttons.count)
            for existing in buttons {
                existing.cancelAllTracking()
                if (rebuildPaste || existing.appearance != currentAppearance) && existing.key == .paste {
                    existing.removeFromSuperview()
                    continue
                }
                let reuseKey = ButtonReuseKey(key: existing.key, inToolbar: existing.inToolbar, hold: existing.hold)
                reusable[reuseKey, default: []].append(existing)
            }
            buttons = placements.map { placement in
                let inToolbar = layout.usesToolbarTools && [.voice, .paste].contains(placement.key)
                let reuseKey = ButtonReuseKey(key: placement.key, inToolbar: inToolbar, hold: placement.hold)
                let button: KeyButton
                let isNew: Bool
                if var bucket = reusable[reuseKey], !bucket.isEmpty {
                    button = bucket.removeFirst()
                    reusable[reuseKey] = bucket
                    isNew = false
                    if button.appearance != currentAppearance {
                        button.applyAppearance(currentAppearance)
                    }
                } else {
                    button = KeyButton(key: placement.key, inToolbar: inToolbar, appearance: currentAppearance,
                                       hold: placement.hold)
                    isNew = true
                }
                button.onTouchesBegan = { [weak self, weak button] touches, event in
                    self?.beginContacts(touches, on: button, event: event)
                }
                button.routeTouches = { [weak self, weak button] touches, phase, event, handle in
                    guard let self, let button else { return }
                    self.route(touches, phase, event: event, from: button, handle: handle)
                }
                button.onTouchStarted = nil
                button.onStroke = nil
                button.onSecondaryStroke = nil
                button.prefersFastSwipeStart = nil
                button.hasEnteredOtherLetterKey = nil
                button.shouldPromoteCancelledPreviewSwipe = nil
                button.canBeginRescueStroke = nil
                button.shouldStartRescueSwipe = nil
                if layout.layer == .letters && preferences.swipe {
                    if placement.key.isLetter(in: activeLanguage) || placement.key.isNumber {
                        let sourceID = ObjectIdentifier(button)
                        button.onTouchStarted = { [weak self] id in self?.recordStrokeStart(for: id) }
                        button.onStroke = { [weak self] event in self?.trackSwipe(event, source: sourceID) }
                        button.onSecondaryStroke = { [weak self] id, event in self?.trackSwipe(event, source: id) }
                        button.prefersFastSwipeStart = { [weak self] in self?.isRecentSwipe ?? false }
                        button.hasEnteredOtherLetterKey = { [weak self] start, point in
                            self?.hasEnteredOtherLetterKey(from: start, to: point) ?? false
                        }
                        if placement.key.isLetter(in: activeLanguage) {
                            button.shouldPromoteCancelledPreviewSwipe = { [weak self] points in
                                self?.shouldPromoteCancelledPreviewSwipe(points) ?? false
                            }
                        }
                    } else if Self.supportsRescueSwipe(placement.key) {
                        let sourceID = ObjectIdentifier(button)
                        button.onTouchStarted = { [weak self] id in self?.recordStrokeStart(for: id) }
                        button.onStroke = { [weak self] event in self?.trackSwipe(event, source: sourceID) }
                        button.onSecondaryStroke = { [weak self] id, event in self?.trackSwipe(event, source: id) }
                        button.prefersFastSwipeStart = { [weak self] in self?.isRecentSwipe ?? false }
                        button.canBeginRescueStroke = { [weak self, weak button] origin in
                            guard let self, let button else { return false }
                            return self.canBeginRescueStroke(on: button, at: origin)
                        }
                        button.shouldStartRescueSwipe = { [weak self] points in
                            self?.strokeEnteredLetters(points) ?? false
                        }
                    }
                }
                button.holdMilliseconds = preferences.hold.milliseconds
                button.onFeedback = { [weak self] in self?.keyFeedback() }
                button.onSettings = { [weak self] in self?.showSettings() }
                button.onDeleteWord = { [weak self] in self?.deleteWord() }
                if placement.key == .voice {
                    button.onPromptDictation = hasProAccess ? { [weak self] in self?.startDictation(mode: .prompt) } : nil
                }
                button.onPaste = { [weak self] text in self?.insertToolText(text) }
                if placement.key == .paste {
                    button.onPasteBegan = { [weak self] in self?.pastedTextRecorder() }
                    button.onClipboardHistory = showsHistory ? { [weak self] in self?.showClipboard() } : nil
                }
                button.onPress = { [weak self] key, point in self?.press(key, at: point) }
                button.onMoveCursor = { [weak self] offset in
                    if let search = self?.emojiSearch {
                        search.moveCursor(by: offset)
                        return
                    }
                    self?.host?.moveCursor(by: offset)
                    self?.cursorDidMove()
                }
                if isNew {
                    if placement.key == .globe { host?.configureGlobe(button) }
                    if placement.key == .paste {
                        if allowsPaste {
                            lastPasteChangeCount = pasteChangeCount()
                            hasImageOnlyClipboard = pasteHasImageOnly()
                        } else {
                            hasImageOnlyClipboard = false
                        }
                        button.refreshPasteControl(
                            allowsPaste: allowsPaste,
                            hasImageOnlyClipboard: hasImageOnlyClipboard,
                            rebuildControl: false
                        )
                    }
                    addSubview(button)
                } else if placement.key == .paste {
                    button.refreshPasteControl(
                        allowsPaste: allowsPaste,
                        hasImageOnlyClipboard: hasImageOnlyClipboard,
                        rebuildControl: false
                    )
                }
                return button
            }
            for leftovers in reusable.values {
                leftovers.forEach { $0.removeFromSuperview() }
            }
            if let panel {
                buttons.forEach { $0.isHidden = !layout.emojiSearch }
                bringSubviewToFront(panel)
                if showsOneHandedRail, layout.oneHandedRailFrames != nil {
                    oneHandedButtons.forEach { bringSubviewToFront($0) }
                }
            } else {
                buttons.forEach { $0.isHidden = false }
                toolbarButtons.forEach { bringSubviewToFront($0) }
                oneHandedButtons.forEach { bringSubviewToFront($0) }
            }
            refreshKeys()
        }
        for (button, placement) in zip(buttons, placements) {
            button.columnPitch = layout.columnPitch
            button.onDigitPad = layout.isPad
            button.frame = placement.frame
            button.setNeedsLayout()
            if placement.frame.minY >= bottomRowMinY - 4 {
                let extraBottom = max(0, bounds.maxY - placement.frame.maxY)
                button.hitInsets = UIEdgeInsets(top: 0, left: 0, bottom: extraBottom, right: 0)
            } else {
                button.hitInsets = .zero
            }
        }
        rebuildHitTestGrid()
        if host != nil, currentSwipe == nil, dictationInsertion == nil {
            if state.field == .email {
                refreshSuggestions()
            } else {
                suggestions.update(wordContext, autoCorrect: canAutoCorrect, tapPoints: nil, keyMap: keyMap)
            }
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil {
            warmupTask?.cancel()
            warmupTask = nil
            stopPasteMonitor()
            phraseLearning.flush()
            phraseRun = nil
            // startEditing reads Contacts again the next time the keyboard appears.
            emailContactsTask?.cancel()
            emailSuggester = EmailSuggester()
            setClipboardActive(false)
            cancelGapSwipe()
            cancelDictation()
        }
        super.willMove(toWindow: newWindow)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            prepareHaptics()
            scheduleLanguageModelWarmup()
            refreshPasteButton(force: true)
            // Attachment alone does not mean the practice keyboard is active.
            if clipboardActive { startPasteMonitorIfNeeded() }
        }
    }

    private func scheduleLanguageModelWarmup() {
        guard warmupTask == nil else { return }
        let targetLanguage = preferences.activeLanguage
        SwipeLexicon.setActiveLanguage(targetLanguage)
        if targetLanguage != .english && !LanguagePackManager.shared.state(for: targetLanguage).isReady {
            let allowsNetwork = host?.isPreview == true || host?.hasFullAccess == true
            Task { @MainActor in
                await LanguagePackManager.shared.ensureDownloaded(targetLanguage, allowsNetwork: allowsNetwork)
            }
            return
        }
        guard SwipeLexicon.needsWarmup || !ContextLanguageModel.isSharedLoaded else { return }
        let needsModels = preferences.swipe || host?.allowsCorrection != false
        guard needsModels else { return }
        warmupTask = Task.detached(priority: .utility) { [weak self] in
            // Load sequentially off the main thread so launch memory peaks do not overlap.
            guard !Task.isCancelled else { return }
            SwipeLexicon.warmUp(for: targetLanguage)
            guard !Task.isCancelled else { return }
            _ = ContextLanguageModel.shared(for: targetLanguage)
            await MainActor.run { [weak self] in
                self?.warmupTask = nil
            }
        }
    }

    @objc private func languagePackStateDidChange(_ notification: Notification) {
        guard let language = notification.object as? KeyboardLanguage,
              language == preferences.activeLanguage else { return }
        let packState = LanguagePackManager.shared.state(for: language)
        switch packState {
        case .bundled, .installed:
            suggestions.clearHint()
            warmupTask?.cancel()
            warmupTask = nil
            SwipeLexicon.clearCache()
            ContextLanguageModel.clearCache()
            EmojiCatalog.clearCache()
            SwipeLexicon.setActiveLanguage(language)
            scheduleLanguageModelWarmup()
            sync(cursorMoved: false)
        case .downloading(let progress):
            let pct = Int((min(1, max(0, progress)) * 100).rounded())
            suggestions.showHint("Downloading \(language.nativeName) \(pct)%", duration: .seconds(4))
        case .failed(let message):
            suggestions.showHint(message, duration: .seconds(5))
        case .notDownloaded:
            break
        }
    }

    private func rebuildHitTestGrid() {
        var gridButtons = [KeyButton]()
        gridButtons.reserveCapacity(buttons.count)
        var spaces = [KeyButton]()
        spaces.reserveCapacity(2)
        var keyGridMinY = CGFloat.greatestFiniteMagnitude
        var bottomRowMinY: CGFloat = 0
        var bottomRowMaxY: CGFloat = 0
        for button in buttons where button.frame.minY >= 16 {
            gridButtons.append(button)
            let frame = button.frame
            if frame.minY < keyGridMinY { keyGridMinY = frame.minY }
            if frame.minY > bottomRowMinY { bottomRowMinY = frame.minY }
            if frame.maxY > bottomRowMaxY { bottomRowMaxY = frame.maxY }
            if button.key == .space { spaces.append(button) }
        }
        guard !gridButtons.isEmpty else {
            hitTestGrid = nil
            return
        }
        spaces.sort { $0.frame.minX < $1.frame.minX }
        var bottomRowButtons = [KeyButton]()
        bottomRowButtons.reserveCapacity(10)
        var leftClusterMaxX: CGFloat = 0
        var rightClusterMinX: CGFloat = bounds.width
        let hasSplitSpaces = spaces.count == 2
        if hasSplitSpaces {
            leftClusterMaxX = 0
            rightClusterMinX = bounds.width
            let midX = bounds.midX
            for button in gridButtons {
                let frame = button.frame
                if frame.minY >= bottomRowMinY - 4 { bottomRowButtons.append(button) }
                if frame.midX < midX, frame.maxX > leftClusterMaxX { leftClusterMaxX = frame.maxX }
                if frame.midX > midX, frame.minX < rightClusterMinX { rightClusterMinX = frame.minX }
            }
            if leftClusterMaxX == 0 { leftClusterMaxX = spaces[0].frame.maxX }
            if rightClusterMinX == bounds.width { rightClusterMinX = spaces[1].frame.minX }
        } else {
            for button in gridButtons where button.frame.minY >= bottomRowMinY - 4 {
                bottomRowButtons.append(button)
            }
        }
        hitTestGrid = HitTestGrid(
            gridButtons: gridButtons,
            bottomRowButtons: bottomRowButtons,
            spaces: spaces,
            keyGridMinY: keyGridMinY,
            bottomRowMinY: bottomRowMinY,
            bottomRowMaxY: bottomRowMaxY,
            leftClusterMaxX: leftClusterMaxX,
            rightClusterMinX: rightClusterMinX
        )
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha >= 0.01, self.point(inside: point, with: event) else {
            return nil
        }
        // A layer change waits for the next layout pass, so other keys lifting at that moment still
        // count. A touch landing before that pass needs the new keys, or the pass removes its key.
        if lastLayout?.layer != gridState.layer { layoutIfNeeded() }
        let direct = super.hitTest(point, with: event)
        guard gridVisible else { return direct }
        if let direct, direct !== self, !(direct is KeyButton) {
            return direct
        }
        if let button = direct as? KeyButton, button.frame.minY < 16 {
            return button.preferredToolbarHitTarget
        }
        if hitTestGrid == nil && !buttons.isEmpty {
            rebuildHitTestGrid()
        }
        let activeOneHanded = lastLayout?.activeOneHanded ?? .off
        if activeOneHanded != .off, let contentFrame = lastLayout?.contentFrame {
            let gutterMargin: CGFloat = 8
            let inGutter = activeOneHanded == .left
                ? point.x > contentFrame.maxX + gutterMargin
                : point.x < contentFrame.minX - gutterMargin
            if inGutter {
                return self
            }
        }
        let keyGridMinY = hitTestGrid?.keyGridMinY ?? bounds.maxY
        // Resolve touches across the entire toolbar strip (0 ..< keyGridMinY) to the nearest
        // visible toolbar control so top/bottom seams, outer margins, and inter-button gaps
        // never drop taps or let one control steal touches from a neighbor.
        if (direct === self || direct == nil), point.y < keyGridMinY,
           let target = resolveToolbarHit(at: point) {
            return target
        }
        // Beside a docked digit pad there is nothing to reach for.
        if let layout = lastLayout, layout.isPad,
           point.x < layout.padFrame.minX - 16 || point.x > layout.padFrame.maxX + 16 {
            return self
        }
        guard let grid = hitTestGrid else { return direct ?? self }

        let gridButtons = grid.gridButtons
        let bottomRowMaxY = grid.bottomRowMaxY
        let spaces = grid.spaces
        let leftClusterMaxX = grid.leftClusterMaxX
        let rightClusterMinX = grid.rightClusterMinX

        // 1. Padding below the bottom row: space bars own the area beneath them (and the gap between them),
        //    with generous side forgiveness; other bottom-row keys catch touches directly below them.
        if point.y >= bottomRowMaxY - 2 {
            if let space = nearestSpace(for: point.x, spaces: spaces, outerMargin: 16) {
                return space
            }
            if let nearest = grid.bottomRowButtons.min(by: {
                Self.horizontalDistance(from: point.x, to: $0.frame) < Self.horizontalDistance(from: point.x, to: $1.frame)
            }) {
                return nearest
            }
        }

        // 2. Empty split gap between the two space bars on the bottom row.
        //    Restrict to the Space row (or well clear of staggered V keys) so near-misses beside V still hit V.
        if (direct === self || direct == nil),
           spaces.count == 2,
           point.x > spaces[0].frame.maxX && point.x < spaces[1].frame.minX,
           (point.y >= spaces[0].frame.minY
                || (point.y >= spaces[0].frame.minY - 6
                    && point.x > leftClusterMaxX + 12 && point.x < rightClusterMinX - 12)) {
            let dLeft = point.x - spaces[0].frame.maxX
            let dRight = spaces[1].frame.minX - point.x
            return dLeft <= dRight ? spaces[0] : spaces[1]
        }

        // Keep empty toolbar area above the first key row inert.
        if point.y < keyGridMinY - 6 {
            return direct ?? self
        }

        // 3. Never steal touches that land directly inside an action key's visual keycap.
        //    Touches in the asymmetric breathing gap outside Shift/Backspace caps still flow to disambiguation.
        if let button = direct as? KeyButton, Self.isProtectedActionKey(button.key),
           button.capFrameInSuperview.contains(point) {
            return button
        }

        // 4. Outer horizontal dead zones (left of A/Q/1/Shift/?123 and right of L/P/0/Backspace/Enter).
        var leftmostExact: KeyButton?
        var rightmostExact: KeyButton?
        var leftmostNear: KeyButton?
        var rightmostNear: KeyButton?
        for button in gridButtons {
            let frame = button.frame
            if point.y >= frame.minY && point.y <= frame.maxY {
                if leftmostExact == nil || frame.minX < leftmostExact!.frame.minX { leftmostExact = button }
                if rightmostExact == nil || frame.maxX > rightmostExact!.frame.maxX { rightmostExact = button }
            } else if leftmostExact == nil && point.y >= frame.minY - 6 && point.y <= frame.maxY + 6 {
                if leftmostNear == nil || frame.minX < leftmostNear!.frame.minX { leftmostNear = button }
                if rightmostNear == nil || frame.maxX > rightmostNear!.frame.maxX { rightmostNear = button }
            }
        }
        if let leftmost = leftmostExact ?? leftmostNear, point.x < leftmost.frame.minX {
            return leftmost
        }
        if let rightmost = rightmostExact ?? rightmostNear, point.x > rightmost.frame.maxX {
            return rightmost
        }

        let pitch = keyMap?.pitch ?? keyPitch
        let rowHeight = keyMap?.rowHeight ?? keyRowHeight

        // 5. Inner split-gap forgiveness (and any empty seam inside the key grid):
        //    cover each thumb cluster's full bounding box plus inner edge reach while keeping the fold center neutral.
        if direct === self || direct == nil {
            if spaces.count == 2 {
                let clusterGap = max(0, rightClusterMinX - leftClusterMaxX)
                let foldNeutralHalfWidth = min(40, max(16, clusterGap * 0.25))
                if abs(point.x - bounds.midX) < foldNeutralHalfWidth {
                    return self
                }
                let reachX = max(26, pitch * 0.65)
                let reachY = max(12, rowHeight * 0.45)
                var candidates = [KeyButton]()
                candidates.reserveCapacity(8)
                for button in gridButtons {
                    let frame = button.frame
                    if Self.horizontalDistance(from: point.x, to: frame) <= reachX
                        && Self.verticalDistance(from: point.y, to: frame) <= reachY {
                        candidates.append(button)
                    }
                }
                if candidates.isEmpty, point.x <= leftClusterMaxX || point.x >= rightClusterMinX {
                    let useLeft = point.x <= leftClusterMaxX
                    let midX = bounds.midX
                    for button in gridButtons where useLeft ? button.frame.midX < midX : button.frame.midX > midX {
                        candidates.append(button)
                    }
                }
                if candidates.isEmpty {
                    return self
                }
                return disambiguateKey(at: point, candidates: candidates, pitch: pitch, rowHeight: rowHeight) ?? self
            } else {
                var candidates = [KeyButton]()
                candidates.reserveCapacity(8)
                for button in gridButtons {
                    let frame = button.frame
                    if Self.horizontalDistance(from: point.x, to: frame) <= pitch
                        && Self.verticalDistance(from: point.y, to: frame) <= rowHeight {
                        candidates.append(button)
                    }
                }
                return disambiguateKey(at: point, candidates: candidates.isEmpty ? gridButtons : candidates,
                                       pitch: pitch, rowHeight: rowHeight) ?? self
            }
        }

        // 6. Central core of any directly hit key stays locked to that key so deliberate taps always register.
        var cachedContext: WordContext??
        if let button = direct as? KeyButton {
            let cap = button.capFrameInSuperview
            if button.key == .space {
                if cap.insetBy(dx: 6, dy: 5).contains(point) { return button }
            } else if button.key.isNumber && gridState.layer == .letters {
                let context = emojiSearch == nil ? wordContext : nil
                cachedContext = .some(context)
                let prefix = currentSwipe == nil ? (context?.prefix.lowercased() ?? "") : ""
                let isMidWordLetters = !prefix.isEmpty && prefix.allSatisfy(\.isLetter)
                if isMidWordLetters {
                    // Mid-word: upper 62% center still hits the digit deliberately; lower edge clips disambiguate.
                    if point.y < button.frame.minY + button.frame.height * 0.62
                        && abs(point.x - cap.midX) <= cap.width * 0.30 {
                        return button
                    }
                } else if abs(point.x - cap.midX) <= cap.width * 0.28 && abs(point.y - cap.midY) <= cap.height * 0.28 {
                    return button
                }
            } else if abs(point.x - cap.midX) <= cap.width * 0.28 && abs(point.y - cap.midY) <= cap.height * 0.28 {
                return button
            }
        }

        // 7. Edge / border disambiguation using distance to visual keycaps plus next-key language probabilities.
        let maxDX = pitch * 0.75
        let maxDY = rowHeight * 0.75
        var nearby = [KeyButton]()
        nearby.reserveCapacity(8)
        for button in gridButtons {
            let frame = button.frame
            if Self.horizontalDistance(from: point.x, to: frame) <= maxDX
                && Self.verticalDistance(from: point.y, to: frame) <= maxDY {
                nearby.append(button)
            }
        }
        return disambiguateKey(at: point, candidates: nearby, pitch: pitch, rowHeight: rowHeight,
                               cachedContext: cachedContext) ?? direct ?? self
    }

    private func resolveToolbarHit(at point: CGPoint) -> UIView? {
        var targets = [(view: UIView, frame: CGRect)]()
        for button in toolbarButtons where !button.isHidden {
            targets.append((button, button.frame))
        }
        for button in buttons where !button.isHidden && button.frame.minY < 16 {
            targets.append((button.preferredToolbarHitTarget, button.frame))
        }
        if !suggestions.isHidden {
            for button in suggestions.visibleButtons {
                let frameInSelf = convert(button.bounds, from: button)
                if !frameInSelf.isEmpty {
                    targets.append((button, frameInSelf))
                }
            }
        }
        guard !targets.isEmpty else { return nil }
        if let leftmost = targets.min(by: { $0.frame.minX < $1.frame.minX }),
           point.x < leftmost.frame.minX {
            return leftmost.view
        }
        if let rightmost = targets.max(by: { $0.frame.maxX < $1.frame.maxX }),
           point.x > rightmost.frame.maxX {
            return rightmost.view
        }
        let reach: CGFloat = 18
        let candidates = targets.filter { Self.horizontalDistance(from: point.x, to: $0.frame) <= reach }
        return candidates.min { lhs, rhs in
            let dL = Self.horizontalDistance(from: point.x, to: lhs.frame)
            let dR = Self.horizontalDistance(from: point.x, to: rhs.frame)
            if abs(dL - dR) > 0.001 { return dL < dR }
            return abs(point.x - lhs.frame.midX) < abs(point.x - rhs.frame.midX)
        }?.view
    }

    private func nearestSpace(for x: CGFloat, spaces: [KeyButton], outerMargin: CGFloat) -> KeyButton? {
        if spaces.count == 2 {
            let left = spaces[0], right = spaces[1]
            guard x >= left.frame.minX - outerMargin && x <= right.frame.maxX + outerMargin else { return nil }
            let distLeft = Self.horizontalDistance(from: x, to: left.frame)
            let distRight = Self.horizontalDistance(from: x, to: right.frame)
            return distLeft <= distRight ? left : right
        } else if let space = spaces.first,
                  x >= space.frame.minX - outerMargin && x <= space.frame.maxX + outerMargin {
            return space
        }
        return nil
    }

    private func disambiguateKey(at point: CGPoint, candidates: [KeyButton],
                                 pitch: CGFloat, rowHeight: CGFloat,
                                 cachedContext: WordContext?? = nil) -> KeyButton? {
        guard !candidates.isEmpty else { return nil }
        let context = emojiSearch == nil ? (cachedContext ?? wordContext) : nil
        let allowLanguageBias = gridState.layer == .letters
            && preferences.autoCorrect
            && host?.allowsCorrection != false
            && (host == nil || context != nil)
        let activeLanguage = preferences.activeLanguage
        let prefix = currentSwipe == nil ? activeLanguage.lowercased(context?.prefix ?? "") : ""
        let surrounding = allowLanguageBias
            ? (currentSwipe == nil
                ? context?.surrounding
                : SurroundingContext.extract(before: host?.beforeCursor, after: host?.afterCursor, language: activeLanguage))
            : nil
        // Keep hit-testing geometric while the language tables load.
        let prediction = allowLanguageBias && SwipeLexicon.isLoaded && ContextLanguageModel.isSharedLoaded
            ? SwipeLexicon.shared(for: activeLanguage).nextKeyPrediction(
                for: prefix, in: surrounding, contextModel: ContextLanguageModel.shared(for: activeLanguage)
            )
            : nil
        let isMidWordLetters = !prefix.isEmpty && prefix.allSatisfy(\.isLetter)
        let isNumberSequence = prefix.last?.isNumber == true
        let letterMaxBonus = prefix.isEmpty ? 0.10 : 0.28

        var bestButton: KeyButton?
        var bestScore = Double.infinity

        let standardHalfCap = max(12, (pitch - 2 * KeyButton.horizontalInset(forPitch: pitch)) / 2)
        for button in candidates {
            let cap = button.capFrameInSuperview
            // Measure horizontal offset against a horizontal core segment so wide Space bars stay
            // responsive near both ends, and wider action keys (Shift/Delete) split adjacent breathing
            // gaps symmetrically by distance to their visual cap edges.
            let targetX: CGFloat
            if button.key == .space && cap.width > cap.height * 1.4 {
                let pad = min(6, cap.width * 0.15)
                targetX = min(max(point.x, cap.minX + pad), cap.maxX - pad)
            } else if cap.width > standardHalfCap * 2 + 1 {
                targetX = min(max(point.x, cap.minX + standardHalfCap), cap.maxX - standardHalfCap)
            } else {
                targetX = cap.midX
            }
            let dx = Double(point.x - targetX) / Double(pitch)
            let dy = Double(point.y - cap.midY) / Double(rowHeight)
            let spatialCost = dx * dx + dy * dy

            var adjustment = 0.0
            if let prediction {
                switch button.key {
                case .text(let value) where button.key.isLetter(in: activeLanguage):
                    if let ch = activeLanguage.lowercased(value).first {
                        let p = prediction.probability(for: ch)
                        adjustment = -Self.logBonus(p, maxBonus: letterMaxBonus)
                    }
                case .text where button.key.isNumber:
                    if isMidWordLetters {
                        adjustment = 0.16
                    } else if isNumberSequence {
                        adjustment = -0.14
                    }
                case .text(let value) where value == "," || value == ".":
                    if prediction.endOfWordProbability > 0 {
                        adjustment = -0.10
                    } else if isMidWordLetters {
                        adjustment = 0.08
                    }
                case .space:
                    if prefix.isEmpty {
                        adjustment = -0.05
                    } else if prediction.endOfWordProbability > 0 {
                        adjustment = -Self.logBonus(prediction.endOfWordProbability, maxBonus: 0.24)
                    } else {
                        adjustment = 0.04
                    }
                case .shift:
                    if !prefix.isEmpty {
                        adjustment = 0.14
                    }
                default:
                    break
                }
            }

            let score = spatialCost + adjustment
            if score < bestScore {
                bestScore = score
                bestButton = button
            }
        }
        return bestButton
    }

    private static func logBonus(_ probability: Double, maxBonus: Double) -> Double {
        let floor = 0.0005
        guard probability > floor else { return 0 }
        let normalized = min(1.0, max(0.0, log10(probability / floor) / log10(1.0 / floor)))
        return maxBonus * normalized
    }

    private static func isProtectedActionKey(_ key: Key) -> Bool {
        switch key {
        case .shift, .backspace, .enter, .globe, .symbols, .letters, .more, .paste, .voice:
            return true
        case .text, .space:
            return false
        }
    }

    private static func horizontalDistance(from x: CGFloat, to rect: CGRect) -> CGFloat {
        if x < rect.minX { return rect.minX - x }
        if x > rect.maxX { return x - rect.maxX }
        return 0
    }

    private static func verticalDistance(from y: CGFloat, to rect: CGRect) -> CGFloat {
        if y < rect.minY { return rect.minY - y }
        if y > rect.maxY { return y - rect.maxY }
        return 0
    }

    nonisolated static func isShortRolledTap(_ points: [CGPoint], pitch: CGFloat) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        var travel: CGFloat = 0
        for i in 1..<points.count {
            travel += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
        }
        let span = hypot(last.x - first.x, last.y - first.y)
        return travel < max(pitch * 1.0, 42) && span < max(pitch * 0.85, 34)
    }

    private var allowsOneHandedSwipe: Bool {
        bounds.width >= 300 && (panel == nil || (panel is EmojiPanel && emojiSearch == nil))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === pinchRecognizer {
            return bounds.width >= 640 && panel == nil && gridState.layer != .pad
        }
        guard gestureRecognizer === toolbarSwipeRecognizer else { return true }
        guard allowsOneHandedSwipe else { return false }
        let point = touch.location(in: self)
        let layout = lastLayout ?? makeLayout()
        if layout.activeOneHanded != .off, layout.oneHandedGutterFrame.contains(point) {
            return true
        }
        let maxY: CGFloat
        if panel is EmojiPanel {
            maxY = 48
        } else if layout.numberRow && gridState.layer == .letters {
            // Extend slightly into the top lip of the number row (where horizontal drags
            // never swipe-type) so real-app toolbar swipes below the host compose bar catch reliably.
            maxY = layout.keyGridTop + 10
        } else {
            maxY = layout.keyGridTop
        }
        return point.y <= maxY
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === toolbarSwipeRecognizer {
            return otherGestureRecognizer !== pinchRecognizer
        }
        if gestureRecognizer === pinchRecognizer {
            return otherGestureRecognizer !== toolbarSwipeRecognizer
        }
        return false
    }

    @objc private func toolbarSwipeRecognized(_ recognizer: ToolbarSwipeGestureRecognizer) {
        handleToolbarSwipe(state: recognizer.state, direction: recognizer.direction)
    }

    @discardableResult
    func handleToolbarSwipe(state: UIGestureRecognizer.State, direction: Int) -> Bool {
        switch state {
        case .began:
            toolbarSwipeHandled = true
            return shiftOneHanded(direction: direction)
        case .ended:
            let shifted = !toolbarSwipeHandled ? shiftOneHanded(direction: direction) : false
            toolbarSwipeHandled = false
            return shifted
        case .cancelled, .failed:
            toolbarSwipeHandled = false
            return false
        default:
            return false
        }
    }

    @discardableResult
    func shiftOneHanded(direction: Int) -> Bool {
        guard allowsOneHandedSwipe else { return false }
        let target = preferences.oneHanded.shifted(by: direction)
        guard target != preferences.oneHanded else { return false }
        setOneHanded(target, animated: true)
        return true
    }

    func setOneHanded(_ mode: KeyboardPreferences.OneHanded, animated: Bool = false) {
        guard mode != preferences.oneHanded else { return }
        let previous = lastLayout
        preferences.oneHanded = mode
        if persistsPreferences {
            preferences.save(syncShared: true)
        }
        cancelGapSwipe()
        buttons.forEach { $0.cancelAllTracking() }
        let nextLayout = makeLayout()
        let canAnimate = animated
            && !UIAccessibility.isReduceMotionEnabled
            && window != nil
            && UIView.areAnimationsEnabled
            && previous?.split == nextLayout.split
            && previous?.atEdges == nextLayout.atEdges
            && previous?.usesToolbarTools == nextLayout.usesToolbarTools
        if !canAnimate {
            lastLayout = nil
        }
        setNeedsLayout()
        if canAnimate {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                usingSpringWithDamping: 0.9,
                initialSpringVelocity: 0.2,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.layoutIfNeeded()
            }
        }
        keyFeedback()
        let announcement: String
        switch mode {
        case .left: announcement = "Left-handed keyboard"
        case .off: announcement = "Full-width keyboard"
        case .right: announcement = "Right-handed keyboard"
        }
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    private var hasActiveSwipeBlockingPinch: Bool {
        let minSwipeTravel = max(32, keyPitch * 0.60)
        return activeSwipeStrokes.values.contains { stroke in
            if let touch = stroke.touch, touch.phase == .ended || touch.phase == .cancelled {
                return false
            }
            guard let first = stroke.points.first else { return false }
            return stroke.points.dropFirst().contains {
                hypot($0.x - first.x, $0.y - first.y) >= minSwipeTravel
            }
        }
    }

    func cancelActiveTouches() {
        resetStrokes()
        buttons.forEach { $0.cancelAllTracking() }
        toolbarButtons.forEach { $0.cancelTracking(with: nil) }
        oneHandedButtons.forEach { $0.cancelTracking(with: nil) }
        suggestions.cancelActiveTracking()
    }

    @objc private func pinchRecognized(_ recognizer: SplitPinchGestureRecognizer) {
        handleSplitPinch(
            state: recognizer.state,
            scale: recognizer.scale,
            distanceDelta: recognizer.distanceDelta
        )
    }

    @discardableResult
    func handleSplitPinch(state: UIGestureRecognizer.State, scale: CGFloat, distanceDelta: CGFloat) -> Bool {
        switch state {
        case .began:
            guard !pinchHandled else { return false }
            if applyPinch(scale: scale, distanceDelta: distanceDelta) {
                pinchHandled = true
                cancelActiveTouches()
                return true
            }
            return false
        case .ended:
            let applied = !pinchHandled ? applyPinch(scale: scale, distanceDelta: distanceDelta) : false
            if applied {
                cancelActiveTouches()
            }
            pinchHandled = false
            return applied
        case .cancelled, .failed:
            pinchHandled = false
            return false
        default:
            return false
        }
    }

    @discardableResult
    func handlePinch(state: UIGestureRecognizer.State, scale: CGFloat, span: CGFloat, touchCount: Int) -> Bool {
        guard bounds.width >= 640, panel == nil else { return false }
        switch state {
        case .began:
            pinchHandled = false
            pinchBlockedByActiveSwipe = hasActiveSwipeBlockingPinch
            pinchStartDistance = span
            return false
        case .changed:
            guard !pinchHandled, !pinchBlockedByActiveSwipe, touchCount >= 2 else { return false }
            let delta = span - pinchStartDistance
            if applyPinch(scale: scale, distanceDelta: delta) {
                pinchHandled = true
                cancelActiveTouches()
                return true
            }
            return false
        case .ended:
            let applied: Bool
            if !pinchHandled, !pinchBlockedByActiveSwipe, touchCount >= 2 {
                applied = applyPinch(scale: scale, distanceDelta: span - pinchStartDistance)
                if applied { cancelActiveTouches() }
            } else {
                applied = false
            }
            pinchHandled = false
            pinchBlockedByActiveSwipe = false
            return applied
        default:
            pinchHandled = false
            pinchBlockedByActiveSwipe = false
            return false
        }
    }

    func canApplyPinch(scale: CGFloat, distanceDelta: CGFloat) -> Bool {
        guard bounds.width >= 640, panel == nil else { return false }
        if preferences.oneHanded != .off {
            return Self.qualifiesSpread(scale: scale, distanceDelta: distanceDelta)
        }
        if preferences.split {
            return Self.qualifiesPinchIn(scale: scale, distanceDelta: distanceDelta)
        }
        return Self.qualifiesSpread(scale: scale, distanceDelta: distanceDelta)
    }

    private static func qualifiesPinchIn(scale: CGFloat, distanceDelta: CGFloat) -> Bool {
        (scale <= 0.85 && distanceDelta <= -42) || distanceDelta <= -52
    }

    private static func qualifiesSpread(scale: CGFloat, distanceDelta: CGFloat) -> Bool {
        (scale >= 1.18 && distanceDelta >= 42) || distanceDelta >= 52
    }

    @discardableResult
    func applyPinch(scale: CGFloat, distanceDelta: CGFloat) -> Bool {
        guard bounds.width >= 640, panel == nil else { return false }
        if preferences.oneHanded != .off {
            guard Self.qualifiesSpread(scale: scale, distanceDelta: distanceDelta) else { return false }
            preferences.oneHanded = .off
            preferences.split = true
            if persistsPreferences {
                preferences.save(syncShared: true)
            }
            lastLayout = nil
            setNeedsLayout()
            keyFeedback()
            UIAccessibility.post(notification: .announcement, argument: "Full-width keyboard")
            return true
        }
        let targetSplit: Bool?
        if preferences.split && Self.qualifiesPinchIn(scale: scale, distanceDelta: distanceDelta) {
            targetSplit = false
        } else if !preferences.split && Self.qualifiesSpread(scale: scale, distanceDelta: distanceDelta) {
            targetSplit = true
        } else {
            targetSplit = nil
        }
        guard let targetSplit else { return false }
        preferences.split = targetSplit
        if persistsPreferences {
            preferences.save(syncShared: true)
        }
        lastLayout = nil
        setNeedsLayout()
        keyFeedback()
        UIAccessibility.post(
            notification: .announcement,
            argument: targetSplit ? "Split keyboard" : "Merged keyboard"
        )
        return true
    }

    func reloadPreferences() {
        reloadStoresAndPreferences()
        if currentSwipe == nil, dictationInsertion == nil {
            refreshSuggestions()
        }
    }

    private func reloadStoresAndPreferences() {
        userDictionary.reload()
        if hasProAccess {
            themeStore.reload()
        }
        overrideStore.reload()
        let latest = loadPreferences()
        let latestAppearance = resolvedAppearance(for: latest)
        if latest != preferences {
            let languageChanged = latest.activeLanguage != preferences.activeLanguage
            preferences = latest
            if languageChanged {
                applyActiveLanguage(latest.activeLanguage)
            }
            impact = nil
            applyTheme()
            lastLayout = nil
            setNeedsLayout()
            host?.applyKeyboardSize(preferences)
            refreshKeys()
        } else if latestAppearance != currentAppearance {
            applyTheme()
        } else if let settings = panel as? KeyboardSettings {
            settings.refreshOverrides()
        }
    }

    func reloadUserDictionary() {
        userDictionary.reload()
        if currentSwipe == nil, dictationInsertion == nil {
            refreshSuggestions()
        }
    }

    func startEditing() {
        phraseRun = nil
        dismissPanel()
        // Let sync refresh suggestions once the new field and cursor are known.
        reloadStoresAndPreferences()
        prepareHaptics()
        resetStrokes()
        pinchHandled = false
        pinchBlockedByActiveSwipe = false
        buttons.forEach { $0.cancelAllTracking() }
        toolbarButtons.forEach { $0.cancelTracking(with: nil) }
        oneHandedButtons.forEach { $0.cancelTracking(with: nil) }
        suggestions.cancelActiveTracking()
        lastSwipeCommittedAt = -.infinity
        tapsSinceLastSwipe = 0
        if buttons.isEmpty { lastLayout = nil }
        autoSpaceContext = nil
        swipeInsertion = nil
        dictationInsertion = nil
        promptPreset = .auto
        pendingRewrite = nil
        lastSyncedDocumentID = host?.documentIdentifier
        fieldDocumentID = lastSyncedDocumentID
        clearTapTrace()
        state = TypingState()
        state.language = preferences.activeLanguage
        completionRun = nil
        typedRun = nil
        correction = nil
        keepSpellingContext = nil
        setNeedsLayout()
        suggestions.clearHint()
        refreshPasteButton(force: true)
        if host == nil {
            suggestions.update(nil)
        } else {
            sync(cursorMoved: true)
        }
        refreshKeys()
    }

    // A host can attribute a notification only while it applies our edit.
    // Never carry an unused callback allowance into the next cursor move.
    func selectionDidChange(duringKeyboardEdit: Bool) {
        if !duringKeyboardEdit { cursorDidMove() }
    }

    func cursorDidMove() {
        phraseRun = nil
        typedRun = nil
        clearTapTrace()
        sync(cursorMoved: true)
    }

    func sync(cursorMoved: Bool = false) {
        guard let host else { return }
        if dictationPanel != nil, dictationDocumentID != host.documentIdentifier {
            pendingRewrite = nil
            cancelDictation()
        }
        // Field traits can change without the host assigning a new document ID.
        let field = FieldLayout(keyboardType: host.keyboardType, contentType: host.contentType)
        let document = host.documentIdentifier
        let changedDocument = document != nil && fieldDocumentID != nil && document != fieldDocumentID
        fieldDocumentID = document ?? fieldDocumentID
        let changedField = state.field != field
        if changedField || (field.keepsLayer && changedDocument) {
            state.enterField(field)
            setNeedsLayout()
        }
        if changedField || changedDocument { loadEmailContacts(for: field) }
        if lastSyncedDocumentID != host.documentIdentifier {
            lastSyncedDocumentID = host.documentIdentifier
            promptPreset = .auto
            pendingRewrite = nil
            dictationInsertion = nil
        }
        if panel is EmojiPanel, toolDocumentID != host.documentIdentifier { dismissPanel() }
        if panel is ClipboardPanel,
           toolDocumentID != host.documentIdentifier || clipboardPanelAllowed != allowsClipboardHistory {
            dismissPanel()
        }
        if cursorMoved || buttons.contains(where: { $0.key == .paste && $0.allowsPaste != allowsPaste }) {
            refreshPasteButton(force: false)
        }
        validateTypedRun(in: host)
        if let run = phraseRun, !canLearn(in: host) ||
            !run.matches(before: host.beforeCursor, document: host.documentIdentifier, generation: phraseLearning.generation) {
            phraseRun = nil
        }
        let previous = state.shift
        if cursorMoved {
            completionRun = nil
            state.movedCursor()
            autoSpaceContext = nil
            let sameEditLocation = !host.hasSelection
                && tapTraceContext.map {
                    String((host.beforeCursor ?? "").suffix(40)) == $0.before
                        && String((host.afterCursor ?? "").prefix(20)) == $0.after
                } == true
            if !sameEditLocation {
                clearTapTrace()
            }
        }
        state.updateCapitalization(before: host.beforeCursor, style: capitalization(in: host))
        if previous != state.shift || host.returnType != lastReturnType { refreshKeys() }
        if let correction, host.hasSelection || host.beforeCursor?.hasSuffix(correction.context) != true ||
            (host.afterCursor ?? "").prefix(20) != correction.following {
            self.correction = nil
        }
        if !keepSpelling { keepSpellingContext = nil }
        if let dictationInsertion, host.hasSelection || host.beforeCursor?.hasSuffix(dictationInsertion.context) != true ||
            (host.afterCursor ?? "").prefix(20) != dictationInsertion.following {
            self.dictationInsertion = nil
        }
        if currentSwipe == nil && dictationInsertion == nil {
            swipeInsertion = nil
            refreshSuggestions()
        } else if !host.allowsCorrection && dictationInsertion == nil {
            refreshSuggestions()
        }
    }

    private func refreshSuggestions() {
        if state.field == .email {
            showEmailSuggestions()
            return
        }
        let context = wordContext
        suggestions.update(context, autoCorrect: canAutoCorrect,
                           tapPoints: activeTapPoints(for: context), keyMap: keyMap)
    }

    /// Reads Contacts each time an email field opens, so edits and revoked permission apply,
    /// and forgets the addresses once the field closes.
    private func loadEmailContacts(for field: FieldLayout) {
        emailContactsTask?.cancel()
        emailContactsTask = nil
        guard field == .email, let host, host.isPreview || host.hasFullAccess else {
            emailSuggester = EmailSuggester()
            return
        }
        emailContactsTask = Task { [weak self, emailContacts] in
            let suggester = EmailSuggester(contacts: await emailContacts())
            guard !Task.isCancelled, let self, self.state.field == .email else { return }
            self.emailSuggester = suggester
            if self.dictationInsertion == nil { self.refreshSuggestions() }
        }
    }

    private func showEmailSuggestions() {
        let document = host?.documentIdentifier
        let before = host?.beforeCursor
        let after = host?.afterCursor
        let typed = EmailSuggester.typed(before: before)
        // Only complete at the end of an address, never inside one.
        let atEnd = after?.first.map { $0.isWhitespace || ",;>".contains($0) } ?? true
        let matches = host?.hasSelection == false && atEnd && host?.isSensitiveField == false
            ? emailSuggester.suggestions(for: typed) : []
        suggestions.showEmails(matches) { [weak self] suggestion in
            // A held touch keeps this action after focus or the cursor moves elsewhere.
            guard let self, let host = self.host, !host.hasSelection, !host.isSensitiveField,
                  host.documentIdentifier == document, host.beforeCursor == before, host.afterCursor == after,
                  FieldLayout(keyboardType: host.keyboardType, contentType: host.contentType) == .email else { return }
            self.keyFeedback()
            self.swipeInsertion = nil
            self.replaceTypedText(typed.count, with: suggestion.address, in: host)
            self.sync(cursorMoved: true)
        }
    }

    private func capitalization(in host: KeyboardHost) -> UITextAutocapitalizationType {
        // Apps often leave the default sentence style on address fields.
        preferences.autoCapitalize && !state.field.isAddress ? host.capitalization : .none
    }

    private func validateTypedRun(in host: KeyboardHost) {
        guard let run = typedRun else { return }
        if host.hasSelection || !host.allowsCorrection || host.afterCursor?.isEmpty == false ||
            !run.matches(before: host.beforeCursor, document: host.documentIdentifier) {
            typedRun = nil
        }
    }

    private func clearTapTrace() {
        tapTrace.removeAll()
        tapTraceContext = nil
    }

    private func activeTapPoints(for context: WordContext?) -> [CGPoint]? {
        guard let context else { return nil }
        let prefix = context.language.lowercased(context.prefix)
        guard !prefix.isEmpty,
              tapTrace.count == prefix.count,
              zip(tapTrace, prefix).allSatisfy({ $0.character == $1 }) else { return nil }
        return tapTrace.map(\.point)
    }

    private var currentSwipe: SwipeInsertion? {
        guard let host, let swipeInsertion,
              swipeInsertion.matches(before: host.beforeCursor, after: host.afterCursor,
                                     selected: host.hasSelection) else { return nil }
        return swipeInsertion
    }

    private static func supportsRescueSwipe(_ key: Key) -> Bool {
        switch key {
        case .shift, .backspace, .space, .symbols, .enter:
            return true
        case .text(let value):
            // The keys beside Space, including the ones address and social fields put there.
            return [",", ".", "@", "/"].contains(value)
        case .globe, .more, .letters, .paste, .voice:
            return false
        }
    }

    private var isRecentSwipe: Bool {
        isFastSwipeFlowActive()
    }

    func isFastSwipeFlowActive(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        time - lastSwipeCommittedAt < 2.5
    }

    func canBeginRescueStroke(on button: KeyButton, at origin: CGPoint) -> Bool {
        guard gridState.layer == .letters, preferences.swipe, gridVisible else { return false }
        let cap = button.capFrameInSuperview
        switch button.key {
        case .backspace:
            return !cap.contains(origin) && isNearLetterKeys(origin)
        case .space:
            return origin.y <= cap.minY + max(8, cap.height * 0.50)
        case .shift, .symbols, .enter, .text:
            let innerCap = cap.insetBy(dx: min(14, cap.width * 0.35), dy: min(14, cap.height * 0.35))
            return !innerCap.contains(origin) && isNearLetterKeys(origin)
        default:
            return false
        }
    }

    private func isNearLetterKeys(_ point: CGPoint) -> Bool {
        let reach = max(28, keyPitch * 0.55)
        let activeLanguage = preferences.activeLanguage
        return buttons.contains { button in
            guard !button.isHidden, button.key.isLetter(in: activeLanguage) else { return false }
            return Self.horizontalDistance(from: point.x, to: button.frame) <= reach
                && Self.verticalDistance(from: point.y, to: button.frame) <= reach
        }
    }

    private func letterKey(containing point: CGPoint) -> String? {
        let activeLanguage = preferences.activeLanguage
        for button in buttons where !button.isHidden && button.key.isLetter(in: activeLanguage) {
            if button.frame.contains(point), case .text(let label) = button.key {
                return label
            }
        }
        return nil
    }

    func strokeEnteredLetters(_ points: [CGPoint]) -> Bool {
        guard points.count >= 2 else { return false }
        for index in 1..<points.count {
            let current = points[index]
            if letterKey(containing: current) != nil { return true }
            let previous = points[index - 1]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            if letterKey(containing: mid) != nil { return true }
        }
        return false
    }

    private func hasEnteredOtherLetterKey(from start: CGPoint, to point: CGPoint) -> Bool {
        guard let startLetter = letterKey(containing: start),
              let endLetter = letterKey(containing: point) else { return false }
        return endLetter != startLetter
    }

    func shouldPromoteCancelledPreviewSwipe(_ points: [CGPoint]) -> Bool {
        guard let first = points.first, points.count >= 2 else { return false }
        var maxTravel: CGFloat = 0
        var visitedLetters = Set<String>()
        if let startLetter = letterKey(containing: first) {
            visitedLetters.insert(startLetter)
        }
        for index in 1..<points.count {
            let current = points[index]
            maxTravel = max(maxTravel, hypot(current.x - first.x, current.y - first.y))
            if let letter = letterKey(containing: current) {
                visitedLetters.insert(letter)
            }
            let previous = points[index - 1]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            if let letter = letterKey(containing: mid) {
                visitedLetters.insert(letter)
            }
        }
        let pitch = keyMap?.pitch ?? keyPitch
        if visitedLetters.count >= 3 && maxTravel > max(48, pitch * 1.15) {
            return true
        }
        if visitedLetters.count >= 2 && maxTravel > max(68, pitch * 1.65),
           let last = points.last, isNearLetterKeys(last) {
            return true
        }
        return false
    }

    private func recordStrokeStart(for id: ObjectIdentifier) {
        strokeStartSequences[id] = nextStrokeSequence
        nextStrokeSequence += 1
    }

    private func consumeStrokeSequence(for id: ObjectIdentifier) -> Int {
        if let seq = strokeStartSequences.removeValue(forKey: id) { return seq }
        let seq = nextStrokeSequence
        nextStrokeSequence += 1
        return seq
    }

    private func resetStrokes() {
        activeGapStrokes.removeAll()
        strokeStartSequences.removeAll()
        activeSwipeStrokes.removeAll()
        pendingSwipeEndings.removeAll()
        trail.clear(animated: false)
    }

    private func beginContacts(_ touches: Set<UITouch>, on view: UIView?, event: UIEvent?) {
        dropLostTouches(began: touches, event: event)
        for touch in touches {
            contacts[ObjectIdentifier(touch)] = Contact(touch: touch, owner: view, start: touch.timestamp,
                                                        order: nextContactOrder,
                                                        activity: TouchActivity(touch, in: self))
            nextContactOrder += 1
        }
    }

    /// iOS can drop a touch without ending or cancelling it. Its swipe would otherwise keep
    /// redrawing its trail and hold back later words until the key it began on was pressed again.
    private func dropLostTouches(began: Set<UITouch>, event: UIEvent?) {
        func activity(of touch: UITouch) -> TouchActivity? { contacts[ObjectIdentifier(touch)]?.activity }
        buttons.forEach { $0.pruneLostTouches(began: began, event: event, activity: activity) }
        let lost = activeGapStrokes.filter { _, gap in
            guard let touch = gap.touch else { return true }
            return KeyButton.isLostTouch(touch, activity: activity(of: touch), swiping: gap.swiping,
                                         began: began, event: event)
        }
        cancelGapStrokes(lost.keys)
        contacts = contacts.filter { _, contact in
            contact.touch.map { !KeyButton.isStaleTouch($0, in: event) } ?? false
        }
    }

    /// Sorts out the touches that UIKit sent to `view`, the oldest press first, so text keeps the order the
    /// fingers landed in. When a touch turns out to be a different finger, ends the old press and presses
    /// the key now under it. `handle` gets the touches that still belong to `view`.
    private func route(_ touches: Set<UITouch>, _ phase: UITouch.Phase, event: UIEvent?, from view: UIView,
                       handle: (UITouch) -> Void) {
        func landed(_ touch: UITouch) -> (TimeInterval, Int) {
            contacts[ObjectIdentifier(touch)].map { ($0.start, $0.order) } ?? (0, 0)
        }
        var waiting = touches
        while let touch = waiting.min(by: { landed($0) < landed($1) }) {
            let id = ObjectIdentifier(touch)
            // One event can hold several fingers' samples when the main thread was busy. Each landing
            // is a newer press, so touches that landed before it go first.
            if phase != .cancelled,
               let landing = contacts[id]?.activity.follow(touch, event: event, in: self, keyPitch: keyPitch) {
                press(landing, of: touch, event: event)
                continue
            }
            waiting.remove(touch)
            if let contact = contacts[id], contact.owner !== view {
                switch phase {
                case .ended: contact.owner?.touchesEnded([touch], with: event)
                case .cancelled: contact.owner?.touchesCancelled([touch], with: event)
                default: contact.owner?.touchesMoved([touch], with: event)
                }
            } else {
                handle(touch)
            }
            if phase == .ended || phase == .cancelled { contacts.removeValue(forKey: id) }
        }
    }

    private func press(_ landing: TouchActivity.Landing, of touch: UITouch, event: UIEvent?) {
        let id = ObjectIdentifier(touch)
        guard let old = contacts[id] else { return }
        (old.owner as? KeyButton)?.endLostTouch(touch, before: landing, event: event)
        cancelGapStrokes([id])
        contacts[id]?.owner = nil
        // Typing the old key can switch layers, so look for the new one afterwards. Globe and
        // toolbar buttons such as Dictate need a touch of their own.
        let target = hitTest(landing.sample.location(in: self), with: event)
        if let key = target as? KeyButton, !key.inToolbar, key.key != .globe {
            key.pressLanding(landing.sample, of: touch, event: event)
        } else if target === self {
            beginContacts([touch], on: self, event: event)
            beginGapStroke(touch, at: landing.sample)
        }
        // Follow the new finger from where it landed, so the rest of this event still counts.
        contacts[id]?.activity = old.activity
        contacts[id]?.start = landing.sample.timestamp
    }

    private func cancelGapSwipe() {
        cancelGapStrokes(activeGapStrokes.keys)
    }

    private func cancelGapStrokes(_ ids: some Sequence<ObjectIdentifier>) {
        var clearedAny = false
        for id in Array(ids) {
            guard let stroke = activeGapStrokes.removeValue(forKey: id) else { continue }
            strokeStartSequences.removeValue(forKey: id)
            guard stroke.swiping else { continue }
            activeSwipeStrokes.removeValue(forKey: id)
            clearedAny = true
        }
        if clearedAny {
            refreshTrail(animated: false)
            flushPendingSwipeEndingsIfReady()
        }
    }

    private func traceGapSwipe(_ touch: UITouch, id: ObjectIdentifier, event: UIEvent?) {
        guard var gap = activeGapStrokes[id], let start = gap.points.first else { return }
        let minSide = min(keyPitch, keyRowHeight)
        let swipeThreshold: CGFloat = isRecentSwipe
            ? max(6.5, min(8.5, minSide * 0.18))
            : max(8, min(10, minSide * 0.22))
        for sample in touch.keyboardSamples(in: event, since: gap.start) {
            let point = sample.location(in: self)
            if let last = gap.points.last, hypot(last.x - point.x, last.y - point.y) < 2 { continue }
            if gap.points.count >= 512 {
                gap.points = stride(from: 0, to: gap.points.count, by: 2).map { gap.points[$0] }
            }
            gap.points.append(point)
            let travel = hypot(start.x - point.x, start.y - point.y)
            if !gap.swiping, travel > swipeThreshold, strokeEnteredLetters(gap.points) {
                gap.swiping = true
            }
        }
        if !gap.swiping {
            let maxTravel = gap.points.dropFirst().reduce(CGFloat(0)) {
                max($0, hypot($1.x - start.x, $1.y - start.y))
            }
            if maxTravel > swipeThreshold, strokeEnteredLetters(gap.points) {
                gap.swiping = true
            }
        }
        activeGapStrokes[id] = gap
        if gap.swiping {
            activeSwipeStrokes[id] = ActiveSwipeStroke(points: gap.points, touch: touch, startSequence: gap.sequence)
            trail.draw(gap.points, for: id, over: self)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        beginContacts(touches, on: self, event: event)
        for touch in touches where touch.view === self {
            beginGapStroke(touch, at: touch)
        }
    }

    /// `landing` is the finger's first sample, which differs from `touch` when UIKit reused that touch.
    private func beginGapStroke(_ touch: UITouch, at landing: UITouch) {
        guard gridState.layer == .letters, preferences.swipe, gridVisible else { return }
        let gridButtons = buttons.filter { !$0.isHidden && $0.frame.minY >= 16 }
        guard let minY = gridButtons.map(\.frame.minY).min(),
              let maxY = gridButtons.map(\.frame.maxY).max() else { return }
        let origin = landing.location(in: self)
        guard origin.y >= minY - 6 && origin.y <= maxY else { return }
        if let layout = lastLayout, layout.activeOneHanded != .off {
            guard origin.x >= layout.contentFrame.minX - 16 && origin.x <= layout.contentFrame.maxX + 16 else { return }
        }
        let id = ObjectIdentifier(touch)
        let sequence = nextStrokeSequence
        nextStrokeSequence += 1
        strokeStartSequences[id] = sequence
        activeGapStrokes[id] = GapStroke(touch: touch, start: landing.timestamp,
                                         points: [origin], swiping: false, sequence: sequence)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        route(touches, .moved, event: event, from: self) { touch in
            let id = ObjectIdentifier(touch)
            if activeGapStrokes[id] != nil {
                traceGapSwipe(touch, id: id, event: event)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        route(touches, .ended, event: event, from: self) { touch in
            let id = ObjectIdentifier(touch)
            traceGapSwipe(touch, id: id, event: event)
            guard let gap = activeGapStrokes.removeValue(forKey: id) else { return }
            if gap.swiping {
                finishSwipe(source: id, points: gap.points, fallbackKey: nil, originFrame: nil)
            } else {
                strokeStartSequences.removeValue(forKey: id)
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        route(touches, .cancelled, event: event, from: self) { touch in
            let id = ObjectIdentifier(touch)
            strokeStartSequences.removeValue(forKey: id)
            if let gap = activeGapStrokes.removeValue(forKey: id), gap.swiping {
                activeSwipeStrokes.removeValue(forKey: id)
                refreshTrail(animated: false)
                flushPendingSwipeEndingsIfReady()
            }
        }
    }

    private func refreshTrail(animated: Bool) {
        if let (source, remaining) = activeSwipeStrokes.max(by: { $0.value.startSequence < $1.value.startSequence }) {
            trail.keepOnly(activeSwipeStrokes.keys)
            trail.draw(remaining.points, for: source, over: self)
        } else {
            trail.clear(animated: animated)
        }
    }

    private func isSwipeEligible(_ points: [CGPoint]) -> Bool {
        guard let first = points.first else { return false }
        if first.y < letterTop {
            // Require meaningful entry into the letter rows so horizontal number-row drags never swipe.
            return points.contains { $0.y >= letterTop + 2 }
        }
        return true
    }

    private func trimmedLeadingOffLetterPrefix(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3, let first = points.first else { return points }
        let pitch = keyMap?.pitch ?? keyPitch
        let closeMargin = pitch * 0.55
        let activeLanguage = preferences.activeLanguage
        func isNearAnyLetter(_ point: CGPoint) -> Bool {
            buttons.contains { button in
                guard !button.isHidden, button.key.isLetter(in: activeLanguage) else { return false }
                return Self.horizontalDistance(from: point.x, to: button.frame) <= closeMargin
                    && Self.verticalDistance(from: point.y, to: button.frame) <= closeMargin
            }
        }
        // Keep strokes that already started on or right beside a letter key untouched.
        if isNearAnyLetter(first) { return points }
        if let entryIndex = points.firstIndex(where: { letterKey(containing: $0) != nil }),
           entryIndex > 0, points.count - entryIndex >= 2 {
            return Array(points[entryIndex...])
        }
        return points
    }

    private func trackSwipe(_ event: KeyButton.Stroke, source: ObjectIdentifier) {
        switch event {
        case .drawing(let points, let touch):
            if isSwipeEligible(points) {
                let sequence = strokeStartSequences[source] ?? {
                    let s = nextStrokeSequence
                    nextStrokeSequence += 1
                    strokeStartSequences[source] = s
                    return s
                }()
                activeSwipeStrokes[source] = ActiveSwipeStroke(points: points, touch: touch, startSequence: sequence)
                trail.draw(points, for: source, over: self)
            }
        case .cancelled:
            activeSwipeStrokes.removeValue(forKey: source)
            strokeStartSequences.removeValue(forKey: source)
            refreshTrail(animated: false)
            flushPendingSwipeEndingsIfReady()
        case .ended(let points, let fallbackKey, let originFrame, _):
            finishSwipe(source: source, points: points, fallbackKey: fallbackKey, originFrame: originFrame)
        }
    }

    private func finishSwipe(source: ObjectIdentifier, points: [CGPoint], fallbackKey: Key?, originFrame: CGRect?) {
        let active = activeSwipeStrokes.removeValue(forKey: source)
        let sequence = active?.startSequence ?? consumeStrokeSequence(for: source)
        strokeStartSequences.removeValue(forKey: source)
        refreshTrail(animated: true)
        pendingSwipeEndings.append(PendingSwipeEnding(
            startSequence: sequence,
            points: points,
            fallbackKey: fallbackKey,
            originFrame: originFrame
        ))
        flushPendingSwipeEndingsIfReady()
    }

    private func flushPendingSwipeEndingsIfReady() {
        guard !pendingSwipeEndings.isEmpty else { return }
        // Wait synchronously if another active swipe lifted in the same UIEvent and its
        // callback has not yet fired, so simultaneous lift-offs across keys commit in start order.
        if activeSwipeStrokes.values.contains(where: { $0.touch?.phase == .ended }) {
            return
        }
        let endings = pendingSwipeEndings.sorted { $0.startSequence < $1.startSequence }
        pendingSwipeEndings.removeAll()
        for ending in endings {
            commitSwipeOrFallback(ending.points, fallbackKey: ending.fallbackKey, originFrame: ending.originFrame)
        }
    }

    private func commitSwipeOrFallback(_ points: [CGPoint], fallbackKey: Key?, originFrame: CGRect?) {
        if commitSwipe(points) { return }
        // Fall back to a tap on the starting key when a short near-key drift fails to decode,
        // unless the gesture ended in a cancel zone (toolbar/off-keyboard) or outside letters.
        guard gridState.layer == .letters, gridVisible,
              let fallbackKey, let first = points.first, let last = points.last,
              bounds.insetBy(dx: -36, dy: -24).contains(last),
              last.y >= toolbarBottom - 12 else { return }
        let pitch = keyMap?.pitch ?? keyPitch
        let maxDisplacement = points.reduce(CGFloat(0)) { max($0, hypot($1.x - first.x, $1.y - first.y)) }
        let originBounds = originFrame.map { $0.union(CGRect(origin: first, size: .zero)) }
        let withinOrigin = originBounds?.insetBy(dx: -14, dy: -20).contains(last) ?? true
        if (maxDisplacement <= max(pitch * 0.65, 22) && withinOrigin) || Self.isShortRolledTap(points, pitch: pitch) {
            press(fallbackKey, at: first)
        }
    }

    @discardableResult
    func commitSwipe(_ points: [CGPoint]) -> Bool {
        guard let host, let decoder, gridState.layer == .letters, gridVisible else { return false }
        guard let last = points.last,
              bounds.insetBy(dx: -36, dy: -24).contains(last),
              last.y >= toolbarBottom - 12,
              isSwipeEligible(points) else { return false }
        let decodePoints = trimmedLeadingOffLetterPrefix(points)
        let activeLanguage = preferences.activeLanguage
        let activeLexicon = SwipeLexicon.shared(for: activeLanguage)
        let activeContextModel = ContextLanguageModel.shared(for: activeLanguage)
        let activeExtraBuckets = userDictionary.swipeBuckets(for: activeLanguage)
        if let search = emojiSearch {
            let words = decoder.candidates(for: decodePoints, lexicon: activeLexicon,
                                           extraBuckets: activeExtraBuckets,
                                           contextModel: activeContextModel)
            guard search.insertSwipe(words) else { return false }
            refreshKeys()
            return true
        }
        let after = host.afterCursor
        // The space a swipe adds finishes the word typed before it, just like tapping Space.
        let addsSpace = !host.hasSelection && !state.field.isAddress
            && SwipeInsertion.needsSpace(after: host.beforeCursor, in: activeLanguage)
        let canFix = canAutoCorrect && currentSwipe == nil && !host.hasSelection && !state.field.isAddress
        var fix = addsSpace && canFix ? pendingCorrection(in: host) : nil
        func corrected() -> String? {
            fix.map { String((host.beforeCursor ?? "").dropLast($0.original.count)) + $0.replacement } ?? host.beforeCursor
        }
        var before = corrected()
        let surrounding = host.allowsCorrection
            ? SurroundingContext.extract(before: before, after: after, language: activeLanguage)
            : nil
        let words = decoder.candidates(for: decodePoints, lexicon: activeLexicon,
                                       extraBuckets: activeExtraBuckets,
                                       context: surrounding,
                                       contextModel: activeContextModel).map { word in
            if let saved = userDictionary.canonicalWord(for: word) {
                return saved
            }
            if activeLanguage == .english && preferences.autoCorrect && host.allowsCorrection {
                return suggestions.completions.capitalizedForm(for: word)
            }
            return word
        }
        var precedingFixes = [(original: String, replacement: String)?]()
        if canFix, fix == nil {
            precedingFixes = words.map { precedingCorrection(swiping: $0, in: host) }
            fix = precedingFixes.first ?? nil
            before = corrected()
        }
        var effective = state
        if addsSpace {
            effective.updateCapitalization(before: (before ?? "") + " ", style: capitalization(in: host))
        }
        // Correcting the last word can end it in an apostrophe. The space still goes after it.
        guard var result = SwipeInsertion(words: words, before: before, after: after,
                                          shift: effective.shift, selected: host.hasSelection,
                                          joinsWords: state.field.isAddress, addsSpace: addsSpace,
                                          language: activeLanguage) else { return false }
        let space = addsSpace ? " " : ""
        func record(_ fix: (original: String, replacement: String)?, before: String) -> WordCorrection? {
            fix.map {
                WordCorrection(original: $0.original, replacement: $0.replacement + space,
                               context: String((before + space).suffix(20)), following: String((after ?? "").prefix(20)))
            }
        }
        result.correction = record(fix, before: before ?? "")
        if let original = precedingFixes.lazy.compactMap({ $0?.original }).first {
            let base = (host.beforeCursor ?? "").dropLast(original.count)
            result.precedings = precedingFixes.map { fix in
                let text = fix?.replacement ?? original
                return SwipeInsertion.Preceding(text: text, prior: String((base + text).suffix(20)),
                                                correction: record(fix, before: base + text))
            }
        }
        lastSwipeCommittedAt = ProcessInfo.processInfo.systemUptime
        tapsSinceLastSwipe = 0
        swipeInsertion = nil
        correction = nil
        keepSpellingContext = nil
        replaceTypedText(fix?.original.count ?? 0, with: (fix?.replacement ?? "") + result.text, in: host)
        if result.addsSpaceAfter {
            host.apply(.insert(" "))
            host.moveCursor(by: -1)
        }
        sync(cursorMoved: true)
        showAlternatives(result)
        return true
    }

    private func showAlternatives(_ result: SwipeInsertion) {
        swipeInsertion = result
        guard host?.allowsCorrection == true else {
            refreshSuggestions()
            return
        }
        suggestions.showSwipe(result) { [weak self] index in
            guard let self, let host = self.host, var active = self.currentSwipe,
                  active.choices.indices.contains(index), active.index != index else { return }
            self.keyFeedback()
            self.swipeInsertion = nil
            let edit = active.select(index)
            self.replaceTypedText(edit.deletions, with: edit.text, in: host)
            self.sync(cursorMoved: true)
            self.showAlternatives(active)
        }
    }

    private var canAutoCorrect: Bool {
        preferences.autoCorrect && !keepSpelling && host?.allowsCorrection == true
    }

    private var wordContext: WordContext? {
        guard let host, host.allowsCorrection, !host.isSensitiveField, state.layer == .letters else {
            completionRun = nil
            return nil
        }
        let before = host.beforeCursor
        let after = host.afterCursor
        guard var context = makeWordContext(before: before, after: after, in: host) else {
            completionRun = nil
            return nil
        }
        let document = host.documentIdentifier
        if completionRun?.matches(before: before, after: after, document: document) != true {
            completionRun = CompletionRun(id: UUID(), document: document,
                                          beforeHash: (before ?? "").hashValue, afterHash: (after ?? "").hashValue)
        }
        context.completionRunID = completionRun?.id
        return context
    }

    // The strip, an explicit tap, and a delimiter must agree on both the
    // proposed text and exactly how far back it is safe to replace.
    private func makeWordContext(before: String?, after: String?, in host: KeyboardHost) -> WordContext? {
        guard var context = WordContext(before: before, after: after, selected: host.hasSelection,
                                        shift: state.shift, language: preferences.activeLanguage) else { return nil }
        if let before, let run = typedRun, preferences.autoCorrect, context.atEnd,
           run.matches(before: before, document: host.documentIdentifier),
           let pair = suggestions.completions.precedingFix(before: before, current: context,
                                                           tapPoints: activeTapPoints(for: context), keyMap: keyMap),
           run.text.hasSuffix(pair.original) {
            context.phraseCorrection = pair
        }
        return context
    }

    private func choose(_ context: WordContext, word: String, isLiteral: Bool) {
        guard let host, let liveContext = wordContext,
              let runID = context.completionRunID, liveContext.completionRunID == runID else { return }
        let effectiveContext: WordContext
        if liveContext == context {
            effectiveContext = liveContext
        } else if !isLiteral, word != context.phraseCorrection?.replacement,
                  liveContext.atEnd == context.atEnd,
                  !liveContext.prefix.isEmpty,
                  liveContext.prefix.lowercased().hasPrefix(context.prefix.lowercased()),
                  Self.completionMatchesTypedPrefix(word, typed: liveContext.prefix, extending: context.prefix,
                                                    tapPoints: activeTapPoints(for: liveContext), keyMap: keyMap,
                                                    language: liveContext.language) {
            // The verified run proves continuity even if the visible window
            // dropped a word on its left as the prefix grew.
            effectiveContext = liveContext
        } else {
            return
        }
        keyFeedback()
        if isLiteral, host.allowsCorrection {
            learnIfAssumedMisspelled(word, context: effectiveContext)
        }
        let edit = effectiveContext.edit(for: word)
        replaceTypedText(edit.deletions, with: edit.text, in: host)
        sync(cursorMoved: true)
        if edit.text.hasSuffix(" ") { autoSpaceContext = word + " " }
    }

    static func completionMatchesTypedPrefix(_ completion: String, typed: String, extending previous: String? = nil,
                                             tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                             language: KeyboardLanguage = .english) -> Bool {
        Completions.matchesTypedPrefix(completion, typed: typed, extending: previous,
                                       tapPoints: tapPoints, keyMap: keyMap, language: language)
    }

    private func learnIfAssumedMisspelled(_ word: String, context: WordContext) {
        let taps = activeTapPoints(for: context)
        guard suggestions.completions.isAssumedMisspelled(for: context, tapPoints: taps, keyMap: keyMap) else {
            return
        }
        let learned = wordToLearn(word, before: host?.beforeCursor)
        userDictionary.add(learned)
    }

    private func wordToLearn(_ word: String, before: String?) -> String {
        guard preferences.autoCapitalize,
              let host, host.capitalization == .sentences,
              word.count >= 2,
              word.first?.isUppercase == true,
              word.dropFirst().allSatisfy({ !$0.isUppercase }) else {
            return word
        }
        let preceding = before.map { String($0.dropLast(word.count)) }
        var probe = TypingState()
        probe.updateCapitalization(before: preceding, style: .sentences)
        return probe.shift == .once ? word.lowercased() : word
    }

    private func press(_ key: Key, at point: CGPoint? = nil) {
        if let search = emojiSearch {
            let previous = search.typingState
            search.press(key)
            if previous.layer != search.typingState.layer { setNeedsLayout() }
            else if previous.shift != search.typingState.shift { refreshKeys() }
            return
        }
        guard let host else { return }
        if key == .voice {
            startDictation()
            return
        }
        if key == .paste {
            if !allowsPaste {
                showPasteHelp()
            } else if pasteHasImageOnly() {
                hasImageOnlyClipboard = true
                showPasteImageHint()
            } else {
                refreshPasteButton(force: true)
            }
            return
        }
        let isLayerSwitch = key == .symbols || key == .letters || key == .more
        if isLayerSwitch {
            lastSwipeCommittedAt = -.infinity
            tapsSinceLastSwipe = 0
        } else if key != .globe && key != .shift {
            tapsSinceLastSwipe += 1
            if tapsSinceLastSwipe >= 2 {
                lastSwipeCommittedAt = -.infinity
            }
        }
        // Backspace edits dictated text one character at a time. Only the explicit
        // Undo action removes the whole insertion.
        if !isLayerSwitch { dictationInsertion = nil }
        let undo = correction
        if !isLayerSwitch { correction = nil }
        let skipCorrection = keepSpelling
        if skipCorrection || !preferences.autoCorrect { typedRun = nil }
        if !isLayerSwitch { keepSpellingContext = nil }
        if key == .backspace, let undo, !host.hasSelection,
           (host.afterCursor ?? "").prefix(20) == undo.following,
           host.beforeCursor?.hasSuffix(undo.context) == true {
            replaceTypedText(undo.replacement.count, with: undo.original, in: host)
            keepSpellingContext = (
                before: String((host.beforeCursor ?? "").suffix(20)),
                after: String((host.afterCursor ?? "").prefix(20))
            )
            sync(cursorMoved: true)
            return
        }
        let activeLanguage = preferences.activeLanguage
        if let delimiter = key.wordDelimiter(in: activeLanguage), preferences.autoCorrect, !skipCorrection,
           currentSwipe == nil, host.allowsCorrection,
           correctWord(before: delimiter, key: key, in: host) { return }
        let swipe = currentSwipe
        // Shift and layer keys leave the text alone, so the word stays ready for its next edit.
        if !isLayerSwitch && key != .shift { swipeInsertion = nil }
        if let swipe, key == .backspace {
            replaceTypedText(swipe.word.count, with: "", in: host)
            sync(cursorMoved: true)
            correction = swipe.correction
            return
        }
        if swipe != nil && key.startsNewWord(after: host.beforeCursor) && !state.field.isAddress {
            replaceTypedText(0, with: " ", in: host)
            clearTapTrace()
            state.updateCapitalization(before: host.beforeCursor, style: capitalization(in: host))
        }
        let previous = state
        let before = host.beforeCursor
        let edit = state.press(key, before: before, smartPeriod: preferences.doubleSpace && host.smartPeriod,
                               at: ProcessInfo.processInfo.systemUptime)
        if let edit {
            let extendsPrefix = key.isLetter(in: activeLanguage) || key.isNumber || key == .text("'") || key == .text("’")
            let continuing = extendsPrefix && !host.hasSelection &&
                completionRun?.matches(before: before, after: host.afterCursor, document: host.documentIdentifier) == true
            var pendingRun: (text: String, document: UUID?, inserted: String)?
            if case let .insert(value) = edit, key.isLetter(in: activeLanguage) || key == .space,
               preferences.autoCorrect, !skipCorrection, host.allowsCorrection, !host.hasSelection,
               host.afterCursor?.isEmpty != false {
                let document = host.documentIdentifier
                let previousRun = typedRun.flatMap { run in
                    run.matches(before: before, document: document) ? run.text : nil
                } ?? ""
                pendingRun = (String((previousRun + value).suffix(20)), document, value)
            }
            typedRun = nil
            switch edit {
            case .insert(let value):
                let replacesSpace = ([".", ",", "!", "?", ":", ";", "…"] + Key.domainEndings).contains(value)
                    && autoSpaceContext.map { before?.hasSuffix($0) == true } == true && !host.hasSelection
                replaceTypedText(replacesSpace ? 1 : 0, with: value, in: host)
            case .delete:
                replaceTypedText(1, with: "", in: host)
            case .replaceSpaceWithPeriod:
                replaceTypedText(1, with: ". ", in: host)
            }
            autoSpaceContext = nil
            let updatedBefore = host.beforeCursor
            if continuing, case let .insert(value) = edit, let updatedBefore,
               updatedBefore.hasSuffix(value), ((before ?? "") + value).hasSuffix(updatedBefore) {
                completionRun?.beforeHash = updatedBefore.hashValue
            } else {
                completionRun = nil
            }
            // Hosts can slide their visible window on insertion. Accept only
            // the expected edit, possibly clipped on the left, then validate
            // future events against the whole window actually returned.
            if let pendingRun, let updatedBefore, host.documentIdentifier == pendingRun.document,
               updatedBefore.hasSuffix(pendingRun.text),
               ((before ?? "") + pendingRun.inserted).hasSuffix(updatedBefore) {
                typedRun = TypedRun(text: pendingRun.text, document: pendingRun.document,
                                    expectedBeforeHash: updatedBefore.hashValue)
            }
            recordTap(key: key, edit: edit, at: point)
            state.updateCapitalization(before: updatedBefore, style: capitalization(in: host))
        } else if isLayerSwitch {
            // The letters come back with only the capital the text calls for.
            state.updateCapitalization(before: before, style: capitalization(in: host))
        }
        if currentSwipe == nil { refreshSuggestions() }
        if state.layer != previous.layer {
            clearTapTrace()
            setNeedsLayout()
        } else if state.shift != previous.shift {
            refreshKeys()
        }
    }

    /// A long hold on Delete removes the rest of a word at a time.
    private func deleteWord() {
        // One press already removes a selection or a word another finger just swiped.
        guard emojiSearch == nil, let host, !host.hasSelection, currentSwipe == nil else {
            press(.backspace)
            return
        }
        let before = host.beforeCursor ?? ""
        // A line break is its own step, so one repeat never reaches into the line above.
        let gap = before.reversed().prefix { $0.isWhitespace && !$0.isNewline }.count
        let word = before.dropLast(gap).reversed().prefix { !$0.isWhitespace }.count
        // A corrected word goes whole. Bringing back its typed spelling here would change the
        // text these counts describe, and the rest of the deletes would run into earlier words.
        correction = nil
        press(.backspace)
        guard gap + word > 1 else { return }
        replaceTypedText(gap + word - 1, with: "", in: host)
        sync(cursorMoved: true)
    }

    private func canLearn(in host: KeyboardHost) -> Bool {
        phraseLearning.enabled && host.allowsCorrection && !host.isSensitiveField &&
            !host.hasSelection && host.afterCursor?.isEmpty != false
    }

    /// Only keyboard input goes through here. Verify the exact edit before
    /// counting it, even when the host slides its visible window on the left.
    private func replaceTypedText(_ count: Int, with text: String, in host: KeyboardHost) {
        func apply() {
            for _ in 0..<count { host.apply(.delete) }
            if !text.isEmpty { host.apply(.insert(text)) }
        }
        guard canLearn(in: host) else {
            phraseRun = nil
            apply()
            return
        }
        let before = host.beforeCursor ?? ""
        let document = host.documentIdentifier
        let run = phraseRun
        phraseRun = nil
        apply()
        guard canLearn(in: host), host.documentIdentifier == document,
              let after = host.beforeCursor, after.hasSuffix(text) else { return }
        let expected = String(before.dropLast(count)) + text
        // Deleting can reveal older host text on the left. Verify the entire
        // overlap but never feed the newly exposed text into the learner.
        let expanded = count > text.count && !expected.isEmpty && after.hasSuffix(expected)
        guard !after.isEmpty || expected.isEmpty, expected.hasSuffix(after) || expanded else { return }
        let input: PhraseLearning.Input
        if let run, run.matches(before: before, document: document, generation: phraseLearning.generation),
           count <= run.input.length {
            input = run.input
        } else {
            guard count == 0, before.last?.isWhitespace != false else { return }
            input = PhraseLearning.Input()
        }
        phraseLearning.edit(input, deleting: count, inserting: text, language: preferences.activeLanguage)
        phraseRun = PhraseRun(input: input, document: document, beforeHash: after.hashValue,
                              generation: phraseLearning.generation)
    }

    private func recordTap(key: Key, edit: TypingState.Edit, at point: CGPoint?) {
        switch edit {
        case .delete:
            if !tapTrace.isEmpty { tapTrace.removeLast() }
        case .replaceSpaceWithPeriod:
            clearTapTrace()
            return
        case .insert(let value):
            let activeLanguage = preferences.activeLanguage
            guard state.layer == .letters, value.count == 1,
                  let ch = activeLanguage.lowercased(value).first,
                  (ch.isLetter || ch.isNumber),
                  (activeLanguage.alphabet.keyIndex(for: ch) != nil || ch.isASCII),
                  let point else {
                clearTapTrace()
                return
            }
            if tapTrace.count >= 36 {
                clearTapTrace()
                return
            } else {
                tapTrace.append((ch, point))
            }
        }
        if tapTrace.isEmpty {
            tapTraceContext = nil
        } else {
            tapTraceContext = (
                before: String((host?.beforeCursor ?? "").suffix(40)),
                after: String((host?.afterCursor ?? "").prefix(20))
            )
        }
    }

    /// The change that finishing the word before the cursor would make.
    private func pendingCorrection(in host: KeyboardHost) -> (original: String, replacement: String)? {
        guard !host.hasSelection, let before = host.beforeCursor,
              let last = before.last, last.isLetter || last.isNumber else { return nil }
        let after = host.afterCursor ?? ""
        let spelling = suggestions.completions
        let original: String
        let replacement: String
        let context = makeWordContext(before: before, after: after, in: host)
        if let pair = context?.phraseCorrection {
            original = pair.original
            replacement = pair.replacement
        } else if let context, let word = spelling.correction(for: context, tapPoints: activeTapPoints(for: context), keyMap: keyMap) {
            original = context.prefix
            replacement = word
        } else if after.isEmpty, let pair = spelling.accidentalPeriod(in: before) {
            (original, replacement) = pair
        } else { return nil }

        // Recheck the edit location after the spell checker returns.
        guard !host.hasSelection, host.beforeCursor == before, (host.afterCursor ?? "") == after else { return nil }
        return (original, replacement)
    }

    /// The change that swiping `word` next would make to the word typed before it, as in "id" then "go".
    private func precedingCorrection(swiping word: String, in host: KeyboardHost) -> (original: String, replacement: String)? {
        guard let run = typedRun, let before = host.beforeCursor, host.afterCursor?.isEmpty != false,
              run.matches(before: before, document: host.documentIdentifier) else { return nil }
        let space = before.last == " " ? " " : ""
        let text = before.dropLast(space.count) + " " + word
        guard let context = WordContext(before: String(text), after: nil, selected: false, shift: .off,
                                        language: preferences.activeLanguage), context.prefix == word,
              let pair = suggestions.completions.precedingFix(before: String(text), current: context, isFinal: true) else { return nil }
        let original = pair.original.dropLast(word.count + 1) + space
        guard run.text.hasSuffix(original) else { return nil }
        return (String(original), pair.replacement.dropLast(word.count + 1) + space)
    }

    private func correctWord(before delimiter: String, key: Key, in host: KeyboardHost) -> Bool {
        guard let (original, replacement) = pendingCorrection(in: host) else { return false }
        let before = host.beforeCursor ?? ""
        let after = host.afterCursor ?? ""
        let leading = String(before.dropLast(original.count).suffix(20))
        typedRun = nil
        let inserted = replacement + delimiter
        if delimiter == "\n" {
            replaceTypedText(original.count, with: replacement, in: host)
            replaceTypedText(0, with: delimiter, in: host)
        } else {
            replaceTypedText(original.count, with: inserted, in: host)
        }
        let layer = state.layer
        if key == .space || key == .enter {
            state.finishWord()
        } else {
            state.recordSymbol()
        }
        sync(cursorMoved: true)
        if state.layer != layer { setNeedsLayout() }
        if delimiter == " " {
            autoSpaceContext = inserted
            state.recordSpace(at: ProcessInfo.processInfo.systemUptime)
        }
        correction = WordCorrection(original: original, replacement: inserted, context: leading + inserted,
                                    following: String(after.prefix(20)))
        return true
    }

    private func refreshKeys() {
        lastReturnType = host?.returnType ?? .default
        let displayed = gridState
        let returnType: UIReturnKeyType = emojiSearch == nil ? lastReturnType : .search
        let activeLanguage = preferences.activeLanguage
        let spaceTitle = KeyboardLanguage.spaceBarTitle(for: activeLanguage)
        if activeLanguage.shiftedLetterRows != nil, (displayed.shift != .off) != (lastLayout?.shifted == true) {
            setNeedsLayout()
        }
        for button in buttons {
            // Pad keys are wider than a fingertip, so the pressed color is enough.
            button.showsPressPopup = preferences.keyPreview && displayed.layer != .pad
            button.configure(shift: displayed.shift, layer: displayed.layer, returnType: returnType, showHints: preferences.hints,
                             returnsToPad: displayed.field.usesPad, language: activeLanguage, spaceTitle: spaceTitle)
        }
    }

    /// Switches the active keyboard language cleanly, evicting the previous language's models
    /// and warming up the new language off the main thread. Re-selecting an active language
    /// whose on-demand pack is not yet ready retries its download.
    func setActiveLanguage(_ language: KeyboardLanguage) {
        if preferences.activeLanguage == language {
            if !LanguagePackManager.shared.state(for: language).isReady {
                applyActiveLanguage(language)
            }
            return
        }
        preferences.activeLanguage = language
        if !preferences.enabledLanguages.contains(language) {
            preferences.enabledLanguages.append(language)
        }
        if persistsPreferences {
            preferences.save(syncShared: true)
        }
        applyActiveLanguage(language)
        lastLayout = nil
        setNeedsLayout()
        sync(cursorMoved: true)
        UIAccessibility.post(notification: .announcement, argument: language.nativeName)
    }

    private func applyActiveLanguage(_ language: KeyboardLanguage) {
        state.language = language
        warmupTask?.cancel()
        warmupTask = nil
        SwipeLexicon.setActiveLanguage(language)
        dictation.setLanguage(language)
        scheduleLanguageModelWarmup()
    }

    func showLanguagePicker(withFeedback: Bool = false) {
        if withFeedback { keyFeedback() }
        dismissPanel()
        let picker = LanguageSwitcherPanel(
            activeLanguage: preferences.activeLanguage,
            appearance: currentAppearance
        )
        picker.onSelect = { [weak self] lang in
            guard let self else { return }
            self.keyFeedback()
            self.dismissPanel()
            self.setActiveLanguage(lang)
        }
        picker.onClose = { [weak self] in
            self?.dismissPanel()
        }
        presentPanel(picker)
        UIAccessibility.post(notification: .screenChanged, argument: picker)
    }

    private func dismissPanel() {
        if emojiSearch != nil {
            resetStrokes()
            buttons.forEach { $0.cancelAllTracking() }
        }
        if dictationPanel != nil {
            dictationPanel = nil
            promptPreset = .auto
            if dictation.state != .idle {
                dictation.cancel()
            }
        }
        if panel is ClipboardPanel {
            let wasShown = showsHistory
            hasPausedHistory = !hasProAccess && clipboard.enabled
            // Rebuild so Paste drops its hold action once expired history is erased.
            if showsHistory != wasShown { lastLayout = nil }
        }
        toolDocumentID = nil
        suggestions.isHidden = false
        toolbarButtons.forEach { $0.isHidden = false }
        setNeedsLayout()
        panel?.removeFromSuperview()
        panel = nil
        buttons.forEach { $0.isHidden = false }
    }

    private func presentPanel(_ view: UIView) {
        resetStrokes()
        buttons.forEach {
            $0.cancelAllTracking()
            $0.isHidden = true
        }
        suggestions.clearHint()
        suggestions.isHidden = true
        toolbarButtons.forEach { $0.isHidden = true }
        let layout = makeLayout()
        view.frame = frame(for: view, in: layout)
        let keepSideRail = view is EmojiPanel && layout.oneHandedRailFrames != nil
        if keepSideRail, let rail = layout.oneHandedRailFrames {
            oneHandedExpandButton.isHidden = false
            oneHandedSwitchButton.isHidden = false
            oneHandedExpandButton.frame = rail.expand
            oneHandedSwitchButton.frame = rail.switchSide
        } else {
            oneHandedButtons.forEach { $0.isHidden = true }
        }
        view.accessibilityViewIsModal = !keepSideRail
        addSubview(view)
        if keepSideRail {
            oneHandedButtons.forEach { bringSubviewToFront($0) }
        }
        panel = view
        applyAppearanceToCurrentPanel(currentAppearance)
    }

    private var allowsPaste: Bool {
        host.map { $0.isPreview || $0.hasFullAccess } ?? true
    }

    func setClipboardActive(_ active: Bool, coveredBySheet: Bool = false) {
        if coveredBySheet, coveredChangeCount == nil { coveredChangeCount = pasteboard().changeCount }
        clipboardActive = active && !coveredBySheet
        if clipboardActive {
            skipCopiesBehindSheet()
            refreshPasteButton(force: true)
            startPasteMonitorIfNeeded()
        } else {
            stopPasteMonitor()
            if panel is EmojiPanel || panel is ClipboardPanel {
                dismissPanel()
            }
        }
    }

    @objc private func pasteboardDidChange() {
        refreshPasteButton(force: true)
    }

    func refreshPasteButton(force: Bool) {
        let permitted = allowsPaste
        let currentCount: Int? = permitted ? pasteChangeCount() : nil
        let changed = currentCount != lastPasteChangeCount
        let shouldRebuild = permitted && (force || changed)
        let pasteTracking = shouldRebuild && buttons.contains { $0.key == .paste && $0.pasteControl?.isTracking == true }
        if !permitted {
            lastPasteChangeCount = nil
            hasImageOnlyClipboard = false
        } else if !pasteTracking {
            if force || changed || lastPasteChangeCount == nil {
                hasImageOnlyClipboard = pasteHasImageOnly()
            }
            lastPasteChangeCount = currentCount
        }
        for button in buttons where button.key == .paste {
            button.refreshPasteControl(
                allowsPaste: permitted,
                hasImageOnlyClipboard: hasImageOnlyClipboard,
                rebuildControl: shouldRebuild
            )
        }
        if permitted && clipboardActive && window != nil {
            startPasteMonitorIfNeeded()
        } else {
            stopPasteMonitor()
        }
    }

    private func startPasteMonitorIfNeeded() {
        guard pasteMonitorTask == nil, clipboardActive, window != nil, allowsPaste else { return }
        let interval = pasteMonitorInterval
        pasteMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self,
                      self.clipboardActive, self.window != nil, self.allowsPaste else { break }
                let current = self.pasteChangeCount()
                if current != self.lastPasteChangeCount {
                    guard !self.buttons.contains(where: { $0.key == .paste && $0.pasteControl?.isTracking == true }) else {
                        continue
                    }
                    self.lastPasteChangeCount = current
                    self.hasImageOnlyClipboard = self.pasteHasImageOnly()
                    for button in self.buttons where button.key == .paste {
                        button.refreshPasteControl(
                            allowsPaste: true,
                            hasImageOnlyClipboard: self.hasImageOnlyClipboard,
                            rebuildControl: true
                        )
                    }
                }
            }
            if !Task.isCancelled, let self {
                self.pasteMonitorTask = nil
            }
        }
    }

    private func stopPasteMonitor() {
        pasteMonitorTask?.cancel()
        pasteMonitorTask = nil
    }

    private var allowsClipboardHistory: Bool { hasProAccess && host?.allowsClipboardHistory == true }

    /// Saves the current clipboard to history. Reading text copied in another app can show
    /// the iOS paste prompt, so call this only when the user opens or turns on history.
    /// Change counts and type checks elsewhere never prompt.
    private func captureClipboard() {
        guard clipboardActive, window != nil, allowsClipboardHistory, clipboard.enabled else { return }
        let board = pasteboard()
        let changeCount = board.changeCount
        let changed = try? clipboard.capture(changeCount: changeCount) {
            guard board.hasStrings, !Self.isConcealed(board),
                  let text = board.string, board.changeCount == changeCount else { return nil }
            return text
        }
        if changed == true { (panel as? ClipboardPanel)?.reload() }
    }

    /// Text delivered by the system Paste control needs no permission, so it can join history.
    /// Loading may outlive the clipboard item, so check its concealment marker up front.
    private func pastedTextRecorder() -> ((String) -> Void)? {
        guard clipboardActive, allowsClipboardHistory, clipboard.enabled else { return nil }
        let board = pasteboard()
        guard !Self.isConcealed(board),
              let save = clipboard.beginPaste(changeCount: board.changeCount) else { return nil }
        return { [weak self] text in
            guard let self, self.allowsClipboardHistory else { return }
            try? save(text)
        }
    }

    /// Counts a copy made behind a sheet as seen without reading it.
    private func skipCopiesBehindSheet() {
        guard let before = coveredChangeCount else { return }
        coveredChangeCount = nil
        let current = pasteboard().changeCount
        if current != before { _ = try? clipboard.capture(changeCount: current) { nil } }
    }

    /// Checks types without reading the contents.
    static func hasImageOnly(_ board: UIPasteboard) -> Bool {
        board.hasImages && !board.contains(pasteboardTypes: KeyButton.pasteAcceptableTypeIdentifiers)
    }

    /// Paste joins text from every item, and `types` covers only the first.
    static func isConcealed(_ board: UIPasteboard) -> Bool {
        board.types(forItemSet: nil)?.contains { $0.contains("org.nspasteboard.ConcealedType") } == true
    }

    private func closeTool(returningTo button: @autoclosure () -> UIView?) {
        keyFeedback()
        dismissPanel()
        UIAccessibility.post(notification: .screenChanged, argument: button())
    }

    private var pasteFocusTarget: UIView? {
        buttons.first { $0.key == .paste }?.preferredToolbarHitTarget
    }

    private func showEmoji() {
        dismissPanel()
        toolDocumentID = host?.documentIdentifier
        let view = EmojiPanel(preferences: preferences)
        view.onFeedback = { [weak self] in self?.keyFeedback() }
        view.onSearchModeChange = { [weak self, weak view] in
            guard let self, let view, self.panel === view else { return }
            self.setNeedsLayout()
            self.layoutIfNeeded()
            UIAccessibility.post(notification: .layoutChanged, argument: view)
        }
        view.onInsert = { [weak self] glyph in self?.insertToolText(glyph) }
        view.onDelete = { [weak self] in self?.press(.backspace) }
        view.onClose = { [weak self] in
            guard let self else { return }
            self.closeTool(returningTo: self.emojiButton)
        }
        presentPanel(view)
        UIAccessibility.post(notification: .screenChanged, argument: view)
    }

    private func showClipboard() {
        guard let host else { return }
        host.refreshProAccess()
        guard showsHistory else { return }
        dismissPanel()
        toolDocumentID = host.documentIdentifier
        clipboardPanelAllowed = allowsClipboardHistory
        captureClipboard()
        let view = ClipboardPanel(history: clipboard, allowed: host.allowsClipboardHistory,
                                  fullAccess: host.hasFullAccess, preview: host.isPreview, hasProAccess: hasProAccess)
        view.onClose = { [weak self] in
            guard let self else { return }
            self.closeTool(returningTo: self.pasteFocusTarget)
        }
        view.onEnable = { [weak self] in self?.captureClipboard() }
        view.onInsert = { [weak self] text in
            guard let self, self.hasProAccess, self.host?.allowsClipboardHistory == true,
                  self.toolDocumentID == self.host?.documentIdentifier else { return }
            self.closeTool(returningTo: self.pasteFocusTarget)
            self.insertToolText(text)
        }
        presentPanel(view)
        UIAccessibility.post(notification: .screenChanged, argument: view)
    }

    private func insertToolText(_ text: String) {
        phraseRun = nil
        guard let host, !text.isEmpty else { return }
        swipeInsertion = nil
        dictationInsertion = nil
        correction = nil
        keepSpellingContext = nil
        typedRun = nil
        autoSpaceContext = nil
        clearTapTrace()
        host.apply(.insert(text))
        sync(cursorMoved: true)
    }

    private final class MessagePanel: UIView {
        let content = UIStackView()
        let heading = UILabel()
        private let messageLabel: UILabel?

        init(title: String, message: String?, onClose: @escaping () -> Void) {
            if let message {
                let label = UILabel()
                label.text = message
                label.textAlignment = .center
                label.font = .preferredFont(forTextStyle: .subheadline)
                label.numberOfLines = 0
                self.messageLabel = label
            } else {
                self.messageLabel = nil
            }
            super.init(frame: .zero)

            let close = UIButton(type: .close)
            close.accessibilityLabel = "Back to keyboard"
            close.addAction(UIAction { _ in onClose() }, for: .touchUpInside)
            close.translatesAutoresizingMaskIntoConstraints = false
            addSubview(close)

            content.axis = .vertical
            content.alignment = .fill
            content.spacing = 8
            content.translatesAutoresizingMaskIntoConstraints = false
            addSubview(content)

            heading.text = title
            heading.font = .preferredFont(forTextStyle: .headline)
            heading.textAlignment = .center
            heading.accessibilityTraits = .header
            content.addArrangedSubview(heading)

            if let messageLabel {
                content.addArrangedSubview(messageLabel)
                content.setCustomSpacing(14, after: messageLabel)
            }

            let width = content.widthAnchor.constraint(equalToConstant: 370)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([
                close.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                close.heightAnchor.constraint(equalToConstant: 44),
                close.widthAnchor.constraint(equalToConstant: 44),
                content.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -36),
                width, content.centerXAnchor.constraint(equalTo: centerXAnchor),
                content.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        func applyAppearance(_ appearance: KeyboardAppearance) {
            heading.textColor = appearance.palette?.suggestionText ?? .label
            messageLabel?.textColor = appearance.palette?.panelSecondaryText ?? .label
        }
    }

    private func panelContent(_ title: String, message: String? = nil) -> UIStackView {
        dismissPanel()
        let container = MessagePanel(title: title, message: message) { [weak self] in
            self?.dismissPanel()
        }
        presentPanel(container)
        UIAccessibility.post(notification: .screenChanged, argument: container.heading)
        return container.content
    }

    private func prepareHaptics() {
        guard let style = preferences.haptics.impact else {
            impact = nil
            return
        }
        // Avoid the view-bound initializer, which drops haptics in remote keyboard extension scenes.
        if impact == nil { impact = UIImpactFeedbackGenerator(style: style) }
        impact?.prepare()
    }

    private func keyFeedback() {
        if preferences.clicks { UIDevice.current.playInputClick() }
        if let style = preferences.haptics.impact {
            if impact == nil { impact = UIImpactFeedbackGenerator(style: style) }
            impact?.prepare()
            impact?.impactOccurred(intensity: preferences.haptics.intensity)
            impact?.prepare()
        }
    }

    func showSettings() {
        host?.refreshProAccess()
        reloadPreferences()
        dismissPanel()
        let settings = KeyboardSettings(preferences: preferences, preview: host?.isPreview == true,
                                        fullAccess: host?.hasFullAccess ?? true,
                                        hasProAccess: hasProAccess,
                                        phraseLearning: phraseLearning,
                                        themeStore: themeStore,
                                        overrideStore: overrideStore,
                                        appearance: currentAppearance)
        settings.onOverrideChange = { [weak self] in
            self?.applyTheme()
        }
        settings.onChange = { [weak self] newValue in
            guard let self else { return }
            let old = self.preferences
            self.preferences = newValue
            if self.persistsPreferences {
                newValue.save(syncShared: true)
            }
            if old.height != newValue.height || old.numbers != newValue.numbers {
                self.host?.applyKeyboardSize(newValue)
            }
            if old.theme != newValue.theme
                || old.keyBackgrounds != newValue.keyBackgrounds
                || old.lightThemeID != newValue.lightThemeID
                || old.darkThemeID != newValue.darkThemeID {
                self.applyTheme()
            }
            if old.activeLanguage != newValue.activeLanguage
                || !LanguagePackManager.shared.state(for: newValue.activeLanguage).isReady {
                self.applyActiveLanguage(newValue.activeLanguage)
            }
            if old.haptics != newValue.haptics || old.clicks != newValue.clicks {
                self.impact = nil
                self.keyFeedback()
            }
        }
        settings.onDone = { [weak self] in
            guard let self else { return }
            self.lastLayout = nil
            self.suggestions.update(nil)
            self.dismissPanel()
            self.host?.applyKeyboardSize(self.preferences)
            self.sync(cursorMoved: true)
            UIAccessibility.post(notification: .screenChanged, argument: self.settingsButton)
        }
        // Only the companion app sets this. Keyboard extensions may not open other apps.
        if hasProAccess, let onOpenThemeBrowser {
            settings.onOpenThemeBrowser = { [weak self] in
                guard let self, self.hasProAccess else { return }
                self.keyFeedback()
                self.dismissPanel()
                onOpenThemeBrowser()
            }
        }
        presentPanel(settings)
        UIAccessibility.post(notification: .screenChanged, argument: settings)
    }

    func cancelDictation(unlessRequestingPermission: Bool = false) {
        // The system temporarily deactivates the playground for its own consent dialogs.
        if unlessRequestingPermission, dictation.state == .starting, DictationPermissions.issue == .setupRequired {
            return
        }
        pendingRewrite = nil
        if dictation.state != .idle {
            dictation.cancel()
        } else if dictationPanel != nil {
            dismissPanel()
        }
    }

    /// Releases transient caches when the keyboard goes off-screen or backgrounded.
    func releaseTransientMemory() {
        phraseLearning.flush()
        phraseRun = nil
        DictationCleaner.shared.releasePrewarmedSession()
        if !(panel is EmojiPanel) { EmojiCatalog.clearCache() }
        impact = nil
    }

    /// Sheds purgeable caches under memory pressure to avoid extension Jetsam termination.
    func releaseCachedMemory() {
        warmupTask?.cancel()
        warmupTask = nil
        suggestions.cancelPendingUpdate()
        releaseTransientMemory()
        suggestions.completions.releaseMemory()
        if window == nil {
            stopPasteMonitor()
            lastPasteChangeCount = nil
            hasImageOnlyClipboard = false
            dismissPanel()
            emailContactsTask?.cancel()
            emailSuggester = EmailSuggester()
            suggestions.update(nil)
            resetStrokes()
            buttons.forEach { $0.removeFromSuperview() }
            buttons.removeAll()
            hitTestGrid = nil
            decoder = nil
            keyMap = nil
            lastLayout = nil
            SwipeLexicon.clearCache()
            ContextLanguageModel.clearCache()
        } else {
            SwipeLexicon.dropPredictor()
            ContextLanguageModel.releaseSharedTransientMemory()
        }
    }

    func startDictation(mode: DictationCleanupMode? = nil) {
        guard let host else { return }
        host.refreshProAccess()
        reloadPreferences()
        promptPreset = .auto
        pendingRewrite = nil
        let preferred = mode ?? (preferences.smartDictation ? .smart : .verbatim)
        let initialMode: DictationCleanupMode = hasProAccess ? preferred : .verbatim
        let context = dictationContext(for: host)
        let view = presentDictationPanel(mode: initialMode, previewContext: context)
        dictationDocumentID = host.documentIdentifier
        lastSyncedDocumentID = host.documentIdentifier
        view.microphoneView.isHidden = host.isPreview
        dictation.start(
            input: host.isPreview ? .app : .keyboard(microphoneView: view.microphoneView, hasFullAccess: host.hasFullAccess),
            mode: initialMode,
            context: context
        )
    }

    private func dictationContext(
        for host: KeyboardHost,
        preset: PromptContextPreset? = nil,
        beforeCursorOverride: String?? = nil,
        selectedTextOverride: String?? = nil
    ) -> DictationCleanupContext {
        let before = beforeCursorOverride ?? host.beforeCursor
        let selected = selectedTextOverride ?? host.selectedText
        return DictationCleanupContext(
            beforeCursor: before,
            afterCursor: host.afterCursor,
            capitalization: preferences.autoCapitalize ? host.capitalization : .none,
            selectedText: selected,
            fieldTraits: FieldTraitsSnapshot(
                returnKeyType: host.returnType,
                keyboardType: host.keyboardType,
                isSensitive: host.isSensitiveField
            ),
            conversation: host.conversationContext,
            explicitPreset: preset ?? promptPreset,
            language: preferences.activeLanguage
        )
    }

    private func syncPromptPreview(on view: DictationPanel, context: DictationCleanupContext) {
        view.updatePromptPreview(
            preset: context.explicitPreset,
            register: PromptContextResolver.previewRegister(for: context),
            editingSelection: PromptContextResolver.previewOperation(for: context) == .editSelection
        )
    }

    private func cancelPendingRewrite() {
        guard let preserved = pendingRewrite else { return }
        pendingRewrite = nil
        guard let host,
              dictationDocumentID == host.documentIdentifier,
              !host.hasSelection,
              host.beforeCursor?.hasSuffix(preserved.context) == true,
              String((host.afterCursor ?? "").prefix(20)) == preserved.following else { return }
        dictationInsertion = preserved
        showDictationPostActions()
    }

    private func presentDictationPanel(
        mode: DictationCleanupMode,
        previewContext: DictationCleanupContext? = nil
    ) -> DictationPanel {
        dismissPanel()
        let view = DictationPanel(mode: mode, hasProAccess: hasProAccess, language: preferences.activeLanguage)
        if let previewContext {
            promptPreset = previewContext.explicitPreset
            syncPromptPreview(on: view, context: previewContext)
        } else if let host {
            syncPromptPreview(on: view, context: dictationContext(for: host))
        }
        view.onCancel = { [weak self] in
            guard let self else { return }
            self.keyFeedback()
            self.dictation.cancel()
            self.cancelPendingRewrite()
        }
        view.onInsert = { [weak self] in
            guard let self else { return }
            self.keyFeedback()
            let liveContext = self.host.map { self.dictationContext(for: $0) }
            self.dictation.finish(context: liveContext)
        }
        view.onSelectPreset = { [weak self, weak view] chosen in
            guard let self, let host = self.host, let view else { return }
            self.keyFeedback()
            self.promptPreset = chosen
            let updated = self.dictationContext(for: host, preset: chosen)
            self.syncPromptPreview(on: view, context: updated)
            self.dictation.setPromptContext(updated)
        }
        view.onSelectMode = { [weak self, weak view] selectedMode in
            guard let self, self.hasProAccess else { return }
            self.keyFeedback()
            if selectedMode != .prompt {
                self.preferences.smartDictation = selectedMode == .smart
                if self.persistsPreferences {
                    self.preferences.save(syncShared: true)
                }
            }
            if let host = self.host, let view {
                self.syncPromptPreview(on: view, context: self.dictationContext(for: host))
            }
            if case .error = self.dictation.state {
                self.startDictation(mode: selectedMode)
            } else {
                self.dictation.setMode(selectedMode)
            }
        }
        view.onErrorAction = { [weak self] action in
            guard let self, let host = self.host else { return }
            self.keyFeedback()
            switch action {
            case .retry:
                self.startDictation(mode: self.dictation.mode)
            case .retryPrompt:
                guard self.hasProAccess else { return }
                self.dictation.retryPrompt()
            case .openSettings:
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    _ = host.openURL(url)
                }
            case .dismiss:
                self.dictation.cancel()
                self.cancelPendingRewrite()
            }
        }
        presentPanel(view)
        dictationPanel = view
        UIAccessibility.post(notification: .screenChanged, argument: view)
        return view
    }

    private func handleDictationState(_ state: DictationController.State) {
        if state == .idle {
            if dictationPanel != nil { dismissPanel() }
        } else {
            dictationPanel?.apply(state: state)
        }
    }

    private func insertDictation(_ delivery: DictationController.Delivery) {
        let rewriteTarget = pendingRewrite
        pendingRewrite = nil
        guard let host, dictationDocumentID == host.documentIdentifier else { return }
        lastSyncedDocumentID = host.documentIdentifier

        let usedPreset = delivery.promptPreset
        let hadSelection: Bool
        let actuallyReplacedSelection: String?

        if let target = rewriteTarget {
            // Validate the preserved draft is still intact before replacing it atomically.
            let currentBefore = host.beforeCursor ?? ""
            guard !host.hasSelection,
                  currentBefore.hasSuffix(target.context),
                  String((host.afterCursor ?? "").prefix(20)) == target.following else {
                sync(cursorMoved: true)
                return
            }
            // Reuse the retained pre-insertion cursor context so drafts longer than the host's
            // cursor window (e.g. 100 chars in SampleDocument) never corrupt spacing or Undo tracking.
            let beforeWithoutDraft = target.beforeInsertion
            let liveContext = dictationContext(
                for: host,
                preset: usedPreset,
                beforeCursorOverride: .some(beforeWithoutDraft),
                selectedTextOverride: .some(target.replacedSelection)
            )
            let formatted = delivery.formatted(
                for: liveContext,
                isReplacingSelection: target.replacedSelection != nil
            )
            guard !formatted.inserted.isEmpty else {
                dictationInsertion = target
                showDictationPostActions()
                return
            }
            swipeInsertion = nil
            correction = nil
            keepSpellingContext = nil
            let after = host.afterCursor ?? ""
            for _ in target.inserted { host.apply(.delete) }
            host.apply(.insert(formatted.inserted))
            let leading = String(beforeWithoutDraft.suffix(20))
            let promptRaw = delivery.usedPromptGeneration ? delivery.rawText : nil
            dictationInsertion = DictationInsertion(
                inserted: formatted.inserted,
                alternate: nil,
                showingCleaned: true,
                promptRaw: promptRaw,
                promptPreset: usedPreset,
                replacedSelection: target.replacedSelection,
                beforeInsertion: beforeWithoutDraft,
                context: String((leading + formatted.inserted).suffix(40)),
                following: String(after.prefix(20))
            )
            sync(cursorMoved: true)
            showDictationPostActions()
            return
        }

        hadSelection = host.hasSelection
        let liveSelection = hadSelection ? host.selectedText.flatMap { $0.isEmpty ? nil : $0 } : nil
        if delivery.usedPromptGeneration {
            // Require both the selection (including nil vs non-nil) and the surrounding edit location
            // to match what was captured before async generation, so moving the cursor or selecting
            // another passage during generation never overwrites unintended text.
            let liveBefore = String((host.beforeCursor ?? "").suffix(40))
            let liveAfter = String((host.afterCursor ?? "").prefix(20))
            let selectionMatches: Bool
            if let expectedSelection = delivery.replacedSelection {
                selectionMatches = hadSelection && liveSelection == expectedSelection
            } else {
                selectionMatches = !hadSelection
            }
            let locationMatches = (delivery.capturedBefore == nil || delivery.capturedBefore == liveBefore)
                && (delivery.capturedAfter == nil || delivery.capturedAfter == liveAfter)
            guard selectionMatches && locationMatches else {
                sync(cursorMoved: true)
                return
            }
        }
        actuallyReplacedSelection = liveSelection

        // Format against the live cursor context right at insertion time in case the cursor moved while recording.
        let liveContext = dictationContext(
            for: host,
            preset: usedPreset,
            selectedTextOverride: .some(actuallyReplacedSelection)
        )
        let formatted = delivery.formatted(
            for: liveContext,
            isReplacingSelection: actuallyReplacedSelection != nil || hadSelection
        )
        guard !formatted.inserted.isEmpty else { return }
        swipeInsertion = nil
        correction = nil
        keepSpellingContext = nil
        let before = host.beforeCursor ?? ""
        let after = host.afterCursor ?? ""
        host.apply(.insert(formatted.inserted))
        if hadSelection && actuallyReplacedSelection == nil {
            dictationInsertion = nil
            sync(cursorMoved: true)
            return
        }
        let leading = String(before.suffix(20))
        let alternate = delivery.usedSmartCleanup && formatted.raw != formatted.inserted
            ? formatted.raw
            : nil
        let promptRaw = delivery.usedPromptGeneration ? delivery.rawText : nil
        dictationInsertion = DictationInsertion(
            inserted: formatted.inserted,
            alternate: alternate,
            showingCleaned: true,
            promptRaw: promptRaw,
            promptPreset: usedPreset,
            replacedSelection: actuallyReplacedSelection,
            beforeInsertion: before,
            context: String((leading + formatted.inserted).suffix(40)),
            following: String(after.prefix(20))
        )
        sync(cursorMoved: true)
        showDictationPostActions()
    }

    private func showDictationPostActions() {
        guard let active = dictationInsertion else { return }
        var actions = [(title: String, accessibilityLabel: String)]()
        if hasProAccess {
            if active.promptRaw != nil {
                actions.append(("Rewrite", "Rewrite with model"))
            } else if active.alternate != nil {
                actions.append(active.showingCleaned
                    ? ("Use raw", "Use raw transcript")
                    : ("Use cleaned", "Use cleaned transcript"))
            }
        }
        actions.append(("Undo", "Undo dictation"))
        let undoIndex = actions.count - 1
        suggestions.showDictationActions(actions) { [weak self] index in
            guard let self, let host = self.host, let current = self.dictationInsertion else { return }
            self.keyFeedback()
            if index == undoIndex {
                // Undo the entire dictated insertion and restore any replaced selection.
                let before = host.beforeCursor ?? ""
                let after = host.afterCursor ?? ""
                self.dictationInsertion = nil
                if !host.hasSelection, before.hasSuffix(current.context),
                   String(after.prefix(20)) == current.following {
                    for _ in current.inserted { host.apply(.delete) }
                    if let originalSelection = current.replacedSelection {
                        host.apply(.insert(originalSelection))
                    }
                }
                self.sync(cursorMoved: true)
                return
            }
            guard self.hasProAccess else { return }
            if let promptRaw = current.promptRaw, index == 0 {
                let before = host.beforeCursor ?? ""
                let after = host.afterCursor ?? ""
                self.dictationInsertion = nil
                guard !host.hasSelection,
                      before.hasSuffix(current.context),
                      String(after.prefix(20)) == current.following else {
                    self.sync(cursorMoved: true)
                    return
                }
                // Keep the existing draft intact until regeneration succeeds so failures,
                // timeouts, and cancellations never lose user text, and reuse the retained
                // pre-insertion cursor context even when the draft exceeds the host's cursor window.
                let rewriteContext = self.dictationContext(
                    for: host,
                    preset: current.promptPreset,
                    beforeCursorOverride: .some(current.beforeInsertion),
                    selectedTextOverride: .some(current.replacedSelection)
                )
                self.pendingRewrite = current
                let view = self.presentDictationPanel(mode: .prompt, previewContext: rewriteContext)
                self.dictationDocumentID = host.documentIdentifier
                view.microphoneView.isHidden = true
                self.dictation.regenerate(
                    rawPrompt: promptRaw,
                    context: rewriteContext,
                    isAppPreview: host.isPreview,
                    variation: true
                )
            } else if current.promptRaw == nil, current.alternate != nil, index == 0, let alternate = current.alternate {
                let before = host.beforeCursor ?? ""
                let after = host.afterCursor ?? ""
                guard !host.hasSelection,
                      before.hasSuffix(current.context),
                      String(after.prefix(20)) == current.following else {
                    self.dictationInsertion = nil
                    self.sync(cursorMoved: true)
                    return
                }
                for _ in current.inserted { host.apply(.delete) }
                host.apply(.insert(alternate))
                let leading = String(current.beforeInsertion.suffix(20))
                self.dictationInsertion = DictationInsertion(
                    inserted: alternate,
                    alternate: current.inserted,
                    showingCleaned: !current.showingCleaned,
                    promptRaw: nil,
                    promptPreset: .auto,
                    replacedSelection: current.replacedSelection,
                    beforeInsertion: current.beforeInsertion,
                    context: String((leading + alternate).suffix(40)),
                    following: String(after.prefix(20))
                )
                self.sync(cursorMoved: true)
                self.showDictationPostActions()
            }
        }
    }

    private func showPasteImageHint() {
        suggestions.showHint(
            "Tap text field to paste images",
            announcement: "Tap the text field and choose Paste to paste images.",
            duration: pasteHintDuration
        ) { [weak self] in
            guard let self else { return }
            if let activeSwipe = self.currentSwipe {
                self.showAlternatives(activeSwipe)
            } else if self.dictationInsertion != nil {
                self.showDictationPostActions()
            } else if self.host != nil {
                self.refreshSuggestions()
            }
        }
    }

    private func showPasteHelp() {
        _ = panelContent("Paste unavailable", message:
            "Turn on Allow Full Access for MonkeyBoard in Keyboard Settings to use the Paste button, or touch and hold the text field and choose Paste.")
    }
}

/// Immediate, forgiving icon button for the top toolbar so settings and dismiss trigger reliably on one tap.
private final class ToolbarActionButton: UIControl {
    var onFeedback: (() -> Void)?
    var onTap: (() -> Void)?
    var onHold: (() -> Void)? {
        didSet {
            accessibilityHint = onHold == nil ? nil : "Hold to switch language"
            accessibilityCustomActions = onHold == nil ? nil : [
                UIAccessibilityCustomAction(name: "Switch language") { [weak self] _ in
                    self?.onFeedback?()
                    self?.onHold?()
                    return true
                }
            ]
        }
    }
    private let highlightView = UIView()
    private let iconView = UIImageView()
    private let maxIconPointSize: CGFloat
    private var appearance: KeyboardAppearance = .defaultAdaptive
    private var activeTouch: UITouch?
    private var localOrigin: CGPoint?
    private var holdTask: Task<Void, Never>?
    private var cancelled = false

    init(systemImage: String, label: String, identifier: String? = nil, maxIconPointSize: CGFloat = 15.5) {
        self.maxIconPointSize = maxIconPointSize
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = label
        accessibilityIdentifier = identifier
        highlightView.isUserInteractionEnabled = false
        highlightView.layer.cornerCurve = .continuous
        addSubview(highlightView)
        iconView.image = UIImage(systemName: systemImage)
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .center
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(systemImage: String, label: String) {
        iconView.image = UIImage(systemName: systemImage)
        accessibilityLabel = label
    }

    func applyTheme(_ theme: KeyboardPreferences.Theme) {
        applyAppearance(KeyboardAppearance(
            style: theme,
            colorTheme: appearance.colorTheme,
            showsKeyBackgrounds: appearance.showsKeyBackgrounds
        ))
    }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        iconView.tintColor = appearance.palette?.toolbarIcon ?? .secondaryLabel
        updateHighlight()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let topGap: CGFloat = 3
        let bottomGap: CGFloat = 1
        let side: CGFloat = bounds.width < 44 ? 2 : 3
        let capRect = CGRect(x: side, y: topGap,
                             width: max(0, bounds.width - 2 * side),
                             height: max(0, bounds.height - topGap - bottomGap))
        highlightView.frame = capRect
        highlightView.layer.cornerRadius = min(capRect.height * 0.31, capRect.width * 0.31)
        let pointSize = min(maxIconPointSize, max(13, bounds.height * 0.48))
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        iconView.frame = capRect
    }

    override var isHidden: Bool {
        didSet {
            if isHidden, activeTouch != nil {
                cancelTracking(with: nil)
            }
        }
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight() }
    }

    private func updateHighlight() {
        iconView.alpha = isHighlighted ? 0.6 : 1
        guard isHighlighted else {
            highlightView.backgroundColor = .clear
            return
        }
        if let palette = appearance.palette {
            highlightView.backgroundColor = palette.toolbarHighlight
        } else {
            highlightView.backgroundColor = appearance.usesAdaptiveMaterial
                ? UIColor.label.withAlphaComponent(0.14)
                : .systemGray3
        }
    }

    override func accessibilityActivate() -> Bool {
        onFeedback?()
        onTap?()
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is ToolbarSwipeGestureRecognizer || gestureRecognizer is SplitPinchGestureRecognizer {
            return true
        }
        if activeTouch != nil { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // Handle touches directly so hits routed by KeyboardView.hitTest from inter-button
    // gaps, side reach, or outer margins are never dropped by UIControl's bounds check.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled else { return }
        if let existing = activeTouch, KeyButton.isStaleTouch(existing, in: event) {
            cancelTracking(with: nil)
        }
        guard activeTouch == nil, let touch = touches.first else { return }
        if beginTracking(touch, with: event) {
            activeTouch = touch
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        if !continueTracking(activeTouch, with: event) {
            self.activeTouch = nil
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        endTracking(activeTouch, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        cancelTracking(with: event)
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil, activeTouch != nil {
            activeTouch = nil
            cancelTracking(with: nil)
        }
        super.willMove(toWindow: newWindow)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        cancelled = false
        localOrigin = touch.location(in: self)
        isHighlighted = true
        onFeedback?()
        holdTask?.cancel()
        if onHold != nil {
            holdTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self, !self.cancelled else { return }
                self.holdTask = nil
                self.cancelled = true
                self.activeTouch = nil
                self.localOrigin = nil
                self.isHighlighted = false
                self.onFeedback?()
                self.onHold?()
            }
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let point = touch.location(in: self)
        if let origin = localOrigin, hypot(point.x - origin.x, point.y - origin.y) > 10 {
            holdTask?.cancel()
            holdTask = nil
        }
        if !KeyButton.isWithinTrackingBounds(point: point, bounds: bounds, origin: localOrigin, dx: -36, dy: -44) {
            holdTask?.cancel()
            holdTask = nil
            cancelled = true
            localOrigin = nil
            isHighlighted = false
            return false
        }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        holdTask?.cancel()
        holdTask = nil
        let withinBounds = touch.map {
            KeyButton.isWithinTrackingBounds(
                point: $0.location(in: self), bounds: bounds, origin: localOrigin, dx: -36, dy: -44
            )
        } ?? true
        let shouldFire = !cancelled && withinBounds
        cancelled = false
        localOrigin = nil
        isHighlighted = false
        if shouldFire { onTap?() }
    }

    override func cancelTracking(with event: UIEvent?) {
        holdTask?.cancel()
        holdTask = nil
        activeTouch = nil
        cancelled = true
        localOrigin = nil
        isHighlighted = false
    }
}

/// Horizontal single-finger swipe recognizer for the toolbar strip that stays `.possible`
/// until a qualifying notch swipe occurs, so short thumb rolls never cancel toolbar or
/// suggestion taps within their forgiving tracking bounds.
final class ToolbarSwipeGestureRecognizer: UIGestureRecognizer {
    private static let liveCommitDistance: CGFloat = 32
    private static let endCommitDistance: CGFloat = 28
    private static let flickMinDistance: CGFloat = 20
    private static let flickMinVelocity: CGFloat = 150
    private static let horizontalRatio: CGFloat = 1.0
    private static let verticalFailDistance: CGFloat = 34
    private static let verticalFailRatio: CGFloat = 0.65

    var canShift: ((Int) -> Bool)?
    var shouldYieldToSwipe: (([CGPoint]) -> Bool)?
    private(set) var direction = 0
    private var activeTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var startTime: TimeInterval = 0
    private var samples = [(point: CGPoint, time: TimeInterval)]()
    private var velocitySamples = [(velocity: CGFloat, time: TimeInterval)]()
    private var committed = false

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventingGestureRecognizer.view === view
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventedGestureRecognizer.view !== view
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if activeTouch != nil || touches.count > 1 {
            _ = processAdditionalTouch()
            return
        }
        guard let touch = touches.first, let view else {
            state = .failed
            return
        }
        activeTouch = touch
        processBegan(at: touch.location(in: view), time: touch.timestamp)
    }

    @discardableResult
    func processAdditionalTouch() -> UIGestureRecognizer.State {
        let next: UIGestureRecognizer.State = (committed || state == .began || state == .changed) ? .cancelled : .failed
        state = next
        return next
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let activeTouch, touches.contains(activeTouch), let view else { return }
        for sample in activeTouch.keyboardSamples(in: event) {
            let result = processMoved(to: sample.location(in: view), time: sample.timestamp)
            if result == .failed || result == .cancelled { break }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let activeTouch, touches.contains(activeTouch), let view else { return }
        processEnded(at: activeTouch.location(in: view), time: activeTouch.timestamp)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = (committed || state == .began || state == .changed) ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        activeTouch = nil
        startPoint = .zero
        startTime = 0
        samples.removeAll(keepingCapacity: true)
        velocitySamples.removeAll(keepingCapacity: true)
        direction = 0
        committed = false
    }

    func processBegan(at point: CGPoint, time: TimeInterval) {
        startPoint = point
        startTime = time
        samples = [(point, time)]
        velocitySamples.removeAll(keepingCapacity: true)
        direction = 0
        committed = false
    }

    @discardableResult
    func processMoved(to point: CGPoint, time: TimeInterval) -> UIGestureRecognizer.State {
        appendSample(point: point, time: time)
        if committed {
            state = .changed
            return .changed
        }
        if shouldYieldToSwipe?(samples.map(\.point)) == true {
            state = .failed
            return .failed
        }
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        if abs(dy) >= Self.verticalFailDistance && abs(dx) < abs(dy) * Self.verticalFailRatio {
            state = .failed
            return .failed
        }
        if abs(dx) >= Self.liveCommitDistance && abs(dx) >= abs(dy) * Self.horizontalRatio {
            let dir = dx < 0 ? -1 : 1
            if canShift?(dir) ?? true {
                direction = dir
                committed = true
                state = .began
                return .began
            } else {
                state = .failed
                return .failed
            }
        }
        return .possible
    }

    @discardableResult
    func processEnded(at point: CGPoint, time: TimeInterval) -> UIGestureRecognizer.State {
        appendSample(point: point, time: time)
        if committed {
            state = .ended
            return .ended
        }
        if shouldYieldToSwipe?(samples.map(\.point)) == true {
            state = .failed
            return .failed
        }
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let speed = directionalSpeed(for: dx, at: point, time: time)
        let isHorizontal = abs(dx) >= abs(dy) * Self.horizontalRatio
        let passedDistance = abs(dx) >= Self.endCommitDistance
        let passedFlick = abs(dx) >= Self.flickMinDistance && speed >= Self.flickMinVelocity
        if isHorizontal && (passedDistance || passedFlick) {
            let dir = dx < 0 ? -1 : 1
            if canShift?(dir) ?? true {
                direction = dir
                committed = true
                state = .recognized
                return .recognized
            }
        }
        state = .failed
        return .failed
    }

    private func appendSample(point: CGPoint, time: TimeInterval) {
        let isDuplicateTime: Bool
        if let last = samples.last, abs(time - last.time) <= 0.0005 {
            samples[samples.count - 1] = (point, time)
            isDuplicateTime = true
        } else {
            samples.append((point, time))
            if samples.count > 24 {
                samples.removeFirst(samples.count - 24)
            }
            isDuplicateTime = false
        }
        if !isDuplicateTime, let v = recentVelocity(at: point, time: time) {
            velocitySamples.append((v, time))
            if velocitySamples.count > 24 {
                velocitySamples.removeFirst(velocitySamples.count - 24)
            }
        }
    }

    private func recentVelocity(at point: CGPoint, time: TimeInterval) -> CGFloat? {
        guard samples.count >= 2 else { return nil }
        let cutoff = time - 0.12
        let reference = samples.first(where: { $0.time >= cutoff && $0.time < time - 0.001 })
            ?? samples.last(where: { $0.time < time - 0.001 })
        guard let reference else { return nil }
        let dt = time - reference.time
        guard dt > 0.001 else { return nil }
        return (point.x - reference.point.x) / CGFloat(dt)
    }

    private func directionalSpeed(for dx: CGFloat, at point: CGPoint, time: TimeInterval) -> CGFloat {
        guard abs(dx) > 0 else { return 0 }
        let recent = recentVelocity(at: point, time: time) ?? 0
        let recentAligned = dx > 0 ? max(0, recent) : max(0, -recent)
        let windowStart = time - 0.14
        var peakAligned: CGFloat = 0
        for sample in velocitySamples where sample.time >= windowStart {
            let aligned = dx > 0 ? max(0, sample.velocity) : max(0, -sample.velocity)
            if aligned > peakAligned { peakAligned = aligned }
        }
        let totalDt = time - startTime
        let averageAligned = totalDt > 0.001 ? abs(dx) / CGFloat(totalDt) : 0
        return max(recentAligned, peakAligned, averageAligned)
    }
}

/// Two-finger pinch/spread recognizer for splitting, merging, and exiting one-handed mode
/// on wide keyboards. Stays `.possible` until a deliberate pinch or spread crosses threshold
/// so normal two-finger typing rollover never cancels key touches, and snapshots active-swipe
/// blocking when the second finger lands rather than after UIKit pinch hysteresis.
final class SplitPinchGestureRecognizer: UIGestureRecognizer {
    private static let minPerFingerAxisTravel: CGFloat = 6

    var shouldBlockForActiveSwipe: (() -> Bool)?
    var canApply: ((_ scale: CGFloat, _ distanceDelta: CGFloat) -> Bool)?

    private(set) var scale: CGFloat = 1
    private(set) var distanceDelta: CGFloat = 0

    private var trackedTouches = [UITouch]()
    private var currentPoints = [ObjectIdentifier: CGPoint]()
    private var pairActive = false
    private var blockedByActiveSwipe = false
    private var startPointA: CGPoint = .zero
    private var startPointB: CGPoint = .zero
    private var initialSpan: CGFloat = 0
    private var committed = false

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventingGestureRecognizer.view === view
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventedGestureRecognizer.view !== view
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        let next = handleTouchesBegan(touches, with: event)
        if next != .possible {
            state = next
        }
    }

    @discardableResult
    func handleTouchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) -> UIGestureRecognizer.State {
        guard let view else { return .failed }
        pruneEndedTouches(in: event)
        if committed {
            return .possible
        }
        let sorted = touches.sorted { ObjectIdentifier($0) < ObjectIdentifier($1) }
        for touch in sorted {
            if trackedTouches.contains(where: { $0 === touch }) { continue }
            if trackedTouches.count >= 2 {
                // Three or more fingers: yield to system multi-finger editing gestures.
                return .failed
            }
            trackedTouches.append(touch)
            currentPoints[ObjectIdentifier(touch)] = touch.location(in: view)
        }
        if trackedTouches.count == 2 && !pairActive {
            let p0 = trackedTouches[0].location(in: view)
            let p1 = trackedTouches[1].location(in: view)
            currentPoints[ObjectIdentifier(trackedTouches[0])] = p0
            currentPoints[ObjectIdentifier(trackedTouches[1])] = p1
            return processPairBegan(first: p0, second: p1)
        }
        return .possible
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        let next = handleTouchesMoved(touches, with: event)
        if next != .possible {
            state = next
        }
    }

    @discardableResult
    func handleTouchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) -> UIGestureRecognizer.State {
        guard let view else { return .possible }
        var updated = false
        for touch in trackedTouches where touches.contains(touch) {
            currentPoints[ObjectIdentifier(touch)] = touch.location(in: view)
            updated = true
        }
        guard updated, trackedTouches.count == 2, pairActive else { return .possible }
        let p0 = currentPoints[ObjectIdentifier(trackedTouches[0])] ?? trackedTouches[0].location(in: view)
        let p1 = currentPoints[ObjectIdentifier(trackedTouches[1])] ?? trackedTouches[1].location(in: view)
        return processPairMoved(first: p0, second: p1)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        let next = handleTouchesEnded(touches, with: event)
        if next != .possible {
            state = next
        }
    }

    @discardableResult
    func handleTouchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) -> UIGestureRecognizer.State {
        guard let view, trackedTouches.contains(where: { touches.contains($0) }) else { return .possible }
        for touch in trackedTouches where touches.contains(touch) {
            currentPoints[ObjectIdentifier(touch)] = touch.location(in: view)
        }
        if !committed, trackedTouches.count == 2, pairActive {
            let p0 = currentPoints[ObjectIdentifier(trackedTouches[0])] ?? trackedTouches[0].location(in: view)
            let p1 = currentPoints[ObjectIdentifier(trackedTouches[1])] ?? trackedTouches[1].location(in: view)
            if processPairEnded(first: p0, second: p1) == .recognized {
                return .recognized
            }
        }
        for touch in touches {
            trackedTouches.removeAll { $0 === touch }
            currentPoints.removeValue(forKey: ObjectIdentifier(touch))
        }
        if committed {
            return trackedTouches.count < 2 ? .ended : .possible
        }
        if trackedTouches.isEmpty {
            return .failed
        }
        resetPairState()
        return .possible
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        let next = handleTouchesCancelled(touches, with: event)
        if next != .possible {
            state = next
        }
    }

    @discardableResult
    func handleTouchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) -> UIGestureRecognizer.State {
        guard trackedTouches.contains(where: { touches.contains($0) }) else { return .possible }
        for touch in touches {
            trackedTouches.removeAll { $0 === touch }
            currentPoints.removeValue(forKey: ObjectIdentifier(touch))
        }
        if committed {
            return .cancelled
        }
        if trackedTouches.isEmpty {
            return .failed
        }
        resetPairState()
        return .possible
    }

    override func reset() {
        super.reset()
        trackedTouches.removeAll(keepingCapacity: true)
        currentPoints.removeAll(keepingCapacity: true)
        resetPairState()
        scale = 1
        distanceDelta = 0
        committed = false
    }

    private func resetPairState() {
        pairActive = false
        blockedByActiveSwipe = false
        startPointA = .zero
        startPointB = .zero
        initialSpan = 0
    }

    private func pruneEndedTouches(in event: UIEvent?) {
        let allTouches = event?.allTouches
        var removedAny = false
        trackedTouches.removeAll { touch in
            let absent = allTouches?.contains(touch) == false
            let finished = !committed && (touch.phase == .ended || touch.phase == .cancelled)
            let stale = absent || finished
            if stale {
                currentPoints.removeValue(forKey: ObjectIdentifier(touch))
                removedAny = true
            }
            return stale
        }
        if removedAny && !committed && trackedTouches.count < 2 {
            resetPairState()
        }
    }

    @discardableResult
    func processPairBegan(first: CGPoint, second: CGPoint) -> UIGestureRecognizer.State {
        if shouldBlockForActiveSwipe?() == true {
            blockedByActiveSwipe = true
            pairActive = false
            return .failed
        }
        pairActive = true
        blockedByActiveSwipe = false
        startPointA = first
        startPointB = second
        initialSpan = hypot(second.x - first.x, second.y - first.y)
        scale = 1
        distanceDelta = 0
        committed = false
        return .possible
    }

    @discardableResult
    func processPairMoved(first: CGPoint, second: CGPoint) -> UIGestureRecognizer.State {
        if committed {
            updateMetrics(first: first, second: second)
            return .changed
        }
        guard pairActive, !blockedByActiveSwipe else { return .failed }
        if qualifies(first: first, second: second) {
            committed = true
            return .began
        }
        return .possible
    }

    @discardableResult
    func processPairEnded(first: CGPoint, second: CGPoint) -> UIGestureRecognizer.State {
        if committed {
            updateMetrics(first: first, second: second)
            return .ended
        }
        guard pairActive, !blockedByActiveSwipe else { return .failed }
        if qualifies(first: first, second: second) {
            committed = true
            return .recognized
        }
        return .possible
    }

    private func updateMetrics(first: CGPoint, second: CGPoint) {
        let currentSpan = hypot(second.x - first.x, second.y - first.y)
        distanceDelta = currentSpan - initialSpan
        scale = initialSpan > 1 ? (currentSpan / initialSpan) : (currentSpan > 1 ? currentSpan : 1)
    }

    private func qualifies(first: CGPoint, second: CGPoint) -> Bool {
        updateMetrics(first: first, second: second)
        guard canApply?(scale, distanceDelta) == true else { return false }
        let currentSpan = hypot(second.x - first.x, second.y - first.y)
        let axisX: CGFloat
        let axisY: CGFloat
        if initialSpan >= 12 {
            axisX = (startPointB.x - startPointA.x) / initialSpan
            axisY = (startPointB.y - startPointA.y) / initialSpan
        } else if currentSpan >= 12 {
            axisX = (second.x - first.x) / currentSpan
            axisY = (second.y - first.y) / currentSpan
        } else {
            return false
        }
        let moveAOutward = -((first.x - startPointA.x) * axisX + (first.y - startPointA.y) * axisY)
        let moveBOutward = (second.x - startPointB.x) * axisX + (second.y - startPointB.y) * axisY
        if distanceDelta > 0 {
            return moveAOutward >= Self.minPerFingerAxisTravel && moveBOutward >= Self.minPerFingerAxisTravel
        } else if distanceDelta < 0 {
            return moveAOutward <= -Self.minPerFingerAxisTravel && moveBOutward <= -Self.minPerFingerAxisTravel
        }
        return false
    }
}
