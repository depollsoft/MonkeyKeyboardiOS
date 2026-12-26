import UIKit

/// Compact keyboard-hosted panel opened by holding the settings gear so the user can
/// switch among all 20 languages in one tap without leaving the active app.
final class LanguageSwitcherPanel: UIView {
    var onSelect: ((KeyboardLanguage) -> Void)?
    var onClose: (() -> Void)?

    private var activeLanguage: KeyboardLanguage
    private var appearance: KeyboardAppearance
    private let titleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let scroll = UIScrollView()
    private let grid = UIStackView()
    private var cards = [(language: KeyboardLanguage, button: UIButton)]()

    init(activeLanguage: KeyboardLanguage, appearance: KeyboardAppearance) {
        self.activeLanguage = activeLanguage
        self.appearance = appearance
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        accessibilityIdentifier = "language.picker"

        titleLabel.text = "Language"
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true

        doneButton.setTitle("Done", for: .normal)
        doneButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        doneButton.accessibilityIdentifier = "language.picker.done"
        doneButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        doneButton.setContentHuggingPriority(.required, for: .horizontal)

        let header = UIStackView(arrangedSubviews: [titleLabel, doneButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 10

        grid.axis = .vertical
        grid.spacing = 8

        let content = UILayoutGuide()
        addLayoutGuide(content)
        for view in [header, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)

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
            header.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])

        buildGrid()
        applyAppearance(appearance)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(packStateDidChange),
            name: .languagePackStateDidChange,
            object: nil
        )
        Task { @MainActor in
            await LanguagePackManager.shared.refreshAllAvailability()
            self.updateButtonStyles()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func packStateDidChange() {
        updateButtonStyles()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var lastColumns = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        let cols = bounds.width >= 600 ? 5 : 2
        if cols != lastColumns {
            lastColumns = cols
            buildGrid(columns: cols)
        }
    }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        let accent = appearance.palette?.accent ?? .monkeyTeal
        tintColor = accent
        doneButton.tintColor = accent
        titleLabel.textColor = appearance.palette?.suggestionText ?? .label
        updateButtonStyles()
    }

    private func buildGrid(columns: Int = 2) {
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cards.removeAll()
        let all = KeyboardLanguage.allCases
        for start in stride(from: 0, to: all.count, by: columns) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for offset in 0..<columns {
                let idx = start + offset
                if idx < all.count {
                    let lang = all[idx]
                    let button = UIButton(type: .system)
                    button.accessibilityIdentifier = "language.option.\(lang.rawValue)"
                    button.accessibilityLabel = "\(lang.englishName), \(lang.layoutName)"
                    button.addAction(UIAction { [weak self] _ in
                        self?.onSelect?(lang)
                    }, for: .touchUpInside)
                    row.addArrangedSubview(button)
                    cards.append((lang, button))
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            grid.addArrangedSubview(row)
        }
        updateButtonStyles()
    }

    private func updateButtonStyles() {
        let accent = appearance.palette?.accent ?? .monkeyTeal
        let inactiveFill = appearance.palette?.panelPillFill ?? .secondarySystemFill
        let inactiveText = appearance.palette?.suggestionText ?? .label
        let activeText = appearance.palette?.actionText ?? .white
        let packs = LanguagePackManager.shared
        for (lang, button) in cards {
            let active = lang == activeLanguage
            let packState = packs.state(for: lang)
            var config = UIButton.Configuration.filled()
            config.title = lang.nativeName
            config.subtitle = packs.statusSubtitle(for: lang)
            config.titleAlignment = .leading
            config.cornerStyle = .medium
            config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
            config.baseBackgroundColor = active ? accent : inactiveFill
            config.baseForegroundColor = active ? activeText : inactiveText
            if !packState.isReady {
                let symbolName: String
                switch packState {
                case .downloading: symbolName = "arrow.down.circle"
                case .failed: symbolName = "exclamationmark.triangle"
                default: symbolName = "icloud.and.arrow.down"
                }
                config.image = UIImage(
                    systemName: symbolName,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                )
                config.imagePlacement = .trailing
                config.imagePadding = 6
            }
            button.configuration = config
            button.contentHorizontalAlignment = .leading
            button.accessibilityTraits = active ? [.button, .selected] : [.button]
        }
    }
}
