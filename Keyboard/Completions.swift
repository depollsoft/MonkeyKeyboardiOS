import UIKit

/// Maps lowercase ASCII letters and digits to their visual key centers on the active layout,
/// optional Space bar frames, plus a layout-independent QWERTY fallback for spatial typo scoring.
struct KeyboardKeyMap: Equatable, Sendable {
    let pitch: CGFloat
    let rowHeight: CGFloat
    let centers: [Character: [CGPoint]]
    let spaceFrames: [CGRect]

    init(pitch: CGFloat, rowHeight: CGFloat, keys: [(Character, CGPoint)], spaceFrames: [CGRect] = []) {
        self.pitch = max(1, pitch)
        self.rowHeight = max(1, rowHeight)
        var map = [Character: [CGPoint]]()
        for (char, center) in keys {
            map[char, default: []].append(center)
        }
        self.centers = map
        self.spaceFrames = spaceFrames
    }

    func normalizedDistanceSquared(from point: CGPoint, to character: Character) -> Double? {
        guard let locations = centers[character], !locations.isEmpty else { return nil }
        var best = Double.infinity
        for center in locations {
            let dx = Double(point.x - center.x) / Double(pitch)
            let dy = Double(point.y - center.y) / Double(rowHeight)
            best = min(best, dx * dx + dy * dy)
        }
        return best
    }

    func normalizedDistanceSquaredToSpace(from point: CGPoint) -> Double? {
        guard !spaceFrames.isEmpty else { return nil }
        var best = Double.infinity
        for rect in spaceFrames {
            let clampedX = min(max(point.x, rect.minX), rect.maxX)
            let dx = Double(point.x - clampedX) / Double(pitch)
            let dy = Double(point.y - rect.midY) / Double(rowHeight)
            best = min(best, dx * dx + dy * dy)
        }
        return best
    }

    private static let qwertyCoordinates: [Character: (x: Double, y: Double)] = {
        let rows: [(String, Double)] = [
            ("1234567890", 0.0),
            ("qwertyuiop", 0.0),
            ("asdfghjkl", 0.5),
            ("zxcvbnm", 1.5)
        ]
        var coords = [Character: (Double, Double)]()
        for (rowIndex, (chars, offset)) in rows.enumerated() {
            for (colIndex, char) in chars.enumerated() {
                coords[char] = (Double(colIndex) + offset, Double(rowIndex))
            }
        }
        return coords
    }()

    static func qwertyDistanceSquared(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        guard let pa = qwertyCoordinates[a], let pb = qwertyCoordinates[b] else { return 9.0 }
        let dx = pa.x - pb.x
        let dy = pa.y - pb.y
        return dx * dx + dy * dy
    }
}

/// Live cursor snapshot for ranking suggestions and revalidating a tap.
struct WordContext: Equatable {
    let prefix: String
    let previous: String
    let surrounding: SurroundingContext
    let atEnd: Bool
    let canCorrect: Bool
    let shift: TypingState.Shift
    let language: KeyboardLanguage
    let history: [String]
    let timeSuggestions: [String]

    // Use the local pair only for a validated time or duration. An amount
    // like "tickets start at $7" needs the surrounding sentence.
    var predictionHistory: [String] {
        timeSuggestions.isEmpty ? history : Array(history.suffix(2))
    }
    // Shared only by snapshots connected by this keyboard's own taps.
    var completionRunID: UUID?

    struct PhraseCorrection: Equatable {
        let original: String
        let replacement: String
    }
    var phraseCorrection: PhraseCorrection?

    init?(before: String?, after: String?, selected: Bool, shift: TypingState.Shift,
          language: KeyboardLanguage = .english) {
        guard !selected, after?.first.map(Self.tokenCharacter) != true else { return nil }
        let fullBefore = before ?? ""
        let text = fullBefore.suffix(80)
        let rawFragment = String(text.reversed().prefix(while: Self.tokenCharacter).reversed())
        let fragment = String(rawFragment.drop(while: { $0 == "'" || $0 == "’" }))
        guard fragment.count < 36 else { return nil }
        let digits = fragment.filter(\.isNumber).count
        if digits > 0 {
            let letters = fragment.filter(\.isLetter).count
            guard digits == 1, letters >= 1 else { return nil }
        }
        let leading = text.dropLast(fragment.count)
        // Never change a URL, identifier, address or a suffix inside a word.
        let boundary = leading.reversed().drop(while: { "([{\"“'‘’«„¿¡".contains($0) }).first
        if let last = boundary, !last.isWhitespace { return nil }
        prefix = fragment
        previous = language.lowercased(String(leading.reversed().drop(while: { $0 == " " })
            .prefix(while: Self.wordCharacter).reversed()))
        let beforePrefix = String(fullBefore.dropLast(fragment.count))
        surrounding = SurroundingContext.extract(before: beforePrefix, after: after, language: language)
        history = EnglishPredictor.history(in: beforePrefix, language: language)
        timeSuggestions = EnglishPredictor.timeSuggestions(in: beforePrefix, history: history, language: language)
        atEnd = after?.isEmpty != false
        canCorrect = atEnd || after?.first?.isWhitespace == true
        self.shift = shift
        self.language = language
    }

    private static func wordCharacter(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" }
    private static func tokenCharacter(_ c: Character) -> Bool { wordCharacter(c) || (c.isASCII && c.isNumber) }

    func styled(_ value: String) -> String {
        guard language.hasCase else { return value }
        if shift == .locked || (prefix.count > 1 && language.uppercased(prefix) == prefix && prefix != language.lowercased(prefix)) {
            return language.uppercased(value)
        }
        if let space = value.firstIndex(of: " ") {
            let first = String(value[..<space])
            return styledSingleWord(first) + value[space...]
        }
        return styledSingleWord(value)
    }

    private func styledSingleWord(_ value: String) -> String {
        if value.dropFirst().contains(where: \.isUppercase) {
            return value
        }
        if prefix.first?.isUppercase == true || (prefix.isEmpty && shift == .once) {
            return language.capitalizedFirst(value)
        }
        return value
    }

    func edit(for completion: String) -> (deletions: Int, text: String) {
        if let phraseCorrection, completion == phraseCorrection.replacement {
            return (phraseCorrection.original.count, completion + " ")
        }
        let exactPrefix = completion.hasPrefix(prefix)
        let insertion = exactPrefix ? String(completion.dropFirst(prefix.count)) : completion
        return (exactPrefix ? 0 : prefix.count, insertion + (atEnd ? " " : ""))
    }
}

@MainActor
final class Completions {
    let userDictionary: UserDictionary
    let phraseLearning: PhraseLearning?
    let injectedContextModel: ContextLanguageModel?
    var contextModel: ContextLanguageModel { injectedContextModel ?? .shared }
    private var cachedChecker: UITextChecker?
    var checker: UITextChecker {
        if let cachedChecker { return cachedChecker }
        let created = UITextChecker()
        cachedChecker = created
        return created
    }

    func releaseMemory() {
        cachedChecker = nil
    }

    init(userDictionary: UserDictionary = .shared, contextModel: ContextLanguageModel? = nil,
         phraseLearning: PhraseLearning? = nil) {
        self.userDictionary = userDictionary
        self.phraseLearning = phraseLearning
        self.injectedContextModel = contextModel
    }
    private let following = [
        "i": ["am", "have", "will"], "i'm": ["going", "not", "in"], "can": ["you", "we", "I"],
        "thank": ["you", "everyone", "them"], "let": ["me", "us", "it"], "see": ["you", "the", "if"],
        "on": ["the", "my", "a"], "in": ["the", "a", "my"], "how": ["are", "do", "about"],
        "we": ["can", "are", "should"], "you": ["can", "are", "have"], "to": ["the", "be", "do"],
        "good": ["morning", "night", "luck"], "at": ["the", "home", "work"], "what": ["is", "do", "a"],
        "have": ["a", "to", "been"], "are": ["you", "we", "the"], "let's": ["meet", "go", "do"]
    ]
    // These are valid words. Offer both spellings and require context to change one.
    private static let suggestedContractionsMap = [
        "ill": "I'll", "id": "I'd", "lets": "let's", "its": "it's",
        "well": "we'll", "were": "we're", "wed": "we'd"
    ]
    private var suggestedContractions: [String: String] { Self.suggestedContractionsMap }

    private static let substitutionsMap = [
        "te": "the", "teh": "the", "thsi": "this", "adn": "and", "alot": "a lot",
        "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't",
        "wont": "won't", "isnt": "isn't", "arent": "aren't", "doesnt": "doesn't",
        "didnt": "didn't", "youre": "you're", "youd": "you'd", "youll": "you'll", "youve": "you've",
        "theyre": "they're", "theyd": "they'd", "theyll": "they'll", "theyve": "they've",
        "weve": "we've", "hes": "he's", "shes": "she's", "thats": "that's", "thatll": "that'll",
        "theres": "there's", "whats": "what's", "heres": "here's", "whos": "who's", "hows": "how's",
        "itll": "it'll", "aint": "ain't", "wheres": "where's", "whens": "when's",
        "wouldve": "would've", "couldve": "could've", "shouldve": "should've",
        "mightve": "might've", "mustve": "must've", "neednt": "needn't",
        "therell": "there'll", "whatll": "what'll", "wholl": "who'll", "yall": "y'all",
        "wouldnt": "wouldn't", "couldnt": "couldn't", "shouldnt": "shouldn't", "mustnt": "mustn't",
        "wasnt": "wasn't", "werent": "weren't", "hasnt": "hasn't", "havent": "haven't", "hadnt": "hadn't"
    ]
    private var substitutions: [String: String] { Self.substitutionsMap }

    private static let contractionForms = (Array(substitutionsMap.values) + suggestedContractionsMap.values)
        .filter { $0.contains("'") }.sorted()

    // Index only prefixes which have already crossed an omitted apostrophe
    // ("theyr" in "they're"). Ordinary stems like "they" still compete normally.
    private static let contractionPrefixes: [String: String] = {
        var result = [String: String]()
        for display in contractionForms {
            guard let mark = display.firstIndex(of: "'") else { continue }
            let bare = display.lowercased().replacingOccurrences(of: "'", with: "")
            let firstLength = display.distance(from: display.startIndex, to: mark) + 1
            for length in firstLength..<bare.count {
                result[String(bare.prefix(length))] = display
            }
        }
        return result
    }()

    private static func isExcludedPhrase(_ value: String) -> Bool {
        value.split(separator: " ").contains { SwipeLexicon.isExcludedCompletion(String($0)) }
    }

    /// Revalidates whether a previously offered single-word or two-word completion still matches
    /// an extended typed prefix during suggestion-bar debounce, including split-part substitutions,
    /// apostrophe normalization, and bottom-row space separators.
    static func matchesTypedPrefix(_ completion: String, typed: String, extending previous: String? = nil,
                                   tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                   language: KeyboardLanguage = .english) -> Bool {
        if language != .english {
            let foldedCompletion = language.alphabet.fold(completion)
            let foldedTyped = language.alphabet.fold(typed)
            if foldedCompletion.hasPrefix(foldedTyped) { return true }
            if let sub = language.substitutions[foldedTyped],
               language.alphabet.fold(sub) == foldedCompletion { return true }
        }
        let lowerCompletion = SwipeLexicon.lexicalKey(completion.replacingOccurrences(of: "’", with: "'"))
        let lowerTyped = typed.replacingOccurrences(of: "’", with: "'").lowercased()
        // Only the proposed spelling may supply missing apostrophes. Consume
        // every apostrophe the person actually typed at its original position.
        func matches(_ word: String, _ input: String, whole: Bool = false) -> Bool {
            var remaining = word[...]
            for letter in input {
                if letter != "'" { remaining = remaining.drop(while: { $0 == "'" }) }
                guard remaining.first == letter else { return false }
                remaining = remaining.dropFirst()
            }
            return !whole || remaining.isEmpty
        }
        if matches(lowerCompletion, lowerTyped) { return true }
        guard let spaceIndex = lowerCompletion.firstIndex(of: " ") else {
            // Only keep an existing typo-tolerant match alive. A stale exact
            // match must not acquire permission to replace a new spelling.
            let strippedCompletion = lowerCompletion.replacingOccurrences(of: "'", with: "")
            guard let previous, previous.count < lowerTyped.count,
                  lowerTyped.allSatisfy({ $0.isASCII && $0.isLetter }),
                  lowerTyped.hasPrefix(previous.lowercased()) else { return false }
            if prefixTypoCost(previous.lowercased(), strippedCompletion) != nil,
               prefixTypoCost(lowerTyped, strippedCompletion, revalidating: true) != nil {
                return true
            }
            // Only the original prefix can contain a touch-based repair.
            // Every letter added since it was offered must match exactly.
            guard let tapPoints, let keyMap, tapPoints.count == lowerTyped.count,
                  strippedCompletion.dropFirst(previous.count).hasPrefix(lowerTyped.dropFirst(previous.count)) else {
                return false
            }
            let earlier = Array(tapPoints.prefix(previous.count))
            let paths = nearbyPrefixes(previous.lowercased(), taps: earlier, map: keyMap)
            return paths.contains { strippedCompletion.hasPrefix($0.word) }
        }
        let first = String(lowerCompletion[..<spaceIndex])
        let second = String(lowerCompletion[lowerCompletion.index(after: spaceIndex)...])

        func firstPartMatches(_ rawLeft: String) -> Bool {
            if matches(first, rawLeft, whole: true) { return true }
            if let sub = substitutionsMap[rawLeft], sub.lowercased() == first { return true }
            if let contr = suggestedContractionsMap[rawLeft], contr.lowercased() == first { return true }
            return false
        }

        func secondPartMatches(_ rawRight: String) -> Bool {
            if matches(second, rawRight) { return true }
            if let sub = substitutionsMap[rawRight], sub.lowercased() == second { return true }
            if let contr = suggestedContractionsMap[rawRight], contr.lowercased() == second { return true }
            return false
        }

        let chars = Array(lowerTyped)
        let n = chars.count
        guard n >= 2 else { return false }

        // Mode 1: Bottom-row separator between first word and second-word prefix.
        if n >= 3 {
            for sepIdx in 1..<(n - 1) where "zxcvbnm".contains(chars[sepIdx]) {
                let rawLeft = String(chars[..<sepIdx])
                let rawRight = String(chars[(sepIdx + 1)...])
                if firstPartMatches(rawLeft) && secondPartMatches(rawRight) { return true }
            }
        }
        // Mode 2: Omitted space between first word and second-word prefix.
        for splitIdx in 1..<n {
            let rawLeft = String(chars[..<splitIdx])
            let rawRight = String(chars[splitIdx...])
            if firstPartMatches(rawLeft) && secondPartMatches(rawRight) { return true }
        }
        return false
    }

    // Keep common short developer terms and chat abbreviations literal when pressing Space.
    private static let protectedTerms: Set<String> = [
        "git", "vim", "cpu", "gpu", "api", "cli", "ssh", "sql", "url", "pdf", "png", "jpg",
        "svg", "xml", "css", "dom", "npm", "pip", "zsh", "tar", "zip", "ios", "mac", "app",
        "dev", "sdk", "tls", "dns", "tcp", "udp", "vpn", "ram", "rom", "ssd", "usb", "led",
        "rgb", "csv", "tsv", "yml", "env", "uid", "pid", "tty", "pty", "pwd", "cwd", "dir",
        "tmp", "var", "opt", "bin", "lib", "src", "doc", "log", "err", "ack", "eof", "nan",
        "nil", "int", "str", "vec", "ptr", "ref", "mut", "pub", "def", "idk", "imo", "tbh",
        "fyi", "brb", "afk", "wip", "ngl", "pto", "sus", "irl", "pls", "plz", "thx",
        "gif", "ppl", "nvm", "omw", "tmr", "rly", "btw", "lol", "omg", "lmk", "hmu", "smh"
    ]

    private static let digitNeighbors: [Character: [Character]] = [
        "1": ["q"], "2": ["w", "q"], "3": ["e", "w"], "4": ["r", "e"], "5": ["t", "r"],
        "6": ["y", "t"], "7": ["u", "y"], "8": ["i", "u"], "9": ["o", "i"], "0": ["p", "o"]
    ]

    // Normalized QWERTY key centers matching KeyboardLayout's row stagger.
    private static let keyPositions: [UInt8: (x: Double, y: Double)] = {
        let rows: [(y: Double, offset: Double, chars: String)] = [
            (0, 0.5, "qwertyuiop"),
            (1, 1.0, "asdfghjkl"),
            (2, 2.0, "zxcvbnm")
        ]
        var map = [UInt8: (x: Double, y: Double)]()
        for row in rows {
            for (i, byte) in row.chars.utf8.enumerated() {
                map[byte] = (row.offset + Double(i), row.y)
            }
        }
        return map
    }()

    private static let adjacentKeys: [UInt8: [UInt8]] = {
        var map = [UInt8: [UInt8]]()
        for (a, posA) in keyPositions {
            var neighbors = [UInt8]()
            for (b, posB) in keyPositions where a != b {
                if hypot(posA.x - posB.x, posA.y - posB.y) <= 1.45 {
                    neighbors.append(b)
                }
            }
            map[a] = neighbors
        }
        return map
    }()

    private static func keyDistance(_ a: UInt8, _ b: UInt8) -> Double {
        guard let pa = keyPositions[a], let pb = keyPositions[b] else { return 5.0 }
        return hypot(pa.x - pb.x, pa.y - pb.y)
    }

    func correction(for context: WordContext) -> String? {
        correction(for: context, tapPoints: nil, keyMap: nil)
    }

    /// One evaluation of one cursor snapshot. Space and the visible
    /// suggestions share the same decision, including the relatively
    /// expensive iOS dictionary lookup. Never retained between requests.
    @MainActor
    private final class Request {
        let engine: Completions
        let context: WordContext
        let lower: String
        lazy var prediction = Completions.prediction(for: context, model: engine.contextModel)
        lazy var guesses = engine.checkedGuesses(for: lower)
        // The rare end of the swipe list has fragments such as "iw", so
        // short spellings also need the system dictionary's approval.
        lazy var isValidWord = SwipeLexicon.shared.commonWords[lower] != nil || guesses == nil
            || (lower.count > 3 && SwipeLexicon.shared.containsSpelling(lower))
        lazy var prefixRepairs: [(word: String, cost: Double)] = {
            SwipeLexicon.shared.typoCompletions(for: lower, limit: 96) {
                Completions.prefixTypoCost(lower, $0)
            }
        }()
        var singleEditMatches: [SpellingMatch]?
        var manualChoices = [String]()
        // The best guess if a finger slipped, and the better one if the word was misspelled.
        var slippedWord: String?
        var misspelledWord: String?
        var tapMatches: [TapMatch]?
        // Share the bounded two-edit search across the correction and
        // the strip. Only a much narrower subset qualifies for Space.
        lazy var twoSlipMatches: [(word: String, score: Double, cost: Double)] = {
            guard (5...18).contains(lower.count), let prediction else { return [] }
            let lexicon = SwipeLexicon.shared
            let bytes = Array(lower.utf8)
            var result = [(word: String, score: Double, cost: Double)]()
            lexicon.forEachSimilarSpelling(to: lower) { word in
                guard let cost = Completions.twoSlipCost(bytes, word) else { return }
                let fit = self.engine.contextModel.contextualFit(for: word, in: self.context.surrounding)
                let language = prediction.languageScore(word, rank: lexicon.commonWords[word], fit: fit)
                result.append((word, language - 1.8 * cost, cost))
            }
            return result.sorted { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
        }()

        init(_ engine: Completions, _ context: WordContext) {
            self.engine = engine
            self.context = context
            self.lower = context.prefix.lowercased()
        }
    }

    private nonisolated static func prediction(for context: WordContext, model: ContextLanguageModel)
        -> EnglishPredictor.Prediction? {
        let surrounding = context.surrounding
        let lexicon = SwipeLexicon.shared(for: context.language)
        guard model.isLoaded, surrounding.next1 == nil, !surrounding.beforeClauseBreak,
              let predictor = lexicon.predictor else { return nil }
        // The phrase model skips foreign-script names. Earlier words still
        // provide a useful history to the sentence model.
        if context.history.count <= 1,
           surrounding.previous1 == nil || !context.history.contains(where: predictor.recognizes) {
            guard context.prefix.count >= 3,
                  lexicon.commonWords[context.language.lowercased(context.prefix)] == nil else { return nil }
            return predictor.unconditioned
        }
        if context.prefix.count < 3, context.history.count <= 2,
           let second = surrounding.previous2, !predictor.recognizes(second) { return nil }
        return predictor.predict(history: context.predictionHistory)
    }

    func correction(for context: WordContext, tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        if context.language != .english {
            return multilingualCorrection(for: context, tapPoints: tapPoints, keyMap: keyMap)
        }
        return correction(for: Request(self, context), tapPoints: tapPoints, keyMap: keyMap)
    }

    private func correction(for request: Request, tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let context = request.context
        let word = context.prefix
        guard context.canCorrect else { return nil }
        if word == "i" { return "I" }
        if word.contains("'") || word.contains("’") {
            guard !userDictionary.contains(word) else { return nil }
            if let capitalized = capitalizationFix(for: word) {
                let styled = context.styled(capitalized)
                return styled == word ? nil : styled
            }
            guard (5...28).contains(word.count),
                  word.dropFirst().allSatisfy({ $0.isLowercase || $0 == "'" || $0 == "’" }) else { return nil }
            let normalized = word.replacingOccurrences(of: "’", with: "'").lowercased()
            let ranks = SwipeLexicon.shared.commonWords
            guard ranks[normalized] == nil else { return nil }
            if let fix = Self.correctContractionEnding(normalized) {
                return context.styled(fix)
            }
            let activeTaps = tapPoints?.count == word.count ? tapPoints : nil
            if let split = bestBigramSplit(for: normalized, ranks: ranks,
                                           tapPoints: activeTaps, keyMap: keyMap,
                                           surrounding: context.surrounding) {
                let styled = context.styled(split)
                return styled == word ? nil : styled
            }
            return nil
        }
        guard (2...28).contains(word.count),
              word.dropFirst().allSatisfy({ $0.isLowercase || ($0.isASCII && $0.isNumber) }) else { return nil }
        let lower = request.lower
        if userDictionary.contains(lower) { return nil }
        let activeTaps = tapPoints?.count == lower.count ? tapPoints : nil
        if word.contains(where: \.isNumber) {
            guard word.count <= 24, word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            if let recovered = recoverAccidentalDigit(lower, tapPoints: activeTaps, keyMap: keyMap,
                                                      surrounding: context.surrounding) {
                let styled = context.styled(recovered)
                return styled == word ? nil : styled
            }
            return nil
        }
        guard word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        if lower.count == 2, let neighbor = shortWordFix(for: request, tapPoints: activeTaps, keyMap: keyMap) {
            return context.styled(neighbor)
        }
        if let replacement = substitutions[lower] ?? contractionFix(for: lower, in: context) {
            let styled = context.styled(replacement)
            return styled == word ? nil : styled
        }
        if Self.contractionPrefixes[lower] != nil || Self.openingPronoun(lower, in: context.surrounding) != nil {
            return nil
        }
        if let capitalized = capitalizationFix(for: word, request: request) {
            if let alternative = nameAlternative(for: request) {
                request.manualChoices = [alternative, capitalized]
                return nil
            }
            let styled = context.styled(capitalized)
            return styled == word ? nil : styled
        }
        guard !Self.protectedTerms.contains(lower) else { return nil }
        let ranks = SwipeLexicon.shared.commonWords
        if ranks[lower] != nil {
            if let contextualFix = contextualRealWordFix(for: context, lower: lower, ranks: ranks,
                                                         tapPoints: activeTaps, keyMap: keyMap) {
                let styled = context.styled(contextualFix)
                return styled == word ? nil : styled
            }
            guard word == lower else { return nil }
            return tapFix(for: request, tapPoints: activeTaps, keyMap: keyMap).map(context.styled)
        }
        if lower.count == 2 {
            guard word == lower else { return nil }
            return tapFix(for: request, tapPoints: activeTaps, keyMap: keyMap).map(context.styled)
        }
        guard lower.count > 3 || word == lower || context.surrounding.atSentenceStart else { return nil }
        let edited = bestSpellingFix(for: request, ranks: ranks, tapPoints: activeTaps, keyMap: keyMap)
        // Taps near another key are direct evidence of a slip. They don't have to beat a guess about
        // spelling, and they settle it if they agree with the best guess at a slip. An everyday
        // misspelling such as "peice" is more than a guess.
        let isGuess = request.misspelledWord != nil && KeyboardLanguage.english.everydayMisspellings[lower] == nil
        let slip = isGuess ? request.slippedWord : edited
        var nearby = tapFix(for: request, over: slip, tapPoints: activeTaps, keyMap: keyMap)
        if nearby == nil, isGuess, let slip,
           let tapped = tapFix(for: request, tapPoints: activeTaps, keyMap: keyMap), tapped.lowercased() == slip.lowercased() {
            nearby = tapped
        }
        guard let best = nearby ?? edited else { return nil }
        // Don't trade an uncommon spelling such as a name for another
        // uncommon one on weak evidence. Preserve a supported -ing ending.
        if nearby == nil, best != request.misspelledWord, lower.count >= 4, !best.contains(" "), (ranks[best.lowercased()] ?? .max) >= 1_500,
           !userDictionary.contains(best), SwipeLexicon.shared.containsSpelling(lower),
           contextModel.contextualFit(for: best, in: context.surrounding) < 4,
           !(best == lower + "g" && (request.prediction?.endingBonus(for: best) ?? 0) > 0) {
            request.manualChoices = [best]
            return nil
        }
        // Outside a sentence opening a capital is deliberate. An
        // unfamiliar name such as Aldo should never become "Also" on
        // Space. Still offer the spelling so "Jhon" can be fixed by tap.
        if word != lower, !context.surrounding.atSentenceStart, !userDictionary.contains(best) {
            request.manualChoices = [best]
            return nil
        }
        let styled = context.styled(best)
        return styled == word ? nil : styled
    }

    // A two-letter spelling needs two independent signals. First
    // restrict the vocabulary to neighbors of the actual touch, then
    // ask whether the preceding sentence supports a unique match.
    private func shortWordFix(for request: Request, tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let context = request.context
        let typed = request.lower
        let surrounding = context.surrounding
        guard let tapPoints, let keyMap, tapPoints.count == 2, context.atEnd,
              typed.count == 2, context.prefix == typed, !Self.protectedTerms.contains(typed),
              typed.allSatisfy({ $0.isASCII && $0.isLetter }),
              surrounding.previous1 != nil, !surrounding.afterClauseBreak,
              !surrounding.recentWords.contains(typed), !userDictionary.contains(typed) else { return nil }
        let ranks = SwipeLexicon.shared.commonWords
        guard ranks[typed] == nil else { return nil }
        var match: String?
        for path in Self.neighbors(of: typed, taps: tapPoints, map: keyMap, edits: 1...1) {
            let word = path.word
            guard path.cost <= 0.36, let rank = ranks[word], rank < 150,
                  let prediction = request.prediction else { continue }
            let fit = contextModel.contextualFit(for: word, in: surrounding)
            let score = prediction.languageScore(word, rank: rank, fit: fit)
            guard fit >= 4 && score >= -5 else { continue }
            if let fixed = substitutions[typed] {
                // A missing apostrophe in "im" and a tap intended
                // for N can produce identical letters.
                let literal = fixed.lowercased()
                let other = prediction.languageScore(literal, rank: ranks[literal],
                    fit: contextModel.contextualFit(for: literal, in: surrounding))
                guard fixed.contains("'"), score >= other + 4,
                      let evidence = prediction.logProbabilities(for: word),
                      evidence.context >= log(0.2) else { continue }
            }
            guard match == nil else { return nil }
            match = word
        }
        guard let match else { return nil }
        if substitutions[typed] != nil { return match }
        let range = NSRange(typed.startIndex..., in: typed)
        guard checker.rangeOfMisspelledWord(in: typed, range: range, startingAt: 0, wrap: false,
                                             language: "en_US").location != NSNotFound else { return nil }
        return match
    }

    // Once an apostrophe has been typed, only fix an adjacent-key slip in
    // an unambiguous ending. Never interpret a possessive or plural as a typo.
    private static func correctContractionEnding(_ word: String) -> String? {
        guard let apostrophe = word.firstIndex(of: "'"),
              word.distance(from: apostrophe, to: word.endIndex) == 2,
              let last = word.last, last.isLetter, !"sdmt".contains(last) else { return nil }
        let stem = word[...apostrophe]
        let candidates = contractionForms.filter {
            $0.lowercased().hasPrefix(stem) && $0.count == word.count
        }
        guard candidates.count == 1, let fixed = candidates.first, let expected = fixed.last,
              KeyboardKeyMap.qwertyDistanceSquared(last, expected) <= 2.1 else { return nil }
        return fixed
    }

    // A contraction can have the same letters as a real word. A clause opening
    // supplies evidence for "let's" even before the user has typed the next word.
    // In a subject + verb position ("Alex lets", "this app lets"), keep the verb.
    private static let invitationLeads: Set<String> = [
        "ok", "okay", "hey", "hi", "yes", "yeah", "sure", "great", "alright",
        "so", "then", "now", "please", "maybe", "anyway", "and", "but", "cool", "well"
    ]

    // These forms can be ordinary nouns or one edit away from a real
    // word. Only offer the pronoun at the start of a clause, and never
    // turn a partial word such as "hel" into a contraction prefix.
    private static let openingPronouns = [
        "hell": "he'll", "shell": "she'll", "hed": "he'd", "shed": "she'd", "itd": "it'd"
    ]

    private static func openingPronoun(_ lower: String, in context: SurroundingContext) -> String? {
        guard context.atSentenceStart || context.afterClauseBreak else { return nil }
        return openingPronouns[lower]
    }

    private static let futureVerbs: Set<String> = [
        "be", "see", "get", "take", "call", "send", "text", "try", "let", "do", "go", "check"
    ]
    private static let preferenceVerbs: Set<String> = ["like", "love", "rather", "appreciate", "prefer"]

    // Wait for the next word when a literal reading is plausible.
    // "Were you", "Well done" and "Its own" stay as typed.
    private static let openingContractions: [String: Set<String>] = [
        "ill": futureVerbs, "hell": ["be", "see", "call", "text", "let"],
        "shell": ["be", "see", "call", "text", "let"],
        "id": preferenceVerbs, "hed": preferenceVerbs, "shed": preferenceVerbs,
        "itd": ["be", "make", "take", "help", "cost"],
        "its": ["a", "an", "the", "not", "been", "going", "raining", "snowing", "just", "too", "so"],
        "well": ["be", "see", "have", "need", "get", "meet", "find", "figure"],
        "were": ["going", "almost", "ready", "trying", "getting", "looking", "working", "leaving"],
        "wed": ["like", "love", "rather", "better"]
    ]

    // "I think its" alone could introduce either "its owner" or "it's
    // a ...". Revisit the spelling only with a clear following word.
    private static func permitsDeferredContraction(_ word: String, in context: SurroundingContext) -> Bool {
        if context.atSentenceStart || context.afterClauseBreak { return true }
        guard word == "its", let lead = context.previous1 else { return false }
        return ["think", "thought", "believe", "know", "if", "whether", "because", "sure"].contains(lead)
    }

    // What can follow "I'd" or "she'll". A noun after "id" or "shell" leaves them alone.
    private static let verbsAfterContraction: Set<String> = [
        "accept", "add", "admit", "agree", "appreciate", "argue", "ask", "assume", "be", "become", "believe",
        "bet", "bring", "build", "buy", "call", "choose", "come", "consider", "cook", "do", "drink", "drive",
        "eat", "email", "enjoy", "expect", "feel", "figure", "find", "finish", "fix", "follow", "forget", "get",
        "give", "go", "grab", "guess", "handle", "happen", "hate", "have", "hear", "help", "hold", "hope",
        "imagine", "invite", "join", "keep", "know", "learn", "leave", "let", "like", "live", "look", "lose",
        "love", "make", "meet", "miss", "move", "need", "offer", "open", "pay", "pick", "play", "post", "prefer",
        "put", "read", "recommend", "remember", "reply", "respond", "run", "save", "say", "see", "sell", "send",
        "set", "share", "show", "sleep", "speak", "spend", "start", "stay", "stick", "stop", "suggest",
        "suppose", "take", "talk", "teach", "tell", "text", "think", "try", "turn", "understand", "use", "visit",
        "wait", "walk", "want", "watch", "wear", "win", "work", "worry", "write",
        "absolutely", "actually", "also", "always", "certainly", "definitely", "even", "ever", "gladly",
        "happily", "honestly", "just", "maybe", "never", "only", "probably", "rather", "really", "still",
        "totally"
    ]

    /// Finishing the next word can settle a spelling that was ambiguous on its own. "Id" is a word,
    /// but not in "but id go". Compares both readings of the sentence so far.
    private func nextWordSettles(_ word: String, as contraction: String, in prior: WordContext, next: String) -> Bool {
        guard prior.prefix == word || prior.surrounding.atSentenceStart || prior.surrounding.afterClauseBreak,
              contextModel.isLoaded, let predictor = SwipeLexicon.shared.predictor else { return false }
        let start = predictor.predict(history: prior.history)
        guard let contracted = start.logProbabilities(for: contraction)?.context else { return false }
        // "Hed" and "itd" aren't words, so the model has no literal reading to compare.
        let place = start.logProbabilities(for: word).map { contracted - $0.context } ?? 9
        guard word == "its" || word == "were" else {
            // A message can open with "well". It takes a conjunction before it to suggest "we'll".
            return place >= (word == "well" ? 1 : 0) && (Self.verbsAfterContraction.contains(next)
                || contraction.hasSuffix("'d") && ["already", "been", "better"].contains(next))
        }
        func probability(after token: String) -> Double? {
            predictor.predict(history: prior.history + [token]).logProbabilities(for: next)?.context
        }
        guard let long = probability(after: contraction), let short = probability(after: word), long - short >= -1 else {
            return false
        }
        if word == "its" {
            return place >= 0 && contextModel.contextualFit(for: contraction, in: prior.surrounding)
                - contextModel.contextualFit(for: word, in: prior.surrounding) >= 3.4
        }
        // "Were you …" is a question, and the subject of "and were" can be several words back.
        return place >= (prior.history.isEmpty ? 0.4 : 2) && !Self.subjectsAfterWere.contains(next)
    }

    private static let subjectsAfterWere: Set<String> = [
        "you", "they", "we", "he", "she", "it", "i", "there", "the", "those", "these", "any", "your", "my",
        "his", "her", "their", "our", "people", "some"
    ]

    /// Finishing a word can settle the one before it: "id go" is "I'd go" and "se que" is "sé que".
    /// The replacement also corrects the current word unless `isFinal`, as in "its definately".
    func precedingFix(before: String, current: WordContext, isFinal: Bool = false,
                      tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil) -> WordContext.PhraseCorrection? {
        let language = current.language
        guard current.atEnd, let previous = current.surrounding.previous1, previous != "lets",
              isUnsettled(previous, language: language), !current.prefix.isEmpty,
              !userDictionary.contains(previous, language: language),
              !userDictionary.contains(current.prefix, language: language) else { return nil }
        let left = before.dropLast(current.prefix.count)
        guard left.last == " " else { return nil }
        let word = isFinal ? current.prefix : correction(for: current, tapPoints: tapPoints, keyMap: keyMap) ?? current.prefix
        let next = language.lowercased(word).prefix { $0 != " " }
        guard let prior = WordContext(before: String(left.dropLast()), after: " " + word,
                                      selected: false, shift: .off, language: language),
              language.lowercased(prior.prefix) == previous,
              prior.prefix.dropFirst() == previous.dropFirst(),
              let fixed = settled(previous, in: prior, next: String(next)) else { return nil }
        return WordContext.PhraseCorrection(original: prior.prefix + " " + current.prefix,
                                            replacement: prior.styled(fixed) + " " + word)
    }

    /// Whether the word could be missing an apostrophe or an accent, depending on what follows.
    private func isUnsettled(_ word: String, language: KeyboardLanguage) -> Bool {
        if language == .english { return suggestedContractions[word] != nil || Self.openingPronouns[word] != nil }
        let lexicon = SwipeLexicon.shared(for: language)
        return OneLetterAccent.of(language)?.plain == word || language.ambiguousDiacriticPairs[word] != nil
            || lexicon.foldedSpellings[word] != nil || lexicon.apostropheSpellings[word] != nil
    }

    private func settled(_ word: String, in prior: WordContext, next: String) -> String? {
        guard prior.language == .english else { return accentSettled(byNext: next, for: word, in: prior) }
        guard !prior.surrounding.recentWords.contains(word),
              let contraction = suggestedContractions[word] ?? Self.openingPronouns[word] else { return nil }
        if Self.openingContractions[word]?.contains(next) == true,
           Self.permitsDeferredContraction(word, in: prior.surrounding),
           let fixed = contractionFix(for: word, in: prior) { return fixed }
        return nextWordSettles(word, as: contraction.lowercased(), in: prior, next: next) ? contraction : nil
    }

    private func contractionFix(for lower: String, in context: WordContext) -> String? {
        let surrounding = context.surrounding
        guard let contraction = suggestedContractions[lower] ?? Self.openingPronoun(lower, in: surrounding) else {
            return nil
        }
        let opening = surrounding.atSentenceStart || surrounding.afterClauseBreak
        guard context.prefix == lower || opening else { return nil }
        if lower == "lets" {
            // An earlier verb doesn't veto an invitation in a fresh sentence.
            if !context.atEnd && surrounding.recentWords.contains(lower) { return nil }
            if let next = surrounding.next1, ["me", "him", "her", "us", "them", "you", "the"].contains(next) {
                return nil
            }
            if opening { return contraction }
            // A whole preamble such as "okay then" can introduce a
            // request. Matching a suffix would also change "this sure lets".
            // A comma does not erase a subject in a coordinated clause
            // ("the app syncs, and now lets you export").
            let lead = context.history.filter { $0 != "<comma>" }
            if lead == ["all", "right"] || lead == ["of", "course"] { return contraction }
            guard (1...2).contains(lead.count), lead.allSatisfy(Self.invitationLeads.contains)
            else { return nil }
            return contraction
        }
        guard !surrounding.recentWords.contains(lower) else { return nil }
        if Self.permitsDeferredContraction(lower, in: surrounding) {
            if let next = surrounding.next1, Self.openingContractions[lower]?.contains(next) == true {
                return contraction
            }
            if Self.openingPronouns[lower] != nil || (lower == "its" && !opening) { return nil }
        }
        // A quantity modifying a possessive ("twice its size") can
        // otherwise be mistaken for the start of another sentence.
        if lower == "its", !opening, let previous = surrounding.previous1,
           ["twice", "half", "double", "times"].contains(previous) { return nil }
        guard contextModel.isLoaded, surrounding.hasNeighborWords else { return nil }
        let literalFit = contextModel.contextualFit(for: lower, in: surrounding)
        let contractionFit = contextModel.contextualFit(for: contraction, in: surrounding)
        guard contractionFit >= 4.0, literalFit < 1.8, contractionFit - literalFit >= 3.2 else { return nil }
        return contraction
    }

    /// Resolve uncommon adjacent-key real-word slips (e.g. "feels lime" -> "like") when surrounding
    /// words overwhelmingly favor a neighbor. Never alters standalone words, proper nouns, or saved terms.
    private func contextualRealWordFix(for context: WordContext, lower: String, ranks: [String: Int],
                                       tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let surrounding = context.surrounding
        guard contextModel.isLoaded, surrounding.hasNeighborWords,
              !Self.protectedTerms.contains(lower), !userDictionary.contains(lower) else { return nil }
        let word = context.prefix
        // Preserve mid-sentence capitalized proper nouns (e.g. "Lime", "Well") and words already used nearby.
        if word != lower && !surrounding.atSentenceStart { return nil }
        if surrounding.recentWords.contains(lower) { return nil }

        // Don't replace short valid words ("Dolphins fan" → "Dolphins can")
        // or rely on a frequent sentence starter alone ("sane people").
        guard surrounding.previous1 != nil, suggestedContractions[lower] == nil, lower.count >= 4,
              let typedRank = ranks[lower], typedRank >= 1_500,
              (!surrounding.afterClauseBreak || surrounding.next1 != nil) else { return nil }
        let typedFit = contextModel.contextualFit(for: lower, in: surrounding)
        guard typedFit <= 0.6 else { return nil }

        let bytes = Array(lower.utf8)
        let chars = Array(lower)
        guard bytes.count == chars.count else { return nil }
        let activeTaps = tapPoints?.count == chars.count ? tapPoints : nil

        var bestCandidate: (word: String, score: Double)?
        for i in 0..<bytes.count {
            var candidateBytes = bytes
            let typedChar = chars[i]
            let typedTapD2: Double? = activeTaps.flatMap { taps in
                keyMap?.normalizedDistanceSquared(from: taps[i], to: typedChar)
            }
            for letter in UInt8(97)...122 where letter != bytes[i] {
                let replacement = Character(UnicodeScalar(letter))
                let d2: Double
                let tapAmbiguous: Bool
                if let activeTaps, let keyMap,
                   let tapD2 = keyMap.normalizedDistanceSquared(from: activeTaps[i], to: replacement) {
                    d2 = tapD2
                    tapAmbiguous = typedTapD2.map { tapD2 - $0 <= 0.55 } ?? false
                } else {
                    d2 = KeyboardKeyMap.qwertyDistanceSquared(typedChar, replacement)
                    tapAmbiguous = false
                }
                guard d2 <= 2.1 else { continue }
                candidateBytes[i] = letter
                let candidate = String(decoding: candidateBytes, as: UTF8.self)
                guard let candRank = ranks[candidate], candRank < 450,
                      !SwipeLexicon.isExcludedCompletion(candidate) else { continue }
                let candFit = contextModel.contextualFit(for: candidate, in: surrounding)
                // Require overwhelming contextual evidence when the typed key was tapped unambiguously
                // (or without touch coordinates), so plausible rare phrases like "sane people" stay intact.
                let minFit: Double
                if activeTaps != nil {
                    minFit = tapAmbiguous ? 7.5 : 9.5
                } else {
                    minFit = 8.5
                }
                guard candFit >= minFit, (candFit - typedFit) >= (minFit - 0.5) else { continue }
                let composite = candFit - 0.6 * d2 - 0.15 * log(Double(candRank + 10))
                if bestCandidate == nil || composite > bestCandidate!.score {
                    bestCandidate = (candidate, composite)
                }
            }
        }
        guard let winner = bestCandidate?.word else { return nil }
        return dictionaryCapitalization(for: winner) ?? winner
    }

    /// Returns the canonical capitalized form of a word when it differs from the input
    /// (e.g. "i" -> "I", "i'm" -> "I'm", "monday" -> "Monday", "iphone" -> "iPhone").
    func capitalizationFix(for word: String) -> String? {
        capitalizationFix(for: word, request: nil)
    }

    private func capitalizationFix(for word: String, request: Request?) -> String? {
        guard !word.isEmpty, word.count <= 24 else { return nil }
        if word == "i" { return "I" }
        if let splitIndex = word.firstIndex(where: { $0 == "'" || $0 == "’" }) {
            let base = String(word[..<splitIndex])
            let suffix = String(word[splitIndex...])
            guard !suffix.dropFirst().contains(where: { $0 == "'" || $0 == "’" }) else { return nil }
            if base == "i" {
                let tail = String(suffix.dropFirst())
                if ["m", "ll", "d", "ve"].contains(tail) {
                    return "I" + suffix
                }
                return nil
            }
            if suffix == "'s" || suffix == "’s", let fixedBase = capitalizationFix(for: base) {
                return fixedBase + suffix
            }
            return nil
        }
        guard word.count >= 2,
              word.allSatisfy({ $0.isASCII && $0.isLetter }),
              word.dropFirst().allSatisfy(\.isLowercase) else { return nil }
        let lower = word.lowercased()
        if let canonical = SwipeLexicon.canonicalCompletions[lower] {
            return canonical == word ? nil : canonical
        }
        guard word == lower else { return nil }
        return dictionaryCapitalization(for: lower, request: request)
    }

    /// Returns the canonical capitalized form for an already-lowercase word (used for swipe and spelling output).
    func capitalizedForm(for word: String) -> String {
        guard !word.isEmpty else { return word }
        if let fixed = capitalizationFix(for: word) { return fixed }
        return word
    }

    // nil means that the system accepts the spelling. An empty list
    // indicates a misspelling for which it has no guesses.
    private func checkedGuesses(for lower: String) -> [String]? {
        let range = NSRange(location: 0, length: lower.utf16.count)
        guard checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0,
                                            wrap: false, language: "en_US").location != NSNotFound else { return nil }
        guard lower.count <= 24 else { return [] }
        return checker.guesses(forWordRange: range, in: lower, language: "en_US") ?? []
    }

    // A proper-name guess should not hide a much more plausible word.
    // Show both when uncertain, without rewriting the name or spelling.
    private func nameAlternative(for request: Request) -> String? {
        let word = request.lower
        let surrounding = request.context.surrounding
        guard (3...6).contains(word.count), request.context.prefix == word,
              SwipeLexicon.canonicalCompletions[word] == nil, !surrounding.recentWords.contains(word),
              surrounding.previous1 != nil, let prediction = request.prediction else { return nil }
        let ranks = SwipeLexicon.shared.commonWords
        let literal = prediction.languageScore(word, rank: ranks[word],
            fit: contextModel.contextualFit(for: word, in: surrounding))
        for alternative in prediction.mostLikely(limit: 20) {
            // A person's name is natural in slots occupied by a pronoun.
            guard !["him", "her", "them", "us", "me", "you"].contains(alternative),
                  let cost = Self.typoCost(word, alternative), cost <= 1.15 else { continue }
            let fit = contextModel.contextualFit(for: alternative, in: surrounding)
            let score = prediction.languageScore(alternative, rank: ranks[alternative], fit: fit)
            if fit >= 6, score >= -4, score >= literal + 4 { return SwipeLexicon.displayWord(alternative) }
        }
        return nil
    }

    private func dictionaryCapitalization(for lower: String, request: Request? = nil) -> String? {
        if let canonical = SwipeLexicon.canonicalCompletions[lower] { return canonical }
        guard lower.count >= 3, !Self.protectedTerms.contains(lower),
              lower.allSatisfy({ $0.isASCII && $0.isLowercase }) else { return nil }
        let checked: [String]?
        if let request { checked = request.guesses }
        else { checked = checkedGuesses(for: lower) }
        guard let guesses = checked else { return nil }
        // The system dictionary has "Occassion" and "Wonderfull" as names.
        guard KeyboardLanguage.english.everydayMisspellings[lower] == nil else { return nil }
        let sounds = SpellingSounds.of(.english)
        if lower.count >= 8, let first = guesses.first, SwipeLexicon.shared.commonWords[first] != nil,
           sounds.cost(sounds.letters(lower), sounds.letters(first), limit: SpellingSounds.doubledLetterCost) != nil { return nil }
        let candidateWindow = lower.count >= 4 ? guesses.prefix(4) : guesses.prefix(1)
        return candidateWindow.first { guess in
            guess != lower && guess.lowercased() == lower && guess.first?.isUppercase == true
                && guess.allSatisfy({ $0.isASCII && $0.isLetter })
                && guess.uppercased() != guess
        }
    }

    /// Returns true when the keyboard considers the literal typed token misspelled
    /// (either it has a spelling/substitution fix or iOS flags it as misspelled and it isn't
    /// in the common lexicon, protected developer terms, or the user's dictionary).
    func isAssumedMisspelled(for context: WordContext,
                             tapPoints: [CGPoint]? = nil,
                             keyMap: KeyboardKeyMap? = nil) -> Bool {
        let word = context.prefix
        guard UserDictionary.normalize(word) != nil else { return false }
        let lower = word.replacingOccurrences(of: "’", with: "'").lowercased()
        if userDictionary.contains(lower) { return false }
        // Keeping a real word once ("lets", "its") must not disable its contraction everywhere.
        if suggestedContractions[lower] != nil || Self.openingPronoun(lower, in: context.surrounding) != nil {
            return false
        }
        if correction(for: context, tapPoints: tapPoints, keyMap: keyMap) != nil { return true }
        if substitutions[lower] != nil { return true }
        if SwipeLexicon.shared.commonWords[lower] != nil || Self.protectedTerms.contains(lower) {
            return false
        }
        let range = NSRange(location: 0, length: word.utf16.count)
        if checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                         wrap: false, language: "en_US").location != NSNotFound {
            return true
        }
        // UITextChecker ignores mixed-case and all-caps tokens (e.g. "MonkeySSH"); check lowercase
        // so unknown custom terms are still learned when explicitly selected.
        if word.dropFirst().contains(where: \.isUppercase) {
            let lowerRange = NSRange(location: 0, length: lower.utf16.count)
            return checker.rangeOfMisspelledWord(in: lower, range: lowerRange, startingAt: 0,
                                                 wrap: false, language: "en_US").location != NSNotFound
        }
        return false
    }

    /// Scores single-typo candidates and joined/space-miskeyed bigrams from UITextChecker,
    /// the local frequency lexicon, and the on-device context model using touch distances and word frequency.
    private func bestSpellingFix(for request: Request, ranks: [String: Int],
                                 tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let lower = request.lower
        let surrounding = request.context.surrounding
        request.slippedWord = spellingCandidate(for: request, ranks: ranks, tapPoints: tapPoints, keyMap: keyMap)
        request.misspelledWord = misspelledWord(for: request, over: request.slippedWord)
        guard let best = request.misspelledWord ?? request.slippedWord else { return nil }
        // "you shou…" is probably still being typed. Don't advertise a weak
        // correction to "shout" over a much more likely continuation "should".
        if surrounding.hasNeighborWords, !userDictionary.contains(best),
           let next = contextModel.prefixPredictions(for: lower, in: surrounding, limit: 1).first,
           next.fit >= 5, next.fit > contextModel.contextualFit(for: best, in: surrounding) + 3 {
            return nil
        }
        return best
    }

    private func spellingCandidate(for request: Request, ranks: [String: Int],
                                   tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let lower = request.lower
        let surrounding = request.context.surrounding
        guard lower.count > 2, ranks[lower] == nil, !Self.protectedTerms.contains(lower),
              !userDictionary.contains(lower), let guesses = request.guesses else { return nil }
        let likely = guesses.prefix(8).filter {
            $0.allSatisfy({ $0.isASCII && $0.isLetter }) && Self.isSingleTypo(lower, $0.lowercased())
        }
        let userMatches = (4...24).contains(lower.count)
            ? Self.scoredUserCandidates(for: lower, userWords: userDictionary.words,
                                        tapPoints: tapPoints, keyMap: keyMap) : []
        // Keep personal spellings on their own frequency scale. Use the
        // learned odds only for ambiguous forward typing with a real history.
        let hasHistory = surrounding.previous1 != nil || (request.context.history.last == "<num>"
            && request.context.history.count > 1)
        let learned = userMatches.isEmpty && hasHistory ? request.prediction : nil
        var singleRanked = lower.count <= 24
            ? Self.scoredCandidates(for: lower, ranks: ranks, checkerGuesses: likely,
                                    tapPoints: tapPoints, keyMap: keyMap,
                                    surrounding: surrounding, contextModel: contextModel, prediction: learned)
            : []
        if learned != nil { request.singleEditMatches = singleRanked }
        if !userMatches.isEmpty {
            singleRanked.append(contentsOf: userMatches.map {
                SpellingMatch(word: $0.word, score: $0.score, likelihood: -$0.score, margin: 0)
            })
            singleRanked.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                return (ranks[lhs.word.lowercased()] ?? 250, lhs.word) < (ranks[rhs.word.lowercased()] ?? 250, rhs.word)
            }
        }
        func resolvedWordCasing(_ candidate: String) -> String {
            if let saved = userDictionary.canonicalWord(for: candidate) { return saved }
            if candidate == "i" { return "I" }
            if candidate.hasPrefix("i'") { return "I" + candidate.dropFirst() }
            if let canonical = SwipeLexicon.canonicalCompletions[candidate] { return canonical }
            // A checker can suggest both "glad" and "Glad". Prefer the
            // lowercase spelling when the dictionary offers both.
            if likely.contains(candidate) { return candidate }
            if let matched = likely.first(where: {
                $0.lowercased() == candidate && $0.first?.isUppercase == true && $0.uppercased() != $0
            }) {
                return matched
            }
            return dictionaryCapitalization(for: candidate) ?? candidate
        }
        func resolvedCasing(_ candidate: String) -> String {
            if let space = candidate.firstIndex(of: " ") {
                let first = String(candidate[..<space])
                let second = String(candidate[candidate.index(after: space)...])
                return "\(resolvedWordCasing(first)) \(resolvedWordCasing(second))"
            }
            return resolvedWordCasing(candidate)
        }
        // A near tie, or a rare system-only word such as "writ" over
        // unfinished "writing", can be offered without committing it.
        // Keep an independently strong two-word split eligible.
        let confident = singleRanked.first.flatMap { top -> SpellingMatch? in
            let unsupported = ranks[top.word] == nil && !top.word.contains("'")
            if userMatches.isEmpty, unsupported || (learned != nil && top.likelihood < -4),
               let alternative = request.twoSlipMatches.first {
                // A plausible two-edit word can be stronger evidence than
                // an unsupported checker guess, e.g. "defintly" could mean
                // "definitely" even if "defiantly" takes only one edit.
                let threshold = learned == nil ? -9.5 : top.likelihood + (unsupported ? -0.5 : 3.5)
                if alternative.score >= threshold { return nil }
            }
            guard let learned else { return top }
            if lower.count <= 4, unsupported { return nil }
            if singleRanked.count > 1, top.likelihood - singleRanked[1].likelihood < top.margin { return nil }
            // A mistyped prefix can explain a likely unfinished word
            // better than a complete but unrelated spelling.
            if (4...12).contains(lower.count), top.likelihood < -6 {
                if lower.dropLast() == top.word, top.word.last != lower.last {
                    // An unlikely stray final key may instead be the start
                    // of a longer word ("at the airp" → "airport").
                    for match in SwipeLexicon.shared.completions(forPrefix: lower, limit: 4)
                        where match.word.count >= lower.count + 2 {
                        let word = SwipeLexicon.lexicalKey(match.word)
                        let fit = contextModel.contextualFit(for: word, in: surrounding)
                        if learned.languageScore(word, rank: ranks[word], fit: fit) > top.likelihood + 2.5 {
                            return nil
                        }
                    }
                }
                for completion in request.prefixRepairs {
                    let word = SwipeLexicon.lexicalKey(completion.word)
                    // A swap can complete a word and still be a prefix of
                    // another word ("ltae" → "late" or "later").
                    let swapped = completion.cost <= 0.30
                    let sameStem = word.hasPrefix(top.word)
                    let ending = learned.endingBonus(for: word)
                    if swapped, sameStem, top.word.count >= lower.count, ending < 0.5 { continue }
                    let fit = contextModel.contextualFit(for: word, in: surrounding)
                    let score = learned.languageScore(word, rank: ranks[word], fit: fit) + ending
                    // Avoid deleting a letter from a likely continuation
                    // ("adrd" in "send me the address" → "add").
                    if swapped, sameStem, score > top.likelihood { return nil }
                    if score > top.likelihood + (swapped ? 2.5 : 4.0), score > -6 { return nil }
                }
            }
            return top
        }
        if lower.count == 3 {
            guard let top = confident, let rank = ranks[top.word] else { return nil }
            if learned != nil {
                // A sole candidate does not imply a good match for an
                // unfamiliar acronym. Require positive evidence to expand it.
                if top.word.count > 3, top.likelihood < -6,
                   contextModel.contextualFit(for: top.word, in: surrounding) < 5 { return nil }
                return rank < 4_000 && top.score < 2.60 ? resolvedCasing(top.word) : nil
            }
            guard top.score < 2.35 else { return nil }
            // A close contextual match can rescue a less common short word
            // ("a football afn"), but never promote a rare guess in isolation.
            let supported = surrounding.hasNeighborWords &&
                contextModel.contextualFit(for: top.word, in: surrounding) >= 7
            guard rank < 1_500 || (supported && rank < 4_000) else { return nil }
            // Require separation from runner-up on 3-letter typos even when tap points are present,
            // so ambiguous transpositions like "hwo" (how/who) are not silently forced unless taps or context disambiguate.
            if singleRanked.count > 1, singleRanked[1].score - top.score < (supported ? 0.22 : 0.34) { return nil }
            return resolvedCasing(top.word)
        }
        // Reject weak near-ties between spellings without vetoing an
        // independently strong two-word split such as "to the".
        let singleTop = confident.flatMap { top -> (word: String, score: Double)? in
            guard top.score < 3.25 else { return nil }
            if learned == nil, top.score >= 1.5, singleRanked.count > 1, singleRanked[1].score - top.score < 0.16,
               !userDictionary.contains(top.word) { return nil }
            return (top.word, top.score)
        }
        // Preserve strong single-word spelling fixes (e.g. "befor" -> "before", "intoo" -> "into")
        // rather than letting differently calibrated two-word splits override them.
        if let singleTop {
            // A dropped final G can look like a missed space before "in".
            // Prefer "I am jumping", but still allow "please jump in".
            let ending = learned?.endingBonus(for: singleTop.word) ?? 0
            if singleTop.score < Self.strongSingleWordThreshold
                || (ending > 0 && singleTop.word == lower + "g") {
                return resolvedCasing(singleTop.word)
            }
        }
        let bigramTop = scoredBigramSplits(for: lower, ranks: ranks,
                                           tapPoints: tapPoints, keyMap: keyMap,
                                           surrounding: surrounding)
            .first
            .flatMap { $0.score < Self.bigramAutoCorrectThreshold ? $0 : nil }
        if let singleTop {
            if let bigramTop,
               bigramTop.score < Self.strongBigramOverrideThreshold,
               bigramTop.score + 0.60 < singleTop.score {
                return resolvedCasing(bigramTop.word)
            }
            return resolvedCasing(singleTop.word)
        }
        if bigramTop == nil, singleRanked.isEmpty,
           let nearby = touchRepair(for: request, tapPoints: tapPoints, keyMap: keyMap) {
            return resolvedCasing(nearby)
        }
        guard let bigramTop else { return nil }
        if learned != nil, confident == nil, !singleRanked.isEmpty,
           let space = bigramTop.word.firstIndex(of: " ") {
            let first = String(bigramTop.word[..<space])
            let second = String(bigramTop.word[bigramTop.word.index(after: space)...])
            if contextModel.bigramGain(first, second) < 7 { return nil }
        }
        return resolvedCasing(bigramTop.word)
    }

    /// The word someone meant if they didn't know how to spell it, rather than missing a key.
    private func misspelledWord(for request: Request, over slip: String?) -> String? {
        let typed = request.lower
        let lexicon = SwipeLexicon.shared
        guard typed.allSatisfy({ $0.isASCII && $0.isLetter }),
              lexicon.commonWords[typed] == nil, !Self.protectedTerms.contains(typed), !userDictionary.contains(typed),
              !request.context.surrounding.recentWords.contains(typed) else { return nil }
        // "Throwin" is how some people write "throwing".
        if let slip, slip.contains(where: { !$0.isLowercase }) || userDictionary.contains(slip)
            || typed.hasSuffix("in") && slip == typed + "g" { return nil }
        if let word = KeyboardLanguage.english.everydayMisspellings[typed] { return word }
        guard (5...24).contains(typed.count), let guesses = request.guesses,
              let prediction = request.prediction ?? lexicon.predictor?.unconditioned,
              let best = misspelling(of: typed, guesses: guesses, slip: slip, language: .english,
                                     surrounding: request.context.surrounding, prediction: prediction,
                                     model: contextModel) else { return nil }
        func isSpelled(_ word: String, in language: String) -> Bool {
            checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: word.utf16.count), startingAt: 0,
                                          wrap: false, language: language).location == NSNotFound
        }
        // "Colour" and "theatre" are spelled correctly. The American dictionary disagrees.
        if UITextChecker.availableLanguages.contains("en_GB"), isSpelled(typed, in: "en_GB") { return nil }
        // Leave a name such as "rodgers" alone, but not "occassion", which the dictionary also has as one.
        if best.cost > SpellingSounds.doubledLetterCost,
           isSpelled(typed.prefix(1).uppercased() + typed.dropFirst(), in: "en_US") { return nil }
        return dictionaryCapitalization(for: best.word) ?? best.word
    }

    private static let strongSingleWordThreshold = 2.55
    private static let strongBigramOverrideThreshold = 1.85
    private static let bigramAutoCorrectThreshold = 2.85

    private static let spaceAdjacentBaseCosts: [Character: Double] = [
        "b": 0.62, "v": 0.62, "n": 0.62, "c": 0.78, "m": 1.05
    ]

    private func bestBigramSplit(for lower: String, ranks: [String: Int],
                                 tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?,
                                 surrounding: SurroundingContext) -> String? {
        let range = NSRange(location: 0, length: lower.utf16.count)
        guard checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0,
                                            wrap: false, language: "en_US").location != NSNotFound else {
            return nil
        }
        guard let top = scoredBigramSplits(for: lower, ranks: ranks, tapPoints: tapPoints,
                                           keyMap: keyMap, surrounding: surrounding).first,
              top.score < Self.bigramAutoCorrectThreshold else { return nil }
        return resolveBigramDisplayCasing(top.word)
    }

    private func resolveBigramDisplayCasing(_ phrase: String) -> String {
        guard let space = phrase.firstIndex(of: " ") else { return phrase }
        let first = String(phrase[..<space])
        let second = String(phrase[phrase.index(after: space)...])
        func resolvePart(_ part: String) -> String {
            if let saved = userDictionary.canonicalWord(for: part) { return saved }
            if part == "i" { return "I" }
            if part.hasPrefix("i'") { return "I" + part.dropFirst() }
            if let canonical = SwipeLexicon.canonicalCompletions[part] { return canonical }
            return dictionaryCapitalization(for: part) ?? part
        }
        return "\(resolvePart(first)) \(resolvePart(second))"
    }

    private func resolveSplitPart(_ raw: String, ranks: [String: Int]) -> [(display: String, key: String, rank: Int)] {
        guard !raw.isEmpty else { return [] }
        if raw == "i" { return [("I", "i", 3)] }
        if raw == "a" { return [("a", "a", 5)] }
        var results = [(display: String, key: String, rank: Int)]()
        if let sub = substitutions[raw], !sub.contains(" ") {
            let key = sub.lowercased()
            results.append((sub, key, ranks[key] ?? 250))
            return results
        }
        if let rank = ranks[raw] {
            let display = raw.hasPrefix("i'")
                ? "I" + raw.dropFirst()
                : (SwipeLexicon.canonicalCompletions[raw] ?? raw)
            results.append((display, raw, rank))
        }
        if let contraction = suggestedContractions[raw] {
            let key = contraction.lowercased()
            results.append((contraction, key, ranks[key] ?? 250))
        }
        return results
    }

    private func spaceSeparatorCost(for separator: Character, at index: Int,
                                    tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> (cost: Double, confirmedNearSpace: Bool)? {
        guard "zxcvbnm".contains(separator) else { return nil }
        if let tapPoints, let keyMap, index < tapPoints.count,
           let spaceD2 = keyMap.normalizedDistanceSquaredToSpace(from: tapPoints[index]) {
            guard spaceD2 <= 1.75 else { return nil }
            let typedD2 = keyMap.normalizedDistanceSquared(from: tapPoints[index], to: separator) ?? 0
            var cost = max(0.32, 0.56 + 0.35 * (spaceD2 - typedD2 - 0.80))
            if separator == "m" && spaceD2 > 1.15 {
                cost += 0.20
            }
            return (cost, spaceD2 < 0.75)
        }
        guard let base = Self.spaceAdjacentBaseCosts[separator] else { return nil }
        return (base, false)
    }

    /// Scores two-word splits of a misspelled token caused by hitting a space-adjacent letter
    /// (e.g. "sobmuch" -> "so much") or omitting Space (e.g. "somuch" -> "so much").
    private func scoredBigramSplits(for lower: String, ranks: [String: Int],
                                    tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?,
                                    surrounding: SurroundingContext) -> [(word: String, score: Double)] {
        let chars = Array(lower)
        let n = chars.count
        guard (4...28).contains(n),
              chars.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { return [] }
        let activeTaps = tapPoints?.count == n ? tapPoints : nil
        let useContext = contextModel.isLoaded
        var bestByPhrase = [String: Double]()

        func record(display1: String, key1: String, rank1: Int,
                    display2: String, key2: String, rank2: Int,
                    sepCost: Double, bigramGain: Double) {
            let freq1 = 0.16 * log(Double(rank1 + 10))
            let freq2 = 0.16 * log(Double(rank2 + 10))
            let bigramBonus = bigramGain > 0 ? 0.95 * tanh(bigramGain / 11.0) : 0
            let bridgeBonus: Double
            if useContext && (surrounding.hasNeighborWords || surrounding.atSentenceStart) {
                let bridge = contextModel.bigramBridgeFit(first: key1, second: key2, in: surrounding)
                bridgeBonus = bridge >= 0 ? 0.65 * tanh(bridge / 14.0) : max(-0.15, 0.08 * bridge)
            } else {
                bridgeBonus = 0
            }
            let total = sepCost + freq1 + freq2 - bigramBonus - bridgeBonus
            let phrase = "\(display1) \(display2)"
            if let existing = bestByPhrase[phrase], existing <= total { return }
            bestByPhrase[phrase] = total
        }

        // Mode 1: Space-adjacent letter hit instead of Space (e.g. "sobmuch" -> "so much").
        for sepIdx in 1..<(n - 1) {
            let sep = chars[sepIdx]
            guard sep.isLetter,
                  let sepInfo = spaceSeparatorCost(for: sep, at: sepIdx, tapPoints: activeTaps, keyMap: keyMap) else {
                continue
            }
            let left = String(chars[..<sepIdx])
            let right = String(chars[(sepIdx + 1)...])
            let leftParts = resolveSplitPart(left, ranks: ranks)
            guard !leftParts.isEmpty else { continue }
            let rightParts = resolveSplitPart(right, ranks: ranks)
            guard !rightParts.isEmpty else { continue }

            for p1 in leftParts {
                for p2 in rightParts {
                    let gain = useContext ? contextModel.bigramGain(p1.key, p2.key) : 0
                    let hasOneLetter = left.count == 1 || right.count == 1
                    if hasOneLetter {
                        guard gain >= 5.5 else { continue }
                        if n == 4 {
                            let safeSep = sep == "b" || sep == "v" || sepInfo.confirmedNearSpace
                            guard safeSep && gain >= 7.5 else { continue }
                        }
                    } else if gain == 0 {
                        let canonicalPair = (SwipeLexicon.canonicalCompletions[right] != nil && p1.rank < 1_000)
                            || (SwipeLexicon.canonicalCompletions[left] != nil && p2.rank < 1_000)
                        guard (p1.rank < 2_500 && p2.rank < 2_500) || canonicalPair else { continue }
                        if sep == "m" && !sepInfo.confirmedNearSpace {
                            guard p1.rank < 500 && p2.rank < 500 else { continue }
                        }
                    } else {
                        guard p1.rank < 8_000 && p2.rank < 8_000 else { continue }
                    }
                    record(display1: p1.display, key1: p1.key, rank1: p1.rank,
                           display2: p2.display, key2: p2.key, rank2: p2.rank,
                           sepCost: sepInfo.cost, bigramGain: gain)
                }
            }
        }

        // Mode 2: Omitted Space between two words (e.g. "somuch" -> "so much", "inthe" -> "in the").
        for splitIdx in 1..<n {
            let left = String(chars[..<splitIdx])
            let right = String(chars[splitIdx...])
            let hasOneLetter = left.count == 1 || right.count == 1
            if hasOneLetter && n == 4 { continue }
            let leftParts = resolveSplitPart(left, ranks: ranks)
            guard !leftParts.isEmpty else { continue }
            let rightParts = resolveSplitPart(right, ranks: ranks)
            guard !rightParts.isEmpty else { continue }

            for p1 in leftParts {
                for p2 in rightParts {
                    let gain = useContext ? contextModel.bigramGain(p1.key, p2.key) : 0
                    if hasOneLetter {
                        guard gain >= 7.5 else { continue }
                    } else if useContext {
                        guard gain >= 4.0, p1.rank < 6_000, p2.rank < 6_000 else { continue }
                    } else {
                        guard min(p1.rank, p2.rank) < 120 && max(p1.rank, p2.rank) < 400 else { continue }
                    }
                    record(display1: p1.display, key1: p1.key, rank1: p1.rank,
                           display2: p2.display, key2: p2.key, rank2: p2.rank,
                           sepCost: 0.74, bigramGain: gain)
                }
            }
        }

        return bestByPhrase
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value < rhs.value }
                return lhs.key < rhs.key
            }
            .map { ($0.key, $0.value) }
    }

    /// Completes partial joined or space-miskeyed bigrams (e.g. "sobmuc" -> "so much",
    /// "goodbmor" -> "good morning", "somuc" -> "so much", "lunchbtod" -> "lunch today").
    private func bigramCompletionSuggestions(for lower: String, ranks: [String: Int],
                                             tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?,
                                             surrounding: SurroundingContext, limit: Int = 2) -> [String] {
        let normalized = lower.replacingOccurrences(of: "’", with: "'")
        let chars = Array(normalized)
        let n = chars.count
        guard limit > 0, (3...26).contains(n),
              chars.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { return [] }
        let activeTaps = tapPoints?.count == n ? tapPoints : nil
        let lexicon = SwipeLexicon.shared
        let useContext = contextModel.isLoaded
        var scored = [String: Double]()

        func recordCompletion(display1: String, key1: String, rank1: Int,
                              display2: String, key2: String, rank2: Int,
                              sepCost: Double, gain: Double) {
            guard !SwipeLexicon.isExcludedCompletion(key1),
                  !SwipeLexicon.isExcludedCompletion(key2) else { return }
            let freq1 = 0.16 * log(Double(rank1 + 10))
            let freq2 = 0.16 * log(Double(rank2 + 10))
            let bigramBonus = gain > 0 ? 0.95 * tanh(gain / 11.0) : 0
            let bridgeBonus: Double
            if useContext && (surrounding.hasNeighborWords || surrounding.atSentenceStart) {
                let bridge = contextModel.bigramBridgeFit(first: key1, second: key2, in: surrounding)
                bridgeBonus = bridge >= 0 ? 0.55 * tanh(bridge / 14.0) : 0
            } else {
                bridgeBonus = 0
            }
            let total = sepCost + freq1 + freq2 - bigramBonus - bridgeBonus
            let phrase = "\(display1) \(display2)"
            if let existing = scored[phrase], existing <= total { return }
            scored[phrase] = total
        }

        // Mode 1: Space-adjacent separator followed by a partial second word (e.g. "sobmuc", "goodbm").
        for sepIdx in 1..<(n - 1) {
            let sep = chars[sepIdx]
            guard sep.isLetter,
                  let sepInfo = spaceSeparatorCost(for: sep, at: sepIdx, tapPoints: activeTaps, keyMap: keyMap) else {
                continue
            }
            if sep == "m" && !sepInfo.confirmedNearSpace { continue }
            let left = String(chars[..<sepIdx])
            let rightPrefix = String(chars[(sepIdx + 1)...])
            guard let firstRight = rightPrefix.first, firstRight.isASCII && firstRight.isLetter,
                  rightPrefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { continue }
            if left.count == 1 && rightPrefix.count < 2 { continue }
            let leftParts = resolveSplitPart(left, ranks: ranks)
            guard !leftParts.isEmpty else { continue }

            for p1 in leftParts {
                guard p1.rank < 2_500 else { continue }
                var foundInModel = false
                if useContext {
                    let minGain = rightPrefix.count == 1 ? 6.0 : 4.0
                    for match in contextModel.bigramCompletions(after: p1.key, prefix: rightPrefix,
                                                                in: surrounding, limit: 3) {
                        guard match.gain >= minGain else { continue }
                        let key2 = SwipeLexicon.lexicalKey(match.word)
                        let rank2 = ranks[key2] ?? 4_000
                        guard rank2 < 6_000 else { continue }
                        foundInModel = true
                        recordCompletion(display1: p1.display, key1: p1.key, rank1: p1.rank,
                                         display2: match.word, key2: key2, rank2: rank2,
                                         sepCost: sepInfo.cost, gain: match.gain)
                    }
                }
                if !foundInModel && left.count >= 2 && rightPrefix.count >= 2 {
                    for match in lexicon.completions(forPrefix: rightPrefix, limit: 2) where match.rank < 2_500 {
                        let key2 = SwipeLexicon.lexicalKey(match.word)
                        let gain = useContext ? contextModel.bigramGain(p1.key, key2) : 0
                        recordCompletion(display1: p1.display, key1: p1.key, rank1: p1.rank,
                                         display2: match.word, key2: key2, rank2: match.rank,
                                         sepCost: sepInfo.cost, gain: gain)
                    }
                }
            }
        }

        // Mode 2: Omitted Space followed by a second-word prefix (e.g. "somuc", "goodmor", "thanky").
        if n >= 4 && useContext {
            for splitIdx in 2..<(n) {
                let left = String(chars[..<splitIdx])
                let rightPrefix = String(chars[splitIdx...])
                guard let firstRight = rightPrefix.first, firstRight.isASCII && firstRight.isLetter,
                      rightPrefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { continue }
                if rightPrefix.count == 1 && left.count < 4 { continue }
                let leftParts = resolveSplitPart(left, ranks: ranks)
                guard !leftParts.isEmpty else { continue }

                let minGain = rightPrefix.count == 1 ? 8.0 : 5.5
                for p1 in leftParts {
                    guard p1.rank < 1_500 else { continue }
                    for match in contextModel.bigramCompletions(after: p1.key, prefix: rightPrefix,
                                                                in: surrounding, limit: 3) {
                        guard match.gain >= minGain else { continue }
                        let key2 = SwipeLexicon.lexicalKey(match.word)
                        let rank2 = ranks[key2] ?? 4_000
                        guard rank2 < 5_000 else { continue }
                        recordCompletion(display1: p1.display, key1: p1.key, rank1: p1.rank,
                                         display2: match.word, key2: key2, rank2: rank2,
                                         sepCost: 0.74, gain: match.gain)
                    }
                }
            }
        }

        return scored
            .filter { $0.value < 2.85 }
            .sorted { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value < rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(limit)
            .map { resolveBigramDisplayCasing($0.key) }
    }

    /// Recovers a word when a finger hits a number-row key instead of the top-row letter below it (e.g. "d9nt" -> "don't").
    private func recoverAccidentalDigit(_ lower: String, tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                        surrounding: SurroundingContext = .empty) -> String? {
        let chars = Array(lower)
        let digitIndices = chars.indices.filter { chars[$0].isNumber }
        guard digitIndices.count == 1, chars.count >= 3,
              let index = digitIndices.first,
              var letters = Self.digitNeighbors[chars[index]] else { return nil }
        if let tapPoints, let keyMap, index < tapPoints.count {
            let point = tapPoints[index]
            letters.sort { a, b in
                (keyMap.normalizedDistanceSquared(from: point, to: a) ?? 9)
                    < (keyMap.normalizedDistanceSquared(from: point, to: b) ?? 9)
            }
        }
        let isInterior = index > 0 && index < chars.count - 1
        let maxRank = isInterior ? 12_000 : 3000
        let ranks = SwipeLexicon.shared.commonWords
        let modelAvailable = surrounding.hasNeighborWords && contextModel.isLoaded
        var candidates = [(word: String, priority: Int, rank: Int, contextAdj: Double)]()
        for (priority, replacement) in letters.enumerated() {
            var candidate = chars
            candidate[index] = replacement
            let text = String(candidate)
            if let sub = substitutions[text] { return sub }
            let resolvedRank: Int?
            if let rank = ranks[text], rank < maxRank {
                resolvedRank = rank
            } else if isInterior, chars.count >= 4 {
                let range = NSRange(location: 0, length: text.utf16.count)
                resolvedRank = checker.rangeOfMisspelledWord(in: text, range: range, startingAt: 0,
                                                             wrap: false, language: "en_US").location == NSNotFound
                    ? 10_000 : nil
            } else {
                resolvedRank = nil
            }
            guard let resolvedRank else { continue }
            let contextAdj = modelAvailable
                ? contextModel.correctionCostAdjustment(for: text, in: surrounding)
                : 0
            candidates.append((text, priority, resolvedRank, contextAdj))
        }
        if !candidates.isEmpty {
            let firstAdj = candidates[0].contextAdj
            let hasContextSignal = modelAvailable && candidates.contains { abs($0.contextAdj - firstAdj) > 0.0001 }
            let direct: String
            if hasContextSignal {
                direct = candidates.min { lhs, rhs in
                    let ls = Double(lhs.priority) * 0.75 + 0.24 * log(Double(lhs.rank + 10)) + lhs.contextAdj
                    let rs = Double(rhs.priority) * 0.75 + 0.24 * log(Double(rhs.rank + 10)) + rhs.contextAdj
                    if abs(ls - rs) > 0.0001 { return ls < rs }
                    return (lhs.priority, lhs.rank) < (rhs.priority, rhs.rank)
                }!.word
            } else {
                direct = candidates.min { ($0.priority, $0.rank) < ($1.priority, $1.rank) }!.word
            }
            return dictionaryCapitalization(for: direct) ?? direct
        }
        // For longer words with an interior accidental digit plus one missed/swapped letter
        // (e.g. "frg8ving" -> "forgiving"), recover the spelling after mapping the digit.
        if isInterior, chars.count >= 5 {
            for replacement in letters {
                var candidate = chars
                candidate[index] = replacement
                let text = String(candidate)
                if let recovered = Self.recoverSpelling(text, ranks: ranks, tapPoints: tapPoints,
                                                        keyMap: keyMap, surrounding: surrounding,
                                                        contextModel: contextModel) {
                    return dictionaryCapitalization(for: recovered) ?? recovered
                }
                let range = NSRange(location: 0, length: text.utf16.count)
                if let guesses = checker.guesses(forWordRange: range, in: text, language: "en_US") {
                    let single = guesses.prefix(6).filter {
                        $0.allSatisfy(\.isLetter) && Self.isSingleTypo(text, $0.lowercased())
                    }
                    if let familiar = single.first(where: { ranks[$0.lowercased()] != nil }) {
                        return familiar
                    }
                }
            }
        }
        return nil
    }

    static func recoverSpelling(_ word: String, ranks: [String: Int],
                                tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                surrounding: SurroundingContext = .empty,
                                contextModel: ContextLanguageModel = .shared) -> String? {
        rankedCandidates(for: word, ranks: ranks, checkerGuesses: [], tapPoints: tapPoints,
                         keyMap: keyMap, surrounding: surrounding, contextModel: contextModel).first
    }

    /// Scores single-typo candidates from both UITextChecker and the local English word list
    /// using actual touch-point distances (or QWERTY key proximity) combined with word frequency and surrounding context.
    static func rankedCandidates(for word: String, ranks: [String: Int], checkerGuesses: [String],
                                 tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                 surrounding: SurroundingContext = .empty,
                                 contextModel: ContextLanguageModel = .shared) -> [String] {
        scoredCandidates(for: word, ranks: ranks, checkerGuesses: checkerGuesses,
                         tapPoints: tapPoints, keyMap: keyMap,
                         surrounding: surrounding, contextModel: contextModel).map(\.word)
    }

    private static func scoredUserCandidates(for word: String, userWords: [String],
                                             tapPoints: [CGPoint]? = nil,
                                             keyMap: KeyboardKeyMap? = nil) -> [(word: String, score: Double)] {
        guard word.count >= 4, !userWords.isEmpty else { return [] }
        let chars = Array(word)
        let activeTaps = tapPoints?.count == chars.count ? tapPoints : nil
        let frequencyCost = 0.24 * log(Double(250 + 10))
        var results = [(word: String, score: Double)]()
        for entry in userWords {
            guard entry.count >= 4, entry.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
            let candidate = entry.lowercased()
            guard candidate != word else { continue }
            let spatialCost: Double
            let candidateChars = Array(candidate)
            if candidateChars.count == chars.count, let activeTaps, let keyMap {
                let diffs = chars.indices.filter { chars[$0] != candidateChars[$0] }
                if diffs.count == 1, let idx = diffs.first,
                   let d2 = keyMap.normalizedDistanceSquared(from: activeTaps[idx], to: candidateChars[idx]),
                   let typedD2 = keyMap.normalizedDistanceSquared(from: activeTaps[idx], to: chars[idx]),
                   d2 <= 2.6 {
                    spatialCost = 1.1 * (min(d2, 3.2) - min(typedD2, 3.2))
                } else if let cost = typoCost(word, candidate) {
                    spatialCost = cost
                } else {
                    continue
                }
            } else if let cost = typoCost(word, candidate) {
                spatialCost = cost
            } else {
                continue
            }
            results.append((entry, spatialCost + frequencyCost))
        }
        return results
    }

    private struct SpellingMatch {
        let word: String
        // Lower is better for the spatial and phrase cost used by the
        // two-word split comparison. Likelihood ranks the single words.
        let score: Double
        let likelihood: Double
        let margin: Double
    }

    private static func scoredCandidates(for word: String, ranks: [String: Int], checkerGuesses: [String],
                                         tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil,
                                         surrounding: SurroundingContext = .empty,
                                         contextModel: ContextLanguageModel = .shared,
                                         prediction: EnglishPredictor.Prediction? = nil,
                                         alternatives: Bool = false) -> [SpellingMatch] {
        let bytes = Array(word.utf8)
        let chars = Array(word)
        guard chars.count >= (alternatives ? 2 : 3), bytes.count == chars.count,
              bytes.allSatisfy({ (97...122).contains($0) }),
              alternatives || ranks[word] == nil else { return [] }
        let activeTaps = tapPoints?.count == chars.count ? tapPoints : nil
        let useContext = surrounding.hasNeighborWords && contextModel.isLoaded
        let maxLexiconRank = word.count == 3 && prediction == nil ? (useContext ? 4_000 : 1_500) : 12_000
        let maxSubDistanceSquared = activeTaps != nil ? 2.6 : 2.25
        var scored = [String: SpellingMatch]()

        func frequencyCost(for value: String) -> Double {
            if let rank = ranks[value] {
                return 0.24 * log(Double(rank + 10))
            }
            return 2.50
        }

        func substitutionDistanceSquared(at index: Int, from typed: Character, to replacement: Character) -> Double {
            if let activeTaps, let keyMap, let d2 = keyMap.normalizedDistanceSquared(from: activeTaps[index], to: replacement) {
                return d2
            }
            return KeyboardKeyMap.qwertyDistanceSquared(typed, replacement)
        }

        func substitutionSpatialCost(at index: Int, to replacement: Character, rawDistanceSquared: Double) -> Double {
            let typed = chars[index]
            let clamped = min(rawDistanceSquared, 3.2)
            if let activeTaps, let keyMap,
               let typedD2 = keyMap.normalizedDistanceSquared(from: activeTaps[index], to: typed) {
                let cost = 1.1 * (clamped - min(typedD2, 3.2))
                // A finger can land squarely on a neighboring key. Keep
                // the advantage of an edge tap but bound the penalty for
                // direct neighbors within reach on this layout. Three
                // letters give less evidence for overriding a clear tap.
                if rawDistanceSquared <= maxSubDistanceSquared,
                   KeyboardKeyMap.qwertyDistanceSquared(typed, replacement) <= 1.3 {
                    return min(chars.count == 3 ? 1.35 : 1.0, cost)
                }
                return cost
            }
            let d = rawDistanceSquared.squareRoot()
            if d <= 1.45 { return 0.46 + 0.14 * d }
            if d <= 2.3 { return 1.30 }
            return 2.40
        }

        func record(_ value: String, spatialCost: Double, minimumFit: Double? = nil) {
            guard value != word, !SwipeLexicon.isExcludedCompletion(value) else { return }
            let fit = useContext ? contextModel.contextualFit(for: value, in: surrounding) : 0
            if prediction == nil, let minimumFit, fit < minimumFit { return }
            // A strong conditional probability already accounts for how
            // common the word is. Preserve the spatial cost of the actual taps.
            let confidence = min(1, max(0, fit) / 10)
            let frequency = frequencyCost(for: value) * (1 - 0.60 * confidence)
            let total = spatialCost + frequency + ContextLanguageModel.correctionCostAdjustment(fit: fit)
            if let existing = scored[value], existing.score <= total { return }
            guard let prediction else {
                scored[value] = SpellingMatch(word: value, score: total, likelihood: -total, margin: 0)
                return
            }
            let language = prediction.languageScore(value, rank: ranks[value], fit: fit)
            // Compare likely edits on a log scale. Repeated keys and swaps
            // are more diagnostic than arbitrary insertions or deletions.
            let edit: Double
            let margin: Double
            if value.utf8.count < bytes.count {
                let duplicate = spatialCost <= 0.46
                edit = duplicate ? 0.85 : -1.35 - 3 * max(0, spatialCost - 0.72)
                margin = duplicate ? 0.80 : 1.10
            } else if value.utf8.count > bytes.count {
                edit = value.hasPrefix(word) || value.hasSuffix(word) ? 0.45 : 1
                margin = 1.8
            } else if spatialCost == 0.30 {
                edit = 1.25
                margin = 1.10
            } else {
                // Retain physical distance for a real tap. With only text
                // available, heavily discount distant checker guesses.
                let distant = activeTaps == nil ? max(0, spatialCost - 0.75) : 0
                edit = 2.6 * (0.62 - spatialCost) - 5 * distant
                margin = 1.8
            }
            let unsupported = ranks[value] == nil && !value.contains("'")
            scored[value] = SpellingMatch(word: value, score: total,
                likelihood: language + edit - (unsupported ? 1.5 : 0), margin: margin)
        }

        // 1. Score UITextChecker single-typo guesses with spatial + frequency cost.
        for guess in checkerGuesses {
            let lowerGuess = guess.lowercased()
            guard lowerGuess != word else { continue }
            let guessChars = Array(lowerGuess)
            let spatialCost: Double
            var rawProximity = 0.0
            if guessChars.count == chars.count {
                let diffs = chars.indices.filter { chars[$0] != guessChars[$0] }
                if diffs.count == 1, let idx = diffs.first {
                    let d2 = substitutionDistanceSquared(at: idx, from: chars[idx], to: guessChars[idx])
                    rawProximity = d2
                    spatialCost = substitutionSpatialCost(at: idx, to: guessChars[idx], rawDistanceSquared: d2)
                } else if diffs.count == 2, diffs[1] == diffs[0] + 1,
                          chars[diffs[0]] == guessChars[diffs[1]], chars[diffs[1]] == guessChars[diffs[0]] {
                    spatialCost = 0.30
                } else {
                    continue
                }
            } else if guessChars.count == chars.count + 1 {
                let same = zip(chars, guessChars).prefix(while: { $0 == $1 }).count
                let doubled = (same > 0 && guessChars[same] == guessChars[same - 1])
                    || (same + 1 < guessChars.count && guessChars[same] == guessChars[same + 1])
                spatialCost = doubled ? 0.46 : (word.count == 3 ? 1.15 : 0.72)
            } else if guessChars.count + 1 == chars.count {
                // Avoid shrinking an ambiguous three-letter typo to a common
                // two-letter word merely because the checker suggested it.
                if chars.count == 3 && !zip(chars, chars.dropFirst()).contains(where: ==) { continue }
                let same = zip(chars, guessChars).prefix(while: { $0 == $1 }).count
                let doubled = (same > 0 && chars[same] == chars[same - 1])
                    || (same + 1 < chars.count && chars[same] == chars[same + 1])
                let adjacent = (same > 0 && KeyboardKeyMap.qwertyDistanceSquared(chars[same], chars[same - 1]) <= 2.1)
                    || (same + 1 < chars.count && KeyboardKeyMap.qwertyDistanceSquared(chars[same], chars[same + 1]) <= 2.1)
                spatialCost = doubled ? 0.44 : (adjacent ? 0.72 : 2.35)
            } else {
                continue
            }
            if ranks[lowerGuess] != nil || (rawProximity < 2.1 && spatialCost < 1.8) {
                record(lowerGuess, spatialCost: spatialCost)
            }
        }

        // 2. Local lexicon single-edit recovery (substitutions, transpositions, insertions, deletions).
        func considerLexicon(_ candidate: [UInt8], spatialCost: Double, maxRank: Int = maxLexiconRank) {
            let value = String(decoding: candidate, as: UTF8.self)
            if let rank = ranks[value], rank < maxRank {
                record(value, spatialCost: spatialCost)
            } else if candidate.count >= 5, bytes.count >= 4,
                      let contracted = substitutionsMap[value], contracted.contains("'") {
                // The user can miss the apostrophe AND a key ("shoudlnt").
                // Score against the real contraction, including its language model evidence.
                record(contracted.lowercased(), spatialCost: spatialCost + 0.22)
            }
        }

        for i in 0..<bytes.count {
            var candidate = bytes
            // Adjacent-key substitution weighted by tap distance delta (relative to typed key) or QWERTY proximity.
            let typedChar = chars[i]
            for letter in UInt8(97)...122 where letter != bytes[i] {
                let replacement = Character(UnicodeScalar(letter))
                let d2 = substitutionDistanceSquared(at: i, from: typedChar, to: replacement)
                guard d2 <= maxSubDistanceSquared else { continue }
                candidate[i] = letter
                let cost = substitutionSpatialCost(at: i, to: replacement, rawDistanceSquared: d2)
                considerLexicon(candidate, spatialCost: cost)
            }
            candidate[i] = bytes[i]

            // Adjacent transposition (e.g. "teh" -> "the", "wnat" -> "want").
            if i + 1 < bytes.count {
                candidate.swapAt(i, i + 1)
                considerLexicon(candidate, spatialCost: 0.30)
                candidate.swapAt(i, i + 1)
            }

            // Duplicate or adjacent fat-finger extra character deletion (e.g. "helllo" -> "hello", "tghis" -> "this").
            if bytes.count >= 4 {
                let isDuplicate = (i > 0 && bytes[i] == bytes[i - 1])
                let adjacentLeft = i > 0 && KeyboardKeyMap.qwertyDistanceSquared(chars[i], chars[i - 1]) <= 2.1
                let adjacentRight = i + 1 < chars.count && KeyboardKeyMap.qwertyDistanceSquared(chars[i], chars[i + 1]) <= 2.1
                if isDuplicate || adjacentLeft || adjacentRight {
                    candidate.remove(at: i)
                    considerLexicon(candidate, spatialCost: isDuplicate ? 0.44 : 0.72)
                }
            }
        }

        // Three letters alone are ambiguous. When there is context, also
        // look for a missing letter, even if iOS omitted it from its guesses.
        if bytes.count >= 4 || useContext || prediction != nil {
            for i in 0...bytes.count {
                var candidate = bytes
                candidate.insert(97, at: i)
                for letter in UInt8(97)...122 {
                    candidate[i] = letter
                    let doubled = (i > 0 && letter == candidate[i - 1]) || (i + 1 < candidate.count && letter == candidate[i + 1])
                    if bytes.count == 3 {
                        let value = String(decoding: candidate, as: UTF8.self)
                        guard let rank = ranks[value], rank < maxLexiconRank else { continue }
                        record(value, spatialCost: doubled ? 0.46 : 0.68, minimumFit: 5)
                    } else {
                        considerLexicon(candidate, spatialCost: doubled ? 0.46 : 0.72)
                    }
                }
            }
        }

        return scored.values.sorted { lhs, rhs in
            if lhs.likelihood != rhs.likelihood { return lhs.likelihood > rhs.likelihood }
            return (ranks[lhs.word] ?? Int.max, lhs.word) < (ranks[rhs.word] ?? Int.max, rhs.word)
        }
    }

    // A stray tap on the period next to Space can join two prose words.
    // Require an ordinary sentence, two familiar words and a function word
    // on the right. Keep filenames, addresses, and multi-dot tokens literal.
    func accidentalPeriod(in before: String) -> (original: String, replacement: String)? {
        let token = String(before.suffix(40).reversed().prefix { !$0.isWhitespace }.reversed())
        let pair = token.split(separator: ".", omittingEmptySubsequences: false)
        guard pair.count == 2, pair[0].count >= 2, token.count < 40,
              pair[0].first?.isLowercase == true,
              pair[0].allSatisfy(\.isLetter),
              let rank = SwipeLexicon.shared.commonWords[String(pair[0])], rank < 3000,
              ["the", "a", "an", "not", "is", "was", "and", "with", "to", "for", "that", "my", "your", "this"].contains(String(pair[1])),
              before.dropLast(token.count).dropLast().last?.isLetter == true else { return nil }
        return (token, pair.joined(separator: " "))
    }

    static func typoCost(_ word: String, _ suggestion: String) -> Double? {
        let a = Array(word.utf8), b = Array(suggestion.utf8)
        guard a != b else { return nil }
        let same = zip(a, b).prefix(while: { $0 == $1 }).count
        if a.count == b.count {
            if same + 1 < a.count && a[same] == b[same + 1] && a[same + 1] == b[same] &&
                a[(same + 2)...] == b[(same + 2)...] {
                return 0.30
            }
            if a[(same + 1)...] == b[(same + 1)...] {
                let d = keyDistance(a[same], b[same])
                if d <= 1.45 { return 0.46 + 0.14 * d }
                if d <= 2.3 { return 1.30 }
                return 2.40
            }
            return nil
        }
        if b.count == a.count + 1 {
            guard a[same...] == b[(same + 1)...] else { return nil }
            let doubled = (same > 0 && b[same] == b[same - 1]) || (same + 1 < b.count && b[same] == b[same + 1])
            if doubled { return 0.46 }
            return a.count == 3 ? 1.15 : 0.72
        }
        if a.count == b.count + 1 {
            guard a[(same + 1)...] == b[same...] else { return nil }
            let doubled = (same > 0 && a[same] == a[same - 1]) || (same + 1 < a.count && a[same] == a[same + 1])
            if doubled { return 0.44 }
            let adjacent = (same > 0 && keyDistance(a[same], a[same - 1]) <= 1.45)
                || (same + 1 < a.count && keyDistance(a[same], a[same + 1]) <= 1.45)
            return adjacent ? 0.72 : 2.35
        }
        return nil
    }

    private struct TapMatch {
        let word: String
        // Log likelihood of the word in this sentence and of its taps.
        let score: Double
        // Distance from the taps, relative to the letters typed.
        let cost: Double
    }

    // Most taps in the recorded study land within half a key of the target.
    // The wide, low tail keeps one stray finger from ruling out a word that
    // every other tap supports.
    private static func tapCost(_ distanceSquared: Double) -> Double {
        -log(0.97 * exp(-distanceSquared / 0.17) + 0.03 * exp(-distanceSquared) + 1e-5)
    }

    /// Finds vocabulary words from the tap positions instead of editing the
    /// typed letters, so any number of near misses can be recovered. Assumes
    /// one tap per letter.
    private func tapMatches(for request: Request, tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> [TapMatch] {
        if let matches = request.tapMatches { return matches }
        let typed = Array(request.lower.utf8)
        guard let tapPoints, let keyMap, request.context.atEnd, (2...20).contains(typed.count),
              tapPoints.count == typed.count, typed.allSatisfy({ (97...122).contains($0) }) else { return [] }
        var costs = [Float](repeating: 0, count: typed.count * 26)
        var literal = 0.0
        for (i, point) in tapPoints.enumerated() {
            for letter in 0..<26 {
                let key = Character(UnicodeScalar(UInt8(97 + letter)))
                guard let distance = keyMap.normalizedDistanceSquared(from: point, to: key) else { return [] }
                // The letters must describe these taps, not an earlier edit.
                if letter + 97 == typed[i], distance > 0.85 { return [] }
                costs[i * 26 + letter] = Float(Self.tapCost(distance))
            }
            literal += Double(costs[i * 26 + Int(typed[i]) - 97])
        }
        // Replacing a real or two-letter word takes taps that nearly hit the
        // new one. In longer nonwords a tap can land squarely on the wrong
        // key, but two such taps look deliberate.
        let limit = typed.count == 2 || request.isValidWord ? 3.0 : 7.0
        var spellings = [(word: String, rank: Int, cost: Double)]()
        SwipeLexicon.shared.forEachSpelling(nearTaps: costs, limit: Float(literal + limit)) { word, rank, cost in
            guard word != request.lower, !SwipeLexicon.isExcludedCompletion(word) else { return }
            spellings.append((word, rank, cost - literal))
        }
        guard !spellings.isEmpty, let prediction = request.prediction else {
            request.tapMatches = []
            return []
        }
        // Phrase lookups cost more. Limit them to plausible words.
        let nearby = spellings.map { item in
            let context = prediction.logProbabilities(for: item.word)?.context ?? -log(Double(item.rank + 20) * 30)
            return (word: item.word, rank: item.rank, cost: item.cost, order: item.cost - 0.6 * context)
        }.sorted { ($0.order, $0.word) < ($1.order, $1.word) }
        var matches = nearby.prefix(12).map { item in
            let fit = contextModel.contextualFit(for: item.word, in: request.context.surrounding)
            let language = prediction.languageScore(item.word, rank: item.rank, fit: fit)
            return TapMatch(word: item.word, score: language - item.cost, cost: item.cost)
        }
        matches.sort { ($1.score, $0.word) < ($0.score, $1.word) }
        request.tapMatches = matches
        return matches
    }

    // Compare the best nearby word with the chance that the letters were
    // intended. An unknown spelling gets a flat rate per letter, while a valid
    // word needs a much less likely sentence.
    private func tapFix(for request: Request, over existing: String? = nil,
                        tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let typed = request.lower
        let surrounding = request.context.surrounding
        guard !surrounding.recentWords.contains(typed), suggestedContractions[typed] == nil else { return nil }
        if let existing, userDictionary.contains(existing) { return nil }
        let matches = tapMatches(for: request, tapPoints: tapPoints, keyMap: keyMap)
        guard let best = matches.first, let prediction = request.prediction, best.word != existing?.lowercased(),
              matches.count == 1 || best.score > matches[1].score + 1.5 else { return nil }
        var threshold: Double
        if request.isValidWord {
            threshold = 5 + prediction.languageScore(typed, rank: SwipeLexicon.shared.commonWords[typed] ?? 30_000,
                                                     fit: contextModel.contextualFit(for: typed, in: surrounding))
        } else {
            threshold = typed.count == 2 ? -8 : -7.5 - Double(typed.count)
        }
        // Tap positions can't account for a missed or extra letter. Those
        // spellings compete on the likelihood of the edit instead.
        // First words and valid words get here without an earlier edit search.
        // Skip that work when the taps already fall short.
        guard best.score > threshold else { return nil }
        let edits = request.singleEditMatches ?? Self.scoredCandidates(
            for: typed, ranks: SwipeLexicon.shared.commonWords, checkerGuesses: [], tapPoints: tapPoints, keyMap: keyMap,
            surrounding: surrounding, contextModel: contextModel, prediction: prediction, alternatives: true)
        request.singleEditMatches = edits
        if let rival = edits.first(where: { $0.word.utf8.count != typed.utf8.count }) {
            threshold = max(threshold, rival.likelihood + 1.5)
        }
        if let existing {
            if let edit = edits.first, edit.word == existing.lowercased() {
                threshold = max(threshold, edit.likelihood + 2.5)
            } else {
                threshold += 2.5
            }
        }
        return best.score > threshold ? SwipeLexicon.displayWord(best.word) : nil
    }

    private struct TapSpelling {
        let word: String
        let edits: Int
        let cost: Double
    }

    // Only consider physical neighbors on the live layout. Costs are
    // differences in squared key pitches, measured from the same tap.
    // At most eight alternatives and three changed positions give at
    // most 92 spellings even when every tap falls on a corner.
    private static func neighbors(of typed: String, taps: [CGPoint], map: KeyboardKeyMap,
                                  edits: ClosedRange<Int>) -> [TapSpelling] {
        var bytes = Array(typed.utf8)
        guard bytes.count == taps.count else { return [] }
        var changes = [(index: Int, letter: UInt8, cost: Double)]()
        for (i, byte) in bytes.enumerated() {
            let key = Character(UnicodeScalar(byte))
            guard let from = map.normalizedDistanceSquared(from: taps[i], to: key),
                  from > 0.04, from <= 0.70 else { continue }
            for letter in adjacentKeys[byte] ?? [] {
                guard let to = map.normalizedDistanceSquared(from: taps[i], to: Character(UnicodeScalar(letter))),
                      to <= 0.80, to - from <= 0.55 else { continue }
                changes.append((i, letter, max(0, to - from)))
            }
        }
        guard changes.count >= edits.lowerBound, changes.count <= 8 else { return [] }
        var results = [TapSpelling]()
        func visit(_ start: Int, _ previous: Int, _ count: Int, _ cost: Double) {
            if count >= edits.lowerBound {
                results.append(TapSpelling(word: String(decoding: bytes, as: UTF8.self), edits: count, cost: cost))
            }
            guard count < edits.upperBound else { return }
            for k in start..<changes.count {
                let (i, letter, delta) = changes[k]
                guard i != previous else { continue }
                let original = bytes[i]
                bytes[i] = letter
                visit(k + 1, i, count + 1, cost + delta)
                bytes[i] = original
            }
        }
        visit(0, -1, 0, 0)
        return results
    }

    private static func nearbyPrefixes(_ prefix: String, taps: [CGPoint], map: KeyboardKeyMap) -> [TapSpelling] {
        let count = prefix.count
        guard (1...10).contains(count) else { return [] }
        let paths = neighbors(of: prefix, taps: taps, map: map, edits: 1...(count >= 3 ? 2 : 1))
        return Array(paths.filter { $0.cost < (count == 1 ? 0.24 : 0.7) }
            .sorted { ($0.cost, $0.word) < ($1.cost, $1.word) }.prefix(5))
    }

    // Fallback for a misspelling with no single-edit or split candidate.
    // A partial word, a name in the swipe vocabulary or a broken trace
    // cannot authorize a multi-letter replacement.
    private func touchRepair(for request: Request, tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> String? {
        let typed = request.lower
        guard let tapPoints, let keyMap, request.context.atEnd,
              (4...18).contains(typed.count), !request.context.surrounding.recentWords.contains(typed) else { return nil }
        guard tapPoints.count == typed.count, zip(typed, tapPoints).allSatisfy({ key, point in
            (keyMap.normalizedDistanceSquared(from: point, to: key) ?? .infinity) <= 0.85
        }) else { return nil }
        let lexicon = SwipeLexicon.shared
        guard let prediction = request.prediction, !lexicon.containsSpelling(typed),
              lexicon.completions(forPrefix: typed, limit: 1).isEmpty else { return nil }
        let changes = 2...(typed.count >= 7 ? 3 : 2)
        var candidates = [(word: String, score: Double)]()
        for path in Self.neighbors(of: typed, taps: tapPoints, map: keyMap, edits: changes) {
            let word = path.word
            let rank = lexicon.commonWords[word]
            guard rank != nil || (typed.count >= 6 && prediction.logProbabilities(for: word) != nil),
                  !SwipeLexicon.isExcludedCompletion(word) else { continue }
            let fit = contextModel.contextualFit(for: word, in: request.context.surrounding)
            let score = prediction.languageScore(word, rank: rank, fit: fit) - 4 * path.cost
            candidates.append((word, score))
        }
        candidates.sort { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
        guard let first = candidates.first else {
            // Transpositions and repeated keys can leave well-centered
            // touches. Require a long word, cheap edits, and a clear lead
            // over competing spellings. The cost cap permits e.g. a
            // swap plus one adjacent extra key (0.30 + 0.72), but not
            // two arbitrary substitutions or missing letters.
            guard typed.count >= 6, let best = request.twoSlipMatches.first,
                  best.word.count >= 6, best.word.count <= typed.count + 1,
                  best.cost <= 1.05, best.score >= -11.5 else { return nil }
            if let runnerUp = request.twoSlipMatches.dropFirst().first, best.score - runnerUp.score <= 2 {
                return nil
            }
            return best.word
        }
        guard (typed.count >= 5 || first.score >= -6.0),
              candidates.count == 1 || first.score > candidates[1].score + 2.5 else {
            request.manualChoices = candidates.prefix(2).map { SwipeLexicon.displayWord($0.word) }
            return nil
        }
        return first.word
    }

    // Follow matching runs without branching and stop after two
    // edits, so search stays bounded even for repeated letters.
    private static func twoSlipCost(_ typed: [UInt8], _ word: String) -> Double? {
        let target = Array(word.utf8)
        var best = Double.infinity
        func visit(_ left: Int, _ right: Int, _ edits: Int, _ cost: Double) {
            guard cost < best, cost <= 1.85 else { return }
            var i = left, j = right
            while i < typed.count && j < target.count && typed[i] == target[j] {
                i += 1
                j += 1
            }
            let a = typed.count - i, b = target.count - j
            if a == 0 && b == 0 {
                best = edits == 2 ? cost : 0
                return
            }
            guard edits < 2, abs(a - b) <= 2 - edits else { return }
            if a >= 2 && b >= 2, typed[i] == target[j + 1], typed[i + 1] == target[j] {
                visit(i + 2, j + 2, edits + 1, cost + 0.30)
            }
            if a > 0 && b > 0 {
                let distance = keyDistance(typed[i], target[j])
                if distance <= 1.45 {
                    visit(i + 1, j + 1, edits + 1, cost + 0.46 + 0.14 * distance)
                }
            }
            if a > 0 {
                let repeated = i > 0 && typed[i - 1] == typed[i]
                let nearby = (i > 0 && keyDistance(typed[i - 1], typed[i]) <= 1.45)
                    || (a > 1 && keyDistance(typed[i], typed[i + 1]) <= 1.45)
                visit(i + 1, j, edits + 1, cost + (repeated ? 0.44 : nearby ? 0.72 : 1.1))
            }
            if b > 0 {
                let repeated = j > 0 && target[j - 1] == target[j]
                visit(i, j + 1, edits + 1, cost + (repeated ? 0.46 : 0.72))
            }
        }
        visit(0, 0, 0, 0)
        return best.isFinite && best > 0 ? best : nil
    }

    static func isSingleTypo(_ word: String, _ suggestion: String) -> Bool {
        typoCost(word, suggestion) != nil
    }

    // The same matcher is used to offer a completion and to revalidate it
    // when another tap lands during the strip's debounce interval.
    private static func prefixTypoCost(_ typed: String, _ word: String, revalidating: Bool = false) -> Double? {
        let n = typed.count
        // A visible suggestion can still match after the last tap or one
        // extra letter. Only offer new suggestions for unfinished words.
        guard n >= 3, revalidating || word.count > n,
              !word.hasPrefix(typed) else { return nil }
        if n == 3 {
            // With just three taps require all three in order, with
            // exactly one missing key in a longer prefix.
            guard word.count > 4 else { return nil }
            return typoCost(typed, String(word.prefix(4)))
        }
        // A substitution or transposition consumes n letters, a missing tap
        // consumes n+1, and an extra tap consumes n-1.
        var best = Double.infinity
        let longest = revalidating ? word.count : word.count - 1
        for length in (n - 1)...(n + 1) where length <= longest {
            if let cost = typoCost(typed, String(word.prefix(length))) {
                best = min(best, cost)
            }
        }
        return best <= 0.8 ? best : nil
    }

    // Keep a valid spelling literal while offering a likely correction, or
    // finish a longer word across one slip. These alternatives never authorize
    // a replacement on Space. Preserve exact completions when evidence is weak.
    private func spellingAlternatives(for context: WordContext, hasExactMatches: Bool,
                                      add: (String, Double) -> Void) {
        let typed = context.prefix.lowercased()
        let surrounding = context.surrounding
        guard (3...16).contains(typed.count), typed.allSatisfy({ $0.isASCII && $0.isLetter }),
              context.prefix == typed || surrounding.atSentenceStart,
              !surrounding.recentWords.contains(typed), !Self.protectedTerms.contains(typed),
              !userDictionary.contains(typed), substitutions[typed] == nil,
              suggestedContractions[typed] == nil else { return }

        let editing = surrounding.next1 != nil && !surrounding.beforeClauseBreak
        if editing || (surrounding.previous1 != nil && !surrounding.afterClauseBreak) {
            let literal = contextModel.contextualFit(for: typed, in: surrounding)
            guard literal < 7 else { return }
            func resemblesInput(_ lower: String) -> Bool {
                guard !lower.hasPrefix(typed), lower.utf8.count >= 3 else { return false }
                let bare = lower.utf8.contains(39) ? lower.replacingOccurrences(of: "'", with: "") : lower
                if abs(typed.utf8.count - bare.utf8.count) <= 1,
                   let cost = Self.typoCost(typed, bare), cost <= 1.15 { return true }
                // Keep the two-sided search focused on full-word
                // alternatives when editing a short word before the cursor.
                return typed.count >= 4 && bare.utf8.first == typed.utf8.first
                    && Self.prefixTypoCost(typed, bare) != nil
            }
            // Before a common word, filter the large set of predecessors
            // before running two-sided language-model lookups.
            let candidates = contextModel.nextWordPredictions(in: surrounding, limit: 20) {
                !editing || resemblesInput($0)
            }
            for candidate in candidates {
                let lower = SwipeLexicon.lexicalKey(candidate)
                guard editing || resemblesInput(lower) else { continue }
                let fit = contextModel.contextualFit(for: lower, in: surrounding)
                if fit >= 6.5 && fit >= literal + 3 { add(candidate, 0.5) }
            }
        }

        // With no exact continuation, search a bounded frequency-ordered
        // neighborhood even at the start of a message or after an unknown word.
        let lexicon = SwipeLexicon.shared
        guard !hasExactMatches, typed.count >= 4, lexicon.commonWords[typed] == nil else { return }
        let range = NSRange(typed.startIndex..., in: typed)
        guard checker.rangeOfMisspelledWord(in: typed, range: range, startingAt: 0, wrap: false,
                                             language: "en_US").location != NSNotFound else { return }
        let matches = lexicon.typoCompletions(for: typed, limit: 96) { bare in
            Self.prefixTypoCost(typed, bare)
        }
        for match in matches { add(match.word, match.cost) }
    }

    // Word frequency is a backoff. A strong conditional probability already
    // includes frequency, so don't charge the full rarity penalty twice.
    private func completionScore(rank: Int, fit: Double) -> Double {
        let weight = 0.28 - 0.26 * min(max(0, fit) / 8, 1)
        return weight * log(Double(min(rank, 25_000) + 15)) - 0.36 * fit
    }

    private func nextWords(in context: SurroundingContext,
                           prediction: EnglishPredictor.Prediction?) -> [String] {
        let phrases = contextModel.nextWordPredictions(in: context, limit: prediction == nil ? 5 : 16)
        guard let prediction else { return phrases }
        let ranks = SwipeLexicon.shared.commonWords
        var scores = [String: Double]()
        for word in phrases + prediction.mostLikely(limit: 24) {
            let lower = SwipeLexicon.lexicalKey(word)
            guard scores[lower] == nil else { continue }
            if !context.afterClauseBreak && lower == context.previous1 { continue }
            let fit = contextModel.contextualFit(for: lower, in: context)
            scores[lower] = prediction.continuationScore(lower, rank: ranks[lower], fit: fit,
                                                          context: context, contextModel: contextModel)
        }
        let winners = scores.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        return winners.prefix(3).map { SwipeLexicon.displayWord($0.key) }
    }

    struct Suggestions: Equatable {
        let words: [String]
        let autoCorrectIndex: Int?
    }

    func suggestions(for context: WordContext) -> [String] {
        suggestions(for: context, autoCorrect: false).words
    }

    func suggestions(for context: WordContext, autoCorrect: Bool,
                     tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil) -> Suggestions {
        if context.language != .english {
            return multilingualSuggestions(for: context, autoCorrect: autoCorrect,
                                           tapPoints: tapPoints, keyMap: keyMap)
        }
        return suggestions(for: Request(self, context), autoCorrect: autoCorrect, tapPoints: tapPoints, keyMap: keyMap)
    }

    /// The mapped model may fault pages back in after a memory warning.
    /// Read them off the UI thread. Only the local dictionary and UI work
    /// require the main actor. Space still evaluates its own live snapshot.
    fileprivate func suggestionsForDisplay(_ context: WordContext, autoCorrect: Bool,
                                           tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) async -> Suggestions? {
        let injected = injectedContextModel
        let lang = context.language
        let task = Task.detached(priority: .userInitiated) { () -> EnglishPredictor.Prediction? in
            guard !Task.isCancelled else { return nil }
            _ = SwipeLexicon.shared(for: lang)
            guard !Task.isCancelled else { return nil }
            let model = injected ?? ContextLanguageModel.shared(for: lang)
            guard !Task.isCancelled else { return nil }
            return Self.prediction(for: context, model: model)
        }
        let prediction = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled else { return nil }
        if lang != .english {
            return multilingualSuggestions(for: context, autoCorrect: autoCorrect,
                                           tapPoints: tapPoints, keyMap: keyMap,
                                           precomputedPrediction: prediction)
        }
        let request = Request(self, context)
        request.prediction = prediction
        return suggestions(for: request, autoCorrect: autoCorrect, tapPoints: tapPoints, keyMap: keyMap)
    }

    private func suggestions(for request: Request, autoCorrect: Bool,
                             tapPoints: [CGPoint]?, keyMap: KeyboardKeyMap?) -> Suggestions {
        let context = request.context
        let raw = context.prefix
        let prediction = request.prediction
        // Only change the visible choices. Space and hit testing still use
        // the bundled models and the explicitly saved dictionary.
        let learned = (phraseLearning?.suggestions(for: context) ?? []).map { phrase in
            phrase.split(separator: " ").map {
                userDictionary.canonicalWord(for: String($0)) ?? SwipeLexicon.displayWord(String($0))
            }.joined(separator: " ")
        }
        if raw.isEmpty {
            if !context.timeSuggestions.isEmpty && context.atEnd {
                return Suggestions(words: context.timeSuggestions.map(context.styled), autoCorrectIndex: nil)
            }
            let defaults = context.shift == .off ? ["the", "I", "and"] : ["I", "The", "I'm"]
            var predicted = learned
            func add(_ words: [String]) {
                for word in words where predicted.count < 3 {
                    if !predicted.contains(where: { SwipeLexicon.lexicalKey($0) == SwipeLexicon.lexicalKey(word) }) {
                        predicted.append(word)
                    }
                }
            }
            if contextModel.isLoaded && (context.surrounding.hasNeighborWords || prediction != nil) {
                add(nextWords(in: context.surrounding, prediction: prediction))
            }
            add(following[context.previous] ?? [])
            add(defaults)
            return Suggestions(words: predicted.map(context.styled), autoCorrectIndex: nil)
        }

        let prefix = request.lower
        let activeTaps = tapPoints?.count == prefix.count ? tapPoints : nil
        let pending = autoCorrect
            ? context.phraseCorrection?.replacement ?? correction(for: request, tapPoints: activeTaps, keyMap: keyMap)
            : nil
        var words = [raw]
        func append(_ value: String, allowExcluded: Bool = false) {
            let word = context.styled(value)
            guard words.count < 3, !word.isEmpty else { return }
            if !allowExcluded && Self.isExcludedPhrase(word) { return }
            let key = SwipeLexicon.lexicalKey(word)
            guard word != raw, !words.dropFirst().contains(where: { SwipeLexicon.lexicalKey($0) == key }) else {
                return
            }
            words.append(word)
        }
        if raw.contains(where: \.isNumber) {
            if !userDictionary.contains(prefix),
               let recovered = recoverAccidentalDigit(prefix, tapPoints: activeTaps, keyMap: keyMap,
                                                      surrounding: context.surrounding) {
                append(recovered)
            }
            if let canonical = userDictionary.canonicalWord(for: raw) {
                append(canonical, allowExcluded: true)
            }
            for match in userDictionary.completions(forPrefix: prefix, limit: 2) {
                append(match, allowExcluded: true)
            }
            let autoCorrectIndex = pending.flatMap { word in
                words.dropFirst().firstIndex(of: word)
                    ?? words.dropFirst().firstIndex(where: { $0.lowercased() == word.lowercased() })
            }
            return Suggestions(words: words, autoCorrectIndex: autoCorrectIndex)
        }
        if let canonical = userDictionary.canonicalWord(for: raw) {
            append(canonical, allowExcluded: true)
        }
        for match in userDictionary.completions(forPrefix: prefix, limit: 2) {
            append(match, allowExcluded: true)
        }
        if !userDictionary.contains(prefix),
           let value = substitutions[prefix] ?? suggestedContractions[prefix]
                ?? Self.openingPronoun(prefix, in: context.surrounding) ?? Self.contractionPrefixes[prefix] {
            append(value)
        }
        for match in learned { append(match) }
        for choice in request.manualChoices { append(choice) }
        if prefix == "hel" { append("hello") }
        if context.atEnd {
            for unit in context.timeSuggestions where unit.hasPrefix(prefix) && unit != prefix {
                append(unit)
            }
        }

        let lexicon = SwipeLexicon.shared
        // Show the exact spelling fix that Space would apply so autocorrection never surprises the user.
        if let pending, !pending.isEmpty, pending != raw,
           (!Self.isExcludedPhrase(pending) || userDictionary.contains(pending)) {
            let key = SwipeLexicon.lexicalKey(pending)
            if let index = words.dropFirst().firstIndex(where: { SwipeLexicon.lexicalKey($0) == key }) {
                words[index] = pending
            } else if words.count < 3 {
                words.append(pending)
            } else {
                words[2] = pending
            }
        } else if !autoCorrect || !context.canCorrect {
            if !userDictionary.contains(prefix), let capitalized = capitalizationFix(for: raw, request: request) {
                append(capitalized)
            } else if (raw.contains("'") || raw.contains("’")),
                      !userDictionary.contains(raw),
                      let split = bestBigramSplit(for: prefix.replacingOccurrences(of: "’", with: "'"),
                                                  ranks: lexicon.commonWords, tapPoints: activeTaps,
                                                  keyMap: keyMap, surrounding: context.surrounding) {
                append(split)
            } else if prefix.count == 2,
                      let fix = shortWordFix(for: request, tapPoints: activeTaps, keyMap: keyMap) {
                append(fix)
            } else if prefix.count >= 3, lexicon.commonWords[prefix] == nil,
                      let fix = bestSpellingFix(for: request, ranks: lexicon.commonWords,
                                                tapPoints: activeTaps, keyMap: keyMap) {
                append(fix, allowExcluded: userDictionary.contains(fix))
            } else if lexicon.commonWords[prefix] != nil,
                      let contextualFix = contextualRealWordFix(for: context, lower: prefix,
                                                                ranks: lexicon.commonWords,
                                                                tapPoints: activeTaps, keyMap: keyMap) {
                append(contextualFix)
            }
            // With Auto-Correction off the search above can still find
            // close alternatives that need an explicit tap.
            for choice in request.manualChoices { append(choice) }
        }

        let normalizedPrefix = prefix.replacingOccurrences(of: "’", with: "'")
        let lexiconMatches = lexicon.completions(forPrefix: normalizedPrefix, limit: 12)
        let useContext = contextModel.isLoaded &&
            (context.surrounding.hasNeighborWords || context.surrounding.atSentenceStart)
        if words.count < 3 && (useContext || prediction != nil || lexiconMatches.isEmpty) {
            let familiar = following[context.surrounding.previous1 ?? context.previous] ?? []
            var pool = [String: (display: String, score: Double)]()
            func addCompletion(_ display: String, knownFit: Double? = nil, penalty: Double = 0) {
                let lower = SwipeLexicon.lexicalKey(display)
                guard !SwipeLexicon.isExcludedCompletion(lower), lower != normalizedPrefix, pool[lower] == nil else { return }
                let fit = knownFit ?? contextModel.contextualFit(for: lower, in: context.surrounding,
                                                                 matchingPrefixLength: penalty == 0 ? normalizedPrefix.count : 0)
                let score: Double
                if let prediction {
                    let rank = lexicon.commonWords[lower]
                    score = normalizedPrefix.count <= 2
                        ? -prediction.continuationScore(lower, rank: rank, fit: fit,
                                                        context: context.surrounding, contextModel: contextModel)
                        : -prediction.languageScore(lower, rank: rank, fit: fit) - prediction.endingBonus(for: lower)
                            - (penalty <= 1.25 ? 0.13 * max(0, fit) : 0)
                } else {
                    score = completionScore(rank: lexicon.commonWords[lower] ?? 16_000, fit: fit)
                }
                // For a short prefix let a familiar mobile phrase break
                // a close tie (e.g. "let’s meet" vs "let’s make").
                let preferred = prediction != nil && normalizedPrefix.count <= 2 && fit >= 7
                    && familiar.contains(lower)
                // Break close ties in favor of a completion that saves
                // more taps. Cap the bonus so long words cannot dominate.
                let saved = prediction != nil && normalizedPrefix.count >= 4
                    ? min(2, max(0, lower.count - normalizedPrefix.count - 1)) : 0
                // Don't let global frequency bury a content word that
                // already appeared in the visible text of the same field.
                let repeated = penalty == 0 && normalizedPrefix.count >= 2 && lower.count >= 5
                    && context.surrounding.nearbyWords.contains(lower)
                var adjusted = score + penalty - (preferred ? 0.25 : 0) - 0.15 * Double(saved)
                if repeated, prediction != nil, (lexicon.commonWords[lower] ?? .max) >= 300 {
                    let ceiling = 5.2 - 0.2 * Double(min(4, normalizedPrefix.count))
                    adjusted = min(adjusted - 1.3, ceiling)
                }
                pool[lower] = (display, adjusted)
            }
            if useContext {
                for item in contextModel.prefixPredictions(for: prefix, in: context.surrounding, limit: 8) {
                    addCompletion(item.word, knownFit: item.fit)
                }
            }
            for word in familiar where word.lowercased().hasPrefix(normalizedPrefix) { addCompletion(word) }
            for match in lexiconMatches {
                addCompletion(match.word)
            }
            if let prediction {
                for word in prediction.mostLikely(prefix: normalizedPrefix, limit: 12) {
                    addCompletion(SwipeLexicon.displayWord(word))
                }
            }
            // Recently mentioned words may be absent from the top
            // predictions. Only surface spellings in the bundled list.
            if prediction != nil, normalizedPrefix.count >= 2 {
                for word in context.surrounding.nearbyWords
                    where word.count >= 5 && word.hasPrefix(normalizedPrefix) && pool[word] == nil {
                    if lexicon.containsSpelling(word) {
                        addCompletion(SwipeLexicon.displayWord(word))
                    }
                }
            }
            if normalizedPrefix.count >= 4, lexiconMatches.count < 2, lexicon.commonWords[normalizedPrefix] == nil {
                for spelling in lexicon.longerSpellings(for: normalizedPrefix) {
                    addCompletion(spelling)
                }
            }
            let canRepair = prefix.allSatisfy { $0.isASCII && $0.isLetter }
                && (raw == prefix || (context.surrounding.atSentenceStart && raw.dropFirst().allSatisfy(\.isLowercase)))
                && !userDictionary.contains(prefix) && !Self.protectedTerms.contains(prefix)
            if canRepair, let activeTaps, let keyMap, let prediction {
                for path in Self.nearbyPrefixes(prefix, taps: activeTaps, map: keyMap) {
                    let word = path.word
                    let penalty = 0.8 * Double(path.edits) + 4 * path.cost
                    if prefix.count == 2, let rank = lexicon.commonWords[word], rank < 250 {
                        addCompletion(word, penalty: penalty)
                    }
                    if prefix.count < 3, path.cost < 0.24 {
                        for match in prediction.mostLikely(prefix: word, limit: 2) {
                            addCompletion(SwipeLexicon.displayWord(match), penalty: penalty + 0.5)
                        }
                    } else if prefix.count >= 3 {
                        for match in lexicon.completions(forPrefix: word, limit: 4) {
                            addCompletion(match.word, penalty: penalty)
                        }
                        for match in prediction.mostLikely(prefix: word, limit: 3) {
                            addCompletion(SwipeLexicon.displayWord(match), penalty: penalty)
                        }
                    }
                }
                if prefix.count >= 3, lexicon.commonWords[prefix] == nil {
                    for match in tapMatches(for: request, tapPoints: activeTaps, keyMap: keyMap).prefix(2) {
                        pool[SwipeLexicon.lexicalKey(match.word)] = (SwipeLexicon.displayWord(match.word), 2.5 - match.score)
                    }
                }
            }
            if words.count < 3, let prediction, canRepair, (3...18).contains(prefix.count),
               !context.surrounding.afterClauseBreak || lexicon.commonWords[prefix] == nil,
               substitutions[prefix] == nil, suggestedContractions[prefix] == nil {
                // Compete with short dictionary prefixes too: "beac" can be
                // the start of "beach" or a transposition in "because".
                for match in request.prefixRepairs {
                    addCompletion(match.word, penalty: match.cost <= 0.3 ? 1.25 : 4.2)
                }
                if prefix.count >= 5, lexicon.commonWords[prefix] == nil, lexiconMatches.isEmpty,
                   request.guesses != nil {
                    for match in request.twoSlipMatches where pool[match.word] == nil {
                        pool[match.word] = (SwipeLexicon.displayWord(match.word), 2.5 - match.score)
                    }
                }
                // A complete-word alternative can be useful even for a valid
                // word. It never bypasses the correction decision above.
                let candidates = request.singleEditMatches ?? Self.scoredCandidates(for: prefix, ranks: lexicon.commonWords,
                    checkerGuesses: [], tapPoints: activeTaps, keyMap: keyMap,
                    surrounding: context.surrounding, contextModel: contextModel,
                    prediction: prediction, alternatives: true)
                for candidate in candidates.prefix(3) where candidate.word.count >= 3 {
                    let penalty = prefix.count == 3 ? 1.6 : 2.5
                    let key = candidate.word
                    let score = penalty - candidate.likelihood
                    if pool[key] == nil || pool[key]!.score > score {
                        pool[key] = (SwipeLexicon.displayWord(key), score)
                    }
                }
            } else if words.count < 3 {
                spellingAlternatives(for: context, hasExactMatches: !pool.isEmpty) { display, penalty in
                    addCompletion(display, penalty: penalty)
                }
            }
            for item in pool.values.sorted(by: { ($0.score, $0.display) < ($1.score, $1.display) }) {
                append(item.display)
            }
        } else if words.count < 3 {
            for word in following[context.previous] ?? [] where word.lowercased().hasPrefix(prefix) { append(word) }
            for match in lexiconMatches { append(match.word) }
        }

        if words.count < 3 && lexiconMatches.count < 2 && !userDictionary.contains(prefix) {
            let bigramCompletions = bigramCompletionSuggestions(
                for: prefix, ranks: lexicon.commonWords,
                tapPoints: activeTaps, keyMap: keyMap,
                surrounding: context.surrounding, limit: 2
            )
            for phrase in bigramCompletions {
                append(phrase)
            }
        }

        if words.count < 3 {
            let range = NSRange(prefix.startIndex..., in: prefix)
            let language = "en_US"
            if lexiconMatches.isEmpty, prefix.count >= 2, let guesses = request.guesses {
                let likely = guesses.prefix(8).filter {
                    $0.allSatisfy(\.isLetter) && Self.isSingleTypo(prefix, $0.lowercased())
                }
                for candidate in Self.rankedCandidates(for: prefix, ranks: lexicon.commonWords,
                                                       checkerGuesses: likely, tapPoints: activeTaps,
                                                       keyMap: keyMap, surrounding: context.surrounding,
                                                       contextModel: contextModel).prefix(3) {
                    append(candidate)
                }
                for guess in guesses.prefix(4) { append(guess) }
            }
            if words.count < 3 {
                let matches = checker.completions(forPartialWordRange: range, in: prefix, language: language) ?? []
                let sorted = matches.prefix(20).sorted { a, b in
                    let ra = lexicon.commonWords[SwipeLexicon.lexicalKey(a)] ?? Int.max
                    let rb = lexicon.commonWords[SwipeLexicon.lexicalKey(b)] ?? Int.max
                    if contextModel.isLoaded && context.surrounding.hasNeighborWords {
                        let fa = contextModel.contextualFit(for: a, in: context.surrounding, matchingPrefixLength: prefix.count)
                        let fb = contextModel.contextualFit(for: b, in: context.surrounding, matchingPrefixLength: prefix.count)
                        let sa = completionScore(rank: ra, fit: fa)
                        let sb = completionScore(rank: rb, fit: fb)
                        if abs(sa - sb) > 0.0001 { return sa < sb }
                    }
                    if ra != rb { return ra < rb }
                    return a.count < b.count
                }
                for word in sorted.prefix(5) { append(word) }
            }
        }
        let autoCorrectIndex = pending.flatMap { word in
            words.dropFirst().firstIndex(of: word)
                ?? words.dropFirst().firstIndex(where: { $0.lowercased() == word.lowercased() })
        }
        return Suggestions(words: words, autoCorrectIndex: autoCorrectIndex)
    }
}

final class SuggestionBar: UIView {
    var onChoose: ((WordContext, String, Bool) -> Void)?
    let completions: Completions
    private var context: WordContext?
    private var autoCorrect = false
    private var lastTapPoints: [CGPoint]?
    private var lastKeyMap: KeyboardKeyMap?
    private var lastDictionaryVersion = -1
    private var showingSwipe = false
    private var stackWasVisibleBeforeHint = false
    private var updateTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var pendingDisplay: (() -> Void)?
    private(set) var activeHint: String?
    private var displayedTitles = [String]()
    private var selectedIndex: Int?
    private var autoCorrectIndex: Int?
    private var dividers = [Int: UIView]()
    private var appearance: KeyboardAppearance = .defaultAdaptive
    private let stack = UIStackView()
    private let hintLabel = UILabel()

    var visibleButtons: [UIButton] {
        guard !isHidden, activeHint == nil, !stack.isHidden, stack.isUserInteractionEnabled else { return [] }
        return stack.arrangedSubviews.compactMap { view in
            guard let button = view as? UIButton, !button.isHidden else { return nil }
            return button
        }
    }

    init(frame: CGRect, userDictionary: UserDictionary, phraseLearning: PhraseLearning? = nil) {
        completions = Completions(userDictionary: userDictionary, phraseLearning: phraseLearning)
        super.init(frame: frame)
        stack.frame = bounds
        stack.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stack.distribution = .fillEqually
        stack.isHidden = true
        addSubview(stack)
        hintLabel.font = .systemFont(ofSize: 12, weight: .medium)
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 2
        hintLabel.adjustsFontSizeToFitWidth = true
        hintLabel.minimumScaleFactor = 0.72
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.isUserInteractionEnabled = false
        hintLabel.isHidden = true
        hintLabel.accessibilityIdentifier = "suggestion.hint"
        addSubview(hintLabel)
        for index in 0..<3 {
            let button = SuggestionButton(frame: .zero)
            button.accessibilityIdentifier = "completion.\(index)"
            button.titleLabel?.font = .systemFont(ofSize: 14)
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.titleLabel?.adjustsFontSizeToFitWidth = false
            button.setTitleColor(.label, for: .normal)
            button.onTrackingEnded = { [weak self] in
                self?.flushPendingDisplayIfIdle()
            }
            stack.addArrangedSubview(button)
            if index > 0 {
                let divider = UIView()
                divider.backgroundColor = .separator
                divider.isUserInteractionEnabled = false
                divider.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(divider)
                dividers[index] = divider
                NSLayoutConstraint.activate([
                    divider.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                    divider.widthAnchor.constraint(equalToConstant: 0.5),
                    divider.heightAnchor.constraint(equalTo: button.heightAnchor, multiplier: 0.52),
                    divider.centerYAnchor.constraint(equalTo: button.centerYAnchor)
                ])
            }
        }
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
        hintLabel.textColor = appearance.palette?.panelSecondaryText ?? .secondaryLabel
        let dividerColor = appearance.palette?.suggestionDivider ?? .separator
        for divider in dividers.values {
            divider.backgroundColor = dividerColor
        }
        for (index, view) in stack.arrangedSubviews.enumerated() {
            guard let button = view as? SuggestionButton else { continue }
            button.applyAppearance(appearance)
            button.setTitleColor(titleColor(isSelected: index == selectedIndex), for: .normal)
        }
    }

    private func titleColor(isSelected: Bool) -> UIColor {
        if let palette = appearance.palette {
            return isSelected ? palette.suggestionSelected : palette.suggestionText
        }
        guard isSelected else { return .label }
        return UIColor { style in
            style.userInterfaceStyle == .dark ? .systemMint : UIColor(red: 0, green: 0.39, blue: 0.35, alpha: 1)
        }
    }

    override convenience init(frame: CGRect) {
        self.init(frame: frame, userDictionary: .shared)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        hintLabel.frame = bounds.insetBy(dx: 4, dy: 2)
        applyVisibleSlots()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil { clearHint() }
        super.willMove(toWindow: newWindow)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return (hit === self || hit === stack || hit === hintLabel) ? nil : hit
    }

    /// Waits for the debounced update in flight, so tests need not guess its timing.
    func pendingUpdate() async {
        await updateTask?.value
    }

    func cancelPendingUpdate() {
        clearHint()
        updateTask?.cancel()
        updateTask = nil
        pendingDisplay = nil
        context = nil
        lastTapPoints = nil
        lastKeyMap = nil
        lastDictionaryVersion = -1
    }

    func showHint(
        _ text: String,
        announcement: String? = nil,
        duration: Duration = .seconds(3.2),
        onDismiss: (() -> Void)? = nil
    ) {
        if activeHint == nil {
            stackWasVisibleBeforeHint = !stack.isHidden
        }
        hintTask?.cancel()
        if updateTask != nil {
            updateTask?.cancel()
            updateTask = nil
            context = nil
        }
        pendingDisplay = nil
        cancelActiveTracking()
        activeHint = text
        hintLabel.text = text
        hintLabel.isHidden = false
        stack.isHidden = true
        UIAccessibility.post(notification: .announcement, argument: announcement ?? text)
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, self.activeHint == text else { return }
            self.clearHint()
            onDismiss?()
        }
    }

    func clearHint() {
        hintTask?.cancel()
        hintTask = nil
        guard activeHint != nil else { return }
        activeHint = nil
        hintLabel.text = nil
        hintLabel.isHidden = true
        if stackWasVisibleBeforeHint && !displayedTitles.isEmpty {
            stack.isHidden = false
        }
        stackWasVisibleBeforeHint = false
    }

    func showSwipe(_ insertion: SwipeInsertion, choose: @escaping (Int) -> Void) {
        clearHint()
        updateTask?.cancel()
        pendingDisplay = nil
        cancelActiveTracking()
        showingSwipe = true
        display(insertion.choices, selected: insertion.index, choose: choose)
    }

    func showDictationActions(
        _ items: [(title: String, accessibilityLabel: String)],
        selected: Int? = nil,
        choose: @escaping (Int) -> Void
    ) {
        clearHint()
        updateTask?.cancel()
        pendingDisplay = nil
        cancelActiveTracking()
        showingSwipe = true
        display(items.map(\.title), selected: selected, accessibilityLabels: items.map(\.accessibilityLabel), choose: choose)
    }

    /// Addresses are long, so show only as many as stay readable.
    func showEmails(_ items: [EmailSuggester.Suggestion], choose: @escaping (EmailSuggester.Suggestion) -> Void) {
        guard let first = items.first else {
            update(nil)
            return
        }
        clearHint()
        updateTask?.cancel()
        pendingDisplay = nil
        showingSwipe = true
        let count = max(1, Int(bounds.width / (first.isDomain ? 88 : 150)))
        let shown = Array(items.prefix(min(3, count)))
        display(shown.map(\.title), accessibilityLabels: shown.map(\.accessibilityLabel)) { choose(shown[$0]) }
    }

    func update(_ newContext: WordContext?, autoCorrect: Bool = false,
                tapPoints: [CGPoint]? = nil, keyMap: KeyboardKeyMap? = nil) {
        let dictVersion = completions.userDictionary.version
        guard activeHint != nil || showingSwipe || newContext != context || autoCorrect != self.autoCorrect
                || tapPoints != lastTapPoints || keyMap != lastKeyMap
                || dictVersion != lastDictionaryVersion else { return }
        clearHint()
        showingSwipe = false
        context = newContext
        self.autoCorrect = autoCorrect
        lastTapPoints = tapPoints
        lastKeyMap = keyMap
        lastDictionaryVersion = dictVersion
        updateTask?.cancel()
        pendingDisplay = nil
        guard let newContext else {
            cancelActiveTracking()
            stack.isHidden = true
            return
        }
        updateTask = Task { [weak self] in
            // Coalesce typing bursts before consulting the system dictionary.
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled, let self else { return }
            guard let result = await completions.suggestionsForDisplay(newContext, autoCorrect: autoCorrect,
                                                                        tapPoints: tapPoints, keyMap: keyMap),
                  !Task.isCancelled else { return }
            let quoteFirst = !newContext.prefix.isEmpty
            display(result.words, quoteFirst: quoteFirst,
                    autoCorrect: result.autoCorrectIndex) { [weak self] index in
                self?.onChoose?(newContext, result.words[index], quoteFirst && index == 0)
            }
        }
    }

    private var isTrackingSuggestion: Bool {
        stack.arrangedSubviews.contains { ($0 as? SuggestionButton)?.isTrackingTouch == true }
    }

    func cancelActiveTracking() {
        for case let button as SuggestionButton in stack.arrangedSubviews {
            button.cancelActiveTouch()
        }
    }

    private func flushPendingDisplayIfIdle() {
        guard !isTrackingSuggestion, let pending = pendingDisplay else { return }
        pendingDisplay = nil
        pending()
    }

    func display(_ words: [String], quoteFirst: Bool = false, selected: Int? = nil,
                 autoCorrect: Int? = nil, accessibilityLabels: [String]? = nil,
                 choose: @escaping (Int) -> Void) {
        let apply: () -> Void = { [weak self] in
            self?.applyDisplay(words, quoteFirst: quoteFirst, selected: selected,
                               autoCorrect: autoCorrect, accessibilityLabels: accessibilityLabels,
                               choose: choose)
        }
        if isTrackingSuggestion {
            pendingDisplay = apply
        } else {
            pendingDisplay = nil
            apply()
        }
    }

    private func applyDisplay(_ words: [String], quoteFirst: Bool = false, selected: Int? = nil,
                              autoCorrect: Int? = nil, accessibilityLabels: [String]? = nil,
                              choose: @escaping (Int) -> Void) {
        stack.isHidden = false
        selectedIndex = selected
        autoCorrectIndex = autoCorrect
        displayedTitles = words.prefix(stack.arrangedSubviews.count).enumerated().map { index, word in
            quoteFirst && index == 0 ? "“\(word)”" : word
        }
        for (index, view) in stack.arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            guard index < displayedTitles.count else { continue }
            let word = words[index]
            let literal = quoteFirst && index == 0
            let isSelected = index == selected
            let isAutoCorrect = index == autoCorrect
            button.setTitle(displayedTitles[index], for: .normal)
            button.setTitleColor(titleColor(isSelected: isSelected), for: .normal)
            // The domain tells two addresses for one person apart, so keep both ends.
            button.titleLabel?.lineBreakMode = word.contains("@") ? .byTruncatingMiddle : .byTruncatingTail
            if let customLabels = accessibilityLabels, customLabels.indices.contains(index) {
                button.accessibilityLabel = customLabels[index]
            } else {
                let action = literal || isSelected ? "Keep" : (selected == nil ? "Insert" : "Replace with")
                button.accessibilityLabel = "\(action) \(word)"
            }
            button.accessibilityHint = isAutoCorrect ? "Applied on space" : nil
            button.removeAction(identifiedBy: .init("choose"), for: .touchUpInside)
            button.addAction(UIAction(identifier: .init("choose")) { _ in choose(index) }, for: .touchUpInside)
        }
        applyVisibleSlots()
        stack.isUserInteractionEnabled = true
    }

    private var maxVisibleSlots: Int {
        let width = bounds.width
        guard width > 0 else { return stack.arrangedSubviews.count }
        if width < 72 { return 1 }
        if width < 108 { return 2 }
        return stack.arrangedSubviews.count
    }

    private var activeVisibleSlotIndices: [Int] {
        let total = min(displayedTitles.count, stack.arrangedSubviews.count)
        guard total > 0 else { return [] }
        let limit = min(total, maxVisibleSlots)
        if limit == total { return Array(0..<total) }
        var kept = [Int]()
        if let auto = autoCorrectIndex, auto >= 0, auto < total, !kept.contains(auto) {
            kept.append(auto)
        }
        if let selected = selectedIndex, selected >= 0, selected < total, !kept.contains(selected), kept.count < limit {
            kept.append(selected)
        }
        for index in 0..<total where kept.count < limit && !kept.contains(index) {
            kept.append(index)
        }
        return kept.sorted()
    }

    private func applyVisibleSlots() {
        let visibleIndices = activeVisibleSlotIndices
        let visibleSet = Set(visibleIndices)
        let firstVisible = visibleIndices.first
        for (index, view) in stack.arrangedSubviews.enumerated() {
            view.isHidden = !visibleSet.contains(index)
            dividers[index]?.isHidden = !visibleSet.contains(index) || index == firstVisible
        }
        applyConsistentFonts(visibleIndices: visibleIndices)
    }

    private func fontWeight(at index: Int) -> UIFont.Weight {
        if index == autoCorrectIndex { return .bold }
        if index == selectedIndex { return .semibold }
        return .regular
    }

    private func applyConsistentFonts(visibleIndices: [Int]? = nil) {
        let visibleIndices = visibleIndices ?? activeVisibleSlotIndices
        guard !visibleIndices.isEmpty else { return }
        let height = bounds.height > 0 ? bounds.height : 32
        let baseSize = min(14.5, max(12, (height * 0.44 * 2).rounded() / 2))
        var scale: CGFloat = 1
        if bounds.width > 0 {
            let slotWidth = max(24, bounds.width / CGFloat(visibleIndices.count) - 10)
            for index in visibleIndices {
                let font = UIFont.systemFont(ofSize: baseSize, weight: fontWeight(at: index))
                let textWidth = (displayedTitles[index] as NSString).size(withAttributes: [.font: font]).width
                if textWidth > slotWidth, textWidth > 0 {
                    scale = min(scale, slotWidth / textWidth)
                }
            }
        }
        let fittedSize = max(11, (baseSize * max(0.78, scale) * 2).rounded(.down) / 2)
        for index in visibleIndices {
            guard stack.arrangedSubviews.indices.contains(index),
                  let button = stack.arrangedSubviews[index] as? UIButton else { continue }
            button.titleLabel?.font = .systemFont(ofSize: fittedSize, weight: fontWeight(at: index))
        }
    }
}

/// Forgiving suggestion button whose touch tracking anchors to the initial touch point so
/// taps routed from the top/bottom toolbar seams or adjacent gaps highlight and fire cleanly.
private final class SuggestionButton: UIButton {
    var onTrackingEnded: (() -> Void)?
    var isTrackingTouch: Bool { activeTouch != nil }
    private var activeTouch: UITouch?
    private var localOrigin: CGPoint?
    private var cancelled = false
    private var appearance: KeyboardAppearance = .defaultAdaptive
    private let highlightView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlightView.isUserInteractionEnabled = false
        highlightView.layer.cornerCurve = .continuous
        insertSubview(highlightView, at: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func applyTheme(_ theme: KeyboardPreferences.Theme) {
        applyAppearance(KeyboardAppearance(
            style: theme,
            colorTheme: appearance.colorTheme,
            showsKeyBackgrounds: appearance.showsKeyBackgrounds
        ))
    }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        self.appearance = appearance
        updateHighlight()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = CGRect(x: 2, y: 3, width: max(0, bounds.width - 4), height: max(0, bounds.height - 4))
        highlightView.frame = rect
        highlightView.layer.cornerRadius = min(rect.height * 0.31, rect.width * 0.31)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight() }
    }

    private func updateHighlight() {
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

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled else { return }
        if let existing = activeTouch, KeyButton.isStaleTouch(existing, in: event) {
            cancelActiveTouch()
        }
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        localOrigin = touch.location(in: self)
        cancelled = false
        isHighlighted = true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is ToolbarSwipeGestureRecognizer || gestureRecognizer is SplitPinchGestureRecognizer {
            return true
        }
        if activeTouch != nil { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        let point = activeTouch.location(in: self)
        if !KeyButton.isWithinTrackingBounds(point: point, bounds: bounds, origin: localOrigin, dx: -36, dy: -44) {
            self.activeTouch = nil
            localOrigin = nil
            cancelled = true
            isHighlighted = false
            onTrackingEnded?()
        }
    }

    func cancelActiveTouch() {
        guard activeTouch != nil else { return }
        activeTouch = nil
        localOrigin = nil
        cancelled = true
        isHighlighted = false
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        let releasePoint = activeTouch.location(in: self)
        let withinBounds = KeyButton.isWithinTrackingBounds(
            point: releasePoint, bounds: bounds, origin: localOrigin, dx: -36, dy: -44
        )
        let shouldFire = !cancelled && withinBounds
        self.activeTouch = nil
        localOrigin = nil
        cancelled = false
        isHighlighted = false
        if shouldFire { sendActions(for: .touchUpInside) }
        onTrackingEnded?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        self.activeTouch = nil
        localOrigin = nil
        cancelled = true
        isHighlighted = false
        onTrackingEnded?()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil, activeTouch != nil {
            activeTouch = nil
            localOrigin = nil
            cancelled = true
            isHighlighted = false
            onTrackingEnded?()
        }
        super.willMove(toWindow: newWindow)
    }
}
