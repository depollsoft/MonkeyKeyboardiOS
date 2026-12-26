import UIKit

final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onFeedback: (() -> Void)?
    var onClose: (() -> Void)?
    var onDelete: (() -> Void)?
    var onInsert: ((String) -> Void)?
    var onSearchModeChange: (() -> Void)?

    private static let categories = [
        ("Recently used", "clock"), ("Smileys & Emotion", "face.smiling"),
        ("People & Body", "hand.wave"), ("Animals & Nature", "pawprint"),
        ("Food & Drink", "fork.knife"), ("Travel & Places", "car"),
        ("Activities", "soccerball"), ("Objects", "lightbulb"),
        ("Symbols", "heart"), ("Flags", "flag")
    ]

    private let preferences: KeyboardPreferences
    private let recent = RecentEmoji()
    private let catalog: EmojiCatalog
    private let back = UIButton(type: .system)
    private let search = UIButton(type: .system)
    private let clear = UIButton(type: .system)
    private let trailing = UIButton(type: .system)
    private let tabs = UIScrollView()
    private var categories = [UIButton]()
    private let grid = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private let empty = UILabel()
    private let queryText = UILabel()
    private let caret = UIView()
    private var category = 1
    private var query: EmojiQuery?
    private var editing = false
    private var variants: [String]?
    private var glyphs = [String]()
    private(set) var searching = false
    var typingState: TypingState { query?.state ?? TypingState(language: preferences.activeLanguage) }
    private var layoutSize: CGSize = .zero
    private var previousOffset: CGPoint = .zero
    private var appearance: KeyboardAppearance = .defaultAdaptive

    init(preferences: KeyboardPreferences) {
        self.preferences = preferences
        self.catalog = EmojiCatalog.shared(for: preferences.activeLanguage)
        super.init(frame: .zero)
        back.setTitle("ABC", for: .normal)
        back.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        back.titleLabel?.adjustsFontSizeToFitWidth = true
        back.titleLabel?.minimumScaleFactor = 0.5
        back.accessibilityLabel = "Back to keyboard"
        back.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        search.accessibilityIdentifier = "emoji.search"
        search.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onFeedback?()
            if self.query == nil { self.query = EmojiQuery(language: self.preferences.activeLanguage) }
            self.editing = true
            self.refresh()
        }, for: .touchUpInside)
        clear.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.query != nil {
                self.query?.clear()
                self.editing = true
            } else {
                self.recent.clear()
            }
            self.refresh()
        }, for: .touchUpInside)
        trailing.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onFeedback?()
            if self.variants != nil {
                self.dismissVariants()
                return
            } else if self.query != nil {
                self.editing = false
                self.query = nil
            } else {
                self.onDelete?()
                return
            }
            self.refresh()
        }, for: .touchUpInside)
        tabs.contentInsetAdjustmentBehavior = .never
        tabs.showsHorizontalScrollIndicator = false
        tabs.delaysContentTouches = false
        for (index, item) in Self.categories.enumerated() {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: item.1), for: .normal)
            button.accessibilityLabel = item.0
            button.accessibilityIdentifier = "emoji.category.\(index)"
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onFeedback?()
                self.category = index
                self.refresh()
                self.tabs.scrollRectToVisible(self.categories[index].frame.insetBy(dx: -12, dy: 0),
                                              animated: !UIAccessibility.isReduceMotionEnabled)
            }, for: .touchUpInside)
            categories.append(button)
            tabs.addSubview(button)
        }
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.delaysContentTouches = false
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "emoji")
        grid.dataSource = self
        grid.delegate = self
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.minimumPressDuration = Double(preferences.hold.milliseconds) / 1000
        grid.addGestureRecognizer(hold)
        empty.textAlignment = .center
        empty.font = .preferredFont(forTextStyle: .subheadline)
        empty.adjustsFontSizeToFitWidth = true
        empty.textColor = .secondaryLabel
        queryText.font = .preferredFont(forTextStyle: .subheadline)
        queryText.adjustsFontForContentSizeCategory = true
        caret.backgroundColor = .monkeyTeal
        caret.layer.cornerRadius = 1
        search.clipsToBounds = true
        search.addSubview(queryText)
        search.addSubview(caret)
        for view in [back, search, clear, trailing, grid, empty, tabs] { addSubview(view) }
        category = recent.glyphs.isEmpty ? 1 : 0
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        guard self.appearance != appearance else { return }
        self.appearance = appearance
        let palette = appearance.palette
        let accent = palette?.accent ?? .monkeyTeal
        tintColor = accent
        back.tintColor = accent
        clear.tintColor = palette?.toolbarIcon ?? accent
        trailing.tintColor = palette?.toolbarIcon ?? accent
        caret.backgroundColor = accent
        empty.textColor = palette?.panelSecondaryText ?? .secondaryLabel
        let savedOffset = grid.contentOffset
        refresh()
        grid.contentOffset = savedOffset
    }

    func press(_ key: Key) {
        guard searching else { return }
        if key == .enter {
            editing = false
            if query?.text.isEmpty == true { query = nil }
        } else {
            query?.press(key)
        }
        refresh()
    }

    func moveCursor(by offset: Int) {
        query?.moveCursor(by: offset)
        setNeedsLayout()
    }

    func insertSwipe(_ words: [String]) -> Bool {
        guard query?.insertSwipe(words) == true else { return false }
        refresh()
        return true
    }

    private func refresh() {
        let wasSearching = searching
        let text = query?.text ?? ""
        let choosing = variants != nil
        searching = editing && !choosing
        let hasQuery = query != nil
        clear.isHidden = choosing || (hasQuery ? text.isEmpty : category != 0 || recent.glyphs.isEmpty)
        clear.setImage(UIImage(systemName: hasQuery ? "xmark.circle.fill" : "trash"), for: .normal)
        clear.accessibilityLabel = hasQuery ? "Clear search" : "Clear recent emoji"
        trailing.setImage(UIImage(systemName: choosing || hasQuery ? "xmark" : "delete.left"), for: .normal)
        trailing.accessibilityLabel = choosing ? "Cancel skin tone" : hasQuery ? "Cancel search" : "Delete"
        var config = UIButton.Configuration.plain()
        config.image = choosing || searching ? nil : UIImage(systemName: "magnifyingglass")
        config.imagePadding = 7
        if !searching {
            config.title = choosing ? "Choose skin tone" : text.isEmpty ? "Search emoji" : text
        }
        config.titleLineBreakMode = .byTruncatingHead
        let palette = appearance.palette
        let accent = palette?.accent ?? .monkeyTeal
        let canvasPrimaryInk = palette?.suggestionText ?? .label
        let pillPrimaryInk = palette?.panelPillText ?? .label
        let pillSecondaryInk = palette?.panelPillSecondaryText ?? UIColor.label.withAlphaComponent(0.76)
        let fieldFill = palette?.panelPillFill ?? .tertiarySystemFill
        config.baseForegroundColor = choosing ? canvasPrimaryInk : (searching ? pillPrimaryInk : pillSecondaryInk)
        config.background.backgroundColor = choosing ? .clear : fieldFill
        config.background.cornerRadius = 10
        let padding: CGFloat = searching ? 3 : 6
        config.background.backgroundInsets = .init(top: padding, leading: 0, bottom: padding, trailing: 0)
        search.configuration = config
        search.accessibilityLabel = searching ? "Search emoji" : config.title
        search.accessibilityValue = searching ? text : nil
        queryText.isHidden = !searching
        queryText.text = text.isEmpty ? "Search" : text
        queryText.textColor = text.isEmpty ? pillSecondaryInk : pillPrimaryInk
        caret.isHidden = !searching
        search.isUserInteractionEnabled = !searching && !choosing
        search.accessibilityTraits = search.isUserInteractionEnabled ? .button : .staticText
        tabs.isHidden = hasQuery || choosing
        for (index, button) in categories.enumerated() where !tabs.isHidden {
            let active = index == category
            button.tintColor = active ? accent : (palette?.toolbarIcon ?? .secondaryLabel)
            button.accessibilityTraits = active ? [.button, .selected] : .button
            button.setPreferredSymbolConfiguration(.init(weight: active ? .bold : .regular), forImageIn: .normal)
            button.backgroundColor = active ? accent.withAlphaComponent(0.16) : .clear
            button.layer.cornerRadius = 12
        }
        if let variants {
            glyphs = variants
        } else if hasQuery && !text.trimmingCharacters(in: .whitespaces).isEmpty {
            glyphs = catalog.search(text)
        } else if category == 0 {
            glyphs = recent.glyphs
        } else {
            let group = Self.categories[category].0
            glyphs = catalog.entries.filter { $0.category == group }.map { $0.glyphs[0] }
        }
        empty.text = hasQuery ? "No matches" : "Emoji you use will appear here."
        empty.isHidden = !glyphs.isEmpty
        grid.reloadData()
        grid.contentOffset = .zero
        setNeedsLayout()
        // During editing only the toolbar belongs to this panel. VoiceOver
        // must be able to reach the keyboard's regular keys below it.
        if searching != wasSearching {
            accessibilityViewIsModal = !searching
            onSearchModeChange?()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Like the main keys, the folded Duo can use the full width below the side bar.
        let inset = bounds.width >= 640 ? max(8, safeAreaInsets.left, safeAreaInsets.right) : 8
        let width = max(0, bounds.width - 2 * inset)
        let split = preferences.split && bounds.width >= 640
        let gap: CGFloat = split ? 52 : 0
        let singleRow = variants?.count == 6
        if searching {
            layoutSearchBar(inset: inset, width: width, split: split)
        } else {
            back.frame = CGRect(x: inset, y: 0, width: 54, height: 44)
            trailing.frame = CGRect(x: bounds.width - inset - 48, y: 0, width: 48, height: 44)
            clear.frame = trailing.frame.offsetBy(dx: -44, dy: 0)
            let right = clear.isHidden ? trailing.frame.minX : clear.frame.minX
            let searchWidth = min(420, max(0, right - back.frame.maxX - 8))
            search.frame = CGRect(x: (right + back.frame.maxX - searchWidth) / 2, y: 0, width: searchWidth, height: 44)
            tabs.frame = CGRect(x: inset, y: bounds.height - 44, width: width, height: 44)
            let step = max(44, (width - gap) / CGFloat(categories.count))
            tabs.contentSize = CGSize(width: step * CGFloat(categories.count) + gap, height: 44)
            for (index, button) in categories.enumerated() {
                let x = CGFloat(index) * step + (index >= categories.count / 2 ? gap : 0)
                button.frame = CGRect(x: x, y: 0, width: step, height: 44)
            }
            let height = singleRow ? 64 : max(0, bounds.height - (tabs.isHidden ? 44 : 88))
            let gridWidth = singleRow ? min(width, 6 * 64 + gap) : width
            let top = singleRow ? (bounds.height + 44 - height) / 2 : 44
            grid.frame = CGRect(x: (bounds.width - gridWidth) / 2, y: top, width: gridWidth, height: height)
        }
        let height = grid.bounds.height
        let gridWidth = grid.bounds.width
        empty.frame = grid.frame
        guard layoutSize != grid.bounds.size, gridWidth > 0, height > 0 else { return }
        layoutSize = grid.bounds.size
        if searching {
            let flow = UICollectionViewFlowLayout()
            flow.sectionInsetReference = .fromContentInset
            flow.scrollDirection = .horizontal
            flow.minimumLineSpacing = 0
            let slots = max(1, floor(gridWidth / 44))
            flow.itemSize = CGSize(width: gridWidth / slots, height: height)
            grid.setCollectionViewLayout(flow, animated: false)
        } else {
            let sides = split ? 2 : 1
            let sideWidth = (gridWidth - gap) / CGFloat(sides)
            let columns = singleRow ? 6 / sides : max(1, Int(sideWidth / 44))
            let rowHeight = height / max(1, floor(height / 44))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)),
                                                               heightDimension: .absolute(rowHeight)))
            let side = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .absolute(sideWidth), heightDimension: .absolute(rowHeight)),
                repeatingSubitem: item, count: columns)
            let row = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(rowHeight)),
                subitems: split ? [side, side] : [side])
            row.interItemSpacing = .fixed(gap)
            // The keyboard has already accounted for the Duo bar. Applying
            // the safe area again makes a full row wider than its container.
            let config = UICollectionViewCompositionalLayoutConfiguration()
            config.contentInsetsReference = .none
            let section = NSCollectionLayoutSection(group: row)
            grid.setCollectionViewLayout(UICollectionViewCompositionalLayout(section: section, configuration: config),
                                         animated: false)
        }
        grid.contentOffset = .zero
    }

    private func layoutSearchBar(inset: CGFloat, width: CGFloat, split: Bool) {
        let height = bounds.height
        let backWidth = min(64, max(44, back.intrinsicContentSize.width + 4))
        back.frame = CGRect(x: inset, y: 0, width: backWidth, height: height)
        trailing.frame = CGRect(x: bounds.width - inset - 40, y: 0, width: 40, height: height)
        let resultsX = split ? bounds.midX + 26 : back.frame.maxX + min(220, max(102, width * 0.30)) + 8
        let fieldEnd = split ? bounds.midX - 26 : resultsX - 4
        clear.frame = CGRect(x: fieldEnd - 34, y: 0, width: 34, height: height)
        let start = back.frame.maxX + 4
        search.frame = CGRect(x: start, y: 0, width: max(0, fieldEnd - start), height: height)
        grid.frame = CGRect(x: resultsX, y: 0, width: max(0, trailing.frame.minX - resultsX), height: height)
        // Keep the insertion point visible when dragging either space bar.
        let leading = (query?.before ?? "") as NSString
        let font: UIFont = queryText.font
        let position = leading.size(withAttributes: [.font: font]).width
        let right = search.bounds.width - (clear.isHidden ? 10 : 34)
        let x = min(10, right - position)
        queryText.frame = CGRect(x: x, y: 0, width: max(0, right - x), height: height)
        queryText.lineBreakMode = .byClipping
        let caretX = leading.length == 0 ? x - 3 : x + position
        caret.frame = CGRect(x: caretX, y: 9, width: 2, height: max(0, height - 18))
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { glyphs.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath) as! EmojiCell
        let glyph = glyphs[indexPath.item]
        cell.label.text = glyph
        cell.label.backgroundColor = variants == nil ? .clear : .tertiarySystemFill
        cell.accessibilityLabel = glyph
        cell.accessibilityIdentifier = "emoji.\(glyph)"
        let hasTones = variants == nil && (catalog[glyph]?.glyphs.count ?? 0) > 1
        cell.accessibilityHint = hasTones ? "Hold to choose a skin tone" : nil
        cell.accessibilityCustomActions = hasTones ? [
            UIAccessibilityCustomAction(name: "Choose skin tone") { [weak self] _ in
                self?.showVariants(for: glyph)
                return true
            }
        ] : nil
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        let glyph = glyphs[indexPath.item]
        onFeedback?()
        onInsert?(glyph)
        recent.record(glyph)
        if variants != nil { dismissVariants() }
    }

    private func dismissVariants() {
        variants = nil
        refresh()
        layoutIfNeeded()
        grid.contentOffset = previousOffset
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, variants == nil,
              let index = grid.indexPathForItem(at: gesture.location(in: grid)) else { return }
        showVariants(for: glyphs[index.item])
    }

    private func showVariants(for glyph: String) {
        guard let choices = catalog[glyph]?.glyphs, choices.count > 1 else { return }
        onFeedback?()
        previousOffset = grid.contentOffset
        variants = choices
        refresh()
        UIAccessibility.post(notification: .layoutChanged, argument: grid)
    }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        label.font = .preferredFont(forTextStyle: .title1)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.45
        label.layer.cornerRadius = 10
        label.clipsToBounds = true
        label.textAlignment = .center
        label.frame = bounds.insetBy(dx: 2, dy: 2)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(label)
        let highlight = UIView()
        highlight.layer.cornerRadius = 12
        highlight.backgroundColor = UIColor.monkeyTeal.withAlphaComponent(0.16)
        selectedBackgroundView = highlight
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Text and typing modes for the picker never touch the host document.
private struct EmojiQuery {
    private(set) var state: TypingState
    private(set) var before = ""
    private var after = ""
    private var swipeLength = 0
    var text: String { before + after }

    init(language: KeyboardLanguage = .english) {
        self.state = TypingState(language: language)
    }

    mutating func clear() {
        before = ""
        after = ""
        swipeLength = 0
        state.movedCursor()
    }

    mutating func press(_ key: Key) {
        let edit = state.press(key, before: before, smartPeriod: false, at: ProcessInfo.processInfo.systemUptime)
        switch edit {
        case .delete:
            before = String(before.dropLast(max(1, swipeLength)))
        case .insert(let value):
            guard insert(swipeLength > 0 && key.isLetter ? " " + value : value) > 0 else { return }
        default:
            return
        }
        swipeLength = 0
    }

    mutating func insertSwipe(_ words: [String]) -> Bool {
        guard let swipe = SwipeInsertion(words: words, before: before, after: after,
                                         shift: state.shift, selected: false,
                                         language: state.language) else { return false }
        let inserted = insert(swipe.text)
        // A decoded swipe at the limit is handled. Don't fall back to a tap
        // or replace the undo length of the last successful swipe.
        guard inserted > 0 else { return true }
        // Delete removes the word and keeps the space before it, as in the message.
        swipeLength = inserted - (swipe.addsSpace ? 1 : 0)
        state.movedCursor()
        state.updateCapitalization(before: before, style: .none)
        return true
    }

    private mutating func insert(_ value: String) -> Int {
        let accepted = value.prefix(max(0, 40 - text.count))
        before += accepted
        return accepted.count
    }

    mutating func moveCursor(by offset: Int) {
        let value = text
        let position = min(value.count, max(0, before.count + offset))
        before = String(value.prefix(position))
        after = String(value.dropFirst(position))
        swipeLength = 0
        state.movedCursor()
    }
}
