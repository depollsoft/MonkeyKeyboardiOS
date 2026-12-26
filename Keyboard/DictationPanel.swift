import UIKit

/// Native-feeling on-device dictation panel hosted directly inside KeyboardView.
final class DictationPanel: UIView {
    private static let modes: [DictationCleanupMode] = [.smart, .verbatim, .prompt]

    var onCancel: (() -> Void)?
    var onInsert: (() -> Void)?
    var onSelectMode: ((DictationCleanupMode) -> Void)?
    var onSelectPreset: ((PromptContextPreset) -> Void)?
    var onErrorAction: ((DictationController.ErrorAction) -> Void)?

    private static let tealAccent = UIColor.monkeyTeal

    private static let cardBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.23, alpha: 1)
            : UIColor.white.withAlphaComponent(0.92)
    }

    private(set) var mode: DictationCleanupMode
    private(set) var preset: PromptContextPreset = .auto
    private(set) var language: KeyboardLanguage
    private var previewRegister: PromptRegister = .text
    private var isEditingSelection = false
    private var showingPresetPicker = false
    private var currentErrorAction: DictationController.ErrorAction?
    private var lastState: DictationController.State = .starting
    private var appearance: KeyboardAppearance = .defaultAdaptive

    private var accentColor: UIColor { appearance.palette?.accent ?? Self.tealAccent }
    private var onAccentColor: UIColor {
        appearance.palette?.onAccent ?? UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.08, alpha: 1) : .white
        }
    }
    private var primaryInkColor: UIColor { appearance.palette?.panelCardText ?? .label }
    private var secondaryInkColor: UIColor { appearance.palette?.panelCardSecondaryText ?? .secondaryLabel }
    private var pillSecondaryInkColor: UIColor { appearance.palette?.panelPillSecondaryText ?? .secondaryLabel }
    private var cardAccentColor: UIColor { appearance.palette?.panelCardAccent ?? Self.tealAccent }
    private var pillFillColor: UIColor { appearance.palette?.panelPillFill ?? .tertiarySystemFill }

    private let contentStack = UIStackView()
    private let topRow = UIStackView()
    private let cancelButton = UIButton(type: .system)
    private let modeControl = UISegmentedControl(items: ["Clean", "Raw", "Prompt"])

    private let transcriptCard = UIView()
    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let contextChip = UIButton(type: .system)
    private let statusRow = UIStackView()
    private let presetBar = UIStackView()
    private var presetButtons = [PromptContextPreset: UIButton]()
    private let transcriptView = UITextView()
    private var displayedTranscript: SpeechTranscriptUpdate?
    private let placeholderLabel = UILabel()

    private let bottomRow = UIStackView()
    let microphoneView = UIView()
    private let waveform = AudioWaveformView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let primaryButton = UIButton(type: .system)

    init(mode: DictationCleanupMode, hasProAccess: Bool = true, language: KeyboardLanguage = .english) {
        self.mode = hasProAccess ? mode : .verbatim
        self.language = language
        super.init(frame: .zero)
        accessibilityIdentifier = "dictation.panel"
        accessibilityViewIsModal = true
        setupViews()
        updateProAccess(hasProAccess)
        syncModeControl()
        apply(state: .starting)
    }

    convenience init(smartCleanup: Bool) {
        self.init(mode: smartCleanup ? .smart : .verbatim)
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        let palette = appearance.palette
        let accent = accentColor
        tintColor = accent
        var cancelConfig = cancelButton.configuration ?? .plain()
        cancelConfig.baseForegroundColor = palette?.toolbarIcon ?? .secondaryLabel
        cancelButton.configuration = cancelConfig
        modeControl.tintColor = accent
        if let palette {
            modeControl.backgroundColor = palette.panelPillFill
            modeControl.selectedSegmentTintColor = palette.panelCard
        } else {
            modeControl.backgroundColor = nil
            modeControl.selectedSegmentTintColor = nil
        }
        modeControl.setTitleTextAttributes([
            .foregroundColor: cardAccentColor,
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold)
        ], for: .selected)
        modeControl.setTitleTextAttributes([
            .foregroundColor: pillSecondaryInkColor,
            .font: UIFont.systemFont(ofSize: 13, weight: .medium)
        ], for: .normal)
        transcriptCard.backgroundColor = palette?.panelCard ?? Self.cardBackground
        statusLabel.textColor = secondaryInkColor
        placeholderLabel.textColor = secondaryInkColor
        waveform.tintColor = accent
        spinner.color = accent
        refreshContextChip()
        displayedTranscript = nil
        apply(state: lastState)
    }

    private func setupViews() {
        contentStack.axis = .vertical
        contentStack.spacing = 8
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        // Top row: Cancel | Clean / Raw / Prompt selector
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8

        var cancelConfig = UIButton.Configuration.plain()
        cancelConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        cancelConfig.baseForegroundColor = .secondaryLabel
        cancelButton.configuration = cancelConfig
        cancelButton.accessibilityLabel = "Cancel dictation"
        cancelButton.accessibilityIdentifier = "dictation.cancel"
        cancelButton.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)

        modeControl.accessibilityIdentifier = "dictation.mode"
        modeControl.accessibilityLabel = "Dictation mode"
        modeControl.tintColor = Self.tealAccent
        modeControl.setTitleTextAttributes([
            .foregroundColor: Self.tealAccent,
            .font: UIFont.systemFont(ofSize: 13, weight: .semibold)
        ], for: .selected)
        modeControl.setTitleTextAttributes([
            .foregroundColor: UIColor.secondaryLabel,
            .font: UIFont.systemFont(ofSize: 13, weight: .medium)
        ], for: .normal)
        modeControl.addAction(UIAction { [weak self] _ in
            guard let self, Self.modes.indices.contains(self.modeControl.selectedSegmentIndex) else { return }
            let chosen = Self.modes[self.modeControl.selectedSegmentIndex]
            guard chosen != self.mode else { return }
            self.mode = chosen
            self.refreshModeDependentCopy()
            self.onSelectMode?(chosen)
        }, for: .valueChanged)

        let leftSpacer = UIView()
        let rightSpacer = UIView()
        let trailingBalance = UIView()
        leftSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        rightSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        trailingBalance.isUserInteractionEnabled = false

        topRow.addArrangedSubview(cancelButton)
        topRow.addArrangedSubview(leftSpacer)
        topRow.addArrangedSubview(modeControl)
        topRow.addArrangedSubview(rightSpacer)
        topRow.addArrangedSubview(trailingBalance)

        // Middle transcript card with compact status header
        transcriptCard.backgroundColor = Self.cardBackground
        transcriptCard.layer.cornerCurve = .continuous
        transcriptCard.layer.cornerRadius = 14
        transcriptCard.translatesAutoresizingMaskIntoConstraints = false

        statusDot.layer.cornerRadius = 4
        statusDot.backgroundColor = Self.tealAccent
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8)
        ])

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.accessibilityIdentifier = "dictation.status"
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let statusSpacer = UIView()
        statusSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        statusSpacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)

        contextChip.accessibilityIdentifier = "dictation.contextChip"
        contextChip.setContentHuggingPriority(.required, for: .horizontal)
        contextChip.setContentCompressionResistancePriority(.required, for: .horizontal)
        contextChip.addAction(UIAction { [weak self] _ in
            self?.setPresetPickerVisible(true)
        }, for: .touchUpInside)

        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 6
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusRow.addArrangedSubview(statusDot)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.addArrangedSubview(statusSpacer)
        statusRow.addArrangedSubview(contextChip)

        presetBar.axis = .horizontal
        presetBar.alignment = .center
        presetBar.distribution = .fillEqually
        presetBar.spacing = 4
        presetBar.isHidden = true
        presetBar.translatesAutoresizingMaskIntoConstraints = false
        for item in PromptContextPreset.allCases {
            let pill = UIButton(type: .system)
            pill.accessibilityIdentifier = "dictation.preset.\(item.rawValue.lowercased())"
            pill.accessibilityLabel = item.accessibilityName
            pill.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.preset = item
                self.setPresetPickerVisible(false)
                self.refreshContextChip()
                self.onSelectPreset?(item)
            }, for: .touchUpInside)
            presetButtons[item] = pill
            presetBar.addArrangedSubview(pill)
        }
        refreshContextChip()

        transcriptView.backgroundColor = .clear
        transcriptView.isEditable = false
        transcriptView.isSelectable = false
        transcriptView.showsHorizontalScrollIndicator = false
        transcriptView.textContainerInset = UIEdgeInsets(top: 4, left: 12, bottom: 10, right: 12)
        transcriptView.textContainer.lineFragmentPadding = 0
        transcriptView.font = .preferredFont(forTextStyle: .body)
        transcriptView.adjustsFontForContentSizeCategory = true
        transcriptView.accessibilityIdentifier = "dictation.transcript"
        transcriptView.translatesAutoresizingMaskIntoConstraints = false

        placeholderLabel.text = placeholderText(for: mode)
        placeholderLabel.font = .preferredFont(forTextStyle: .subheadline)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .secondaryLabel
        placeholderLabel.numberOfLines = 0
        placeholderLabel.textAlignment = .center
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false

        transcriptCard.addSubview(statusRow)
        transcriptCard.addSubview(presetBar)
        transcriptCard.addSubview(transcriptView)
        transcriptCard.addSubview(placeholderLabel)

        // Bottom controls: waveform + spinner + primary action
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 12

        waveform.tintColor = Self.tealAccent
        waveform.setContentHuggingPriority(.defaultLow, for: .horizontal)
        waveform.translatesAutoresizingMaskIntoConstraints = false

        spinner.hidesWhenStopped = true
        spinner.color = Self.tealAccent

        primaryButton.accessibilityIdentifier = "dictation.action"
        primaryButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if let errorAction = self.currentErrorAction {
                self.onErrorAction?(errorAction)
            } else {
                self.onInsert?()
            }
        }, for: .touchUpInside)

        microphoneView.isHidden = true
        microphoneView.translatesAutoresizingMaskIntoConstraints = false
        let micWidth = microphoneView.widthAnchor.constraint(equalToConstant: 24)
        micWidth.priority = .defaultHigh
        micWidth.isActive = true
        microphoneView.heightAnchor.constraint(equalToConstant: 30).isActive = true
        bottomRow.addArrangedSubview(microphoneView)
        bottomRow.addArrangedSubview(waveform)
        bottomRow.addArrangedSubview(spinner)
        bottomRow.addArrangedSubview(primaryButton)

        contentStack.addArrangedSubview(topRow)
        contentStack.addArrangedSubview(transcriptCard)
        contentStack.addArrangedSubview(bottomRow)

        let maxWidth = contentStack.widthAnchor.constraint(equalToConstant: 680)
        maxWidth.priority = .defaultHigh
        let balanceWidth = trailingBalance.widthAnchor.constraint(equalTo: cancelButton.widthAnchor)
        balanceWidth.priority = .defaultLow
        let equalSpacers = leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor)
        equalSpacers.priority = .defaultHigh

        NSLayoutConstraint.activate([
            maxWidth,
            balanceWidth,
            equalSpacers,
            contentStack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),

            cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
            cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            modeControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),

            statusRow.topAnchor.constraint(equalTo: transcriptCard.topAnchor, constant: 6),
            statusRow.leadingAnchor.constraint(equalTo: transcriptCard.leadingAnchor, constant: 12),
            statusRow.trailingAnchor.constraint(equalTo: transcriptCard.trailingAnchor, constant: -10),
            statusRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),

            presetBar.centerYAnchor.constraint(equalTo: statusRow.centerYAnchor),
            presetBar.leadingAnchor.constraint(equalTo: transcriptCard.leadingAnchor, constant: 10),
            presetBar.trailingAnchor.constraint(equalTo: transcriptCard.trailingAnchor, constant: -10),
            presetBar.heightAnchor.constraint(equalToConstant: 26),

            transcriptView.topAnchor.constraint(equalTo: statusRow.bottomAnchor, constant: 2),
            transcriptView.bottomAnchor.constraint(equalTo: transcriptCard.bottomAnchor),
            transcriptView.leadingAnchor.constraint(equalTo: transcriptCard.leadingAnchor),
            transcriptView.trailingAnchor.constraint(equalTo: transcriptCard.trailingAnchor),

            placeholderLabel.leadingAnchor.constraint(equalTo: transcriptCard.leadingAnchor, constant: 16),
            placeholderLabel.trailingAnchor.constraint(equalTo: transcriptCard.trailingAnchor, constant: -16),
            placeholderLabel.centerYAnchor.constraint(equalTo: transcriptView.centerYAnchor),

            waveform.heightAnchor.constraint(equalToConstant: 30),
            primaryButton.heightAnchor.constraint(equalToConstant: 40),
            primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 108)
        ])
    }

    func updateProAccess(_ enabled: Bool) {
        modeControl.isHidden = !enabled
    }

    func updateMode(_ newMode: DictationCleanupMode) {
        guard mode != newMode else { return }
        mode = newMode
        syncModeControl()
        if newMode != .prompt {
            setPresetPickerVisible(false)
        }
        refreshModeDependentCopy()
    }

    func updatePromptPreview(preset: PromptContextPreset, register: PromptRegister, editingSelection: Bool) {
        self.preset = preset
        self.previewRegister = register
        self.isEditingSelection = editingSelection
        refreshContextChip()
        refreshModeDependentCopy()
    }

    func updateSmartCleanup(_ enabled: Bool) {
        updateMode(enabled ? .smart : .verbatim)
    }

    private func syncModeControl() {
        modeControl.selectedSegmentIndex = Self.modes.firstIndex(of: mode) ?? 0
    }

    private var canShowContextChip: Bool {
        guard mode == .prompt else { return false }
        switch lastState {
        case .starting, .listening: return true
        default: return false
        }
    }

    private func setPresetPickerVisible(_ visible: Bool) {
        let show = visible && canShowContextChip
        showingPresetPicker = show
        statusRow.isHidden = show
        presetBar.isHidden = !show
        if show {
            refreshPresetButtons()
        }
    }

    private func refreshContextChip() {
        contextChip.isHidden = !canShowContextChip
        if !canShowContextChip, showingPresetPicker {
            setPresetPickerVisible(false)
        }
        let isManual = preset != .auto
        let title = isManual ? preset.shortLabel : "Auto · \(previewRegister.displayName)"
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = isManual
            ? accentColor.withAlphaComponent(0.18)
            : pillFillColor
        config.baseForegroundColor = isManual ? cardAccentColor : pillSecondaryInkColor
        config.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        )
        config.imagePlacement = .trailing
        config.imagePadding = 3
        config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 7)
        var attrs = AttributeContainer()
        attrs.font = UIFont.systemFont(ofSize: 12, weight: isManual ? .semibold : .medium)
        config.attributedTitle = AttributedString(title, attributes: attrs)
        contextChip.configuration = config
        contextChip.accessibilityLabel = isManual
            ? "Context: \(preset.accessibilityName)"
            : "Context: Auto, \(previewRegister.displayName)"
        contextChip.accessibilityHint = "Double tap to choose writing style"
        refreshPresetButtons()
    }

    private func refreshPresetButtons() {
        for item in PromptContextPreset.allCases {
            guard let pill = presetButtons[item] else { continue }
            let selected = item == preset
            var config = UIButton.Configuration.filled()
            config.cornerStyle = .capsule
            config.baseBackgroundColor = selected ? accentColor : pillFillColor
            config.baseForegroundColor = selected ? onAccentColor : pillSecondaryInkColor
            config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 4)
            var attrs = AttributeContainer()
            attrs.font = UIFont.systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
            config.attributedTitle = AttributedString(item.shortLabel, attributes: attrs)
            pill.configuration = config
            pill.accessibilityTraits = selected ? [.button, .selected] : [.button]
        }
    }

    private func placeholderText(for mode: DictationCleanupMode) -> String {
        switch mode {
        case .smart:
            "Speak naturally. Pause, ramble, or self-correct."
        case .verbatim:
            "Speak naturally. Words stay as recognized."
        case .prompt:
            if isEditingSelection {
                "Describe how to edit the selected text, e.g. \"Make this shorter.\""
            } else {
                "Describe what to write, e.g. \"Write an apology for being late.\""
            }
        }
    }

    private func promptActionTitle() -> String {
        isEditingSelection ? "Rewrite" : "Write"
    }

    private func listeningStatusText() -> String {
        let suffix = language == .english ? "" : " · \(language.nativeName)"
        if mode == .prompt {
            return (isEditingSelection ? "Editing selection" : "Listening for prompt") + suffix
        }
        return "Listening on device" + suffix
    }

    private func refreshModeDependentCopy() {
        refreshContextChip()
        switch lastState {
        case .starting:
            configurePrimaryButton(
                title: mode == .prompt ? promptActionTitle() : "Insert",
                symbol: mode == .prompt ? "sparkles" : "checkmark",
                enabled: false,
                prominent: true
            )
        case let .listening(update):
            statusLabel.text = listeningStatusText()
            let hasText = !update.fullText.isEmpty
            placeholderLabel.text = placeholderText(for: mode)
            placeholderLabel.isHidden = hasText
            configurePrimaryButton(
                title: hasText ? (mode == .prompt ? promptActionTitle() : "Insert") : "Done",
                symbol: hasText ? (mode == .prompt ? "sparkles" : "arrow.up.circle.fill") : "stop.fill",
                enabled: true,
                prominent: true
            )
        default:
            break
        }
    }

    func apply(state: DictationController.State) {
        lastState = state
        switch state {
        case .starting, .listening:
            modeControl.isEnabled = true
        case .error:
            modeControl.isEnabled = true
            microphoneView.isHidden = true
            setPresetPickerVisible(false)
        default:
            modeControl.isEnabled = false
            microphoneView.isHidden = true
            setPresetPickerVisible(false)
        }
        refreshContextChip()
        currentErrorAction = nil
        switch state {
        case .idle:
            displayedTranscript = nil
            stopPulse()
            spinner.stopAnimating()
            waveform.reset()

        case .starting:
            statusLabel.text = "Starting on-device mic…"
            statusDot.backgroundColor = cardAccentColor
            statusDot.isHidden = false
            startPulse()
            displayedTranscript = nil
            transcriptView.attributedText = nil
            placeholderLabel.text = "Preparing on-device speech recognition…"
            placeholderLabel.isHidden = false
            waveform.isHidden = false
            waveform.reset()
            spinner.startAnimating()
            configurePrimaryButton(
                title: mode == .prompt ? promptActionTitle() : "Insert",
                symbol: mode == .prompt ? "sparkles" : "checkmark",
                enabled: false,
                prominent: true
            )

        case let .listening(update):
            waveform.push(level: update.audioLevel)
            // Avoid laying out text or rebuilding buttons on every audio buffer.
            if let displayedTranscript, displayedTranscript.finalizedText == update.finalizedText,
               displayedTranscript.volatileText == update.volatileText, displayedTranscript.source == update.source {
                return
            }
            displayedTranscript = update
            statusLabel.text = listeningStatusText()
            statusDot.backgroundColor = cardAccentColor
            statusDot.isHidden = false
            startPulse()
            spinner.stopAnimating()
            waveform.isHidden = false

            let text = update.fullText
            let hasText = !text.isEmpty
            placeholderLabel.text = placeholderText(for: mode)
            placeholderLabel.isHidden = hasText
            displayTranscript(text, finalized: update.finalizedText)
            configurePrimaryButton(
                title: hasText ? (mode == .prompt ? promptActionTitle() : "Insert") : "Done",
                symbol: hasText ? (mode == .prompt ? "sparkles" : "arrow.up.circle.fill") : "stop.fill",
                enabled: true,
                prominent: true
            )

        case let .cleaning(raw):
            statusLabel.text = mode == .smart ? "Cleaning up…" : "Finishing…"
            statusDot.backgroundColor = cardAccentColor
            statusDot.isHidden = false
            stopPulse()
            waveform.isHidden = true
            spinner.startAnimating()
            placeholderLabel.text = "Finishing dictation…"
            placeholderLabel.isHidden = !raw.isEmpty
            displayTranscript(DictationSpacing.normalize(raw))
            configurePrimaryButton(
                title: mode == .smart ? "Polishing…" : "Finishing…",
                symbol: mode == .smart ? "sparkles" : "checkmark",
                enabled: false,
                prominent: true
            )

        case let .generating(prompt, draft):
            statusLabel.text = isEditingSelection ? "Rewriting selection…" : "Writing on device…"
            statusDot.backgroundColor = cardAccentColor
            statusDot.isHidden = false
            startPulse()
            waveform.isHidden = true
            spinner.startAnimating()
            displayedTranscript = nil
            let hasDraft = !draft.isEmpty
            let visibleText = hasDraft ? draft : DictationSpacing.normalize(prompt)
            placeholderLabel.text = "Writing with on-device model…"
            placeholderLabel.isHidden = !visibleText.isEmpty
            displayTranscript(visibleText, color: hasDraft ? primaryInkColor : secondaryInkColor)
            configurePrimaryButton(
                title: "Writing…",
                symbol: "sparkles",
                enabled: false,
                prominent: true
            )

        case let .error(title, message, action):
            statusLabel.text = title
            statusDot.backgroundColor = appearance.palette?.errorDot ?? .systemOrange
            statusDot.isHidden = false
            stopPulse()
            spinner.stopAnimating()
            waveform.isHidden = true
            displayedTranscript = nil
            transcriptView.attributedText = nil
            placeholderLabel.text = message
            placeholderLabel.isHidden = false
            currentErrorAction = action
            switch action {
            case .openSettings:
                configurePrimaryButton(title: "Settings", symbol: "gear", enabled: true, prominent: true)
            case .dismiss:
                configurePrimaryButton(title: "Done", symbol: "checkmark", enabled: true, prominent: true)
            case .retry, .retryPrompt:
                configurePrimaryButton(title: "Try Again", symbol: "arrow.clockwise", enabled: true, prominent: true)
            }
        }
    }

    private func configurePrimaryButton(title: String, symbol: String, enabled: Bool, prominent: Bool) {
        var config = prominent ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = accentColor
        config.baseForegroundColor = onAccentColor
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        var attrs = AttributeContainer()
        attrs.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        config.attributedTitle = AttributedString(title, attributes: attrs)
        primaryButton.configuration = config
        primaryButton.isEnabled = enabled
        primaryButton.accessibilityLabel = title
    }

    private func displayTranscript(_ text: String, finalized: String? = nil, color: UIColor? = nil) {
        let resolvedColor = color ?? primaryInkColor
        let result = NSMutableAttributedString(
            string: text,
            attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: resolvedColor]
        )
        if let finalized {
            // Measure the stable prefix. Spacing inside a tentative suffix can
            // depend on a URL or a quote that started in an earlier segment.
            let start = min(result.length, DictationSpacing.normalize(finalized).utf16.count)
            result.addAttribute(.foregroundColor, value: secondaryInkColor,
                                range: NSRange(location: start, length: result.length - start))
        }
        transcriptView.attributedText = result
        scrollTranscriptToBottom()
    }

    private func scrollTranscriptToBottom() {
        let length = transcriptView.textStorage.length
        guard length > 0 else { return }
        transcriptView.scrollRangeToVisible(NSRange(location: max(0, length - 1), length: 1))
    }

    private func startPulse() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        guard statusDot.layer.animation(forKey: "pulse") == nil else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.28
        anim.duration = 0.75
        anim.autoreverses = true
        anim.repeatCount = .infinity
        statusDot.layer.add(anim, forKey: "pulse")
    }

    private func stopPulse() {
        statusDot.layer.removeAnimation(forKey: "pulse")
        statusDot.alpha = 1
    }
}

/// Compact multi-bar live audio level meter.
final class AudioWaveformView: UIView {
    private let barCount = 15
    private var bars = [UIView]()
    private var levels: [CGFloat]

    override init(frame: CGRect) {
        levels = Array(repeating: 0.14, count: barCount)
        super.init(frame: frame)
        isAccessibilityElement = false
        for _ in 0..<barCount {
            let bar = UIView()
            bar.layer.cornerCurve = .continuous
            bar.backgroundColor = tintColor
            addSubview(bar)
            bars.append(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        for bar in bars {
            bar.backgroundColor = tintColor
        }
    }

    func reset() {
        levels = Array(repeating: 0.14, count: barCount)
        setNeedsLayout()
    }

    func push(level: Float) {
        if UIAccessibility.isReduceMotionEnabled {
            let clamped = CGFloat(min(1, max(0.18, level)))
            levels = (0..<barCount).map { i in
                let centerWeight = 1 - abs(CGFloat(i) - CGFloat(barCount - 1) / 2) / CGFloat(barCount)
                return max(0.16, clamped * centerWeight)
            }
            setNeedsLayout()
            return
        }
        levels.removeFirst()
        let shaped = CGFloat(max(0.14, min(1.0, pow(Double(level), 0.75))))
        levels.append(shaped)
        UIView.animate(withDuration: 0.08, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.layoutBars()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBars()
    }

    private func layoutBars() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let barWidth: CGFloat = 3.5
        let spacing: CGFloat = 4
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
        let startX = max(0, (bounds.width - totalWidth) / 2)
        let maxHeight = max(6, bounds.height - 4)
        for (index, bar) in bars.enumerated() {
            let ratio = levels[index]
            let height = max(4, maxHeight * ratio)
            let x = startX + CGFloat(index) * (barWidth + spacing)
            let y = (bounds.height - height) / 2
            bar.frame = CGRect(x: x, y: y, width: barWidth, height: height)
            bar.layer.cornerRadius = barWidth / 2
            bar.alpha = 0.45 + 0.55 * ratio
        }
    }
}
