import UIKit
import UniformTypeIdentifiers

final class KeyButton: UIControl {
    let key: Key
    var onPress: ((Key, CGPoint?) -> Void)?
    enum Stroke {
        case drawing([CGPoint], touch: UITouch? = nil)
        case ended([CGPoint], fallback: Key? = nil, originFrame: CGRect? = nil, touch: UITouch? = nil)
        case cancelled
    }

    var onStroke: ((Stroke) -> Void)?
    var onSecondaryStroke: ((ObjectIdentifier, Stroke) -> Void)?
    var onTouchStarted: ((ObjectIdentifier) -> Void)?
    /// Runs before this key handles new touches so the keyboard can drop lost ones on every key.
    var onTouchesBegan: ((Set<UITouch>, UIEvent?) -> Void)?
    /// Hands back the touches in a move or lift that belong to this key, the oldest press first.
    /// The keyboard sends the others to the keys their fingers are on.
    var routeTouches: ((Set<UITouch>, UITouch.Phase, UIEvent?, (UITouch) -> Void) -> Void)?
    var canBeginRescueStroke: ((CGPoint) -> Bool)?
    var shouldStartRescueSwipe: (([CGPoint]) -> Bool)?
    var prefersFastSwipeStart: (() -> Bool)?
    var hasEnteredOtherLetterKey: ((CGPoint, CGPoint) -> Bool)?
    var shouldPromoteCancelledPreviewSwipe: (([CGPoint]) -> Bool)?
    var hitInsets = UIEdgeInsets.zero
    var columnPitch: CGFloat?
    private var stroke = [CGPoint]()
    private var swiping = false
    private var isRescueStroke = false
    private var previewCancelledForSwipe = false
    private var deferredBackspace = false
    private var deferredSpaceDrag = false
    private var primaryTouch: UITouch?
    private var primaryStart: TimeInterval = 0
    /// Where a finger landed when UIKit reports it through an older touch, which may have moved on since.
    private var landing: UITouch?
    private struct SecondaryStroke {
        weak var touch: UITouch?
        let start: TimeInterval
        var points: [CGPoint]
        var swiping: Bool
        var canSwipe: Bool
        var isRescue: Bool
        var cursorAnchor: CGFloat
        var dragging: Bool
        var deferredSpaceDrag: Bool
    }
    private var secondaryStrokes = [ObjectIdentifier: SecondaryStroke]()
    var onSettings: (() -> Void)?
    var onDeleteWord: (() -> Void)?
    var language: KeyboardLanguage = .english
    var spaceTitle: String?
    private var currentShift: TypingState.Shift = .off
    var onPromptDictation: (() -> Void)? {
        didSet {
            guard key == .voice else { return }
            accessibilityCustomActions = onPromptDictation == nil ? nil : [
                UIAccessibilityCustomAction(name: "Prompt to write") { [weak self] _ in
                    self?.onPromptDictation?()
                    return true
                }
            ]
        }
    }
    var onFeedback: (() -> Void)?
    var holdMilliseconds = 300
    var showsPressPopup = true
    var onPaste: ((String) -> Void)?
    /// Runs as a paste begins, while its clipboard item is still current. Returns a handler for the loaded text.
    var onPasteBegan: (() -> ((String) -> Void)?)?
    /// Opens clipboard history when Paste is held. Nil leaves a hold to act like a tap.
    var onClipboardHistory: (() -> Void)? {
        didSet {
            pasteHold?.isEnabled = onClipboardHistory != nil
            if let pasteControl { syncPasteAccessibility(for: pasteControl) }
        }
    }
    private var pasteHold: UILongPressGestureRecognizer?
    private(set) var pasteControl: UIPasteControl?
    private(set) var allowsPaste = true
    private(set) var hasImageOnlyClipboard = false
    private var pasteControlNeedsWindowRefresh = false
    let inToolbar: Bool
    let hold: Key.Hold?
    /// The digit pad draws digits at letter size and spaces every key evenly.
    var onDigitPad = false
    var onMoveCursor: ((Int) -> Void)?

    private static let classicCapColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.33, alpha: 1) : .white
    }
    private static let adaptivePasteColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.36, alpha: 0.86) : UIColor(white: 1, alpha: 0.86)
    }
    private(set) var appearance: KeyboardAppearance
    var theme: KeyboardPreferences.Theme { appearance.style }
    private let cap = UIView()
    var capBackgroundColor: UIColor? { cap.backgroundColor }
    private(set) var capEffectView: UIVisualEffectView?
    private var capTintView: UIView?
    private var capHighlightView: UIView?
    private var effectAppliedAsAction: Bool?
    private var effectAppliedStyle: UIUserInterfaceStyle?
    private var effectAppliedPalette: KeyboardPalette?
    private var lastAppliedUsesAdaptiveMaterial: Bool?
    private let title = UILabel()
    private let hint = UILabel()
    private let icon = UIImageView()
    private var preview: UILabel?
    private(set) var pressPopup: KeyPopupView?
    private var dismissPopupTask: Task<Void, Never>?
    private var punctuationPicker: PunctuationPickerView?
    private var pickerAnchorPoint: CGPoint?
    private var pickerMoved = false
    private var touchOrigin: CGPoint?
    private var localTouchOrigin: CGPoint?
    private var pending: Task<Void, Never>?
    private var cursorAnchor: CGFloat = 0
    private var dragging = false
    private var cancelled = false
    private var isAction = false
    private var isNumber = false

    private var isCharacterKey: Bool {
        if case .text = key { return true }
        return key == .space
    }

    /// Visual keycap frame expressed in superview coordinates, used by forgiving hit-testing
    /// so asymmetric breathing gaps (Shift/Z and M/Delete) do not skew touch targets.
    var capFrameInSuperview: CGRect {
        computedCapRect(for: bounds).offsetBy(dx: frame.minX, dy: frame.minY)
    }

    private var routesPasteToNativeControl: Bool {
        allowsPaste && !hasImageOnlyClipboard
    }

    /// Preferred view to receive toolbar-strip touches routed to this button.
    var preferredToolbarHitTarget: UIView {
        if let pasteControl, routesPasteToNativeControl, pasteControl.isEnabled { return pasteControl }
        return self
    }

    static let pasteAcceptableTypeIdentifiers: [String] = {
        var types = [String]()
        var seen = Set<String>()
        func append(_ identifiers: [String]) {
            for identifier in identifiers where seen.insert(identifier).inserted {
                types.append(identifier)
            }
        }
        append(NSString.readableTypeIdentifiersForItemProvider)
        append(NSURL.readableTypeIdentifiersForItemProvider)
        append(NSAttributedString.readableTypeIdentifiersForItemProvider)
        append([UTType.text.identifier, UTType.url.identifier])
        return types
    }()

    static func makePasteConfiguration() -> UIPasteConfiguration {
        UIPasteConfiguration(acceptableTypeIdentifiers: pasteAcceptableTypeIdentifiers)
    }

    static func canLoadText(from provider: NSItemProvider) -> Bool {
        provider.canLoadObject(ofClass: NSString.self)
            || provider.canLoadObject(ofClass: NSURL.self)
            || provider.canLoadObject(ofClass: NSAttributedString.self)
            || provider.hasItemConformingToTypeIdentifier(UTType.text.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
    }

    static func pasteControlConfiguration(
        for appearance: KeyboardAppearance,
        inToolbar: Bool
    ) -> UIPasteControl.Configuration {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconOnly
        if let palette = appearance.palette {
            config.baseForegroundColor = palette.keyText
            config.baseBackgroundColor = appearance.usesAdaptiveMaterial
                ? palette.adaptivePasteBackground
                : palette.pasteBackground
        } else {
            config.baseForegroundColor = .label
            config.baseBackgroundColor = appearance.usesAdaptiveMaterial ? Self.adaptivePasteColor : Self.classicCapColor
        }
        config.cornerRadius = inToolbar ? 9 : 12
        return config
    }

    private func makePasteControl() -> UIPasteControl {
        let config = Self.pasteControlConfiguration(for: appearance, inToolbar: inToolbar)
        let control = UIPasteControl(configuration: config)
        // Keep the icon-only control compact and independent of Dynamic Type.
        control.traitOverrides.preferredContentSizeCategory = inToolbar ? .small : .large
        let nativeActive = routesPasteToNativeControl
        control.target = nativeActive ? self : nil
        control.isEnabled = nativeActive
        control.isUserInteractionEnabled = nativeActive
        control.isAccessibilityElement = nativeActive
        control.accessibilityElementsHidden = !nativeActive
        control.accessibilityLabel = "Paste"
        control.accessibilityIdentifier = "pasteText"
        return control
    }

    private func layoutPasteControl(_ control: UIPasteControl) {
        if inToolbar {
            let width = max(40, bounds.width)
            let height = max(34, bounds.height)
            control.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                   width: width, height: height)
        } else {
            let width = min(bounds.width, max(36, cap.bounds.width))
            let height = min(bounds.height, max(36, cap.bounds.height))
            control.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                   width: width, height: height)
        }
    }

    private func syncPasteAccessibility(for control: UIPasteControl) {
        let nativeActive = routesPasteToNativeControl
        control.isUserInteractionEnabled = nativeActive
        control.isAccessibilityElement = nativeActive
        control.accessibilityElementsHidden = !nativeActive
        isAccessibilityElement = !nativeActive
        let actions = onClipboardHistory == nil ? nil : [
            UIAccessibilityCustomAction(name: "Clipboard history") { [weak self] _ in
                guard let open = self?.onClipboardHistory else { return false }
                open()
                return true
            }
        ]
        control.accessibilityCustomActions = actions
        control.accessibilityHint = actions == nil ? nil : "Hold for clipboard history"
        accessibilityCustomActions = actions
        if nativeActive {
            accessibilityHint = nil
        } else {
            accessibilityLabel = "Paste"
            accessibilityIdentifier = "pasteText"
            accessibilityHint = allowsPaste
                ? "Images cannot be pasted from the keyboard. Activate for instructions."
                : "Unavailable without Full Access. Activate for instructions."
        }
    }

    /// Keeps UIPasteControl's enabled/lit-up state in sync with Full Access and external pasteboard updates.
    func refreshPasteControl(allowsPaste: Bool, hasImageOnlyClipboard: Bool = false, rebuildControl: Bool = false) {
        guard key == .paste else { return }
        let nextImageOnly = allowsPaste && hasImageOnlyClipboard
        let availabilityChanged = self.allowsPaste != allowsPaste || self.hasImageOnlyClipboard != nextImageOnly
        self.allowsPaste = allowsPaste
        self.hasImageOnlyClipboard = nextImageOnly
        guard let existing = pasteControl else { return }
        if !routesPasteToNativeControl {
            pasteControlNeedsWindowRefresh = false
            existing.target = nil
            existing.isEnabled = false
            syncPasteAccessibility(for: existing)
            return
        }
        if rebuildControl || availabilityChanged {
            if window == nil {
                pasteControlNeedsWindowRefresh = true
                existing.target = self
                existing.isEnabled = true
                syncPasteAccessibility(for: existing)
                return
            }
            guard !existing.isTracking else { return }
            pasteControlNeedsWindowRefresh = false
            existing.removeFromSuperview()
            let replacement = makePasteControl()
            addSubview(replacement)
            pasteControl = replacement
            syncPasteAccessibility(for: replacement)
            if !bounds.isEmpty {
                layoutPasteControl(replacement)
            }
            setNeedsLayout()
        } else {
            if existing.target !== self { existing.target = self }
            if !existing.isEnabled { existing.isEnabled = true }
            syncPasteAccessibility(for: existing)
        }
    }

    static func horizontalInset(forPitch pitch: CGFloat) -> CGFloat {
        pitch < 36 ? 2.0 : 2.5
    }

    private func computedCapRect(for rect: CGRect) -> CGRect {
        let gap = inToolbar ? 1.5 : min(3.0, max(rect.height < 26 ? 1.5 : 2.0, (rect.height - 22) * 0.10))
        let pitch = columnPitch ?? rect.width
        let side = Self.horizontalInset(forPitch: pitch)
        var leftInset = side
        var rightInset = side
        if (key == .shift || key == .more) && rect.width > 56 {
            rightInset = side + (pitch >= 52 ? 4.5 : 4.0)
        } else if key == .backspace && rect.width > 56 && !onDigitPad {
            leftInset = side + (pitch >= 52 ? 4.5 : 4.0)
        }
        return CGRect(x: leftInset, y: gap,
                      width: max(0, rect.width - leftInset - rightInset),
                      height: max(0, rect.height - 2 * gap))
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = CGRect(
            x: bounds.minX - hitInsets.left,
            y: bounds.minY - hitInsets.top,
            width: bounds.width + hitInsets.left + hitInsets.right,
            height: bounds.height + hitInsets.top + hitInsets.bottom
        )
        return expanded.contains(point)
    }

    init(key: Key, inToolbar: Bool, appearance: KeyboardAppearance, hold: Key.Hold?) {
        self.inToolbar = inToolbar
        self.hold = hold
        self.key = key
        self.appearance = appearance
        super.init(frame: .zero)
        isMultipleTouchEnabled = key != .globe && !inToolbar
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        cap.isUserInteractionEnabled = false
        cap.layer.cornerCurve = .continuous
        addSubview(cap)
        title.textAlignment = .center
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.65
        cap.addSubview(title)
        icon.contentMode = .center
        cap.addSubview(icon)
        if key == .paste {
            pasteConfiguration = Self.makePasteConfiguration()
            let control = makePasteControl()
            addSubview(control)
            pasteControl = control
            isAccessibilityElement = false
            // UIPasteControl tracks its own touches. A recognizer on its container can
            // still time the hold, and cancels the touch so releasing it doesn't paste.
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(pasteHeld(_:)))
            hold.minimumPressDuration = 0.42
            hold.isEnabled = false
            addGestureRecognizer(hold)
            pasteHold = hold
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyButton, _: UITraitCollection) in
            view.updateColor()
        }
        if key == .symbols {
            accessibilityHint = "Hold for keyboard settings"
            accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Keyboard settings") { [weak self] _ in
                self?.onSettings?()
                return true
            }]
        }
        if let alternate = hold?.symbol {
            hint.text = alternate
            hint.textColor = .label.withAlphaComponent(0.74)
            hint.textAlignment = alternate.count > 1 ? .right : .center
            hint.adjustsFontSizeToFitWidth = true
            hint.minimumScaleFactor = 0.6
            cap.addSubview(hint)
            if let picker = hold?.picker {
                accessibilityHint = "Hold for punctuation"
                let ordered = picker.reversed().flatMap { $0.reversed() }
                accessibilityCustomActions = ordered.map { symbol in
                    UIAccessibilityCustomAction(name: "Insert \(symbol)") { [weak self] _ in
                        self?.onPress?(.text(symbol), nil)
                        return true
                    }
                }
            } else {
                accessibilityHint = "Hold for \(alternate)"
                accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: "Insert \(alternate)") { [weak self] _ in
                        self?.onPress?(.text(alternate), nil)
                        return true
                    }
                ]
            }
        }
    }

    convenience init(key: Key, inToolbar: Bool, appearance: KeyboardAppearance) {
        self.init(key: key, inToolbar: inToolbar, appearance: appearance, hold: key.hold)
    }

    convenience init(key: Key, inToolbar: Bool, theme: KeyboardPreferences.Theme = .adaptive) {
        self.init(key: key, inToolbar: inToolbar, appearance: KeyboardAppearance(style: theme))
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(shift: TypingState.Shift, layer: Layer, returnType: UIReturnKeyType, showHints: Bool,
                   returnsToPad: Bool = false, language: KeyboardLanguage = .english, spaceTitle: String? = nil) {
        self.language = language
        self.spaceTitle = spaceTitle
        self.currentShift = shift
        hint.isHidden = !showHints
        var label: String
        var symbol: String?
        isAction = false
        switch key {
        case .text(let value):
            label = key.isLetter(in: language) && shift != .off && language.hasCase ? language.uppercased(value) : value
            isNumber = value.first?.isNumber == true
        case .space:
            label = spaceTitle ?? "Space"
        case .shift:
            if let shiftLabels = language.noCaseShiftLabels {
                label = shift == .off ? shiftLabels.off : shiftLabels.on
                symbol = nil
                accessibilityValue = shift == .off ? "Off" : "On"
            } else {
                label = shift == .locked ? "Caps Lock" : "Shift"
                symbol = shift == .locked ? "capslock.fill" : (shift == .once ? "shift.fill" : "shift")
                accessibilityValue = shift == .off ? "Off" : "On"
            }
        case .globe:
            label = "Next keyboard"
            symbol = "globe"
        case .paste:
            label = "Paste"
        case .voice:
            label = "Dictate"
            symbol = "mic"
            accessibilityHint = onPromptDictation == nil ? "Tap to dictate" : "Tap to dictate, or hold to prompt the on-device model"
        case .backspace:
            label = "Delete"
            symbol = "delete.left"
        case .symbols:
            // Number fields return to the digit pad, which has no symbols.
            label = returnsToPad ? "123" : "?123"
        case .letters:
            label = "ABC"
        case .more:
            label = layer == .more ? "?123" : "=\\<"
        case .enter:
            isAction = true
            switch returnType {
            case .search, .google, .yahoo:
                label = "Search"
                symbol = "magnifyingglass"
            case .send:
                label = "Send"
                symbol = "paperplane.fill"
            case .go:
                label = "Go"
                symbol = "arrow.right"
            case .next:
                label = "Next"
                symbol = "arrow.right.to.line"
            case .done:
                label = "Done"
                symbol = "checkmark"
            case .continue:
                label = "Continue"
                symbol = "arrow.right"
            // No symbol clearly means "join", so it keeps its text.
            case .join: label = "Join"
            default:
                label = "Return"
                symbol = "return"
                isAction = false
            }
        }
        title.text = symbol == nil && key != .paste && (key != .space || spaceTitle != nil) ? label : nil
        if key == .space && spaceTitle != nil {
            title.textColor = appearance.palette?.hintText ?? .secondaryLabel
        } else {
            title.textColor = isAction ? .white : .label
        }
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.tintColor = inToolbar ? .secondaryLabel : (isAction ? .white : .label)
        accessibilityLabel = key == .space ? (spaceTitle.map { "Space, \($0)" } ?? "Space") : label
        let identifier: String
        if key == .space {
            identifier = "space"
        } else if key == .shift {
            identifier = shift == .locked ? "caps lock" : "shift"
        } else {
            identifier = label == "?123" ? "123" : (key == .more ? "#+=" : label.lowercased())
        }
        accessibilityIdentifier = key == .paste ? "pasteText" : "key." + identifier
        if isHighlighted, dismissPopupTask == nil, let popup = pressPopup, let text = title.text, !text.isEmpty {
            popup.updateText(text)
        }
        updateColor()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Match Apple's wider breathing gap between Shift and Z, and between M and Delete.
        cap.frame = computedCapRect(for: bounds)
        if let pasteControl {
            layoutPasteControl(pasteControl)
        }
        let width = cap.bounds.width
        let height = cap.bounds.height
        let radius = min(10.5, min(height, width) * 0.27)
        cap.layer.cornerRadius = radius
        if let capEffectView {
            capEffectView.frame = cap.bounds
            if #available(iOS 26.0, *) {
                capEffectView.cornerConfiguration = .uniformCorners(radius: .fixed(radius))
            } else {
                capEffectView.layer.cornerRadius = radius
            }
        }
        if let capTintView {
            capTintView.frame = cap.bounds
        }
        if let capHighlightView {
            capHighlightView.frame = cap.bounds
            capHighlightView.layer.cornerRadius = radius
        }
        let letterSize: CGFloat = min(22, min(height * 0.56, width * 0.63))
        let numberSize: CGFloat = min(16, min(height * 0.58, width * 0.58))
        let symbolSize: CGFloat = min(22, min(height * 0.62, width * 0.66))
        let isKeyLetter = key.isLetter(in: language)
        let size: CGFloat
        if case .text = key {
            size = onDigitPad ? min(26, height * 0.56)
                : (isKeyLetter ? letterSize : (isNumber ? numberSize : symbolSize))
        } else if key == .space {
            size = min(13, height * 0.34)
        } else {
            size = 16
        }
        title.font = .systemFont(ofSize: size, weight: isKeyLetter || onDigitPad ? .regular : .medium)
        let showsHint = hint.text != nil && !hint.isHidden
        let hintTop: CGFloat = height > 34 ? 1 : 0
        if width < 34 {
            // One-handed and small-phone caps: shrink the hint with the cap and tuck it into the
            // corner, then drop the centered letter below it so the two never share a line.
            let hintSize = min(12, height * 0.31, width * 0.33)
            let hintSide = ceil(hintSize) + 2
            title.frame = cap.bounds.insetBy(dx: 2, dy: 0).offsetBy(dx: 0, dy: showsHint ? min(4, height * 0.1) : 0)
            hint.font = .systemFont(ofSize: hintSize, weight: .semibold)
            hint.frame = CGRect(x: width - hintSide - 1, y: hintTop, width: hintSide, height: hintSide)
        } else {
            let offset: CGFloat = showsHint ? 1.5 : 0
            title.frame = cap.bounds.insetBy(dx: 2, dy: 0).offsetBy(dx: -offset / 2, dy: offset)
            hint.font = .systemFont(ofSize: min(12, height * 0.31), weight: .semibold)
            hint.frame = CGRect(x: width - 16, y: hintTop, width: 14, height: 14)
        }
        if let text = hint.text, text.count > 1 {
            hint.frame = CGRect(x: 2, y: hintTop, width: max(0, width - 5), height: hint.frame.height)
        } else if hint.text == "," {
            // Raised to the corner, a comma reads as the apostrophe on C. Set it on the main character's baseline.
            let baseline = title.frame.midY + (title.font.ascender + title.font.descender) / 2
            hint.font = .systemFont(ofSize: min(15, height * 0.36), weight: .semibold)
            let line = hint.font.lineHeight
            // Balance the pair on narrow caps, where @ nearly fills the width.
            if width < 44 { title.frame = title.frame.offsetBy(dx: -2.5, dy: 0) }
            hint.frame = CGRect(x: width - 11, y: baseline - hint.font.ascender, width: 8, height: line)
        }
        if inToolbar {
            let pointSize = min(15.5, max(13, bounds.height * 0.48))
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            icon.frame = cap.bounds
        } else {
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: min(20, height * 0.55))
            icon.frame = cap.bounds
        }
    }

    override var isHidden: Bool {
        didSet {
            if isHidden && (primaryTouch != nil || !secondaryStrokes.isEmpty) {
                cancelAllTracking()
            }
        }
    }

    override var isHighlighted: Bool {
        didSet { updateColor() }
    }

    func applyTheme(_ theme: KeyboardPreferences.Theme) {
        applyAppearance(KeyboardAppearance(
            style: theme,
            colorTheme: appearance.colorTheme,
            showsKeyBackgrounds: appearance.showsKeyBackgrounds
        ))
    }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        let usesAdaptiveMaterial = appearance.usesAdaptiveMaterial
        guard self.appearance != appearance || lastAppliedUsesAdaptiveMaterial != usesAdaptiveMaterial else { return }
        self.appearance = appearance
        lastAppliedUsesAdaptiveMaterial = usesAdaptiveMaterial
        updateColor()
        setNeedsLayout()
    }

    private func updateColor() {
        let adaptive = appearance.usesAdaptiveMaterial
        let showsCapBackground = appearance.showsKeyBackgrounds || isAction
        let isBorderlessKey = !showsCapBackground && !inToolbar && key != .paste
        let isBorderlessPressed = isBorderlessKey && isHighlighted && pressPopup == nil
        let usesAdaptiveCap = adaptive && showsCapBackground && key != .paste && !inToolbar
        let usesSolidPressedCap = !usesAdaptiveCap && !isBorderlessKey && !inToolbar && key != .paste && isHighlighted && pressPopup == nil
        let palette = appearance.palette
        if let palette {
            if isBorderlessPressed {
                title.textColor = palette.borderlessPressedKeyText
                icon.tintColor = palette.borderlessPressedKeyText
                hint.textColor = palette.borderlessPressedHintText
            } else if isBorderlessKey {
                title.textColor = palette.suggestionText
                icon.tintColor = palette.suggestionText
                hint.textColor = palette.panelSecondaryText
            } else if usesSolidPressedCap {
                title.textColor = palette.pressedKeyText
                icon.tintColor = palette.pressedKeyText
                hint.textColor = palette.pressedHintText
            } else {
                title.textColor = isAction ? palette.actionText : (isCharacterKey ? palette.keyText : palette.modifierText)
                icon.tintColor = inToolbar ? palette.toolbarIcon : (isAction ? palette.actionText : palette.modifierText)
                hint.textColor = palette.hintText
            }
        } else {
            if isBorderlessKey || usesSolidPressedCap {
                title.textColor = .label
                icon.tintColor = .label
            } else {
                title.textColor = isAction ? .white : .label
                icon.tintColor = inToolbar ? .secondaryLabel : (isAction ? .white : .label)
            }
            hint.textColor = .label.withAlphaComponent(0.74)
        }

        guard usesAdaptiveCap else {
            capEffectView?.removeFromSuperview()
            capEffectView = nil
            capTintView = nil
            capHighlightView?.removeFromSuperview()
            capHighlightView = nil
            effectAppliedAsAction = nil
            effectAppliedStyle = nil
            effectAppliedPalette = nil
            if key == .paste || (inToolbar && !isHighlighted) {
                cap.backgroundColor = .clear
            } else if isBorderlessKey {
                if isHighlighted && pressPopup == nil {
                    cap.backgroundColor = palette?.toolbarHighlight ?? UIColor.label.withAlphaComponent(0.14)
                } else if key == .space {
                    let dark = palette?.isDark ?? (traitCollection.userInterfaceStyle == .dark)
                    cap.backgroundColor = palette?.borderlessSpaceCap
                        ?? UIColor.label.withAlphaComponent(dark ? 0.13 : 0.08)
                } else {
                    cap.backgroundColor = .clear
                }
            } else if isHighlighted && pressPopup == nil {
                if let palette {
                    cap.backgroundColor = inToolbar ? palette.toolbarHighlight : palette.keyCapPressed
                } else {
                    cap.backgroundColor = (inToolbar && adaptive)
                        ? UIColor.label.withAlphaComponent(0.14)
                        : .systemGray3
                }
            } else if isAction {
                cap.backgroundColor = palette?.actionCap ?? .systemBlue
            } else if let palette {
                cap.backgroundColor = isCharacterKey ? palette.keyCap : palette.modifierCap
            } else {
                cap.backgroundColor = Self.classicCapColor
            }
            return
        }

        cap.backgroundColor = .clear
        let effectView: UIVisualEffectView
        if let existing = capEffectView {
            effectView = existing
        } else {
            effectView = UIVisualEffectView(effect: nil)
            effectView.isUserInteractionEnabled = false
            effectView.frame = cap.bounds
            cap.insertSubview(effectView, at: 0)
            capEffectView = effectView
        }
        let highlightView: UIView
        if let existing = capHighlightView {
            highlightView = existing
        } else {
            highlightView = UIView()
            highlightView.isUserInteractionEnabled = false
            highlightView.frame = cap.bounds
            highlightView.layer.cornerCurve = .continuous
            cap.insertSubview(highlightView, aboveSubview: effectView)
            capHighlightView = highlightView
        }

        let style = traitCollection.userInterfaceStyle
        let dark = palette?.isDark ?? (style == .dark)
        if effectView.effect == nil || effectAppliedAsAction != isAction || effectAppliedStyle != style || effectAppliedPalette != palette {
            effectAppliedAsAction = isAction
            effectAppliedStyle = style
            effectAppliedPalette = palette
            if #available(iOS 26.0, *) {
                let glass = UIGlassEffect(style: .regular)
                if let palette {
                    if isAction {
                        glass.tintColor = palette.adaptiveActionTint
                    } else if isCharacterKey {
                        glass.tintColor = palette.adaptiveCharacterTint
                    } else {
                        glass.tintColor = palette.adaptiveModifierTint
                    }
                } else if isAction {
                    glass.tintColor = UIColor.systemBlue.withAlphaComponent(0.78)
                } else if isCharacterKey {
                    glass.tintColor = dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 1, alpha: 0.45)
                } else {
                    glass.tintColor = dark ? UIColor(white: 0.05, alpha: 0.12) : UIColor(white: 0.5, alpha: 0.10)
                }
                effectView.effect = glass
            } else {
                effectView.effect = UIBlurEffect(style: .systemThinMaterial)
                effectView.clipsToBounds = true
                effectView.layer.cornerCurve = .continuous
                effectView.layer.borderWidth = 0.5
                effectView.layer.borderColor = (palette?.pressPopupStroke
                    ?? (dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 1, alpha: 0.5))).cgColor
                let tintView: UIView
                if let existing = capTintView {
                    tintView = existing
                } else {
                    tintView = UIView(frame: effectView.contentView.bounds)
                    tintView.isUserInteractionEnabled = false
                    effectView.contentView.addSubview(tintView)
                    capTintView = tintView
                }
                if let palette {
                    if isAction {
                        tintView.backgroundColor = palette.adaptiveActionTint
                    } else if isCharacterKey {
                        tintView.backgroundColor = palette.adaptiveCharacterTint
                    } else {
                        tintView.backgroundColor = palette.adaptiveModifierTint
                    }
                } else if isAction {
                    tintView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.78)
                } else if isCharacterKey {
                    tintView.backgroundColor = dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 1, alpha: 0.52)
                } else {
                    tintView.backgroundColor = dark ? UIColor(white: 1, alpha: 0.07) : UIColor(white: 0.45, alpha: 0.12)
                }
            }
        }

        if isHighlighted && pressPopup == nil {
            highlightView.backgroundColor = palette?.toolbarHighlight
                ?? (dark ? UIColor(white: 1, alpha: 0.24) : UIColor(white: 0, alpha: 0.14))
        } else {
            highlightView.backgroundColor = .clear
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, alpha >= 0.01, self.point(inside: point, with: event) else {
            return nil
        }
        if key == .paste {
            if let pasteControl, routesPasteToNativeControl, pasteControl.isEnabled {
                return pasteControl
            }
            return self
        }
        return super.hitTest(point, with: event)
    }

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        allowsPaste && itemProviders.contains(where: Self.canLoadText(from:))
    }

    static func loadPasteText(from itemProviders: [NSItemProvider]) async -> String? {
        var parts = [String]()
        parts.reserveCapacity(itemProviders.count)
        for provider in itemProviders {
            if let text = await loadText(from: provider), !text.isEmpty {
                parts.append(text)
            }
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "\n")
    }

    private static let richTextTypeIdentifiers: [String] = [
        UTType.rtf.identifier,
        UTType.rtfd.identifier,
        UTType.flatRTFD.identifier,
        UTType.html.identifier,
        UTType.webArchive.identifier,
        "com.apple.uikit.attributedstring"
    ]

    private static func hasRichTextRepresentation(_ provider: NSItemProvider) -> Bool {
        richTextTypeIdentifiers.contains { provider.hasItemConformingToTypeIdentifier($0) }
    }

    private static func loadText(from provider: NSItemProvider) async -> String? {
        let isRichText = hasRichTextRepresentation(provider)
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
           provider.canLoadObject(ofClass: NSString.self),
           let plain = await loadNSString(from: provider), !plain.contains("\0") {
            let normalized = isRichText ? plain.replacingOccurrences(of: "\u{FFFC}", with: "") : plain
            if !normalized.isEmpty { return normalized }
            if isRichText { return nil }
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadDataString(from: provider, typeIdentifier: UTType.url.identifier, asURL: true),
           !url.isEmpty {
            return url
        }
        if provider.canLoadObject(ofClass: NSURL.self),
           let url = await loadNSURLString(from: provider), !url.isEmpty,
           !url.hasPrefix("bplist00") {
            return url
        }
        if provider.canLoadObject(ofClass: NSString.self),
           let string = await loadNSString(from: provider), !string.contains("\0") {
            let normalized = isRichText ? string.replacingOccurrences(of: "\u{FFFC}", with: "") : string
            if !normalized.isEmpty { return normalized }
            if isRichText { return nil }
        }
        if provider.canLoadObject(ofClass: NSAttributedString.self),
           let attributed = await loadAttributedString(from: provider), !attributed.contains("\0") {
            // Return even when stripping attachment placeholders leaves an empty string so
            // rich-text items never fall through to raw UTType.text serialization (e.g. RTF markup).
            return attributed.isEmpty ? nil : attributed
        }
        if !isRichText,
           provider.hasItemConformingToTypeIdentifier(UTType.text.identifier),
           let text = await loadDataString(from: provider, typeIdentifier: UTType.text.identifier, asURL: false),
           !text.isEmpty {
            return text
        }
        return nil
    }

    private static func loadNSString(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                continuation.resume(returning: object as? String)
            }
        }
    }

    private static func loadNSURLString(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                continuation.resume(returning: (object as? URL)?.absoluteString)
            }
        }
    }

    private static func loadAttributedString(from provider: NSItemProvider) async -> String? {
        let raw: String? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSAttributedString.self) { object, _ in
                continuation.resume(returning: (object as? NSAttributedString)?.string)
            }
        }
        // Strip inline attachment placeholder characters (\u{FFFC}) when inserting into plain text.
        return raw?.replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    private static func loadDataString(from provider: NSItemProvider, typeIdentifier: String, asURL: Bool) async -> String? {
        let data: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data, !data.isEmpty else { return nil }
        if asURL {
            if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) {
                if let list = plist as? [Any], let first = list.first as? String, !first.isEmpty {
                    return first
                }
                if let text = plist as? String, !text.isEmpty {
                    return text
                }
            }
            if data.starts(with: Data("bplist".utf8)) {
                return nil
            }
            if let url = URL(dataRepresentation: data, relativeTo: nil),
               !url.absoluteString.isEmpty, !url.absoluteString.hasPrefix("bplist00") {
                return url.absoluteString
            }
        }
        let prefersUTF16 = provider.registeredTypeIdentifiers.contains {
            $0 == UTType.utf16PlainText.identifier || $0 == UTType.utf16ExternalPlainText.identifier
        }
        return decodeTextData(data, prefersUTF16: prefersUTF16)
    }

    private static func utf16Validation(_ bytes: [UInt8], littleEndian: Bool) -> (valid: Bool, surrogatePairs: Int, asciiCount: Int) {
        guard bytes.count >= 2, bytes.count.isMultiple(of: 2) else { return (false, 0, 0) }
        var index = 0
        var surrogatePairs = 0
        var asciiCount = 0
        while index < bytes.count {
            let unit: UInt16 = littleEndian
                ? (UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8))
                : ((UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1]))
            if unit == 0 { return (false, 0, 0) }
            if (0xD800...0xDBFF).contains(unit) {
                guard index + 2 < bytes.count else { return (false, 0, 0) }
                let low: UInt16 = littleEndian
                    ? (UInt16(bytes[index + 2]) | (UInt16(bytes[index + 3]) << 8))
                    : ((UInt16(bytes[index + 2]) << 8) | UInt16(bytes[index + 3]))
                guard (0xDC00...0xDFFF).contains(low) else { return (false, 0, 0) }
                surrogatePairs += 1
                index += 4
                continue
            }
            if (0xDC00...0xDFFF).contains(unit) {
                return (false, 0, 0)
            }
            if unit == 0x0009 || unit == 0x000A || unit == 0x000D || (0x0020...0x007E).contains(unit) {
                asciiCount += 1
            }
            index += 2
        }
        return (true, surrogatePairs, asciiCount)
    }

    static func decodeTextData(_ data: Data, prefersUTF16: Bool = false) -> String? {
        guard !data.isEmpty else { return nil }
        let bytes = [UInt8](data)
        // Respect explicit Unicode BOM markers first.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(bytes: bytes.dropFirst(3), encoding: .utf8)
        }
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            return String(data: data, encoding: .utf16)
        }
        let hasEmbeddedNul = bytes.contains(0)
        let utf8Decoded = hasEmbeddedNul ? nil : String(data: data, encoding: .utf8)
        if !prefersUTF16, let utf8Decoded {
            return utf8Decoded
        }
        if bytes.count >= 2, bytes.count.isMultiple(of: 2) {
            let le = utf16Validation(bytes, littleEndian: true)
            let be = utf16Validation(bytes, littleEndian: false)
            if le.valid || be.valid {
                let useLE: Bool
                if le.valid && !be.valid {
                    useLE = true
                } else if be.valid && !le.valid {
                    useLE = false
                } else if le.surrogatePairs != be.surrogatePairs {
                    useLE = le.surrogatePairs > be.surrogatePairs
                } else if le.asciiCount != be.asciiCount {
                    useLE = le.asciiCount > be.asciiCount
                } else {
                    useLE = true
                }
                if let decoded = String(data: data, encoding: useLE ? .utf16LittleEndian : .utf16BigEndian) {
                    return decoded
                }
            }
        }
        if let utf8Decoded {
            return utf8Decoded
        }
        var converted: NSString?
        let encoding = NSString.stringEncoding(
            for: data,
            encodingOptions: nil,
            convertedString: &converted,
            usedLossyConversion: nil
        )
        if encoding != 0, let text = converted as String? {
            return text
        }
        return String(data: data, encoding: .utf16)
    }

    @objc private func pasteHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        resetTracking()
        onFeedback?()
        onClipboardHistory?()
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard allowsPaste, !itemProviders.isEmpty else { return }
        let record = onPasteBegan?()
        Task { @MainActor [weak self] in
            guard let value = await Self.loadPasteText(from: itemProviders),
                  let self, self.window != nil, self.allowsPaste, !value.isEmpty else { return }
            self.onFeedback?()
            self.onPaste?(value)
            record?(value)
        }
    }

    override func accessibilityActivate() -> Bool {
        if key == .globe { return super.accessibilityActivate() }
        onPress?(key, nil)
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is SplitPinchGestureRecognizer { return true }
        if key == .globe { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        if gestureRecognizer is ToolbarSwipeGestureRecognizer || gestureRecognizer === pasteHold { return true }
        if !inToolbar, gestureRecognizer is UIPinchGestureRecognizer, gestureRecognizer.view === superview {
            return true
        }
        // Direct touch tracking bypasses UIControl.touchesBegan, so UIControl.isTracking
        // stays false; explicitly block external/ancestor recognizers while a touch is active.
        if primaryTouch != nil || !secondaryStrokes.isEmpty {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    static func isStaleTouch(_ touch: UITouch, in event: UIEvent?) -> Bool {
        if let event {
            // A touch with phase .ended/.cancelled inside the current UIEvent is still awaiting
            // touchesEnded/touchesCancelled delivery in this event, so only prune touches absent from it.
            return event.allTouches?.contains(touch) == false
        }
        return touch.phase == .ended || touch.phase == .cancelled
    }

    /// Whether a tracked touch ended without its callback. `began` holds the touches now
    /// starting: UIKit can reuse a UITouch, and one that begins again must have ended.
    static func isLostTouch(_ touch: UITouch, activity: TouchActivity?, swiping: Bool,
                            began: Set<UITouch>, event: UIEvent?) -> Bool {
        if began.contains(touch) || isStaleTouch(touch, in: event) { return true }
        // iOS may still list a stuck touch as down. Limit this to swipes so a held key,
        // Space drag or resting thumb survives typing with another finger.
        guard swiping, let activity, let event else { return false }
        return activity.isAbandoned(touch, at: event.timestamp)
    }

    /// Presses this key with a finger that UIKit reports through an older touch.
    func pressLanding(_ sample: UITouch, of touch: UITouch, event: UIEvent?) {
        landing = sample
        touchesBegan([touch], with: event)
        landing = nil
    }

    /// Ends a touch whose finger lifted unreported before another one landed. A tap that was only
    /// waiting for its lift still types its key. An unfinished swipe, drag or old tap is dropped.
    func endLostTouch(_ touch: UITouch, before landing: TouchActivity.Landing, event: UIEvent?) {
        let id = ObjectIdentifier(touch)
        let start = secondaryStrokes[id]?.start ?? primaryStart
        // A busy main thread can deliver the old finger's last moves in the same event as the new landing.
        for sample in touch.keyboardSamples(in: event, since: start, before: landing.sample.timestamp) {
            follow(touch, to: sample, event: nil)
        }
        let isTap: Bool
        var output: Key? = key
        var origin: CGPoint?
        if let state = secondaryStrokes[id] {
            isTap = !state.swiping && !state.dragging && !state.deferredSpaceDrag
                && (key != .backspace || state.isRescue)
                && isSecondaryTap(endingAt: convert(landing.lastPoint, from: superview), start: state.points.first)
            origin = state.points.first
            cancelSecondaryTouch(id: id)
        } else if touch === primaryTouch {
            isTap = touchOrigin != nil && !swiping && !cancelled && !dragging && !deferredSpaceDrag
                && !inToolbar && (key != .backspace || deferredBackspace)
            origin = touchOrigin
            // A lost lift lets the hold timer run out too. Only a finger that reported after that was holding.
            if landing.lastReport - start >= Double(holdMilliseconds) / 1000, punctuationPicker != nil || preview != nil {
                output = (punctuationPicker.map(\.selectedValue) ?? preview?.text).map(Key.text)
                origin = nil
            }
            resetTracking()
        } else {
            return
        }
        let silence = landing.sample.timestamp - landing.lastReport
        if isTap, silence < TouchActivity.abandonedSwipeAge, let output { onPress?(output, origin) }
    }

    func pruneLostTouches(began: Set<UITouch>, event: UIEvent?,
                          activity: (UITouch) -> TouchActivity? = { _ in nil }) {
        if let primary = primaryTouch {
            if touchOrigin == nil || Self.isLostTouch(primary, activity: activity(primary), swiping: swiping,
                                                      began: began, event: event) {
                resetTracking()
            }
        }
        if !secondaryStrokes.isEmpty {
            let staleIDs = secondaryStrokes.compactMap { id, state -> ObjectIdentifier? in
                guard let touch = state.touch else { return id }
                return Self.isLostTouch(touch, activity: activity(touch), swiping: state.swiping,
                                        began: began, event: event) ? id : nil
            }
            for id in staleIDs {
                cancelSecondaryTouch(id: id)
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard key != .globe else {
            super.touchesBegan(touches, with: event)
            return
        }
        if key == .paste && routesPasteToNativeControl { return }
        guard isEnabled else { return }
        onTouchesBegan?(touches, event)
        pruneLostTouches(began: touches, event: event)
        if inToolbar {
            // Handle toolbar touches directly so hits routed by KeyboardView.hitTest from
            // inter-button gaps or margins are never dropped by UIControl's bounds check.
            guard primaryTouch == nil, let first = touches.first else { return }
            if beginTracking(first, with: event) {
                primaryTouch = first
            }
            return
        }
        // Handle grid key touches directly too so hits routed by KeyboardView.hitTest
        // (border disambiguation, outer margins, bottom padding, split gaps) are never
        // dropped by UIControl.touchesBegan's strict point(inside:) bounds check.
        var remaining = touches
        if primaryTouch == nil, let first = remaining.first {
            primaryTouch = first
            remaining.remove(first)
            if !beginTracking(first, with: event) {
                primaryTouch = nil
            }
        }
        for touch in remaining {
            beginSecondaryTouch(touch)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard key != .globe else {
            super.touchesMoved(touches, with: event)
            return
        }
        route(touches, .moved, event) { follow($0, to: $0, event: event) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard key != .globe else {
            super.touchesEnded(touches, with: event)
            return
        }
        route(touches, .ended, event) { touch in
            let id = ObjectIdentifier(touch)
            if secondaryStrokes[id] != nil {
                endSecondaryTouch(touch, id: id, event: event)
            } else if touch === primaryTouch {
                primaryTouch = nil
                if touchOrigin != nil {
                    endTracking(touch, with: event)
                }
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard key != .globe else {
            super.touchesCancelled(touches, with: event)
            return
        }
        route(touches, .cancelled, event) { touch in
            let id = ObjectIdentifier(touch)
            if secondaryStrokes[id] != nil {
                cancelSecondaryTouch(id: id)
            } else if touch === primaryTouch {
                primaryTouch = nil
                cancelTracking(with: event)
            }
        }
    }

    private func route(_ touches: Set<UITouch>, _ phase: UITouch.Phase, _ event: UIEvent?,
                       handle: (UITouch) -> Void) {
        if let routeTouches { routeTouches(touches, phase, event, handle) } else { touches.forEach(handle) }
    }

    /// Moves a tracked touch to `sample`, which is the touch itself or an earlier point from its event.
    private func follow(_ touch: UITouch, to sample: UITouch, event: UIEvent?) {
        let id = ObjectIdentifier(touch)
        if secondaryStrokes[id] != nil {
            moveSecondaryTouch(sample, id: id, event: event)
        } else if touch === primaryTouch, !continueTracking(sample, with: event) {
            primaryTouch = nil
        }
    }

    func cancelAllTracking() {
        cancelAllSecondaryStrokes()
        cancelTracking(with: nil)
    }

    private func currentSwipeThreshold() -> CGFloat {
        let minSide = min(bounds.width, bounds.height)
        if prefersFastSwipeStart?() == true {
            return max(8, min(11, minSide * 0.24))
        }
        return max(11, min(14, minSide * 0.32))
    }

    private func crossKeySwipeThreshold() -> CGFloat {
        let minSide = min(bounds.width, bounds.height)
        if prefersFastSwipeStart?() == true {
            return max(6.5, min(8.5, minSide * 0.18))
        }
        return max(8, min(10, minSide * 0.22))
    }

    private func shouldActivateSwipe(start: CGPoint, point: CGPoint, points: [CGPoint], isRescue: Bool) -> Bool {
        let travel = hypot(start.x - point.x, start.y - point.y)
        if isRescue {
            return travel > currentSwipeThreshold() && (shouldStartRescueSwipe?(points) ?? true)
        }
        if travel > currentSwipeThreshold() {
            return true
        }
        return travel > crossKeySwipeThreshold() && hasEnteredOtherLetterKey?(start, point) == true
    }

    private func beginSecondaryTouch(_ touch: UITouch) {
        guard key != .globe, key != .paste, !inToolbar else { return }
        let first = landing ?? touch
        let location = first.location(in: superview)
        let canSwipe: Bool
        let isRescue: Bool
        if onStroke != nil {
            if let canBeginRescueStroke {
                let rescue = canBeginRescueStroke(location)
                canSwipe = rescue
                isRescue = rescue
            } else {
                canSwipe = true
                isRescue = false
            }
        } else {
            canSwipe = false
            isRescue = false
        }
        let id = ObjectIdentifier(touch)
        if canSwipe {
            onTouchStarted?(id)
        }
        secondaryStrokes[id] = SecondaryStroke(
            touch: touch,
            start: first.timestamp,
            points: [location],
            swiping: false,
            canSwipe: canSwipe,
            isRescue: isRescue,
            cursorAnchor: first.location(in: self).x,
            dragging: false,
            deferredSpaceDrag: false
        )
        onFeedback?()
        if key == .backspace && !isRescue {
            onPress?(.backspace, nil)
        }
    }

    private func moveSecondaryTouch(_ touch: UITouch, id: ObjectIdentifier, event: UIEvent?) {
        guard var state = secondaryStrokes[id], let start = state.points.first else { return }
        if state.canSwipe {
            for sample in touch.keyboardSamples(in: event, since: state.start) {
                let point = sample.location(in: superview)
                if let last = state.points.last, hypot(last.x - point.x, last.y - point.y) < 2 { continue }
                if state.points.count >= 512 {
                    state.points = stride(from: 0, to: state.points.count, by: 2).map { state.points[$0] }
                }
                state.points.append(point)
                if !state.swiping,
                   shouldActivateSwipe(start: start, point: point, points: state.points, isRescue: state.isRescue) {
                    state.swiping = true
                }
            }
            if !state.swiping {
                if state.points.dropFirst().contains(where: {
                    shouldActivateSwipe(start: start, point: $0, points: state.points, isRescue: state.isRescue)
                }) {
                    state.swiping = true
                }
            }
        }
        if !state.swiping, key == .space {
            let localPoint = touch.location(in: self)
            let locationInSuperview = touch.location(in: superview)
            let dyUp = start.y - locationInSuperview.y
            let dxAbs = abs(locationInSuperview.x - start.x)
            let movingUpwardToLetters = dyUp >= 6 && dyUp >= dxAbs * 0.35
            let suppressCursorDrag = state.isRescue && !state.dragging
                && (locationInSuperview.y < capFrameInSuperview.minY || movingUpwardToLetters)
            let delta = localPoint.x - state.cursorAnchor
            if suppressCursorDrag {
                if abs(delta) >= 28 {
                    state.deferredSpaceDrag = true
                }
            } else if abs(delta) >= (state.dragging ? 10 : 28) {
                state.dragging = true
                state.deferredSpaceDrag = false
                state.canSwipe = false
                state.isRescue = false
                let steps = Int(delta / 10)
                state.cursorAnchor += CGFloat(steps) * 10
                onMoveCursor?(steps)
            }
        }
        secondaryStrokes[id] = state
        if state.swiping {
            emitSecondaryStroke(id, .drawing(state.points, touch: touch))
        }
    }

    private func endSecondaryTouch(_ touch: UITouch, id: ObjectIdentifier, event: UIEvent?) {
        moveSecondaryTouch(touch, id: id, event: event)
        guard let state = secondaryStrokes.removeValue(forKey: id) else { return }
        if state.swiping {
            let fallbackKey: Key? = state.isRescue ? nil : key
            emitSecondaryStroke(id, .ended(state.points, fallback: fallbackKey, originFrame: frame, touch: touch))
            return
        }
        if key == .space {
            if state.dragging { return }
            if state.deferredSpaceDrag {
                let localPoint = touch.location(in: self)
                let delta = localPoint.x - state.cursorAnchor
                if bounds.contains(localPoint), abs(delta) >= 28 {
                    onMoveCursor?(Int(delta / 10))
                }
                return
            }
        }
        guard key != .globe, key != .backspace || state.isRescue else { return }
        if isSecondaryTap(endingAt: touch.location(in: self), start: state.points.first) {
            onPress?(key, state.points.first)
        }
    }

    /// Whether a second finger that didn't swipe lifted close enough to the key to type it.
    private func isSecondaryTap(endingAt point: CGPoint, start: CGPoint?) -> Bool {
        let localStart = start.flatMap { superview?.convert($0, to: self) }
        return Self.isWithinTrackingBounds(point: point, bounds: bounds, origin: localStart, dx: -26, dy: -32)
    }

    private func cancelSecondaryTouch(id: ObjectIdentifier) {
        guard let state = secondaryStrokes.removeValue(forKey: id) else { return }
        if state.swiping { emitSecondaryStroke(id, .cancelled) }
    }

    private func cancelAllSecondaryStrokes() {
        let active = secondaryStrokes
        secondaryStrokes.removeAll()
        for (id, state) in active where state.swiping {
            emitSecondaryStroke(id, .cancelled)
        }
    }

    private func emitSecondaryStroke(_ id: ObjectIdentifier, _ stroke: Stroke) {
        if let onSecondaryStroke {
            onSecondaryStroke(id, stroke)
        } else {
            onStroke?(stroke)
        }
    }

    // Measured on Apple's keyboard: a character every tenth of a second, then words.
    private static let deleteRepeatDelay = Duration.milliseconds(500)
    private static let deleteRepeatInterval = Duration.milliseconds(100)
    private static let characterRepeats = 20

    private func repeatDelete() async {
        var repeats = 0
        while !Task.isCancelled, !cancelled {
            if repeats < Self.characterRepeats { onPress?(.backspace, nil) } else { onDeleteWord?() }
            repeats += 1
            try? await Task.sleep(for: Self.deleteRepeatInterval)
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        if key == .globe { return true }
        primaryTouch = touch
        let first = landing ?? touch
        primaryStart = first.timestamp
        onTouchStarted?(ObjectIdentifier(self))
        dismissPressPopup(immediate: true)
        cancelled = false
        dragging = false
        pickerMoved = false
        previewCancelledForSwipe = false
        deferredSpaceDrag = false
        stroke.removeAll()
        let locationInSuperview = first.location(in: superview)
        let localLocation = first.location(in: self)
        touchOrigin = locationInSuperview
        localTouchOrigin = localLocation
        pickerAnchorPoint = locationInSuperview
        isRescueStroke = false
        deferredBackspace = false
        if onStroke != nil {
            if let canBeginRescueStroke {
                if canBeginRescueStroke(locationInSuperview) {
                    stroke = [locationInSuperview]
                    isRescueStroke = true
                }
            } else {
                stroke = [locationInSuperview]
            }
        }
        cursorAnchor = localLocation.x
        isHighlighted = true
        showPressPopup()
        onFeedback?()
        if key == .backspace {
            if isRescueStroke {
                // Touch started in the gap outside Backspace's visual cap: defer deletion
                // so dragging into letter keys can swipe without deleting text.
                deferredBackspace = true
                pending = Task { [weak self] in
                    try? await Task.sleep(for: Self.deleteRepeatDelay)
                    guard !Task.isCancelled, let self, !self.swiping, !self.cancelled else { return }
                    self.deferredBackspace = false
                    await self.repeatDelete()
                }
            } else {
                onPress?(key, nil)
                pending = Task { [weak self] in
                    try? await Task.sleep(for: Self.deleteRepeatDelay)
                    await self?.repeatDelete()
                }
            }
        } else if key == .symbols {
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled else { return }
                self?.resetTracking()
                self?.onSettings?()
            }
        } else if key == .voice, onPromptDictation != nil {
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled else { return }
                self?.resetTracking()
                self?.onFeedback?()
                self?.onPromptDictation?()
            }
        } else if let picker = hold?.picker {
            let delay = holdMilliseconds
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, !self.swiping else { return }
                if let start = self.stroke.first, let current = self.stroke.last,
                   hypot(start.x - current.x, start.y - current.y) > 6 {
                    return
                }
                self.showPicker(picker)
            }
        } else if let alternate = hold?.symbol {
            let delay = holdMilliseconds
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, !self.swiping else { return }
                if let start = self.stroke.first, let current = self.stroke.last,
                   hypot(start.x - current.x, start.y - current.y) > 6 {
                    return
                }
                self.showAlternate(alternate)
            }
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let point = touch.location(in: self)
        if key == .globe { return true }
        if let picker = punctuationPicker, let container = superview {
            let location = touch.location(in: container)
            if !pickerMoved, let origin = pickerAnchorPoint, hypot(location.x - origin.x, location.y - origin.y) > 8 {
                pickerMoved = true
            }
            if pickerMoved, picker.updateSelection(at: location, anchorFrame: frame) {
                onFeedback?()
            }
            return true
        }
        // Cancel timed hold popups/settings on small finger travel even when swipe typing is disabled.
        if (key != .backspace || deferredBackspace), preview == nil, let origin = touchOrigin, let container = superview {
            let location = touch.location(in: container)
            if hypot(location.x - origin.x, location.y - origin.y) > 6 {
                pending?.cancel()
            }
        }
        // The initial key keeps the touch even over the gap between thumb groups.
        // If a hold preview was dismissed by sliding away on a letter key, continue recording
        // so an intentional multi-key swipe still promotes while a short slide-off cancels cleanly.
        if !stroke.isEmpty, preview == nil {
            if previewCancelledForSwipe {
                trace(touch, event: event)
                return true
            } else if !isRescueStroke || swiping {
                trace(touch, event: event)
                return true
            } else if !dragging {
                trace(touch, event: event)
                if swiping { return true }
            }
        }
        if key == .space {
            // Avoid starting cursor drag while a rescue touch is above Space's visual cap
            // or moving clearly upward toward the letter rows.
            let locationInSuperview = touch.location(in: superview)
            let movingUpwardToLetters: Bool
            if let origin = touchOrigin {
                let dyUp = origin.y - locationInSuperview.y
                let dxAbs = abs(locationInSuperview.x - origin.x)
                movingUpwardToLetters = dyUp >= 6 && dyUp >= dxAbs * 0.35
            } else {
                movingUpwardToLetters = false
            }
            let suppressCursorDrag = isRescueStroke && !dragging
                && (locationInSuperview.y < capFrameInSuperview.minY || movingUpwardToLetters)
            let delta = point.x - cursorAnchor
            if suppressCursorDrag {
                if abs(delta) >= 28 {
                    deferredSpaceDrag = true
                }
            } else {
                if abs(delta) >= (dragging ? 10 : 28) {
                    dragging = true
                    deferredSpaceDrag = false
                    stroke.removeAll()
                    isRescueStroke = false
                    let steps = Int(delta / 10)
                    cursorAnchor += CGFloat(steps) * 10
                    onMoveCursor?(steps)
                }
            }
        } else {
            // Keep alternate-preview slide-away snappy while tolerating small thumb roll on normal taps,
            // toolbar controls, and touches rescued from outer dead zones.
            let (dx, dy): (CGFloat, CGFloat) = preview != nil ? (-18, -24) : (inToolbar ? (-36, -44) : (-26, -32))
            if !Self.isWithinTrackingBounds(point: point, bounds: bounds, origin: localTouchOrigin, dx: dx, dy: dy) {
                if preview != nil, key.isLetter(in: language), onStroke != nil, !stroke.isEmpty {
                    // Dismiss the alternate preview immediately (preserving slide-away-to-cancel),
                    // while keeping the stroke alive in case the user is swiping a full word.
                    preview?.removeFromSuperview()
                    preview = nil
                    cancelled = true
                    isHighlighted = false
                    layer.zPosition = 0
                    previewCancelledForSwipe = true
                    trace(touch, event: event)
                    return true
                }
                if isRescueStroke, preview == nil {
                    // Cancel the pending key tap/hold while continuing to track the stroke
                    // across intervening non-letter keys (e.g. Return -> Backspace -> L).
                    cancelled = true
                    deferredBackspace = false
                    pending?.cancel()
                    pending = nil
                    isHighlighted = false
                    dismissPressPopup(immediate: true)
                    return true
                }
                resetTracking()
                return false
            }
            if preview != nil, !stroke.isEmpty {
                recordStrokeSamples(touch, event: event)
            }
        }
        return true
    }

    nonisolated static func isWithinTrackingBounds(point: CGPoint, bounds: CGRect, origin: CGPoint?,
                                                   dx: CGFloat, dy: CGFloat) -> Bool {
        let base = origin.map { bounds.union(CGRect(origin: $0, size: .zero)) } ?? bounds
        return base.insetBy(dx: dx, dy: dy).contains(point)
    }

    private func recordStrokeSamples(_ touch: UITouch, event: UIEvent?) {
        for sample in touch.keyboardSamples(in: event, since: primaryStart) {
            let point = sample.location(in: superview)
            if let last = stroke.last, hypot(last.x - point.x, last.y - point.y) < 2 { continue }
            if stroke.count >= 512 { stroke = stride(from: 0, to: stroke.count, by: 2).map { stroke[$0] } }
            stroke.append(point)
        }
    }

    private func trace(_ touch: UITouch, event: UIEvent?) {
        guard let start = stroke.first else { return }
        for sample in touch.keyboardSamples(in: event, since: primaryStart) {
            let point = sample.location(in: superview)
            if let last = stroke.last, hypot(last.x - point.x, last.y - point.y) < 2 { continue }
            // Limit retained samples even if the user keeps tracing indefinitely.
            if stroke.count >= 512 { stroke = stride(from: 0, to: stroke.count, by: 2).map { stroke[$0] } }
            stroke.append(point)
            let travel = hypot(start.x - point.x, start.y - point.y)
            if travel > 6 {
                pending?.cancel()
            }
            if !swiping {
                if previewCancelledForSwipe {
                    if shouldPromoteCancelledPreviewSwipe?(stroke) == true {
                        swiping = true
                        previewCancelledForSwipe = false
                        pending?.cancel()
                        isHighlighted = false
                        dismissPressPopup(immediate: true)
                    }
                } else if shouldActivateSwipe(start: start, point: point, points: stroke, isRescue: isRescueStroke) {
                    swiping = true
                    deferredBackspace = false
                    pending?.cancel()
                    isHighlighted = false
                    dismissPressPopup(immediate: true)
                }
            }
        }
        if !swiping {
            if previewCancelledForSwipe {
                if shouldPromoteCancelledPreviewSwipe?(stroke) == true {
                    swiping = true
                    previewCancelledForSwipe = false
                    pending?.cancel()
                    isHighlighted = false
                    dismissPressPopup(immediate: true)
                }
            } else if stroke.dropFirst().contains(where: {
                shouldActivateSwipe(start: start, point: $0, points: stroke, isRescue: isRescueStroke)
            }) {
                swiping = true
                deferredBackspace = false
                pending?.cancel()
                isHighlighted = false
                dismissPressPopup(immediate: true)
            }
        }
        if swiping { onStroke?(.drawing(stroke, touch: touch)) }
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let picker = punctuationPicker {
            if pickerMoved, let touch, let container = superview {
                _ = picker.updateSelection(at: touch.location(in: container), anchorFrame: frame)
            }
            let selected = picker.selectedValue
            resetTracking()
            if let selected { onPress?(.text(selected), nil) }
            return
        }
        if let touch, !stroke.isEmpty, preview == nil { trace(touch, event: event) }
        if swiping {
            let points = stroke
            let originFrame = frame
            let fallbackKey: Key? = isRescueStroke ? nil : key
            swiping = false
            resetTracking()
            onStroke?(.ended(points, fallback: fallbackKey, originFrame: originFrame, touch: touch))
            return
        }
        if key == .space, !cancelled, !dragging, deferredSpaceDrag {
            if let touch {
                let localPoint = touch.location(in: self)
                let delta = localPoint.x - cursorAnchor
                if bounds.contains(localPoint), abs(delta) >= 28 {
                    let steps = Int(delta / 10)
                    resetTracking()
                    onMoveCursor?(steps)
                    return
                }
            }
            resetTracking()
            return
        }
        let usedAlternate = preview != nil
        let output = preview?.text.map(Key.text) ?? key
        let tapPoint = usedAlternate ? nil : touchOrigin
        let withinReleaseBounds: Bool
        if inToolbar, let touch {
            withinReleaseBounds = Self.isWithinTrackingBounds(
                point: touch.location(in: self), bounds: bounds, origin: localTouchOrigin, dx: -36, dy: -44
            )
        } else {
            withinReleaseBounds = true
        }
        let shouldInsert = !cancelled && !dragging && withinReleaseBounds && key != .globe && (key != .backspace || deferredBackspace)
        let lingerPopup = shouldInsert && preview == nil && pressPopup != nil
        resetTracking(keepPressPopup: lingerPopup)
        if lingerPopup { dismissPressPopup(immediate: false) }
        if shouldInsert { onPress?(output, tapPoint) }
    }

    override func cancelTracking(with event: UIEvent?) {
        resetTracking()
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil {
            cancelAllSecondaryStrokes()
            resetTracking()
        }
        super.willMove(toSuperview: newSuperview)
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if key == .paste && window == nil {
            pasteControlNeedsWindowRefresh = true
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil {
            cancelAllSecondaryStrokes()
            resetTracking()
            if key == .paste {
                pasteControlNeedsWindowRefresh = true
            }
        }
        super.willMove(toWindow: newWindow)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            updateColor()
            if key == .paste && pasteControlNeedsWindowRefresh {
                refreshPasteControl(
                    allowsPaste: allowsPaste,
                    hasImageOnlyClipboard: hasImageOnlyClipboard,
                    rebuildControl: true
                )
            }
        }
    }

    private func resetTracking(keepPressPopup: Bool = false) {
        if swiping { onStroke?(.cancelled) }
        primaryTouch = nil
        swiping = false
        isRescueStroke = false
        previewCancelledForSwipe = false
        deferredBackspace = false
        deferredSpaceDrag = false
        stroke.removeAll()
        pending?.cancel()
        pending = nil
        cancelled = true
        isHighlighted = false
        if !keepPressPopup { dismissPressPopup(immediate: true) }
        preview?.removeFromSuperview()
        preview = nil
        punctuationPicker?.removeFromSuperview()
        punctuationPicker = nil
        pickerAnchorPoint = nil
        pickerMoved = false
        touchOrigin = nil
        localTouchOrigin = nil
        layer.zPosition = 0
    }

    func showPressPopup() {
        guard showsPressPopup, case .text = key, let text = title.text, !text.isEmpty,
              let container = superview else { return }
        if cap.frame.isEmpty { layoutIfNeeded() }
        guard !cap.frame.isEmpty else { return }
        dismissPressPopup(immediate: true)
        let capFrame = cap.frame.offsetBy(dx: frame.minX, dy: frame.minY)
        let geometry = KeyPopupView.layout(for: capFrame, capRadius: cap.layer.cornerRadius, in: container.bounds)
        let popup = KeyPopupView(text: text, geometry: geometry, adaptive: appearance.usesAdaptiveMaterial, palette: appearance.palette)
        popup.layer.zPosition = 2
        container.addSubview(popup)
        pressPopup = popup
        updateColor()
    }

    func dismissPressPopup(immediate: Bool) {
        dismissPopupTask?.cancel()
        dismissPopupTask = nil
        guard let popup = pressPopup else { return }
        if immediate {
            popup.removeFromSuperview()
            pressPopup = nil
            updateColor()
            return
        }
        dismissPopupTask = Task { [weak self, weak popup] in
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled else { return }
            popup?.removeFromSuperview()
            if self?.pressPopup === popup {
                self?.pressPopup = nil
                self?.updateColor()
            }
        }
    }

    func showPicker(_ rows: [[String]]) {
        dismissPressPopup(immediate: true)
        guard let container = superview else { return }
        let displayedRows: [[String]]
        if currentShift != .off && language.hasCase && key.isLetter(in: language) {
            displayedRows = rows.map { row in
                row.map { item in
                    item.first?.isLetter == true ? language.uppercased(item) : item
                }
            }
        } else {
            displayedRows = rows
        }
        let defaultSel = hold?.defaultSelection ?? (displayedRows.count - 1, max(0, (displayedRows.last?.count ?? 1) - 2))
        let picker = PunctuationPickerView(rows: displayedRows,
                                           defaultSelection: defaultSel,
                                           adaptive: appearance.usesAdaptiveMaterial,
                                           palette: appearance.palette)
        picker.place(above: frame, in: container.bounds)
        picker.layer.zPosition = 4
        container.addSubview(picker)
        punctuationPicker = picker
        if !UIAccessibility.isReduceMotionEnabled {
            picker.transform = CGAffineTransform(translationX: 0, y: 8).scaledBy(x: 0.92, y: 0.92)
            picker.alpha = 0
            UIView.animate(withDuration: 0.13, delay: 0, options: .curveEaseOut) {
                picker.transform = .identity
                picker.alpha = 1
            }
        }
        onFeedback?()
        if let initial = picker.selectedValue {
            UIAccessibility.post(notification: .announcement, argument: initial)
        }
    }

    func showAlternate(_ value: String) {
        dismissPressPopup(immediate: true)
        let size = max(44, cap.bounds.height + 6)
        let y = superview != nil ? max(2 - frame.minY, -size) : -size
        let label = UILabel(frame: CGRect(x: bounds.midX - size / 2, y: y, width: size, height: size))
        if let container = superview {
            label.frame.origin.x = min(max(label.frame.minX, 2 - frame.minX), container.bounds.width - size - frame.minX - 2)
        }
        label.text = value
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 29, weight: .medium)
        label.backgroundColor = appearance.palette?.actionCap ?? UIColor(red: 0, green: 0.43, blue: 0.39, alpha: 1)
        label.textColor = appearance.palette?.actionText ?? .white
        label.layer.cornerRadius = 14
        label.layer.masksToBounds = true
        layer.zPosition = 2
        addSubview(label)
        preview = label
        if !UIAccessibility.isReduceMotionEnabled {
            label.transform = CGAffineTransform(translationX: 0, y: 7).scaledBy(x: 0.86, y: 0.86)
            UIView.animate(withDuration: 0.12, delay: 0, options: .curveEaseOut) { label.transform = .identity }
        }
        onFeedback?()
        UIAccessibility.post(notification: .announcement, argument: value)
    }
}

/// Native-style raised character preview callout shown above a touched key.
final class KeyPopupView: UIView {
    struct Geometry: Equatable {
        let frame: CGRect
        let headRect: CGRect
        let baseRect: CGRect
        let headRadius: CGFloat
        let baseRadius: CGFloat
        let shoulderY: CGFloat
        let neckBottomY: CGFloat

        func makePath() -> CGPath {
            let path = UIBezierPath()
            let h = headRect
            let b = baseRect
            let hr = headRadius
            let br = baseRadius
            let handle = (neckBottomY - shoulderY) * 0.56

            path.move(to: CGPoint(x: h.minX, y: h.minY + hr))
            path.addArc(withCenter: CGPoint(x: h.minX + hr, y: h.minY + hr),
                        radius: hr, startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
            path.addLine(to: CGPoint(x: h.maxX - hr, y: h.minY))
            path.addArc(withCenter: CGPoint(x: h.maxX - hr, y: h.minY + hr),
                        radius: hr, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
            path.addLine(to: CGPoint(x: h.maxX, y: shoulderY))
            path.addCurve(to: CGPoint(x: b.maxX, y: neckBottomY),
                          controlPoint1: CGPoint(x: h.maxX, y: shoulderY + handle),
                          controlPoint2: CGPoint(x: b.maxX, y: neckBottomY - handle))
            path.addLine(to: CGPoint(x: b.maxX, y: b.maxY - br))
            path.addArc(withCenter: CGPoint(x: b.maxX - br, y: b.maxY - br),
                        radius: br, startAngle: 0, endAngle: .pi / 2, clockwise: true)
            path.addLine(to: CGPoint(x: b.minX + br, y: b.maxY))
            path.addArc(withCenter: CGPoint(x: b.minX + br, y: b.maxY - br),
                        radius: br, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
            path.addLine(to: CGPoint(x: b.minX, y: neckBottomY))
            path.addCurve(to: CGPoint(x: h.minX, y: shoulderY),
                          controlPoint1: CGPoint(x: b.minX, y: neckBottomY - handle),
                          controlPoint2: CGPoint(x: h.minX, y: shoulderY + handle))
            path.close()
            return path.cgPath
        }
    }

    static func layout(for capFrame: CGRect, capRadius: CGFloat, in container: CGRect) -> Geometry {
        let sideMargin: CGFloat = 3
        let topMargin: CGFloat = 2
        let idealHeadWidth = max(capFrame.width + 12, min(capFrame.width + 18, max(52, capFrame.width * 1.35)))
        let headWidth = min(idealHeadWidth, max(capFrame.width, container.width - 2 * sideMargin))
        let rawHeadX = capFrame.midX - headWidth / 2
        let clampedHeadX = min(max(sideMargin, rawHeadX), max(sideMargin, container.width - headWidth - sideMargin))
        let headMinX = min(clampedHeadX, capFrame.minX)
        let headMaxX = max(clampedHeadX + headWidth, capFrame.maxX)

        let idealHeadHeight = max(44, min(56, capFrame.height + 16))
        let idealNeck: CGFloat = 10
        let availableAbove = capFrame.minY - topMargin
        let headHeight: CGFloat
        let headMinY: CGFloat
        if availableAbove >= idealHeadHeight + idealNeck {
            headHeight = idealHeadHeight
            headMinY = capFrame.minY - idealNeck - headHeight
        } else {
            let neck = max(4, min(idealNeck, availableAbove - 42))
            headHeight = max(34, min(idealHeadHeight, availableAbove - neck))
            headMinY = max(topMargin, capFrame.minY - neck - headHeight)
        }

        let headWorld = CGRect(x: headMinX, y: headMinY, width: headMaxX - headMinX, height: headHeight)
        let frame = headWorld.union(capFrame)
        let headRect = headWorld.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let baseRect = capFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let headRadius = min(13, headRect.width * 0.24, headRect.height * 0.28)
        let baseRadius = min(capRadius, baseRect.width * 0.31, baseRect.height * 0.31)
        let shoulderY = max(headRect.minY + headRadius, headRect.maxY - min(6, headRadius * 0.45))
        let neckBottomY = min(baseRect.maxY - baseRadius, max(baseRect.minY + 6, shoulderY + 10))
        return Geometry(frame: frame, headRect: headRect, baseRect: baseRect,
                        headRadius: headRadius, baseRadius: baseRadius,
                        shoulderY: shoulderY, neckBottomY: neckBottomY)
    }

    private(set) var text: String
    let geometry: Geometry
    private let adaptive: Bool
    private let palette: KeyboardPalette?
    private let shapeLayer = CAShapeLayer()
    private let label = UILabel()

    func updateText(_ value: String) {
        text = value
        label.text = value
    }

    init(text: String, geometry: Geometry, adaptive: Bool = false, palette: KeyboardPalette? = nil) {
        self.text = text
        self.geometry = geometry
        self.adaptive = adaptive
        self.palette = palette
        super.init(frame: geometry.frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "key.popup"

        let path = geometry.makePath()
        shapeLayer.path = path
        shapeLayer.lineWidth = 0.5
        layer.addSublayer(shapeLayer)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowPath = path

        label.text = text
        label.textAlignment = .center
        label.textColor = palette?.pressPopupText ?? .label
        label.font = .systemFont(ofSize: min(34, max(22, geometry.headRect.height * 0.66)), weight: .regular)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.65
        label.frame = CGRect(x: geometry.headRect.minX + 3, y: geometry.headRect.minY,
                             width: max(0, geometry.headRect.width - 6),
                             height: max(0, geometry.headRect.height - 2))
        addSubview(label)

        applyAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: KeyPopupView, _: UITraitCollection) in
            view.applyAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        applyAppearance()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = palette?.isDark ?? (traitCollection.userInterfaceStyle == .dark)
        let fill: UIColor
        let stroke: UIColor
        if let palette {
            fill = adaptive ? palette.pressPopupFill.withAlphaComponent(0.94) : palette.pressPopupFill
            stroke = palette.pressPopupStroke
            label.textColor = palette.pressPopupText
        } else if adaptive {
            fill = dark ? UIColor(white: 0.34, alpha: 0.92) : UIColor(white: 0.99, alpha: 0.94)
            stroke = dark ? UIColor.white.withAlphaComponent(0.22) : UIColor.black.withAlphaComponent(0.08)
        } else {
            fill = dark ? UIColor(white: 0.42, alpha: 1) : .white
            stroke = dark ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.10)
        }
        shapeLayer.fillColor = fill.cgColor
        shapeLayer.strokeColor = stroke.cgColor
        layer.shadowOpacity = dark ? 0.42 : 0.22
        layer.shadowRadius = dark ? 8 : 7
        layer.shadowOffset = CGSize(width: 0, height: dark ? 3 : 2.5)
    }
}

/// Gboard-style popup grid for picking punctuation by holding and sliding from the period key.
private final class PunctuationPickerView: UIView {
    private static let accentColor = UIColor(red: 0, green: 0.43, blue: 0.39, alpha: 1)
    private static let surfaceColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.24, alpha: 1) : .white
    }

    private let rows: [[String]]
    private let adaptive: Bool
    private let palette: KeyboardPalette?
    private var backdropView: UIVisualEffectView?
    private var cells = [[UILabel]]()
    private var selected: (row: Int, col: Int)?
    private let cellHeight: CGFloat = 38
    private let spacing: CGFloat = 4
    private let padding: CGFloat = 6

    var selectedValue: String? {
        guard let selected, rows.indices.contains(selected.row),
              rows[selected.row].indices.contains(selected.col) else { return nil }
        return rows[selected.row][selected.col]
    }

    init(rows: [[String]], defaultSelection: (row: Int, col: Int), adaptive: Bool = false, palette: KeyboardPalette? = nil) {
        self.rows = rows
        self.selected = defaultSelection
        self.adaptive = adaptive
        self.palette = palette
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityIdentifier = "punctuation.picker"
        layer.cornerCurve = .continuous
        layer.cornerRadius = 14
        if adaptive && palette == nil {
            backgroundColor = .clear
            let effectView: UIVisualEffectView
            if #available(iOS 26.0, *) {
                effectView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
                effectView.cornerConfiguration = .uniformCorners(radius: .fixed(14))
            } else {
                effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
                effectView.clipsToBounds = true
                effectView.layer.cornerCurve = .continuous
                effectView.layer.cornerRadius = 14
                layer.borderWidth = 0.5
                layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
            }
            effectView.isUserInteractionEnabled = false
            effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(effectView)
            backdropView = effectView
        } else {
            backgroundColor = palette?.pickerSurface ?? Self.surfaceColor
            layer.borderWidth = 0.5
            layer.borderColor = (palette?.pickerBorder ?? UIColor.separator.withAlphaComponent(0.35)).cgColor
        }
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)

        for row in rows {
            var line = [UILabel]()
            for symbol in row {
                let label = UILabel()
                label.text = symbol
                label.textAlignment = .center
                label.adjustsFontSizeToFitWidth = true
                label.minimumScaleFactor = 0.6
                label.layer.cornerCurve = .continuous
                label.layer.cornerRadius = 9
                label.layer.masksToBounds = true
                addSubview(label)
                line.append(label)
            }
            cells.append(line)
        }
        applySelectionStyles()
    }

    required init?(coder: NSCoder) { fatalError() }

    func place(above anchor: CGRect, in container: CGRect) {
        let cols = rows.map(\.count).max() ?? 1
        let maxWidth = max(160, container.width - 12)
        let cellWidth = min(42, floor((maxWidth - 2 * padding - CGFloat(cols - 1) * spacing) / CGFloat(cols)))
        let width = CGFloat(cols) * cellWidth + CGFloat(cols - 1) * spacing + 2 * padding
        let height = CGFloat(rows.count) * cellHeight + CGFloat(rows.count - 1) * spacing + 2 * padding
        // A shorter row shares the full width, which gives endings such as ".com" room.
        frame.size = CGSize(width: width, height: height)
        let defaultRow = selected?.row ?? (rows.count - 1)
        let defaultCol = selected?.col ?? (rows[defaultRow].count - 1)
        let defaultStep = step(inRow: defaultRow)
        let defaultCenterX = padding + CGFloat(defaultCol) * defaultStep + (defaultStep - spacing) / 2
        let rawX = anchor.midX - defaultCenterX
        let x = min(max(6, rawX), max(6, container.width - width - 6))
        let y = max(2, anchor.minY - height - 6)
        frame = CGRect(x: x, y: y, width: width, height: height)
        backdropView?.frame = bounds

        for (r, line) in cells.enumerated() {
            let step = step(inRow: r)
            for (c, label) in line.enumerated() {
                let cx = padding + CGFloat(c) * step
                let cy = padding + CGFloat(r) * (cellHeight + spacing)
                label.frame = CGRect(x: cx, y: cy, width: step - spacing, height: cellHeight)
            }
        }
    }

    /// Distance between the leading edges of neighboring cells.
    private func step(inRow row: Int) -> CGFloat {
        (bounds.width - 2 * padding + spacing) / CGFloat(max(1, rows[row].count))
    }

    @discardableResult
    func updateSelection(at point: CGPoint, anchorFrame: CGRect) -> Bool {
        let activeArea = frame.union(anchorFrame).insetBy(dx: -28, dy: -28)
        let next: (row: Int, col: Int)?
        if !activeArea.contains(point) {
            next = nil
        } else {
            let rowSplit = frame.minY + padding + cellHeight + spacing / 2
            let row = (rows.count > 1 && point.y < rowSplit) ? 0 : (rows.count - 1)
            let cols = rows[row].count
            let rawCol = Int(floor((point.x - frame.minX - padding) / step(inRow: row)))
            let col = min(max(0, rawCol), cols - 1)
            next = (row, col)
        }
        let changed = next?.row != selected?.row || next?.col != selected?.col
        if changed {
            selected = next
            applySelectionStyles()
        }
        return changed
    }

    private func applySelectionStyles() {
        let accent = palette?.actionCap ?? Self.accentColor
        let onAccent = palette?.actionText ?? .white
        let normalText = palette?.pickerText ?? .label
        for (r, line) in cells.enumerated() {
            for (c, label) in line.enumerated() {
                let isSelected = selected?.row == r && selected?.col == c
                label.backgroundColor = isSelected ? accent : .clear
                label.textColor = isSelected ? onAccent : normalText
                label.font = .systemFont(ofSize: isSelected ? 22 : 20, weight: isSelected ? .semibold : .regular)
            }
        }
    }
}
