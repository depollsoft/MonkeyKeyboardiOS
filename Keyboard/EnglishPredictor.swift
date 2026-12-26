import Accelerate
import Foundation

private final class EnglishPredictorResource: NSObject {}

/// Fixed-window word model. All four matrices stay in signed bytes in
/// the mapped resource. Neither input text nor predictions are cached.
final class EnglishPredictor: Sendable {
    static func load(for language: KeyboardLanguage = .english) -> EnglishPredictor? {
        guard let url = KeyboardLanguage.resourceURL(
                forResource: language.predictorResource,
                withExtension: "bin",
                in: Bundle(for: EnglishPredictorResource.self)
              ),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return EnglishPredictor(data: data, language: language)
    }

    let language: KeyboardLanguage
    private let alphabet: KeyboardAlphabet
    private let words: [String]
    private let foldedWords: [String]
    private let index: [String: Int]
    private let aliases: [String: Int]
    private let byInitial: [[Int]]
    private let ingWords: [Int]
    private let prior: [Float]
    private let historySize: Int
    private let embeddings: ByteMatrix
    private let first: Dense
    private let second: Dense
    private let output: Dense
    private let storage: Data

    // IDs 0...3 encode a sentence boundary, unknown word, number and
    // clause break respectively. Never offer these as words.
    private static let special = ["<bos>", "<unk>", "<num>", "<comma>"]

    init?(data: Data, language: KeyboardLanguage = .english) {
        let alphabet = language.alphabet
        var reader = Reader(data: data)
        guard reader.string(4) == "MKWP", reader.integer() == 2,
              let history = reader.integer(), (1...8).contains(history),
              let embedding = reader.integer(), (1...128).contains(embedding),
              let hidden = reader.integer(), (1...512).contains(hidden),
              let features = reader.integer(), (1...256).contains(features),
              let count = reader.integer(), count > Self.special.count else { return nil }

        var words = [String]()
        var foldedWords = [String]()
        var index = [String: Int]()
        words.reserveCapacity(count)
        foldedWords.reserveCapacity(count)
        index.reserveCapacity(count)
        for id in 0..<count {
            guard let size = reader.byte(), (1...64).contains(size),
                  let word = reader.string(size), index[word] == nil else { return nil }
            if id < Self.special.count {
                guard Self.special[id] == word else { return nil }
                foldedWords.append(word)
            } else if language == .english {
                guard word.utf8.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return nil }
                foldedWords.append(word)
            } else {
                guard word.allSatisfy({ language.isLanguageLetter($0) }) else { return nil }
                foldedWords.append(alphabet.fold(word))
            }
            index[word] = id
            words.append(word)
        }
        guard let prior = reader.floats(count),
              let embeddings = reader.matrix(count, embedding),
              let first = reader.dense(hidden, history * embedding),
              let second = reader.dense(features, hidden),
              let output = reader.dense(count, features), reader.offset == data.count else { return nil }
        self.language = language
        self.alphabet = alphabet
        self.historySize = history
        self.words = words
        self.foldedWords = foldedWords
        self.index = index
        self.prior = prior
        self.embeddings = embeddings
        self.first = first
        self.second = second
        self.output = output
        self.storage = data

        var aliases = [String: Int]()
        var buckets = Array(repeating: [Int](), count: alphabet.count)
        for (id, word) in words.enumerated() where id >= Self.special.count {
            if let firstChar = word.first, let bucketIdx = alphabet.keyIndex(for: firstChar) {
                buckets[bucketIdx].append(id)
            }
            if word.contains("'") {
                let bare = word.replacingOccurrences(of: "'", with: "")
                if (index[bare] == nil || bare == "wont"), aliases[bare] == nil {
                    aliases[bare] = id
                }
            } else if language != .english {
                let folded = foldedWords[id]
                if folded != word, index[folded] == nil, aliases[folded] == nil {
                    aliases[folded] = id
                }
            }
        }
        self.aliases = aliases
        self.byInitial = buckets
        self.ingWords = language == .english
            ? words.indices.filter { words[$0].count >= 5 && words[$0].hasSuffix("ing") }
            : []
    }

    // Keep addresses whole, including punctuation that would otherwise
    // split a token. An unspaced boundary such as "Thanks.Now" is a
    // sentence break. A dot before a lowercase label in "example.org"
    // belongs to the address. Keep these rules in sync with the trainer.
    private static func isAddress(_ chunk: Substring) -> Bool {
        if chunk.utf8.contains(64) { return true } // @
        if chunk.utf8.contains(58), chunk.contains("://") { return true }
        guard chunk.utf8.contains(46) else { return false }
        if chunk.prefix(4).lowercased() == "www." { return true }
        let bytes = Array(chunk.utf8)
        guard bytes.count >= 3 else { return false }
        for i in 1..<(bytes.count - 1) where bytes[i] == 46 {
            let left = bytes[i - 1], right = bytes[i + 1]
            if ((97...122).contains(left | 32) || (48...57).contains(left)),
               (97...122).contains(right) || (48...57).contains(right) { return true }
        }
        return false
    }

    /// Extract only the last few tokens in the current sentence. Never
    /// train or predict on fragments of identifiers and foreign-script words.
    static func history(in before: String, language: KeyboardLanguage = .english) -> [String] {
        let window = before.suffix(160)
        let line = window.lastIndex(where: \.isNewline).map { window[window.index(after: $0)...] } ?? window
        let chunks = line.split { $0.isWhitespace || "[](){}“”\"«»".contains($0) }
        var result = [String]()
        var token = ""
        func finish() {
            guard !token.isEmpty else { return }
            let word = String(token.reversed()).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            token.removeAll(keepingCapacity: true)
            guard !word.isEmpty else { return }
            let numeric = word.trimmingCharacters(in: CharacterSet(charactersIn: "$£€%"))
            if !numeric.isEmpty && numeric.utf8.allSatisfy({ (48...57).contains($0) }) {
                result.append("<num>")
            } else if language == .english {
                if word.utf8.allSatisfy({ (97...122).contains($0 | 32) || $0 == 39 }) {
                    result.append(word.lowercased())
                } else {
                    result.append("<unk>")
                }
            } else if word.allSatisfy({ language.isLanguageLetter($0) }) {
                result.append(language.lowercased(word))
            } else {
                result.append("<unk>")
            }
        }
        scan: for chunk in chunks.reversed() {
            let address = isAddress(chunk)
            for ch in chunk.reversed() {
                if ".!?…؟".contains(ch) || (language == .greek && ch == ";") {
                    finish()
                    break scan
                }
                if ",:;،؛—–".contains(ch) {
                    finish()
                    if result.last != "<comma>" { result.append("<comma>") }
                } else if address {
                    if !"'‘’".contains(ch) {
                        result.append("<unk>")
                        break
                    }
                } else if ch == "-" {
                    finish()
                } else {
                    token.append(ch == "’" || ch == "‘" ? "'" : ch)
                }
                if result.count >= 8 { break scan }
            }
            finish()
            if result.count >= 8 { break }
        }
        return result.prefix(8).reversed()
    }

    /// The number token deliberately loses magnitude. Only favor
    /// clock and duration units for short, plain numbers in messages
    /// about timing. A year, a price or a percentage is different.
    static func timeSuggestions(in before: String, history: [String], language: KeyboardLanguage = .english) -> [String] {
        guard language == .english else { return [] }
        guard history.count >= 3, history.last == "<num>",
              let preposition = history.dropLast().last, preposition == "in" || preposition == "at" else { return [] }
        let digits = before.suffix(8).reversed().drop(while: \.isWhitespace).prefix(while: { !$0.isWhitespace })
        guard (1...2).contains(digits.count), let n = Int(String(digits.reversed())), n > 0 else { return [] }
        let cues = ["meet", "meeting", "see", "start", "starts", "come", "arrive", "leave", "leaving",
                    "finish", "call", "back", "ready", "there", "here", "home", "open", "opens"]
        let clause = history.dropLast(2).reversed().prefix(while: { $0 != "<comma>" })
        guard clause.contains(where: cues.contains) else { return [] }
        if preposition == "at" { return n <= 12 ? ["pm", "am", "on"] : [] }
        return n == 1 ? ["minute", "hour", "day"] : ["minutes", "hours", "days"]
    }

    func recognizes(_ token: String) -> Bool { index[token] != nil || aliases[token] != nil }

    var unconditioned: Prediction { Prediction(model: self, scores: prior, contracted: nil, ingMass: 0) }

    // The short phrase model can only see "will be" in "I will be".
    // Also consult everyday equivalents like "I'll be" and "don't know".
    // This changes the lookup only, never the text around the cursor.
    private static func contractedPair(_ history: [String]) -> (String, String)? {
        guard history.count >= 3 else { return nil }
        let start = history.count - 3
        let subject = history[start]
        let suffix: String
        switch (subject, history[start + 1]) {
        case ("i", "am"):
            suffix = "'m"
        case ("you", "are"), ("we", "are"), ("they", "are"):
            suffix = "'re"
        case ("i", "would"), ("we", "would"), ("you", "would"), ("they", "would"),
             ("he", "would"), ("she", "would"), ("it", "would"):
            suffix = "'d"
        case ("it", "is"), ("there", "is"), ("that", "is"):
            suffix = "'s"
        case ("do", "not"), ("does", "not"), ("did", "not"), ("is", "not"), ("was", "not"),
             ("have", "not"), ("has", "not"), ("had", "not"), ("are", "not"), ("were", "not"),
             ("should", "not"), ("could", "not"), ("would", "not"):
            suffix = "n't"
        case ("can", "not"):
            suffix = "'t"
        case ("will", "not"):
            return ("won't", history[start + 2])
        case ("i", "have"), ("you", "have"), ("we", "have"), ("they", "have"):
            suffix = "'ve"
        case ("i", "will"), ("you", "will"), ("we", "will"), ("they", "will"),
             ("she", "will"), ("he", "will"), ("it", "will"):
            suffix = "'ll"
        default:
            return nil
        }
        return (subject + suffix, history[start + 2])
    }

    struct Prediction: Sendable {
        fileprivate let model: EnglishPredictor
        fileprivate let scores: [Float]
        fileprivate let contracted: (String, String)?
        fileprivate let ingMass: Double

        // Related words share evidence even if a particular phrase is
        // rare. A strong preference for "helping", "letting", "asking"…
        // after "thanks for" also favors "reading" over "ready".
        func endingBonus(for word: String) -> Double {
            guard ingMass > 0.10, word.count >= 5, word.hasSuffix("ing") else { return 0 }
            return min(1, 2.5 * (ingMass - 0.10))
        }

        func logProbabilities(for lower: String) -> (context: Double, prior: Double)? {
            guard let i = model.index[lower] else { return nil }
            return (Double(scores[i]), Double(model.prior[i]))
        }

        private func logFrequency(_ lower: String, rank: Int?) -> Double {
            let position = rank ?? (lower == "i" || lower == "a" ? 1 : 45_000)
            return -log(Double(position + 6) * 10)
        }

        // Log scores let the caller compare a spelling, an incomplete word
        // and a neighboring key using the same units. A word outside the
        // learned vocabulary falls back to the bundled frequency list.
        func languageScore(_ lower: String, rank: Int?, fit: Double) -> Double {
            let frequency = logFrequency(lower, rank: rank)
            let evidence = logProbabilities(for: lower)
            let prior = evidence?.prior ?? (frequency - 1.2)
            let contextual = evidence?.context ?? prior
            return 0.60 * contextual + 0.10 * prior + 0.20 * frequency + 0.20 * fit
        }

        // While the prefix is short, either model can have decisive
        // evidence. Mix their probabilities before taking a logarithm.
        func continuationScore(_ lower: String, rank: Int?, fit: Double,
                               context: SurroundingContext, contextModel: ContextLanguageModel) -> Double {
            var evidence = fit
            var specificity = 0.0
            if let previous = context.previous1, !context.afterClauseBreak {
                // A missing "she'll …" pair can borrow evidence from "will …".
                if previous.hasSuffix("'ll") {
                    evidence = max(evidence, contextModel.bigramGain("will", lower))
                }
                // Reward strong, specific triples such as "GPS and Wi-Fi"
                // over words that follow almost any use of "and".
                if context.previous2 != nil, fit >= 7 {
                    let pair = contextModel.bigramGain(previous, lower)
                    specificity = min(1.2, 0.20 * max(0, fit - pair - 2))
                }
            }
            // Fit can include an extra point for a recently used word.
            var phraseLogProbability = min(0, evidence + contextModel.logMin)
            if let contracted,
               let alternative = contextModel.trigramLogProbability(contracted.0, contracted.1, lower) {
                phraseLogProbability = max(phraseLogProbability, alternative)
            }
            let frequency = logFrequency(lower, rank: rank)
            let neural = logProbabilities(for: lower)?.context ?? (frequency - 1.2)
            // Favor sentence context for short continuations. The
            // phrase component can still surface a strong local match.
            let mixture = log(0.80 * exp(neural) + 0.20 * exp(phraseLogProbability))
            return mixture + 0.02 * frequency + 0.04 * evidence + specificity
        }

        func mostLikely(prefix: String = "", limit: Int) -> [String] {
            guard limit > 0 else { return [] }
            let foldedPrefix = model.language == .english ? prefix : model.alphabet.fold(prefix)
            var best = [Int]()
            var cutoff = -Float.infinity
            func consider(_ id: Int) {
                guard scores[id] > cutoff else { return }
                let word = model.words[id]
                let matches: Bool
                if prefix.isEmpty {
                    matches = true
                } else if word != prefix && word.hasPrefix(prefix) {
                    matches = true
                } else if model.language != .english {
                    let folded = model.foldedWords[id]
                    matches = folded != foldedPrefix && folded.hasPrefix(foldedPrefix)
                } else {
                    matches = false
                }
                guard matches, !SwipeLexicon.isExcludedCompletion(word) else { return }
                let at = best.firstIndex(where: { scores[$0] < scores[id] }) ?? best.count
                best.insert(id, at: at)
                if best.count > limit { best.removeLast() }
                if best.count == limit { cutoff = scores[best[limit - 1]] }
            }
            if prefix.isEmpty {
                for id in EnglishPredictor.special.count..<scores.count { consider(id) }
            } else if let firstChar = prefix.first, let bucketIdx = model.alphabet.keyIndex(for: firstChar) {
                for id in model.byInitial[bucketIdx] { consider(id) }
            }
            return best.map { model.words[$0] }
        }
    }

    func predict(history: [String]) -> Prediction {
        var scores = storage.withUnsafeBytes { raw in
            logits(history: history, using: raw.bindMemory(to: Int8.self))
        }
        // Subtract log(sum(exp(logit))) for comparable probabilities.
        let peak = vDSP.maximum(scores)
        var n = Int32(scores.count)
        var exponentials = [Float](repeating: 0, count: scores.count)
        var ingMass = 0.0
        scores.withUnsafeMutableBufferPointer { buffer in
            let values = buffer.baseAddress!
            var offset = -peak
            vDSP_vsadd(values, 1, &offset, values, 1, vDSP_Length(n))
            vvexpf(&exponentials, values, &n)
            let sum = vDSP.sum(exponentials)
            if !ingWords.isEmpty {
                ingMass = Double(ingWords.reduce(Float.zero) { $0 + exponentials[$1] } / sum)
            }
            offset = -log(sum)
            vDSP_vsadd(values, 1, &offset, values, 1, vDSP_Length(n))
        }
        let contracted = language == .english ? Self.contractedPair(history) : nil
        return Prediction(model: self, scores: scores, contracted: contracted, ingMass: ingMass)
    }

    private func logits(history: [String], using bytes: UnsafeBufferPointer<Int8>) -> [Float] {
        var x = [Float](repeating: 0, count: historySize * embeddings.columns)
        let prefix = history.suffix(historySize)
        for i in 0..<historySize {
            let pos = i - historySize + prefix.count
            let id: Int
            if pos < 0 {
                id = 0
            } else {
                let token = prefix[prefix.startIndex + pos]
                id = aliases[token] ?? index[token] ?? 1
            }
            let offset = embeddings.offset + id * embeddings.columns
            for j in 0..<embeddings.columns {
                x[i * embeddings.columns + j] = Float(bytes[offset + j]) * embeddings.scales[id]
            }
        }
        // One scratch tile is reused by all three layers of this request.
        var tile = [Float](repeating: 0, count: 24_576)
        var h = first.apply(x, using: bytes, tile: &tile)
        for i in h.indices { h[i] = max(h[i], 0) }
        var z = second.apply(h, using: bytes, tile: &tile)
        for i in z.indices { z[i] = tanh(z[i]) }
        return output.apply(z, using: bytes, tile: &tile)
    }

    private struct ByteMatrix {
        let columns: Int
        let offset: Int
        let scales: [Float]
    }

    private struct Dense {
        let weights: ByteMatrix
        let bias: [Float]

        // Decode at most 96 KiB at a time. Matrix ranges were validated
        // when reading the model. All pointers stay inside the Data access.
        func apply(_ x: [Float], using bytes: UnsafeBufferPointer<Int8>, tile: inout [Float]) -> [Float] {
            let columns = weights.columns
            let rows = min(bias.count, tile.count / columns)
            var y = [Float](repeating: 0, count: bias.count)
            let source = bytes.baseAddress! + weights.offset
            y.withUnsafeMutableBufferPointer { destination in
                for row in stride(from: 0, to: bias.count, by: rows) {
                    let count = min(rows, bias.count - row)
                    vDSP_vflt8(source + row * columns, 1, &tile, 1, vDSP_Length(count * columns))
                    vDSP_mmul(tile, 1, x, 1, destination.baseAddress! + row, 1,
                              vDSP_Length(count), 1, vDSP_Length(columns))
                }
            }
            y.withUnsafeMutableBufferPointer { buffer in
                let values = buffer.baseAddress!
                vDSP_vma(values, 1, weights.scales, 1, bias, 1, values, 1, vDSP_Length(buffer.count))
            }
            return y
        }
    }

    // The bundled format is little-endian and tightly packed. Copy floats
    // to aligned storage and check dimensions before allocating each array.
    private struct Reader {
        let data: Data
        var offset = 0

        mutating func byte() -> Int? {
            guard offset < data.count else { return nil }
            defer { offset += 1 }
            return Int(data[data.startIndex + offset])
        }

        mutating func integer() -> Int? {
            guard let lo = byte(), let hi = byte() else { return nil }
            return lo | hi << 8
        }

        mutating func string(_ count: Int) -> String? {
            guard count <= data.count - offset else { return nil }
            let start = data.startIndex + offset
            offset += count
            return String(bytes: data[start..<(start + count)], encoding: .utf8)
        }

        mutating func floats(_ count: Int) -> [Float]? {
            let bytes = count * MemoryLayout<Float>.size
            guard bytes <= data.count - offset else { return nil }
            var values = [Float](repeating: 0, count: count)
            let start = data.startIndex + offset
            _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0, from: start..<(start + bytes)) }
            offset += bytes
            guard values.allSatisfy(\.isFinite) else { return nil }
            return values
        }

        mutating func dense(_ rows: Int, _ columns: Int) -> Dense? {
            guard let weights = matrix(rows, columns), let bias = floats(rows) else { return nil }
            return Dense(weights: weights, bias: bias)
        }

        mutating func matrix(_ rows: Int, _ columns: Int) -> ByteMatrix? {
            let count = rows * columns
            guard let scales = floats(rows), scales.allSatisfy({ $0 > 0 }),
                  count <= data.count - offset else { return nil }
            defer { offset += count }
            return ByteMatrix(columns: columns, offset: offset, scales: scales)
        }
    }
}
