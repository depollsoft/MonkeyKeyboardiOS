import UIKit

enum Key: Equatable, Hashable {
    case text(String)
    case shift, backspace, space, enter, globe, paste, voice, symbols, more, letters

    private static let alternates = [
        "q": "%", "w": "\\", "e": "|", "r": "=", "t": "[", "y": "]", "u": "<", "i": ">", "o": "{", "p": "}",
        "a": "@", "s": "#", "d": "$", "f": "_", "g": "&", "h": "-", "j": "+", "k": "(", "l": ")",
        "z": "*", "x": "\"", "c": "'", "v": ":", "b": ";", "n": "!", "m": "?",
        ",": "/", ".": "…"
    ]

    var alternate: String? {
        guard case let .text(value) = self else { return nil }
        return Self.alternates[value]
    }

    var alternatePicker: [[String]]? {
        guard case .text(".") = self else { return nil }
        return [
            ["(", ")", "/", "-", ":", ";"],
            ["…", "\"", "'", ",", "?", "!"]
        ]
    }

    /// What holding a key offers. A picker opens in place of the single symbol.
    struct Hold: Hashable {
        let symbol: String
        var picker: [[String]]?
        var defaultRow: Int?
        var defaultCol: Int?

        init(symbol: String, picker: [[String]]? = nil, defaultSelection: (Int, Int)? = nil) {
            self.symbol = symbol
            self.picker = picker
            self.defaultRow = defaultSelection?.0
            self.defaultCol = defaultSelection?.1
        }

        var defaultSelection: (row: Int, col: Int)? {
            guard let defaultRow, let defaultCol else { return nil }
            return (defaultRow, defaultCol)
        }
    }

    var hold: Hold? {
        alternate.map { Hold(symbol: $0, picker: alternatePicker) }
    }

    /// Period in address fields. The picker preselects the next-to-last item, so release inserts ".com".
    static let domainHold = Hold(symbol: ".com", picker: [
        [",", "/", "-", "_", ":", "?"],
        domainEndings
    ])
    static let domainEndings = [".edu", ".org", ".com", ".net"]

    func wordDelimiter(in language: KeyboardLanguage) -> String? {
        switch self {
        case .space: " "
        case .enter: "\n"
        case let .text(value) where [".", ",", "!", "?", ":", ";", "…", "/", ")", "}", "+", "=", "،", "؛", "؟"].contains(value): value
        // Elsewhere these can sit inside a word, as in "fazê-lo" or a Hebrew acronym.
        case let .text(value) where language == .english && ["-", "\""].contains(value): value
        default: nil
        }
    }

    /// Whether tapping this right after a swiped word needs a space first. Closing marks and
    /// joiners attach to the word. Letters, digits and other symbols start a new one.
    func startsNewWord(after before: String?) -> Bool {
        guard case let .text(value) = self, let first = value.first else { return false }
        let line = (before ?? "").reversed().prefix { !$0.isNewline }
        // The second quote on a line closes the first.
        if first == "\"" { return line.count { $0 == first }.isMultiple(of: 2) }
        // German and its neighbors close „ with the mark that opens a quote in English.
        if first == "“" { return !line.contains("„") }
        // Vowel marks belong to the letter before them.
        if first.unicodeScalars.first?.properties.generalCategory == .nonspacingMark { return false }
        return !".,?!:;…'’-/)]}”»،؛؟׳״".contains(first)
    }

    var isLetter: Bool {
        guard case let .text(value) = self, value.count == 1, let first = value.first, first.isLetter else { return false }
        return first != "π"
    }

    func isLetter(in language: KeyboardLanguage) -> Bool {
        guard case let .text(value) = self, value.count == 1, let first = value.first, first.isLetter else { return false }
        if first == "π" { return language == .greek }
        return true
    }

    var isNumber: Bool {
        guard case let .text(value) = self else { return false }
        return value.first?.isASCII == true && value.first?.isNumber == true
    }
}

/// The arrangement a text field asks for through its keyboard type and content type.
/// iOS shows its own keyboard for passwords and phone pads, so those never arrive here.
enum FieldLayout {
    case standard, webSearch, email, url, social, numbersAndPunctuation, numberPad, decimalPad

    init(keyboardType: UIKeyboardType, contentType: UITextContentType? = nil) {
        switch keyboardType {
        case .emailAddress: self = .email
        case .URL: self = .url
        case .webSearch: self = .webSearch
        case .twitter: self = .social
        case .numbersAndPunctuation: self = .numbersAndPunctuation
        case .numberPad, .asciiCapableNumberPad: self = .numberPad
        case .decimalPad: self = .decimalPad
        default:
            // Some apps only describe the content and leave the keyboard type alone.
            switch contentType {
            case .emailAddress: self = .email
            case .URL: self = .url
            default: self = .standard
            }
        }
    }

    var usesPad: Bool { self == .numberPad || self == .decimalPad }
    var initialLayer: Layer {
        if usesPad { return .pad }
        return self == .numbersAndPunctuation ? .symbols : .letters
    }
    /// Space and Return normally go back to letters. Fields that start on digits stay put.
    var keepsLayer: Bool { initialLayer != .letters }
    /// Addresses contain no spaces and should not start with a capital.
    var isAddress: Bool { self == .email || self == .url }

    /// Replaces comma beside the space bar on the letters layer. Comma moves to its hold.
    var leadingKey: (key: Key, hold: Key.Hold)? {
        switch self {
        case .email: (.text("@"), Key.Hold(symbol: ","))
        case .url: (.text("/"), Key.Hold(symbol: ","))
        default: nil
        }
    }
    var periodHold: Key.Hold? {
        isAddress || self == .webSearch ? Key.domainHold : Key.text(".").hold
    }
}

enum Layer {
    case letters, symbols, more, pad

    var rows: [String] {
        switch self {
        case .letters: ["1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm"]
        case .symbols: ["1234567890", "@#$_&-+()/", "*\"':;!?"]
        case .more: ["~`|•√π÷×¶∆", "£¢€¥^°={}\\", "%©®™✓[]"]
        case .pad: ["123", "456", "789"]
        }
    }
}

enum ToolPlacement: String, CaseIterable, Codable {
    case sides = "Outer edges"
    case inline = "Bottom row"
    case toolbar = "Toolbar"
}

struct KeyboardLayout {
    struct Placement {
        let key: Key
        let frame: CGRect
        let hold: Key.Hold?
    }

    // iOS adds its own top and bottom insets around the extension. On an open
    // Duo a 255-point content area gives a 278-point system keyboard panel.
    static func preferredHeight(width: CGFloat, compactHeight: Bool,
                                height: KeyboardPreferences.Height = .standard,
                                numberRow: Bool = true) -> CGFloat {
        let base: CGFloat
        switch height {
        case .short: base = compactHeight ? 184 : 226
        case .standard: base = compactHeight ? 208 : 255
        case .tall: base = compactHeight ? 256 : (width >= 640 ? 322 : 310)
        }
        return numberRow ? base : base - (compactHeight ? 26 : 34)
    }

    // A local UIInputView covers the whole panel. The keyboard service gives an
    // extension only the inner rectangle. Keep iOS's outer margins out of the
    // keyboard's bounds, so hit testing and swipe coordinates match as well.
    static func playgroundInsets(display: CGSize, compactHeight: Bool, showsGlobe: Bool,
                                  safeArea: UIEdgeInsets) -> UIEdgeInsets {
        // Measured on iOS 27. The landscape keyboard is centered between the
        // side controls, even on the wide Duo where the height class is regular.
        if display.width > display.height {
            let side = max(75, safeArea.left, safeArea.right)
            return UIEdgeInsets(top: compactHeight ? 0 : 7, left: side,
                                bottom: compactHeight ? safeArea.bottom : 16, right: side)
        }
        if showsGlobe {
            // Both Duo displays carry the globe in the bottom key row. The
            // upright inner display also leaves room below it for the home bar.
            return UIEdgeInsets(top: 5, left: 7, bottom: display.width >= 640 ? 70 : 32, right: 7)
        }
        // A regular phone puts the system switcher in a separate dock.
        return UIEdgeInsets(top: 17, left: 0, bottom: safeArea.bottom + 41, right: 0)
    }

    let size: CGSize
    let layer: Layer
    let showsGlobe: Bool
    var language: KeyboardLanguage = .english
    var shifted: Bool = false
    var tools: ToolPlacement = .toolbar
    var safeInset: CGFloat = 0
    var leftSafeInset: CGFloat?
    var rightSafeInset: CGFloat?
    var splitEnabled = true
    var numberRow = true
    var bottomPadding: CGFloat = 0
    var emojiSearch = false
    var oneHanded: KeyboardPreferences.OneHanded = .off
    var field = FieldLayout.standard
    var decimalSeparator = Locale.current.decimalSeparator ?? "."
    var isPad: Bool { layer == .pad }
    var wide: Bool { size.width >= 640 }
    var activeOneHanded: KeyboardPreferences.OneHanded { size.width >= 300 ? oneHanded : .off }
    var split: Bool { !isPad && wide && splitEnabled && activeOneHanded == .off }

    // Match Apple's stock split Duo geometry: 57 pt pitch, 0.5-key home-row
    // stagger, and a 221 pt top/bottom center hit gap.
    var atEdges: Bool { !isPad && activeOneHanded == .off && tools == .sides && size.width - 2 * safeInset >= 720 }
    /// Keep Paste and Dictate in the toolbar unless compact one-handed width needs that room for readable suggestions.
    /// The digit pad has no room beside its keys and shows no suggestions, so its tools always go there.
    var usesToolbarTools: Bool {
        isPad || (tools == .toolbar && !(activeOneHanded != .off && contentFrame.width < 296))
    }
    private var usesWideToolbar: Bool { wide && activeOneHanded == .off }
    private var inset: CGFloat { wide ? max(5, safeInset) : 0 }
    private var oneHandedLeftEdge: CGFloat { wide ? max(5, leftSafeInset ?? safeInset) : 0 }
    private var oneHandedRightEdge: CGFloat { wide ? max(5, rightSafeInset ?? safeInset) : 0 }

    /// Horizontal region occupied by the active keyboard (full width normally, docked in one-handed mode).
    var contentFrame: CGRect {
        guard activeOneHanded != .off else {
            return CGRect(x: 0, y: 0, width: size.width, height: size.height)
        }
        let leftEdge = oneHandedLeftEdge
        let rightEdge = oneHandedRightEdge
        let usable = max(0, size.width - leftEdge - rightEdge)
        let minGutter: CGFloat = 56
        let maxWidth: CGFloat = 336
        let availableForKeys = max(0, usable - minGutter)
        let targetWidth = min(maxWidth, floor(usable * 0.80))
        let contentWidth = min(availableForKeys, max(min(264, availableForKeys), targetWidth))
        let originX = activeOneHanded == .left ? leftEdge : size.width - rightEdge - contentWidth
        return CGRect(x: originX, y: 0, width: contentWidth, height: size.height)
    }

    /// Empty side gutter beside the docked one-handed keyboard, below the toolbar strip.
    var oneHandedGutterFrame: CGRect {
        guard activeOneHanded != .off else { return .zero }
        let leftEdge = oneHandedLeftEdge
        let rightEdge = oneHandedRightEdge
        let content = contentFrame
        let top = keyGridTop
        let height = max(0, size.height - bottomPadding - top)
        if activeOneHanded == .left {
            return CGRect(x: content.maxX, y: top, width: max(0, size.width - rightEdge - content.maxX), height: height)
        }
        return CGRect(x: leftEdge, y: top, width: max(0, content.minX - leftEdge), height: height)
    }

    /// Frames for the expand and switch-side buttons inside the one-handed gutter.
    var oneHandedRailFrames: (expand: CGRect, switchSide: CGRect)? {
        guard activeOneHanded != .off else { return nil }
        let gutter = oneHandedGutterFrame
        guard gutter.width >= 40, gutter.height >= 88 else { return nil }
        let railWidth = min(gutter.width, wide ? 48 : 52)
        let railX: CGFloat
        if gutter.width <= 84 {
            railX = gutter.minX + (gutter.width - railWidth) / 2
        } else {
            let gap: CGFloat = wide ? 4 : 8
            railX = activeOneHanded == .left ? gutter.minX + gap : gutter.maxX - gap - railWidth
        }
        let buttonHeight = min(52, max(44, floor((gutter.height - 16) / 2)))
        let spacing = min(14, max(6, floor((gutter.height - 2 * buttonHeight) * 0.25)))
        let totalHeight = 2 * buttonHeight + spacing
        let topY = gutter.minY + (gutter.height - totalHeight) / 2
        let expand = CGRect(x: railX, y: topY, width: railWidth, height: buttonHeight)
        let switchSide = CGRect(x: railX, y: topY + buttonHeight + spacing, width: railWidth, height: buttonHeight)
        return (expand, switchSide)
    }

    private var gridColumns: CGFloat {
        layer == .letters ? CGFloat(language.columnCount) : 10
    }
    private var halfColumns: CGFloat {
        layer == .letters ? CGFloat(language.splitHalfColumns) : 5
    }

    private var pitch: CGFloat {
        let cols = gridColumns
        if activeOneHanded != .off { return contentFrame.width / cols }
        if !split { return (size.width - 2 * inset) / cols }
        let splitCols: CGFloat = halfColumns * 2 + (atEdges ? 3 : 1)
        let minInnerGap: CGFloat = size.width - 2 * inset >= 720 ? 64 : 52
        return min(57, (size.width - 2 * inset - minInnerGap) / splitCols)
    }
    var columnPitch: CGFloat { pitch }
    private var left: CGFloat {
        if activeOneHanded != .off { return contentFrame.minX }
        return inset + (atEdges ? pitch : 0)
    }
    var toolbarInset: CGFloat { usesWideToolbar ? left : (contentFrame.width >= 360 ? 8 : 4) }
    private var toolbarTop: CGFloat { 0 }
    private var toolbarHeight: CGFloat { 40 }
    var keyGridTop: CGFloat { toolbarTop + toolbarHeight }
    private var toolbarButtonWidth: CGFloat {
        usesWideToolbar ? 44 : min(40, max(32, floor((contentFrame.width - 190) / 5)))
    }
    private var toolbarSpacing: CGFloat { usesWideToolbar ? 4 : 0 }
    private var pasteWidth: CGFloat { max(40, toolbarButtonWidth) }
    var settingsFrame: CGRect {
        let width = toolbarButtonWidth
        let offset: CGFloat = usesToolbarTools ? (usesWideToolbar ? (width + toolbarSpacing) * 2 : pasteWidth) : 0
        return CGRect(x: contentFrame.minX + toolbarInset + offset, y: toolbarTop, width: width, height: toolbarHeight)
    }
    var emojiFrame: CGRect {
        // Give Emoji 44 points unless a very narrow screen needs that
        // space for three suggestions and the system Paste control.
        let available = dismissFrame.minX - settingsFrame.maxX - (usesToolbarTools && !usesWideToolbar ? toolbarButtonWidth : 0)
        let width = min(44, max(32, floor(available - 108)))
        return CGRect(x: settingsFrame.maxX + toolbarSpacing, y: toolbarTop, width: width, height: toolbarHeight)
    }
    var dismissFrame: CGRect {
        let width = toolbarButtonWidth
        return CGRect(x: contentFrame.maxX - toolbarInset - width, y: toolbarTop, width: width, height: toolbarHeight)
    }
    var suggestionFrame: CGRect {
        if usesWideToolbar {
            let rightEdge = dismissFrame.minX - 4
            let target = split ? max(240, 5 * pitch - 48) : size.width / 2 - toolbarInset - 66
            let width = min(340, target, rightEdge - emojiFrame.maxX - 4)
            return CGRect(x: rightEdge - width, y: toolbarTop, width: max(0, width), height: toolbarHeight)
        }
        let rightEdge = usesToolbarTools ? dismissFrame.minX - toolbarButtonWidth : dismissFrame.minX - 2
        return CGRect(x: emojiFrame.maxX, y: toolbarTop, width: max(0, rightEdge - emojiFrame.maxX), height: toolbarHeight)
    }

    // Hit areas tile each row. KeyButton draws the cap inside the hit area.
    func placements() -> [Placement] {
        if isPad { return padPlacements() }
        let width = size.width
        let pitch = self.pitch
        let cols = gridColumns
        let halfCols = halfColumns
        let right = width - left - halfCols * pitch
        let keyRows: [[String]]
        if layer == .letters {
            var built = [[String]]()
            if numberRow { built.append(Array("1234567890").map(String.init)) }
            if shifted, let shiftedRows = language.shiftedLetterRows {
                built.append(contentsOf: shiftedRows)
            } else {
                built.append(contentsOf: language.letterRows.map { Array($0).map(String.init) })
            }
            keyRows = built
        } else {
            keyRows = layer.rows.map { Array($0).map(String.init) }
        }
        let bottom = keyRows.count
        let hasNumberTop = layer == .letters ? numberRow : (layer == .symbols)
        let topAdjustment: CGFloat = hasNumberTop ? 0.30 : 0
        let rowHeight = (size.height - bottomPadding - keyGridTop - 2) / (CGFloat(bottom + 1) - topAdjustment)
        var result: [Placement] = []

        func place(_ key: Key, _ row: Int, _ column: CGFloat, span: CGFloat = 1, onRight: Bool = false,
                   hold: Key.Hold? = nil) {
            let x = (onRight ? right : left) + column * pitch
            let y = keyGridTop + max(0, CGFloat(row) - topAdjustment) * rowHeight
            let frame = CGRect(x: x, y: y, width: pitch * span, height: rowHeight * (row == 0 ? 1 - topAdjustment : 1))
            result.append(Placement(key: key, frame: frame, hold: hold ?? key.hold))
        }

        let letterRowOffset = (layer == .letters && numberRow) ? 1 : 0
        for (row, keysInRow) in keyRows.enumerated() {
            let isNumberRow = (layer == .letters && numberRow && row == 0)
            let rowPitchScale: CGFloat = (isNumberRow && cols > 10) ? (cols / CGFloat(keysInRow.count)) : 1.0
            let rowInset = isNumberRow ? 0 : (cols - CGFloat(keysInRow.count)) / 2
            let letterRowIndex = row - letterRowOffset
            for (i, symbol) in keysInRow.enumerated() {
                let key = Key.text(symbol)
                let usesSeparateShiftedRows = shifted && language.shiftedLetterRows != nil
                let keyHold: Key.Hold? = (layer == .letters && !isNumberRow && !usesSeparateShiftedRows)
                    ? language.hold(for: key, row: letterRowIndex, columnIndex: i)
                    : key.hold
                if isNumberRow && cols > 10 {
                    // Spread the 10 digits evenly across an 11-column grid (5 left + 5 right when split).
                    if split {
                        let digitSpan = halfCols / 5
                        if i < 5 {
                            place(key, row, CGFloat(i) * digitSpan, span: digitSpan, hold: nil)
                        } else {
                            place(key, row, CGFloat(i - 5) * digitSpan, span: digitSpan, onRight: true, hold: nil)
                        }
                    } else {
                        place(key, row, CGFloat(i) * rowPitchScale, span: rowPitchScale, hold: nil)
                    }
                    continue
                }
                let column = CGFloat(i) + rowInset
                if !split || column < halfCols {
                    place(key, row, column, hold: keyHold)
                }
                // Duplicate the center key (G/V on 10-col, center key on 11-col) so either thumb can reach it.
                let rightThreshold = cols > 10 ? (halfCols - 1) : (halfCols - 0.5)
                if split && column >= rightThreshold {
                    let rightCol = cols > 10 ? (column - (halfCols - 1)) : (column - halfCols)
                    place(key, row, rightCol, onRight: true, hold: keyHold)
                }
            }
        }

        let sideActionSpan: CGFloat = cols > 10 ? 1.0 : 1.5
        place(layer == .letters ? .shift : .more, bottom - 1, 0, span: sideActionSpan)
        place(.backspace, bottom - 1, split ? (halfCols - sideActionSpan) : (cols - sideActionSpan),
              span: sideActionSpan, onRight: split)
        // Beside the thumb groups when there is room, in the last row on a narrow display.
        let inline = !usesToolbarTools && !atEdges
        // Preserve the user's thumb positions. The search strip replaces the
        // toolbar, and inline tools become punctuation used in emoji names.
        let leftTool: Key = emojiSearch ? .text("-") : .paste
        let rightTool: Key = emojiSearch ? .text("'") : .voice
        if atEdges {
            place(leftTool, bottom, -1)
            place(rightTool, bottom, halfCols, onRight: true)
        } else if usesToolbarTools && !emojiSearch {
            result += toolbarToolPlacements()
        }
        let onLetters = layer == .letters
        let defaultComma = Key.text(language.commaKey)
        let comma: Key = onLetters ? field.leadingKey?.key ?? defaultComma : .text(layer == .more ? "<" : language.commaKey)
        let commaHold: Key.Hold? = onLetters
            ? (field.leadingKey?.hold ?? language.hold(for: defaultComma))
            : nil
        let period: Key = .text(layer == .more ? ">" : ".")
        let periodHold: Key.Hold? = layer == .more
            ? nil
            : (field.isAddress || field == .webSearch ? Key.domainHold : language.hold(for: .text(".")))
        // Social fields keep comma and period for sentences and add @ where Space can spare the width.
        // Without room, holding A still types it.
        func mentionSpan(space: CGFloat, key: CGFloat) -> CGFloat {
            onLetters && field == .social && space - key >= 1.5 ? key : 0
        }
        let mentionHold = Key.Hold(symbol: "#")
        if split {
            // Keep the bottom row aligned to the outer columns (0...halfCols),
            // matching the stock Duo's bottom row alignment and wider Return key.
            let leftMode: CGFloat = (inline && showsGlobe) ? 0.90 : 0.97
            let auxSpan: CGFloat = inline ? (showsGlobe ? 0.85 : 0.92) : 0.97
            place(layer == .letters ? .symbols : .letters, bottom, 0, span: leftMode)
            var column = leftMode
            if showsGlobe {
                place(.globe, bottom, column, span: auxSpan)
                column += auxSpan
            }
            if inline {
                place(leftTool, bottom, column, span: auxSpan)
                column += auxSpan
            }
            place(comma, bottom, column, span: auxSpan, hold: commaHold)
            let leftSpaceStart = column + auxSpan
            place(.space, bottom, leftSpaceStart, span: halfCols - leftSpaceStart)

            let returnSpan: CGFloat = 1.47
            let voiceSpan: CGFloat = inline ? 0.97 : 0
            let periodSpan: CGFloat = 0.97
            let periodStart = halfCols - returnSpan - voiceSpan - periodSpan
            let mention = mentionSpan(space: periodStart, key: periodSpan)
            place(.space, bottom, 0, span: periodStart - mention, onRight: true)
            if mention > 0 {
                place(.text("@"), bottom, periodStart - mention, span: mention, onRight: true, hold: mentionHold)
            }
            place(period, bottom, periodStart, span: periodSpan, onRight: true, hold: periodHold)
            if inline { place(rightTool, bottom, halfCols - returnSpan - voiceSpan, span: voiceSpan, onRight: true) }
            place(.enter, bottom, halfCols - returnSpan, span: returnSpan, onRight: true)
        } else {
            let compactInlinePaste = inline && activeOneHanded != .off && pitch < 36
            let modeWidth: CGFloat = compactInlinePaste ? 1.2 : 1.3
            let pasteSpan: CGFloat = compactInlinePaste ? min(1.5, max(1.0, ceil(36 / max(1, pitch) * 10) / 10)) : 1.0
            let punctSpan: CGFloat = compactInlinePaste ? 0.9 : 1.0
            let enterSpan: CGFloat = compactInlinePaste ? 1.3 : 1.4
            place(layer == .letters ? .symbols : .letters, bottom, 0, span: modeWidth)
            var column = modeWidth
            if showsGlobe {
                place(.globe, bottom, column)
                column += 1
            }
            if inline {
                place(leftTool, bottom, column, span: pasteSpan)
                column += pasteSpan
            }
            place(comma, bottom, column, span: punctSpan, hold: commaHold)
            let start = column + punctSpan
            let end: CGFloat = cols - enterSpan
            let periodStart = end - (inline ? 1 + punctSpan : punctSpan)
            let mention = mentionSpan(space: periodStart - start, key: punctSpan)
            place(.space, bottom, start, span: periodStart - start - mention)
            if mention > 0 {
                place(.text("@"), bottom, periodStart - mention, span: mention, hold: mentionHold)
            }
            place(period, bottom, periodStart, span: punctSpan, hold: periodHold)
            if inline { place(rightTool, bottom, end - 1) }
            place(.enter, bottom, end, span: enterSpan)
        }
        return result
    }

    private func toolbarToolPlacements() -> [Placement] {
        let toolWidth = toolbarButtonWidth
        let inset = contentFrame.minX + toolbarInset
        let voiceX = usesWideToolbar ? inset + toolWidth + toolbarSpacing : dismissFrame.minX - toolWidth
        return [
            Placement(key: .paste, frame: CGRect(x: inset, y: toolbarTop, width: pasteWidth, height: toolbarHeight), hold: nil),
            Placement(key: .voice, frame: CGRect(x: voiceX, y: toolbarTop, width: toolWidth, height: toolbarHeight), hold: nil)
        ]
    }

    /// Where the digit pad sits. On a wide display it stays within reach of one thumb, over the
    /// columns that hold the right half of the split keys. One-handed mode can move it left.
    var padFrame: CGRect {
        let height = max(0, size.height - bottomPadding - keyGridTop - 2)
        guard wide, activeOneHanded == .off else {
            return CGRect(x: contentFrame.minX, y: keyGridTop, width: contentFrame.width, height: height)
        }
        let width = min(5 * 57, size.width - 2 * inset)
        return CGRect(x: size.width - inset - width, y: keyGridTop, width: width, height: height)
    }

    /// Digits in the phone order with actions in a fourth column. ABC leads to every other character.
    private func padPlacements() -> [Placement] {
        let pad = padFrame
        let columnWidth = pad.width / 4
        let rowHeight = pad.height / 4
        var result = toolbarToolPlacements()

        func place(_ key: Key, _ row: Int, _ column: Int, columns: Int = 1, rows: Int = 1) {
            let frame = CGRect(x: pad.minX + CGFloat(column) * columnWidth, y: pad.minY + CGFloat(row) * rowHeight,
                               width: columnWidth * CGFloat(columns), height: rowHeight * CGFloat(rows))
            result.append(Placement(key: key, frame: frame, hold: nil))
        }

        for (row, digits) in layer.rows.enumerated() {
            for (column, digit) in digits.enumerated() { place(.text(String(digit)), row, column) }
        }
        if field == .decimalPad {
            place(.text(decimalSeparator), 3, 0)
            place(.text("0"), 3, 1, columns: 2)
        } else {
            place(.text("0"), 3, 0, columns: 3)
        }
        place(.backspace, 0, 3, rows: showsGlobe ? 1 : 2)
        if showsGlobe { place(.globe, 1, 3) }
        place(.letters, 2, 3)
        place(.enter, 3, 3)
        return result
    }
}
