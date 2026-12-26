import Foundation

private final class ContextModelResources: NSObject {}

/// Transient snapshot of the words immediately before and after the cursor.
/// Extracted from the host text field's live context and never stored or persisted.
struct SurroundingContext: Equatable, Sendable {
    let previous2: String?
    let previous1: String?
    let next1: String?
    let next2: String?
    let atSentenceStart: Bool
    let afterClauseBreak: Bool
    let beforeClauseBreak: Bool
    let nearbyWords: Set<String>
    let recentWords: Set<String>

    static let empty = SurroundingContext(
        previous2: nil,
        previous1: nil,
        next1: nil,
        next2: nil,
        atSentenceStart: false,
        afterClauseBreak: false,
        beforeClauseBreak: false,
        nearbyWords: [],
        recentWords: []
    )

    var hasNeighborWords: Bool {
        previous1 != nil || next1 != nil
    }

    static func extract(before: String?, after: String?, language: KeyboardLanguage = .english) -> SurroundingContext {
        let beforeWindow = String((before ?? "").suffix(300))
        let afterWindow = String((after ?? "").prefix(150))

        let left = parseLeft(beforeWindow, language: language)
        let right = parseRight(afterWindow, language: language)

        var nearby = Set<String>()
        var recent = Set<String>()
        collectContextWords(in: beforeWindow, language: language, nearby: &nearby, recent: &recent)
        collectContextWords(in: afterWindow, language: language, nearby: &nearby, recent: &recent)
        if let p1 = left.previous1 { nearby.remove(p1) }
        if let n1 = right.next1 { nearby.remove(n1) }

        return SurroundingContext(
            previous2: left.previous2,
            previous1: left.previous1,
            next1: right.next1,
            next2: right.next2,
            atSentenceStart: left.atSentenceStart,
            afterClauseBreak: left.afterClauseBreak,
            beforeClauseBreak: right.beforeClauseBreak,
            nearbyWords: nearby,
            recentWords: recent
        )
    }

    private struct LeftParse {
        var previous2: String?
        var previous1: String?
        var atSentenceStart: Bool
        var afterClauseBreak: Bool
    }

    private struct RightParse {
        var next1: String?
        var next2: String?
        var beforeClauseBreak: Bool
    }

    private static func isSentenceBoundary(_ c: Character, language: KeyboardLanguage = .english) -> Bool {
        if language == .greek && c == ";" { return true }
        return c.isNewline || ".!?…؟".contains(c)
    }

    private static func isClausePunctuation(_ c: Character, language: KeyboardLanguage = .english) -> Bool {
        if language == .greek && c == ";" { return false }
        return ",;:،؛—–".contains(c)
    }

    private static func isWordChar(_ c: Character) -> Bool {
        c.isLetter || c == "'" || c == "’"
    }

    private static func normalizeToken(_ raw: String, language: KeyboardLanguage) -> String? {
        let replaced = raw.replacingOccurrences(of: "’", with: "'")
        let lowered = language.lowercased(replaced)
        let trimmed = lowered.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        guard !trimmed.isEmpty else { return nil }
        if language == .english {
            guard trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { return nil }
            return trimmed
        }
        guard trimmed.allSatisfy({ language.isLanguageLetter($0) }) else { return nil }
        return trimmed
    }

    private static func parseLeft(_ text: String, language: KeyboardLanguage) -> LeftParse {
        let chars = Array(text)
        var i = chars.count - 1
        var afterClauseBreak = false

        // Skip trailing horizontal whitespace and opening quotes/parens immediately before cursor.
        while i >= 0 && (chars[i] == " " || chars[i] == "\t" || "([{\"“‘'«„".contains(chars[i])) {
            i -= 1
        }
        if i < 0 {
            return LeftParse(previous2: nil, previous1: nil, atSentenceStart: true, afterClauseBreak: false)
        }
        if isSentenceBoundary(chars[i], language: language) {
            return LeftParse(previous2: nil, previous1: nil, atSentenceStart: true, afterClauseBreak: false)
        }
        // Check for sentence-ending punctuation inside closing quotes/parens (e.g. `Test?" `).
        if "\"'”’)]}»".contains(chars[i]) {
            var j = i
            while j >= 0 && "\"'”’)]}»".contains(chars[j]) { j -= 1 }
            if j < 0 || isSentenceBoundary(chars[j], language: language) {
                return LeftParse(previous2: nil, previous1: nil, atSentenceStart: true, afterClauseBreak: false)
            }
            i = j
        }
        if isClausePunctuation(chars[i], language: language) {
            afterClauseBreak = true
            while i >= 0 && (isClausePunctuation(chars[i], language: language) || chars[i] == " " || chars[i] == "\t" || "\"'”’)]}»".contains(chars[i])) {
                i -= 1
            }
            if i < 0 || isSentenceBoundary(chars[i], language: language) {
                return LeftParse(previous2: nil, previous1: nil, atSentenceStart: true, afterClauseBreak: false)
            }
        }

        // Read previous1.
        guard let (w1, nextIndex) = readWordBackward(chars, from: i, language: language) else {
            return LeftParse(previous2: nil, previous1: nil, atSentenceStart: false, afterClauseBreak: afterClauseBreak)
        }

        // Read previous2 if within the same clause.
        var j = nextIndex
        while j >= 0 && (chars[j] == " " || chars[j] == "\t" || "([{\"“‘'«„".contains(chars[j])) {
            j -= 1
        }
        var w2: String? = nil
        if j >= 0 && !isSentenceBoundary(chars[j], language: language) && !isClausePunctuation(chars[j], language: language) {
            if let (word, _) = readWordBackward(chars, from: j, language: language) {
                w2 = word
            }
        }
        return LeftParse(previous2: w2, previous1: w1, atSentenceStart: false, afterClauseBreak: afterClauseBreak)
    }

    private static func readWordBackward(_ chars: [Character], from start: Int, language: KeyboardLanguage) -> (String, Int)? {
        var i = start
        while i >= 0 && "\"'”’)]}»".contains(chars[i]) {
            if isWordChar(chars[i]) && chars[i] != "'" && chars[i] != "’" { break }
            i -= 1
        }
        let end = i
        while i >= 0 && isWordChar(chars[i]) {
            i -= 1
        }
        guard i < end else { return nil }
        // Don't extract a fragment attached to digits or symbols (like foo_bar or test123).
        if i >= 0 && (chars[i].isNumber || chars[i] == "_" || chars[i] == "/" || chars[i] == "@") {
            return nil
        }
        let raw = String(chars[(i + 1)...end])
        guard let token = normalizeToken(raw, language: language) else { return nil }
        return (token, i)
    }

    private static func parseRight(_ text: String, language: KeyboardLanguage) -> RightParse {
        let chars = Array(text)
        var i = 0
        while i < chars.count && (chars[i] == " " || chars[i] == "\t") {
            i += 1
        }
        guard i < chars.count else {
            return RightParse(next1: nil, next2: nil, beforeClauseBreak: false)
        }
        if isSentenceBoundary(chars[i]) || isClausePunctuation(chars[i]) || ")]}”’»".contains(chars[i]) {
            return RightParse(next1: nil, next2: nil, beforeClauseBreak: true)
        }
        // Distinguish opening straight quotes followed by a word (e.g. ` "going now"`)
        // from closing quotes that terminate the current phrase (e.g. `" and then`).
        if chars[i] == "\"" || chars[i] == "'" {
            var peek = i
            while peek < chars.count && "([{\"“‘'«„".contains(chars[peek]) {
                peek += 1
            }
            guard peek < chars.count && chars[peek].isLetter else {
                return RightParse(next1: nil, next2: nil, beforeClauseBreak: true)
            }
        }
        while i < chars.count && "([{\"“‘'«„".contains(chars[i]) {
            i += 1
        }
        guard let (w1, afterW1) = readWordForward(chars, from: i, language: language) else {
            return RightParse(next1: nil, next2: nil, beforeClauseBreak: false)
        }
        var j = afterW1
        while j < chars.count && (chars[j] == " " || chars[j] == "\t") {
            j += 1
        }
        var w2: String? = nil
        if j < chars.count && !isSentenceBoundary(chars[j]) && !isClausePunctuation(chars[j]) {
            if let (word, _) = readWordForward(chars, from: j, language: language) {
                w2 = word
            }
        }
        return RightParse(next1: w1, next2: w2, beforeClauseBreak: false)
    }

    private static func readWordForward(_ chars: [Character], from start: Int, language: KeyboardLanguage) -> (String, Int)? {
        var i = start
        while i < chars.count && isWordChar(chars[i]) {
            i += 1
        }
        guard i > start else { return nil }
        if i < chars.count && (chars[i].isNumber || chars[i] == "_" || chars[i] == "/" || chars[i] == "@") {
            return nil
        }
        let raw = String(chars[start..<i])
        guard let token = normalizeToken(raw, language: language) else { return nil }
        return (token, i)
    }

    private static func collectContextWords(in text: String, language: KeyboardLanguage,
                                            nearby: inout Set<String>, recent: inout Set<String>) {
        var current = ""
        func flush() {
            guard current.count >= 2, let normalized = normalizeToken(current, language: language), normalized.count >= 2 else { return }
            recent.insert(normalized)
            if normalized.count >= 4 {
                nearby.insert(normalized)
            }
        }
        for ch in text {
            if isWordChar(ch) {
                current.append(ch)
            } else {
                flush()
                current.removeAll(keepingCapacity: true)
            }
        }
        flush()
    }
}

/// Compact on-device n-gram and POS language model loaded from ContextModel.bin.
/// Reads sorted n-gram tables directly from the memory-mapped file so the keyboard
/// extension keeps clean page-backed storage instead of duplicating tables in heap RAM.
struct ContextLanguageModel: Sendable {
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var activeLanguage: KeyboardLanguage = .english
        private var loadedLanguage: KeyboardLanguage?
        private var loaded: ContextLanguageModel?

        var currentLanguage: KeyboardLanguage {
            lock.withLock { activeLanguage }
        }

        func setActiveLanguage(_ language: KeyboardLanguage) {
            lock.withLock {
                activeLanguage = language
                if loadedLanguage != language {
                    loaded = nil
                    loadedLanguage = nil
                }
            }
        }

        func model(for language: KeyboardLanguage) -> ContextLanguageModel {
            if let cached: ContextLanguageModel = lock.withLock({
                (loadedLanguage == language) ? loaded : nil
            }) {
                return cached
            }
            let url = KeyboardLanguage.resourceURL(
                forResource: language.contextModelResource,
                withExtension: "bin",
                in: Bundle(for: ContextModelResources.self)
            )
            if let url, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
               let parsed = ContextLanguageModel(data: data) {
                lock.withLock {
                    // Only publish when this language is still active; never overwrite activeLanguage.
                    if activeLanguage == language {
                        loaded = parsed
                        loadedLanguage = language
                    }
                }
                return parsed
            }
            if language == .english { assertionFailure("Missing or unreadable ContextModel.bin") }
            // Do not cache an empty fallback while an on-demand language pack is not yet ready.
            return ContextLanguageModel()
        }

        var current: ContextLanguageModel {
            let lang = lock.withLock { activeLanguage }
            return model(for: lang)
        }

        func releaseCachedMemoryIfLoaded() {
            let active = lock.withLock { loaded }
            active?.releaseCachedMemory()
        }

        var isLoaded: Bool {
            guard lock.try() else { return false }
            defer { lock.unlock() }
            return loaded != nil
        }

        func clear() {
            lock.withLock {
                loaded = nil
                loadedLanguage = nil
            }
        }
    }

    private static let cache = Cache()
    static var activeLanguage: KeyboardLanguage { cache.currentLanguage }
    static func setActiveLanguage(_ language: KeyboardLanguage) { cache.setActiveLanguage(language) }
    static var isSharedLoaded: Bool { cache.isLoaded }
    static var shared: ContextLanguageModel { cache.current }
    static func shared(for language: KeyboardLanguage) -> ContextLanguageModel { cache.model(for: language) }
    static func releaseSharedTransientMemory() { cache.releaseCachedMemoryIfLoaded() }
    static func clearCache() { cache.clear() }

    private static let bosID: UInt16 = 0
    private static let eosID: UInt16 = 1

    private static let intentionalDoubles: Set<String> = [
        "that", "had", "is", "very", "so", "really", "too", "much", "more", "ha"
    ]

    private final class PredecessorCache: @unchecked Sendable {
        private let lock = NSLock()
        private var table: (offsets: [UInt32], heads: [UInt16])?

        func heads(for id: UInt16, build: () -> (offsets: [UInt32], heads: [UInt16])) -> [UInt16] {
            let active: (offsets: [UInt32], heads: [UInt16]) = lock.withLock {
                if let table { return table }
                let built = build()
                table = built
                return built
            }
            let idx = Int(id)
            guard idx + 1 < active.offsets.count else { return [] }
            let start = Int(active.offsets[idx])
            let end = Int(active.offsets[idx + 1])
            guard start < end else { return [] }
            return Array(active.heads[start..<end])
        }

        func clear() {
            lock.withLock { table = nil }
        }
    }

    private let storage: Data
    private let vocab: [String]
    private let wordToID: [String: UInt16]
    private let posMasksOffset: Int
    private let posMatrix: [Double] // 8x8 flattened row-major
    private let bigramsOffset: Int
    private let bigramCount: Int
    private let trigramsOffset: Int
    private let trigramCount: Int
    private let predecessorCache = PredecessorCache()
    private var backoffByHistory = [UInt32: Double]()
    let logMin: Double
    private let logMax: Double

    init() {
        storage = Data()
        vocab = []
        wordToID = [:]
        posMasksOffset = 0
        posMatrix = Array(repeating: 0, count: 64)
        bigramsOffset = 0
        bigramCount = 0
        trigramsOffset = 0
        trigramCount = 0
        logMin = -11.5
        logMax = 0.0
    }

    init?(data: Data) {
        let headerSize = 4 + 2 + 4 + 4 + 4 + 4 + 4 // 26 bytes
        guard data.count >= headerSize + 64 else { return nil }

        let parsed: (
            vocab: [String],
            wordToID: [String: UInt16],
            posMasksOffset: Int,
            posMatrix: [Double],
            bigramsOffset: Int,
            bigramCount: Int,
            trigramsOffset: Int,
            trigramCount: Int,
            logMin: Double,
            logMax: Double
        )? = data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let count = rawBuffer.count
            guard base[0] == 0x4D, base[1] == 0x4B, base[2] == 0x4C, base[3] == 0x4D else { return nil } // "MKLM"

            @inline(__always)
            func readUInt16(_ offset: Int) -> UInt16 {
                UInt16(base[offset]) | (UInt16(base[offset + 1]) << 8)
            }
            @inline(__always)
            func readUInt32(_ offset: Int) -> UInt32 {
                UInt32(base[offset])
                    | (UInt32(base[offset + 1]) << 8)
                    | (UInt32(base[offset + 2]) << 16)
                    | (UInt32(base[offset + 3]) << 24)
            }
            @inline(__always)
            func readFloat32(_ offset: Int) -> Float {
                Float(bitPattern: readUInt32(offset))
            }

            let version = readUInt16(4)
            guard version == 1 else { return nil }
            let vocabCount = Int(readUInt32(6))
            guard vocabCount <= Int(UInt16.max) else { return nil }
            let bigramCount = Int(readUInt32(10))
            let trigramCount = Int(readUInt32(14))
            let lmin = Double(readFloat32(18))
            let lmax = Double(readFloat32(22))

            var offset = headerSize
            var matrix = [Double]()
            matrix.reserveCapacity(64)
            for i in 0..<64 {
                let signed = Int8(bitPattern: base[offset + i])
                matrix.append(Double(signed) / 32.0)
            }
            offset += 64

            let masksOffset = offset
            guard offset + vocabCount <= count else { return nil }
            offset += vocabCount

            var words = [String]()
            words.reserveCapacity(vocabCount)
            var map = [String: UInt16](minimumCapacity: vocabCount)
            for i in 0..<vocabCount {
                guard offset < count else { return nil }
                let len = Int(base[offset])
                offset += 1
                guard offset + len <= count else { return nil }
                let slice = UnsafeBufferPointer(start: base.advanced(by: offset), count: len)
                offset += len
                let word = String(decoding: slice, as: UTF8.self)
                words.append(word)
                map[word] = UInt16(i)
            }

            let bOffset = offset
            guard offset + bigramCount * 5 + trigramCount * 7 <= count else { return nil }
            for _ in 0..<bigramCount {
                let w1 = readUInt16(offset)
                let w2 = readUInt16(offset + 2)
                guard w1 < vocabCount, w2 < vocabCount, base[offset + 4] > 0 else { return nil }
                offset += 5
            }

            let tOffset = offset
            for _ in 0..<trigramCount {
                let w1 = readUInt16(offset)
                let w2 = readUInt16(offset + 2)
                let w3 = readUInt16(offset + 4)
                guard w1 < vocabCount, w2 < vocabCount, w3 < vocabCount, base[offset + 6] > 0 else { return nil }
                offset += 7
            }

            return (words, map, masksOffset, matrix, bOffset, bigramCount, tOffset, trigramCount, lmin, lmax)
        }

        guard let parsed else { return nil }
        self.storage = data
        self.vocab = parsed.vocab
        self.wordToID = parsed.wordToID
        self.posMasksOffset = parsed.posMasksOffset
        self.posMatrix = parsed.posMatrix
        self.bigramsOffset = parsed.bigramsOffset
        self.bigramCount = parsed.bigramCount
        self.trigramsOffset = parsed.trigramsOffset
        self.trigramCount = parsed.trigramCount
        self.logMin = parsed.logMin
        self.logMax = parsed.logMax
        indexBackoffWeights()
    }

    // A missing triple isn't the same as an unknown history. If "how are"
    // already assigns nearly all its probability to "you" and "they", don't
    // give "not" the full probability it gets after "are" alone.
    private mutating func indexBackoffWeights() {
        guard trigramCount > 0 else { return }
        // The keys are sorted by history. Accumulate just one group at a time.
        var index = 0
        while index < trigramCount {
            let firstEntry = trigramEntry(at: index)
            let history = (UInt32(firstEntry.w1) << 16) | UInt32(firstEntry.w2)
            let last = firstEntry.w2
            var pairMass = 0.0
            var tripleMass = 0.0
            repeat {
                let entry = trigramEntry(at: index)
                let pair = bigramScore(w1: last, w2: entry.w3)
                if pair > 0 { pairMass += exp(dequantize(pair)) }
                tripleMass += exp(dequantize(entry.score))
                index += 1
            } while index < trigramCount && {
                let next = trigramEntry(at: index)
                return ((UInt32(next.w1) << 16) | UInt32(next.w2)) == history
            }()

            // Redistribute the remaining probability among unseen successors
            // in proportion to their bigram scores. Never boost a missing match.
            guard tripleMass > pairMass, pairMass < 1 else { continue }
            let residual = max(0, 1 - tripleMass) / (1 - pairMass)
            backoffByHistory[history] = log((1 + 4 * residual) / 5)
        }
    }

    private func backoff(first: UInt16, second: UInt16) -> Double {
        backoffByHistory[UInt32(first) << 16 | UInt32(second)] ?? 0
    }

    var isLoaded: Bool { !vocab.isEmpty }

    func releaseCachedMemory() {
        predecessorCache.clear()
    }

    private func dequantize(_ q: UInt8) -> Double {
        logMin + (Double(q - 1) / 254.0) * (logMax - logMin)
    }

    private func bigramEntry(at index: Int) -> (w1: UInt16, w2: UInt16, score: UInt8) {
        storage.withUnsafeBytes { raw in
            let base = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            let o = bigramsOffset + index * 5
            let w1 = UInt16(base[o]) | (UInt16(base[o + 1]) << 8)
            let w2 = UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8)
            return (w1, w2, base[o + 4])
        }
    }

    private func trigramEntry(at index: Int) -> (w1: UInt16, w2: UInt16, w3: UInt16, score: UInt8) {
        storage.withUnsafeBytes { raw in
            let base = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            let o = trigramsOffset + index * 7
            let w1 = UInt16(base[o]) | (UInt16(base[o + 1]) << 8)
            let w2 = UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8)
            let w3 = UInt16(base[o + 4]) | (UInt16(base[o + 5]) << 8)
            return (w1, w2, w3, base[o + 6])
        }
    }

    private func bigramScore(w1: UInt16, w2: UInt16) -> UInt8 {
        guard bigramCount > 0 else { return 0 }
        let target = (UInt32(w1) << 16) | UInt32(w2)
        return storage.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            var lo = 0
            var hi = bigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = bigramsOffset + mid * 5
                let k1 = UInt32(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt32(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                let val = (k1 << 16) | k2
                if val < target {
                    lo = mid + 1
                } else if val > target {
                    hi = mid
                } else {
                    return base[o + 4]
                }
            }
            return 0
        }
    }

    private func trigramScore(w1: UInt16, w2: UInt16, w3: UInt16) -> UInt8 {
        guard trigramCount > 0 else { return 0 }
        let target = (UInt64(w1) << 32) | (UInt64(w2) << 16) | UInt64(w3)
        return storage.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            var lo = 0
            var hi = trigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = trigramsOffset + mid * 7
                let k1 = UInt64(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt64(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                let k3 = UInt64(UInt16(base[o + 4]) | (UInt16(base[o + 5]) << 8))
                let val = (k1 << 32) | (k2 << 16) | k3
                if val < target {
                    lo = mid + 1
                } else if val > target {
                    hi = mid
                } else {
                    return base[o + 6]
                }
            }
            return 0
        }
    }

    private func posTransitionBonus(from w1: UInt16, to w2: UInt16) -> Double {
        let idx1 = Int(w1), idx2 = Int(w2)
        guard idx1 < vocab.count, idx2 < vocab.count else { return 0 }
        let (m1, m2): (UInt8, UInt8) = storage.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return (0, 0) }
            return (base[posMasksOffset + idx1], base[posMasksOffset + idx2])
        }
        guard m1 != 0, m2 != 0 else { return 0 }
        var best = -Double.infinity
        for b1 in 0..<8 where (m1 & (1 << b1)) != 0 {
            let rowOffset = b1 * 8
            for b2 in 0..<8 where (m2 & (1 << b2)) != 0 {
                let score = posMatrix[rowOffset + b2]
                if score > best { best = score }
            }
        }
        return best.isFinite ? best * 0.65 : 0
    }

    func bigramLogProbability(_ first: String, _ second: String) -> Double? {
        let a = first.replacingOccurrences(of: "’", with: "'").lowercased()
        let b = second.replacingOccurrences(of: "’", with: "'").lowercased()
        guard let id1 = wordToID[a], let id2 = wordToID[b] else { return nil }
        let q = bigramScore(w1: id1, w2: id2)
        return q > 0 ? dequantize(q) : nil
    }

    func trigramLogProbability(_ first: String, _ second: String, _ third: String) -> Double? {
        let a = first.replacingOccurrences(of: "’", with: "'").lowercased()
        let b = second.replacingOccurrences(of: "’", with: "'").lowercased()
        let c = third.replacingOccurrences(of: "’", with: "'").lowercased()
        guard let id1 = wordToID[a], let id2 = wordToID[b], let id3 = wordToID[c] else { return nil }
        let q = trigramScore(w1: id1, w2: id2, w3: id3)
        return q > 0 ? dequantize(q) : nil
    }

    /// Returns the non-negative log-probability gain above the model floor for `(first, second)`,
    /// or `0` when the pair is not in the bigram table.
    func bigramGain(_ first: String, _ second: String) -> Double {
        guard isLoaded else { return 0 }
        let a = first.replacingOccurrences(of: "’", with: "'").lowercased()
        let b = second.replacingOccurrences(of: "’", with: "'").lowercased()
        guard let id1 = wordToID[a], let id2 = wordToID[b] else { return 0 }
        let q = bigramScore(w1: id1, w2: id2)
        return q > 0 ? max(0, dequantize(q) - logMin) : 0
    }

    /// Scores how well a two-word sequence `(first, second)` connects to the surrounding words
    /// before `first` and after `second` (excluding the internal `(first, second)` bigram itself).
    func bigramBridgeFit(first: String, second: String, in context: SurroundingContext) -> Double {
        guard isLoaded else { return 0 }
        let a = first.replacingOccurrences(of: "’", with: "'").lowercased()
        let b = second.replacingOccurrences(of: "’", with: "'").lowercased()
        let id1 = wordToID[a]
        let id2 = wordToID[b]
        var total = 0.0

        if let id1 {
            if context.atSentenceStart {
                let q = bigramScore(w1: Self.bosID, w2: id1)
                if q > 0 { total += 0.42 * max(0, dequantize(q) - logMin) }
                if let id2 {
                    let triQ = trigramScore(w1: Self.bosID, w2: id1, w3: id2)
                    if triQ > 0 { total += 0.55 * max(0, dequantize(triQ) - logMin) }
                }
            } else if let p1 = context.previous1, let p1ID = wordToID[p1] {
                let clauseScale = context.afterClauseBreak ? 0.25 : 1.0
                let biQ = bigramScore(w1: p1ID, w2: id1)
                var leftLexical = biQ > 0 ? max(0, dequantize(biQ) - logMin) : 0
                if !context.afterClauseBreak {
                    let p2ID: UInt16?
                    if let p2 = context.previous2 {
                        p2ID = wordToID[p2]
                    } else {
                        p2ID = Self.bosID
                    }
                    if let p2ID {
                        let tri1Q = trigramScore(w1: p2ID, w2: p1ID, w3: id1)
                        if tri1Q > 0 { leftLexical += 0.45 * max(0, dequantize(tri1Q) - logMin) }
                    }
                    if let id2 {
                        let tri2Q = trigramScore(w1: p1ID, w2: id1, w3: id2)
                        if tri2Q > 0 { leftLexical += 0.60 * max(0, dequantize(tri2Q) - logMin) }
                    }
                }
                if leftLexical > 0 {
                    total += clauseScale * leftLexical
                } else {
                    total += clauseScale * posTransitionBonus(from: p1ID, to: id1)
                }
            }
        }

        if let id2 {
            if !context.beforeClauseBreak, let n1 = context.next1, let n1ID = wordToID[n1] {
                let rightBiQ = bigramScore(w1: id2, w2: n1ID)
                var rightLexical = rightBiQ > 0 ? max(0, dequantize(rightBiQ) - logMin) : 0
                if let id1 {
                    let triQ = trigramScore(w1: id1, w2: id2, w3: n1ID)
                    if triQ > 0 { rightLexical += 0.60 * max(0, dequantize(triQ) - logMin) }
                }
                if let n2 = context.next2, let n2ID = wordToID[n2] {
                    let tri2Q = trigramScore(w1: id2, w2: n1ID, w3: n2ID)
                    if tri2Q > 0 { rightLexical += 0.35 * max(0, dequantize(tri2Q) - logMin) }
                }
                if rightLexical > 0 {
                    total += rightLexical
                } else {
                    total += posTransitionBonus(from: id2, to: n1ID)
                }
            } else if context.beforeClauseBreak {
                let eosQ = bigramScore(w1: id2, w2: Self.eosID)
                if eosQ > 0 { total += 0.35 * max(0, dequantize(eosQ) - logMin) }
                if let id1 {
                    let endTriQ = trigramScore(w1: id1, w2: id2, w3: Self.eosID)
                    if endTriQ > 0 { total += 0.45 * max(0, dequantize(endTriQ) - logMin) }
                }
            }
        }

        return total
    }

    /// Returns completions for `secondPrefix` that commonly follow `first`, ranked by bigram gain
    /// and any surrounding trigram/right-context fit.
    func bigramCompletions(after first: String, prefix secondPrefix: String,
                           in context: SurroundingContext = .empty,
                           limit: Int = 4) -> [(word: String, gain: Double)] {
        guard isLoaded, limit > 0, !secondPrefix.isEmpty else { return [] }
        let a = first.replacingOccurrences(of: "’", with: "'").lowercased()
        let lowerPrefix = secondPrefix.replacingOccurrences(of: "’", with: "'").lowercased()
        guard let id1 = wordToID[a] else { return [] }

        let prevID: UInt16?
        if context.atSentenceStart {
            prevID = Self.bosID
        } else if !context.afterClauseBreak, let p1 = context.previous1 {
            prevID = wordToID[p1]
        } else {
            prevID = nil
        }
        let nextID: UInt16? = !context.beforeClauseBreak ? context.next1.flatMap { wordToID[$0] } : nil

        var scored = [(word: String, gain: Double)]()
        for idx in bigramRange(forFirst: id1) {
            let entry = bigramEntry(at: idx)
            let w2ID = entry.w2
            guard w2ID >= 2 else { continue }
            let word = vocab[Int(w2ID)]
            guard word.hasPrefix(lowerPrefix), word != lowerPrefix,
                  !SwipeLexicon.isExcludedCompletion(word) else { continue }
            var score = max(0, dequantize(entry.score) - logMin)
            if let prevID {
                let triQ = trigramScore(w1: prevID, w2: id1, w3: w2ID)
                if triQ > 0 { score += 0.45 * max(0, dequantize(triQ) - logMin) }
            }
            if let nextID {
                let rightBiQ = bigramScore(w1: w2ID, w2: nextID)
                if rightBiQ > 0 { score += 0.35 * max(0, dequantize(rightBiQ) - logMin) }
                let rightTriQ = trigramScore(w1: id1, w2: w2ID, w3: nextID)
                if rightTriQ > 0 { score += 0.45 * max(0, dequantize(rightTriQ) - logMin) }
            }
            scored.append((SwipeLexicon.displayWord(word), score))
        }
        scored.sort { lhs, rhs in
            if abs(lhs.gain - rhs.gain) > 0.0001 { return lhs.gain > rhs.gain }
            return lhs.word < rhs.word
        }
        if scored.count > limit {
            return Array(scored.prefix(limit))
        }
        return scored
    }

    // Average probabilities with four times the weight on the longer history.
    // Normalize so mixed scores and bigram-only backoff share the same scale.
    private func combinedGain(bigram: Double, trigram: Double) -> Double {
        guard trigram > 0 else { return bigram }
        return log((exp(bigram) + 4 * exp(trigram)) / 5)
    }

    /// Returns a contextual fit score in nats (higher = better match to surrounding words).
    /// Zero means neutral/no contextual evidence; negative values indicate mild grammatical clash.
    func contextualFit(for candidate: String, in context: SurroundingContext, matchingPrefixLength: Int = 0) -> Double {
        guard isLoaded else { return 0 }
        let lower = SwipeLexicon.lexicalKey(candidate.replacingOccurrences(of: "’", with: "'"))
        var total = 0.0

        // Document-local repetition boost for content words already mentioned nearby.
        if lower.count >= 4 && context.nearbyWords.contains(lower) {
            total += 1.0
        }

        guard let cID = wordToID[lower] else { return total }

        // 1. Left context (sentence start, or previous 1-2 words).
        if context.atSentenceStart {
            let q = bigramScore(w1: Self.bosID, w2: cID)
            if q > 0 {
                total += 0.42 * max(0, dequantize(q) - logMin)
            }
        } else if let p1 = context.previous1, let p1ID = wordToID[p1] {
            let clauseScale = context.afterClauseBreak ? 0.25 : 1.0
            let biQ = bigramScore(w1: p1ID, w2: cID)
            var leftLexical = 0.0
            if biQ > 0 {
                leftLexical += max(0, dequantize(biQ) - logMin)
            }
            if !context.afterClauseBreak {
                let p2ID: UInt16?
                if let p2 = context.previous2 {
                    p2ID = wordToID[p2]
                } else {
                    p2ID = Self.bosID
                }
                if let p2ID {
                    let triQ = trigramScore(w1: p2ID, w2: p1ID, w3: cID)
                    if triQ > 0 {
                        leftLexical = combinedGain(bigram: leftLexical, trigram: dequantize(triQ) - logMin)
                    } else if leftLexical > 0 && matchingPrefixLength < 3 {
                        // Several matching letters are stronger evidence for
                        // a rare completion than its absence from a pruned triple list.
                        leftLexical = max(0, leftLexical + backoff(first: p2ID, second: p1ID))
                    }
                }
            }
            // Zero after discounting is still a measured pair. Only fall
            // back to part of speech if there was no lexical evidence.
            if biQ > 0 || leftLexical > 0 {
                total += clauseScale * leftLexical
            } else {
                total += clauseScale * posTransitionBonus(from: p1ID, to: cID)
            }
        }

        // 2. Right context (next 1-2 words after cursor, or end-of-clause).
        if !context.beforeClauseBreak, let n1 = context.next1, let n1ID = wordToID[n1] {
            let rightBiQ = bigramScore(w1: cID, w2: n1ID)
            var rightLexical = 0.0
            if rightBiQ > 0 {
                rightLexical += max(0, dequantize(rightBiQ) - logMin)
            }
            if !context.afterClauseBreak {
                let leftID: UInt16?
                if context.atSentenceStart {
                    leftID = Self.bosID
                } else if let p1 = context.previous1 {
                    leftID = wordToID[p1]
                } else {
                    leftID = nil
                }
                if let leftID {
                    let spanQ = trigramScore(w1: leftID, w2: cID, w3: n1ID)
                    if spanQ > 0 {
                        rightLexical += 0.60 * max(0, dequantize(spanQ) - logMin)
                    }
                }
            }
            if let n2 = context.next2, let n2ID = wordToID[n2] {
                let rightTriQ = trigramScore(w1: cID, w2: n1ID, w3: n2ID)
                if rightTriQ > 0 {
                    rightLexical += 0.40 * max(0, dequantize(rightTriQ) - logMin)
                }
            }
            if rightLexical > 0 {
                total += rightLexical
            } else {
                total += posTransitionBonus(from: cID, to: n1ID)
            }
        } else if context.beforeClauseBreak {
            let eosQ = bigramScore(w1: cID, w2: Self.eosID)
            if eosQ > 0 {
                total += 0.35 * max(0, dequantize(eosQ) - logMin)
            }
            if !context.afterClauseBreak, let p1 = context.previous1, let p1ID = wordToID[p1] {
                let endTriQ = trigramScore(w1: p1ID, w2: cID, w3: Self.eosID)
                if endTriQ > 0 {
                    total += 0.45 * max(0, dequantize(endTriQ) - logMin)
                }
            }
        }

        // Gentle tie-breaker against accidental immediate word repetition.
        if !context.afterClauseBreak, let p1 = context.previous1, lower == p1,
           !Self.intentionalDoubles.contains(lower) {
            total -= 0.65
        }

        return total
    }

    /// Cost adjustment for swipe decoding (negative = better).
    /// Smoothly compresses large combined left+right scores so two strong candidates
    /// never clip to the same flat ceiling while still bounding maximum override.
    func swipeCostAdjustment(for candidate: String, in context: SurroundingContext) -> Double {
        let fit = contextualFit(for: candidate, in: context)
        let bonus = fit >= 0
            ? 1.15 * tanh(fit / 14.0)
            : max(-0.18, 0.085 * fit)
        return -bonus
    }

    /// Tight upper bounds on the bonus (`-min(adjustment)`) and penalty (`max(adjustment)`)
    /// returned by `swipeCostAdjustment(for:in:)` for any word in `context`, enabling exact
    /// branch-and-bound pruning in `SwipeDecoder` with identical top-3 results.
    func swipeCostBounds(in context: SurroundingContext) -> (maxBonus: Double, maxPenalty: Double) {
        guard isLoaded else { return (0, 0) }
        if context.atSentenceStart && !context.hasNeighborWords
            && !context.beforeClauseBreak && context.nearbyWords.isEmpty {
            let maxFit = 0.42 * max(0.0, logMax - logMin)
            return (1.15 * tanh(maxFit / 14.0), 0.0)
        }
        return (1.15, 0.18)
    }

    /// Cost adjustment for tap spelling recovery (negative = better).
    func correctionCostAdjustment(for candidate: String, in context: SurroundingContext) -> Double {
        Self.correctionCostAdjustment(fit: contextualFit(for: candidate, in: context))
    }

    static func correctionCostAdjustment(fit: Double) -> Double {
        fit >= 0 ? -1.85 * tanh(fit / 14.0) : min(0.20, -0.12 * fit)
    }

    /// Predicts likely next words given the surrounding context (used when prefix is empty).
    func nextWordPredictions(in context: SurroundingContext, limit: Int = 6,
                             matching accepts: (String) -> Bool = { _ in true }) -> [String] {
        guard isLoaded, limit > 0 else { return [] }
        // Successor IDs are sorted in both tables. Merge the two ranges in
        // order and keep only the requested winners. This is also used on the
        // tap path, where sorting thousands of words after "the" is expensive.
        let opening = context.atSentenceStart || context.afterClauseBreak
        let head = opening ? Self.bosID : context.previous1.flatMap { wordToID[$0] }
        let history = context.previous2 == nil ? Self.bosID : context.previous2.flatMap { wordToID[$0] }
        let pairs = head.map(bigramRange(forFirst:)) ?? 0..<0
        let triples: Range<Int>
        let adjustment: Double
        if !opening, let history, let head {
            triples = trigramRange(forFirst: history, second: head)
            adjustment = backoff(first: history, second: head)
        } else {
            triples = 0..<0
            adjustment = 0
        }

        let next = context.beforeClauseBreak ? nil : context.next1.flatMap { wordToID[$0] }
        let right = next.map(predecessors(of:)) ?? []
        var b = pairs.lowerBound, t = triples.lowerBound, r = right.startIndex
        var best = [(word: String, score: Double)]()
        while b < pairs.upperBound || t < triples.upperBound || r < right.endIndex {
            let pairEntry = b < pairs.upperBound ? bigramEntry(at: b) : nil
            let tripleEntry = t < triples.upperBound ? trigramEntry(at: t) : nil
            let pairID = pairEntry?.w2 ?? UInt16.max
            let tripleID = tripleEntry?.w3 ?? UInt16.max
            let rightID = r < right.endIndex ? right[r] : UInt16.max
            let id = min(pairID, tripleID, rightID)
            let pair = (id == pairID ? pairEntry.map { dequantize($0.score) - logMin } : nil) ?? 0
            let triple = (id == tripleID ? tripleEntry.map { dequantize($0.score) - logMin } : nil) ?? 0
            if id == pairID { b += 1 }
            if id == tripleID { t += 1 }
            if id == rightID { r += 1 }
            guard id >= 2 else { continue }

            let word = vocab[Int(id)]
            if !context.afterClauseBreak && word == context.previous1 { continue }
            guard accepts(word) else { continue }
            let score: Double
            if next != nil {
                score = contextualFit(for: word, in: context)
            } else {
                score = triple > 0 ? combinedGain(bigram: pair, trigram: triple) : max(0, pair + adjustment)
            }
            if best.count == limit, score < best[limit - 1].score { continue }
            guard !SwipeLexicon.isExcludedCompletion(word) else { continue }
            let display = SwipeLexicon.displayWord(word)
            let position = best.firstIndex {
                score > $0.score || (score == $0.score && display < $0.word)
            } ?? best.count
            if position < limit {
                best.insert((display, score), at: position)
                if best.count > limit { best.removeLast() }
            }
        }
        return best.map(\.word)
    }

    /// Predicts completions matching a lowercase prefix using surrounding context.
    func prefixPredictions(for prefix: String, in context: SurroundingContext, limit: Int = 8) -> [(word: String, fit: Double)] {
        guard isLoaded, limit > 0, !prefix.isEmpty else { return [] }
        let lowerPrefix = prefix.replacingOccurrences(of: "’", with: "'").lowercased()
        var candidateIDs = Set<UInt16>()

        func collectBigrams(of headID: UInt16) {
            let range = bigramRange(forFirst: headID)
            for idx in range {
                let w2 = bigramEntry(at: idx).w2
                guard w2 >= 2 else { continue }
                let w = vocab[Int(w2)]
                if w.hasPrefix(lowerPrefix) && w != lowerPrefix {
                    candidateIDs.insert(w2)
                }
            }
        }

        func collectTrigrams(of firstID: UInt16, _ secondID: UInt16) {
            let range = trigramRange(forFirst: firstID, second: secondID)
            for idx in range {
                let w3 = trigramEntry(at: idx).w3
                guard w3 >= 2 else { continue }
                let w = vocab[Int(w3)]
                if w.hasPrefix(lowerPrefix) && w != lowerPrefix {
                    candidateIDs.insert(w3)
                }
            }
        }

        if context.atSentenceStart {
            collectBigrams(of: Self.bosID)
        } else if let p1 = context.previous1, let p1ID = wordToID[p1] {
            collectBigrams(of: p1ID)
            if !context.afterClauseBreak {
                let p2ID: UInt16?
                if let p2 = context.previous2 {
                    p2ID = wordToID[p2]
                } else {
                    p2ID = Self.bosID
                }
                if let p2ID { collectTrigrams(of: p2ID, p1ID) }
            }
        }

        if !context.beforeClauseBreak, let next = context.next1, let id = wordToID[next] {
            for head in predecessors(of: id) where head >= 2 {
                let word = vocab[Int(head)]
                if word.hasPrefix(lowerPrefix) && word != lowerPrefix { candidateIDs.insert(head) }
            }
        }

        var scored = [(word: String, fit: Double)]()
        scored.reserveCapacity(candidateIDs.count)
        for id in candidateIDs {
            let word = vocab[Int(id)]
            guard !SwipeLexicon.isExcludedCompletion(word) else { continue }
            let fit = contextualFit(for: word, in: context, matchingPrefixLength: lowerPrefix.count)
            if fit > 0.5 {
                scored.append((SwipeLexicon.displayWord(word), fit))
            }
        }
        scored.sort { lhs, rhs in
            if abs(lhs.fit - rhs.fit) > 0.0001 { return lhs.fit > rhs.fit }
            return lhs.word < rhs.word
        }
        if scored.count > limit {
            return Array(scored.prefix(limit))
        }
        return scored
    }

    private func predecessors(of id: UInt16) -> [UInt16] {
        guard bigramCount > 0 else { return [] }
        return predecessorCache.heads(for: id) {
            // Invert the pairs on first reverse lookup so editing before a word can
            // consider right-side candidates without keeping the index resident on launch.
            var offsets = Array(repeating: UInt32(0), count: vocab.count + 1)
            storage.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for i in 0..<bigramCount {
                    let o = bigramsOffset + i * 5
                    let tail = Int(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                    offsets[tail + 1] += 1
                }
            }
            for i in 1..<offsets.count { offsets[i] += offsets[i - 1] }
            let finalOffsets = offsets
            var heads = Array(repeating: UInt16(0), count: bigramCount)
            storage.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for i in 0..<bigramCount {
                    let o = bigramsOffset + i * 5
                    let head = UInt16(base[o]) | (UInt16(base[o + 1]) << 8)
                    let tail = Int(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                    let dst = Int(offsets[tail])
                    heads[dst] = head
                    offsets[tail] = UInt32(dst + 1)
                }
            }
            return (finalOffsets, heads)
        }
    }

    private func bigramRange(forFirst w1: UInt16) -> Range<Int> {
        guard bigramCount > 0 else { return 0..<0 }
        let lowerBoundKey = UInt32(w1) << 16
        let upperBoundKey = (UInt32(w1) << 16) | 0xFFFF
        return storage.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0..<0 }
            var lo = 0
            var hi = bigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = bigramsOffset + mid * 5
                let k1 = UInt32(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt32(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                if ((k1 << 16) | k2) < lowerBoundKey { lo = mid + 1 } else { hi = mid }
            }
            let start = lo
            hi = bigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = bigramsOffset + mid * 5
                let k1 = UInt32(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt32(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                if ((k1 << 16) | k2) <= upperBoundKey { lo = mid + 1 } else { hi = mid }
            }
            return start..<lo
        }
    }

    private func trigramRange(forFirst w1: UInt16, second w2: UInt16) -> Range<Int> {
        guard trigramCount > 0 else { return 0..<0 }
        let prefix = (UInt64(w1) << 32) | (UInt64(w2) << 16)
        let upper = prefix | 0xFFFF
        return storage.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0..<0 }
            var lo = 0
            var hi = trigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = trigramsOffset + mid * 7
                let k1 = UInt64(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt64(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                let k3 = UInt64(UInt16(base[o + 4]) | (UInt16(base[o + 5]) << 8))
                if ((k1 << 32) | (k2 << 16) | k3) < prefix { lo = mid + 1 } else { hi = mid }
            }
            let start = lo
            hi = trigramCount
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                let o = trigramsOffset + mid * 7
                let k1 = UInt64(UInt16(base[o]) | (UInt16(base[o + 1]) << 8))
                let k2 = UInt64(UInt16(base[o + 2]) | (UInt16(base[o + 3]) << 8))
                let k3 = UInt64(UInt16(base[o + 4]) | (UInt16(base[o + 5]) << 8))
                if ((k1 << 32) | (k2 << 16) | k3) <= upper { lo = mid + 1 } else { hi = mid }
            }
            return start..<lo
        }
    }
}
