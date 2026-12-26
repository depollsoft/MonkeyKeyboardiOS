import UIKit

final class ClipboardPanel: UIView, UITableViewDataSource, UITableViewDelegate {
    var onClose: (() -> Void)?
    var onInsert: ((String) -> Void)?
    var onEnable: (() -> Void)?

    private let history: ClipboardHistory
    private let unavailable: String?
    private let back = UIButton(type: .system)
    private let title = UILabel()
    private let toggle = UISwitch()
    private let clear = UIButton(type: .system)
    private let table = UITableView()
    private let message = UILabel()
    private let explanation = UIScrollView()
    private var clips = [String]()
    private var appearance: KeyboardAppearance = .defaultAdaptive

    init(history: ClipboardHistory, allowed: Bool, fullAccess: Bool, preview: Bool, hasProAccess: Bool = true) {
        self.history = history
        if !hasProAccess {
            unavailable = "History is paused. Turn it off to erase saved clips."
        } else if !fullAccess && !preview {
            unavailable = "Turn on Allow Full Access for MonkeyBoard in Keyboard Settings to use clipboard history."
        } else if !allowed {
            unavailable = "Clipboard history is unavailable in this field."
        } else {
            unavailable = nil
        }
        super.init(frame: .zero)
        back.setTitle("ABC", for: .normal)
        back.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        back.accessibilityLabel = "Back to keyboard"
        back.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        title.text = "Clipboard history"
        title.font = .preferredFont(forTextStyle: .headline)
        title.accessibilityTraits = .header
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7
        toggle.onTintColor = .monkeyTeal
        toggle.accessibilityLabel = "Save copied text"
        toggle.accessibilityHint = "Turning off history deletes all saved clips."
        toggle.addAction(UIAction { [weak self] _ in self?.toggleHistory() }, for: .valueChanged)
        clear.setImage(UIImage(systemName: "trash"), for: .normal)
        clear.accessibilityLabel = "Clear clipboard history"
        clear.addAction(UIAction { [weak self] _ in
            self?.update { try $0.clear() }
        }, for: .touchUpInside)
        table.contentInsetAdjustmentBehavior = .never
        table.insetsContentViewsToSafeArea = false
        table.backgroundColor = .clear
        table.separatorInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 52
        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: "clip")
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.adjustsFontForContentSizeCategory = true
        explanation.addSubview(message)
        for view in [back, title, clear, toggle, table, explanation] { addSubview(view) }
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        let palette = appearance.palette
        let accent = palette?.accent ?? .monkeyTeal
        tintColor = accent
        back.tintColor = accent
        clear.tintColor = palette?.toolbarIcon ?? accent
        toggle.onTintColor = accent
        title.textColor = palette?.suggestionText ?? .label
        message.textColor = palette?.panelSecondaryText ?? .label
        table.separatorColor = palette?.suggestionDivider ?? .separator
        table.reloadData()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = bounds.width >= 640 ? max(8, safeAreaInsets.left, safeAreaInsets.right, (bounds.width - 720) / 2) : 8
        let area = bounds.insetBy(dx: inset, dy: 0)
        back.frame = CGRect(x: area.minX, y: 2, width: 54, height: 44)
        toggle.center = CGPoint(x: area.maxX - 8 - toggle.bounds.width / 2, y: back.center.y)
        clear.frame = CGRect(x: toggle.frame.minX - 48, y: 2, width: 44, height: 44)
        let right = clear.isHidden ? toggle.frame.minX : clear.frame.minX
        title.frame = CGRect(x: back.frame.maxX + 8, y: 2, width: max(0, right - back.frame.maxX - 12), height: 44)
        table.frame = CGRect(x: area.minX, y: 48, width: area.width, height: max(0, area.height - 48))
        explanation.frame = table.frame
        let width = min(380, max(0, area.width - 24))
        let height = message.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        message.frame = CGRect(x: (area.width - width) / 2, y: max(0, (table.frame.height - height) / 2 - 6),
                               width: width, height: height)
        explanation.contentSize = CGSize(width: area.width, height: message.frame.maxY + 6)
    }

    private func toggleHistory() {
        update { try $0.setEnabled(toggle.isOn) }
        if toggle.isOn { onEnable?() }
    }

    func reload() {
        update { _ in }
    }

    private func update(_ action: (ClipboardHistory) throws -> Void) {
        do {
            try action(history)
            clips = unavailable == nil ? try history.clips() : []
            if let unavailable {
                message.text = unavailable
            } else if history.enabled {
                message.text = "Text is saved when you tap Paste or open this panel. Tap a clip to paste it.\nTurning off history clears all clips."
            } else {
                message.text = "Save up to 20 clips on this device, starting with the current clipboard. New copies are added when you tap Paste or open this panel. iOS may ask for paste access. Turning history off deletes all clips."
            }
        } catch {
            clips = []
            message.text = "Couldn’t update clipboard history. Unlock your device and try again."
        }
        toggle.isOn = history.enabled
        toggle.isEnabled = unavailable == nil || toggle.isOn
        clear.isHidden = clips.isEmpty
        table.isHidden = clips.isEmpty
        explanation.isHidden = !clips.isEmpty
        table.reloadData()
        setNeedsLayout()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { clips.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "clip", for: indexPath)
        let text = clips[indexPath.row]
        cell.backgroundColor = .clear
        var content = cell.defaultContentConfiguration()
        content.text = text
        content.textProperties.numberOfLines = 2
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        if let palette = appearance.palette {
            content.textProperties.color = palette.suggestionText
        }
        content.directionalLayoutMargins = .init(top: 12, leading: 12, bottom: 12, trailing: 4)
        cell.contentConfiguration = content
        cell.accessibilityIdentifier = "clipboard.item.\(indexPath.row)"
        cell.accessibilityHint = "Paste this clip"
        let remove = UIButton(type: .system)
        remove.frame.size = CGSize(width: 44, height: 44)
        remove.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        remove.tintColor = appearance.palette?.toolbarIcon ?? .secondaryLabel
        remove.accessibilityLabel = "Remove clip"
        remove.addAction(UIAction { [weak self] _ in self?.update { try $0.remove(text) } }, for: .touchUpInside)
        cell.accessoryView = remove
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        onInsert?(clips[indexPath.row])
    }
}
