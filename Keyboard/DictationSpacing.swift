import Foundation

/// Speech can return punctuation on its own, inside a phrase, or at the start of a
/// replacement hypothesis. Keep the same boundaries in the panel, Raw and Clean.
enum DictationSpacing {
    static let closingMarks = "\"'”’)]}"

    /// Inspect the end of a whole token, so decimal points and domains are
    /// never mistaken for a sentence break while finding a correction.
    static func endsSentence(_ token: String) -> Bool {
        let word = token.dropLast(token.reversed().prefix { closingMarks.contains($0) }.count)
        guard let last = word.last, ".!?…".contains(last) else { return false }
        return !["a.m.", "p.m.", "e.g.", "i.e.", "dr.", "mr.", "mrs.", "ms.", "prof.", "vs."].contains(word.lowercased())
    }

    static func isDotPrefixedWord(_ text: some StringProtocol) -> Bool {
        guard text.first == ".", let second = text.dropFirst().first else { return false }
        return second.isLetter || second == "_"
    }

    static func isLiteralToken(_ token: some StringProtocol) -> Bool {
        token.contains("/") || token.contains("@") || token.contains("_") || token.hasPrefix("#")
            || isDotPrefixedWord(token)
    }

    static func needsSpace(between left: String, and right: some StringProtocol) -> Bool {
        guard let last = left.last, let first = right.first,
              !last.isWhitespace, !first.isWhitespace else { return false }
        if "([{“‘$€£¥".contains(last) { return false }
        if first == "." {
            if right.dropFirst().first?.isNumber == true { return !last.isNumber }
            return isDotPrefixedWord(right)
        }
        if ",;:!?…،؛؟%)]}”’»".contains(first) { return false }
        if last == "-" && left.dropLast().last?.isLetter == true && first.isLetter { return false }
        if first == "'" && isContraction(right.dropFirst()) { return false }
        if first == "\"" || first == "'" {
            // Apostrophes in earlier contractions are not opening quotes.
            if let following = right.dropFirst().first, following.isLetter || following.isNumber { return true }
            return !left.contains(first)
        }
        if last == "\"" || last == "'" {
            guard let preceding = left.dropLast().last else { return false }
            return !preceding.isWhitespace && !"([{".contains(preceding)
        }
        return true
    }

    private static func isContraction(_ suffix: some StringProtocol) -> Bool {
        ["s", "d", "m", "t", "re", "ll", "ve"].contains(suffix.prefix(while: \.isLetter).lowercased())
    }

    static func join(_ left: String, _ right: String) -> String {
        left + (needsSpace(between: left, and: right) ? " " : "") + right
    }

    /// Normalize only horizontal gaps. An explicit line or paragraph break is content.
    static func normalize(_ text: String) -> String {
        var output = ""
        var pendingSpace = false
        var inAddress = false
        for index in text.indices {
            let char = text[index]
            if char.isWhitespace && !char.isNewline {
                pendingSpace = true
                continue
            }
            if pendingSpace {
                if needsSpace(between: output, and: text[index...]) {
                    output.append(" ")
                    inAddress = false
                }
                pendingSpace = false
            }
            if !inAddress, char.isLetter, let last = output.last, ",;:!?،؛؟".contains(last) {
                output.append(" ")
            }
            if char == "/" || char == "@" { inAddress = true }
            if char.isNewline { inAddress = false }
            output.append(char)
        }
        return output
    }
}
