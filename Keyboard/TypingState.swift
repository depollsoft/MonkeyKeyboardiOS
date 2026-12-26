import UIKit

struct TypingState {
    enum Shift { case off, once, locked }
    enum Edit: Equatable {
        case insert(String)
        case delete
        case replaceSpaceWithPeriod
    }

    private static let literalContentTypes: Set<UITextContentType> = [
        .username, .password, .newPassword, .oneTimeCode,
        .emailAddress, .URL, .telephoneNumber, .postalCode,
        .creditCardNumber, .creditCardSecurityCode, .creditCardType,
        .creditCardExpiration, .creditCardExpirationMonth, .creditCardExpirationYear,
        .creditCardName, .creditCardGivenName, .creditCardMiddleName, .creditCardFamilyName,
        .shipmentTrackingNumber, .flightNumber,
        .birthdate, .birthdateDay, .birthdateMonth, .birthdateYear,
        .cellularEID, .cellularIMEI
    ]

    static func allowsClipboardHistory(contentType: UITextContentType?, isSecure: Bool) -> Bool {
        guard !isSecure else { return false }
        switch contentType {
        case .username, .password, .newPassword, .oneTimeCode, .creditCardNumber, .creditCardSecurityCode,
             .creditCardExpiration, .creditCardExpirationMonth, .creditCardExpirationYear, .cellularEID, .cellularIMEI:
            return false
        default: return true
        }
    }

    static func allowsCorrection(
        autocorrectionType: UITextAutocorrectionType? = nil,
        keyboardType: UIKeyboardType? = nil,
        contentType: UITextContentType? = nil,
        isSecureTextEntry: Bool = false
    ) -> Bool {
        guard !isSecureTextEntry, autocorrectionType != .no else { return false }
        if let contentType, literalContentTypes.contains(contentType) { return false }
        switch keyboardType ?? .default {
        case .default, .twitter, .webSearch: return true
        default: return false
        }
    }

    private(set) var layer = Layer.letters
    private(set) var field = FieldLayout.standard
    var language: KeyboardLanguage = .english
    private(set) var shift = Shift.off
    private var lastShift: TimeInterval?
    private var lastSpace: TimeInterval?
    private var manualShift = false
    /// Space and Return leave the symbols only after one was typed, so "?123, Space, 42" works.
    private var typedSymbol = false

    init(language: KeyboardLanguage = .english) {
        self.language = language
    }

    /// Starts a field on the layer it asks for.
    mutating func enterField(_ field: FieldLayout) {
        self.field = field
        layer = field.initialLayer
        typedSymbol = false
    }

    mutating func updateCapitalization(before: String?, style: UITextAutocapitalizationType) {
        guard language.hasCase else {
            if shift != .locked && !manualShift { shift = .off }
            return
        }
        guard shift != .locked, !manualShift else { return }
        switch style {
        case .allCharacters:
            shift = .once
        case .words:
            shift = before?.last?.isWhitespace != false ? .once : .off
        case .sentences:
            shift = Self.startsSentence(after: before ?? "", in: language) ? .once : .off
        default:
            shift = .off
        }
    }

    /// Matches the system keyboard, which also keeps lowercase after an ellipsis or "etc."
    static func startsSentence(after before: String, in language: KeyboardLanguage = .english) -> Bool {
        let line = before.reversed().prefix { !$0.isNewline }
        // An opening mark belongs to the word that follows it.
        let opened = line.drop { "\"'“‘(«„¿¡".contains($0) }
        let text = opened.drop(while: \.isWhitespace)
        guard !text.isEmpty else { return true }
        guard opened.first?.isWhitespace == true else { return false }
        let end = text.drop { "\"'”’“»".contains($0) }
        guard let mark = end.first else { return true }
        if "!?؟".contains(mark) || (language == .greek && mark == ";") { return true }
        guard mark == "." else { return false }
        let word = String(end.dropFirst().prefix { !$0.isWhitespace }.reversed()).lowercased()
        let bare = word.drop { !$0.isLetter && !$0.isNumber }
        return !word.hasSuffix(".") && !abbreviations.contains(String(bare))
    }

    /// Apple's keyboard still took the second space after 1.15 seconds and no longer did after 1.45.
    private static let doubleSpaceWindow: TimeInterval = 1.2

    private static func canEndSentence(_ character: Character) -> Bool {
        !character.isWhitespace && !".,?!:;…-–—،؛؟".contains(character)
    }

    // Written without the final period. Titles such as "Mr." are left out because a name follows.
    private static let abbreviations: Set<String> = ["a.m", "p.m", "e.g", "i.e", "etc", "vs"]

    mutating func movedCursor() {
        manualShift = false
        lastSpace = nil
        lastShift = nil
    }

    mutating func recordSymbol() {
        if layer != .letters { typedSymbol = true }
    }

    mutating func finishWord() {
        if typedSymbol { returnToLetters() }
    }

    private mutating func returnToLetters() {
        guard !field.keepsLayer else { return }
        layer = .letters
        typedSymbol = false
    }

    mutating func recordSpace(at time: TimeInterval) {
        lastSpace = time
    }

    mutating func press(_ key: Key, before: String?, smartPeriod: Bool, at time: TimeInterval) -> Edit? {
        let doubleShift = time - (lastShift ?? -.infinity) < 0.35
        let doubleSpace = time - (lastSpace ?? -.infinity) < Self.doubleSpaceWindow
        movedCursor()
        switch key {
        case .shift:
            shift = doubleShift ? .locked : (shift == .off ? .once : .off)
            manualShift = true
            if !doubleShift { lastShift = time }
        case .letters:
            layer = .letters
            typedSymbol = false
        case .symbols:
            layer = field.usesPad ? .pad : .symbols
            // Caps Lock ends here too, as it does on the system keyboard.
            shift = .off
        case .more:
            layer = layer == .more ? .symbols : .more
        case .backspace:
            return .delete
        case .space:
            finishWord()
            if smartPeriod, doubleSpace, let before, before.last == " ",
               let previous = before.dropLast().last, Self.canEndSentence(previous) {
                return .replaceSpaceWithPeriod
            }
            lastSpace = time
            return .insert(" ")
        case .enter:
            finishWord()
            return .insert("\n")
        case .text(let value):
            let inserted: String
            if shift == .off || !key.isLetter(in: language) || !language.hasCase {
                inserted = value
            } else {
                inserted = language.uppercased(value)
            }
            if shift == .once { shift = .off }
            recordSymbol()
            // An apostrophe is usually the middle of a word.
            if value == "'", typedSymbol { returnToLetters() }
            return .insert(inserted)
        case .globe, .paste, .voice:
            break
        }
        return nil
    }
}
