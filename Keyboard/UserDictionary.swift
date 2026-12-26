import Foundation
import Observation
import Security

/// Backing store for syncing user-dictionary state across processes (companion app and keyboard extension).
protocol UserDictionarySharedStore: AnyObject {
    func read() -> UserDictionary.StoredState?
    func write(_ state: UserDictionary.StoredState)
}

/// Stores user-confirmed words locally and syncs them between the companion app
/// and keyboard extension via the shared keychain access group using per-word merge metadata.
@MainActor
@Observable
final class UserDictionary {
    struct StoredState: Codable, Equatable {
        struct Entry: Codable, Equatable {
            /// Non-nil for a live saved word, nil for a deletion tombstone.
            let word: String?
            let updatedAt: Double
        }

        var entries: [String: Entry]
        var clearedAt: Double
        var updatedAt: Double

        static let empty = StoredState(entries: [:], clearedAt: 0, updatedAt: 0)

        init(entries: [String: Entry], clearedAt: Double, updatedAt: Double) {
            self.entries = entries
            self.clearedAt = clearedAt
            self.updatedAt = updatedAt
        }

        private enum CodingKeys: String, CodingKey {
            case entries, clearedAt, updatedAt, words
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let updatedAt = try container.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
            let clearedAt = try container.decodeIfPresent(Double.self, forKey: .clearedAt) ?? 0
            if let decodedEntries = try container.decodeIfPresent([String: Entry].self, forKey: .entries) {
                var sanitized = [String: Entry]()
                for (rawKey, entry) in decodedEntries {
                    guard entry.updatedAt > clearedAt else { continue }
                    if let rawWord = entry.word {
                        guard let normalized = UserDictionary.normalize(rawWord) else { continue }
                        let key = normalized.lowercased()
                        if let existing = sanitized[key], existing.updatedAt > entry.updatedAt { continue }
                        sanitized[key] = Entry(word: normalized, updatedAt: entry.updatedAt)
                    } else {
                        let key = rawKey.replacingOccurrences(of: "’", with: "'").lowercased()
                        if let existing = sanitized[key], existing.updatedAt >= entry.updatedAt { continue }
                        sanitized[key] = Entry(word: nil, updatedAt: entry.updatedAt)
                    }
                }
                self.entries = sanitized
            } else if let legacyWords = try container.decodeIfPresent([String].self, forKey: .words) {
                var migrated = [String: Entry]()
                for rawWord in legacyWords {
                    guard let normalized = UserDictionary.normalize(rawWord) else { continue }
                    migrated[normalized.lowercased()] = Entry(word: normalized, updatedAt: updatedAt)
                }
                self.entries = migrated
            } else {
                self.entries = [:]
            }
            self.clearedAt = clearedAt
            self.updatedAt = max(updatedAt, clearedAt)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(entries, forKey: .entries)
            try container.encode(clearedAt, forKey: .clearedAt)
            try container.encode(updatedAt, forKey: .updatedAt)
        }

        var liveWords: [String] {
            entries.values.compactMap(\.word).sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            }
        }

        static func merged(_ lhs: StoredState, _ rhs: StoredState) -> StoredState {
            let clearedAt = max(lhs.clearedAt, rhs.clearedAt)
            var mergedEntries = [String: Entry]()
            let allKeys = Set(lhs.entries.keys).union(rhs.entries.keys)
            for key in allKeys {
                let winner: Entry
                switch (lhs.entries[key], rhs.entries[key]) {
                case let (a?, b?):
                    if a.updatedAt > b.updatedAt {
                        winner = a
                    } else if b.updatedAt > a.updatedAt {
                        winner = b
                    } else {
                        // Deterministic tie-breaker: prefer live entry over tombstone, then lexicographical.
                        switch (a.word, b.word) {
                        case let (aw?, bw?): winner = aw <= bw ? a : b
                        case (.some, .none): winner = a
                        case (.none, .some): winner = b
                        case (.none, .none): winner = a
                        }
                    }
                case let (a?, nil):
                    winner = a
                case let (nil, b?):
                    winner = b
                case (nil, nil):
                    continue
                }
                if winner.updatedAt > clearedAt {
                    mergedEntries[key] = winner
                }
            }
            return StoredState(
                entries: mergedEntries,
                clearedAt: clearedAt,
                updatedAt: max(lhs.updatedAt, rhs.updatedAt, clearedAt)
            )
        }
    }

    static let shared = UserDictionary()

    private static let stateKey = "userDictionaryState"
    private static let wordsKey = "userDictionaryWords"
    private static let updatedAtKey = "userDictionaryUpdatedAt"
    private static let resetArgumentKey = "resetUserDictionary"

    private let defaults: UserDefaults
    private let sharedStore: UserDictionarySharedStore?

    private(set) var words: [String] = []
    private(set) var version: Int = 0
    @ObservationIgnored private var state = StoredState.empty
    @ObservationIgnored private var lowerToWord = [String: String]()
    @ObservationIgnored private(set) var swipeBuckets = [Int: [SwipeLexicon.Entry]]()

    init(defaults: UserDefaults = .standard, syncShared: Bool = true,
         sharedStore: UserDictionarySharedStore? = nil) {
        self.defaults = defaults
        self.sharedStore = sharedStore ?? (syncShared ? KeychainUserDictionaryStore() : nil)
        if Self.shouldResetFromArguments(defaults) {
            defaults.removeObject(forKey: Self.stateKey)
            defaults.removeObject(forKey: Self.wordsKey)
            defaults.removeObject(forKey: Self.updatedAtKey)
            let now = Date().timeIntervalSince1970
            let cleared = StoredState(entries: [:], clearedAt: now, updatedAt: now)
            persist(cleared)
            apply(cleared)
        } else {
            reload()
        }
    }

    nonisolated static func normalize(_ raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "’", with: "'")
        guard (2...35).contains(trimmed.count),
              trimmed.contains(where: \.isLetter),
              trimmed.allSatisfy({ $0.isLetter || ($0.isASCII && $0.isNumber) || $0 == "'" || $0 == "-" }) else {
            return nil
        }
        return trimmed
    }

    func contains(_ word: String, language: KeyboardLanguage = .english) -> Bool {
        canonicalWord(for: word, language: language) != nil
    }

    func canonicalWord(for word: String, language: KeyboardLanguage = .english) -> String? {
        let cleaned = word.replacingOccurrences(of: "’", with: "'")
        if let direct = lowerToWord[cleaned.lowercased()] {
            return direct
        }
        guard language.usesTurkishCase else { return nil }
        let target = language.lowercased(cleaned)
        return words.first { language.lowercased($0) == target }
    }

    @discardableResult
    func add(_ raw: String) -> Bool {
        guard let normalized = Self.normalize(raw) else { return false }
        let key = normalized.lowercased()
        return mutate { merged, now in
            if merged.entries[key]?.word == normalized { return false }
            merged.entries[key] = StoredState.Entry(word: normalized, updatedAt: now)
            return true
        }
    }

    @discardableResult
    func update(oldWord: String, to newRaw: String) -> Bool {
        guard let normalized = Self.normalize(newRaw) else { return false }
        let oldKey = oldWord.replacingOccurrences(of: "’", with: "'").lowercased()
        let newKey = normalized.lowercased()
        return mutate { merged, now in
            guard let existing = merged.entries[oldKey], existing.word != nil else {
                if merged.entries[newKey]?.word == normalized { return false }
                merged.entries[newKey] = StoredState.Entry(word: normalized, updatedAt: now)
                return true
            }
            if oldKey == newKey && existing.word == normalized { return false }
            if oldKey != newKey {
                merged.entries[oldKey] = StoredState.Entry(word: nil, updatedAt: now)
            }
            merged.entries[newKey] = StoredState.Entry(word: normalized, updatedAt: now)
            return true
        }
    }

    @discardableResult
    func remove(_ word: String) -> Bool {
        remove([word])
    }

    @discardableResult
    func remove(_ wordsToRemove: [String]) -> Bool {
        let keys = Set(wordsToRemove.map { $0.replacingOccurrences(of: "’", with: "'").lowercased() })
        guard !keys.isEmpty else { return false }
        return mutate { merged, now in
            var changed = false
            for key in keys where merged.entries[key]?.word != nil {
                merged.entries[key] = StoredState.Entry(word: nil, updatedAt: now)
                changed = true
            }
            return changed
        }
    }

    func removeAll() {
        mutate { merged, now in
            guard !merged.liveWords.isEmpty else { return false }
            merged.entries.removeAll()
            merged.clearedAt = now
            return true
        }
    }

    func completions(forPrefix prefix: String, language: KeyboardLanguage = .english, limit: Int = 3) -> [String] {
        guard limit > 0 else { return [] }
        let clean = language.lowercased(prefix.replacingOccurrences(of: "’", with: "'"))
        guard !clean.isEmpty else { return [] }
        var matches = [String]()
        for word in words {
            let lower = language.lowercased(word)
            if lower.hasPrefix(clean) && lower != clean {
                matches.append(word)
            }
        }
        matches.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count < rhs.count }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
        if matches.count > limit {
            return Array(matches.prefix(limit))
        }
        return matches
    }

    func reload() {
        let local = readLocalState()
        let shared = sharedStore?.read()
        var merged = StoredState.merged(state, local)
        if let shared {
            merged = StoredState.merged(merged, shared)
        }
        if merged != local {
            writeLocalState(merged)
        }
        if let sharedStore, shared != merged, merged.updatedAt > 0 {
            sharedStore.write(merged)
        }
        if merged != state || merged.liveWords != words {
            apply(merged)
        }
    }

    @discardableResult
    private func mutate(_ transform: (inout StoredState, Double) -> Bool) -> Bool {
        // Rebase on the latest local + shared state so mutations never overwrite newer cross-process changes.
        let local = readLocalState()
        let shared = sharedStore?.read()
        var merged = StoredState.merged(state, local)
        if let shared {
            merged = StoredState.merged(merged, shared)
        }
        let now = max(Date().timeIntervalSince1970, merged.updatedAt + 0.000_001)
        let mutated = transform(&merged, now)
        if mutated {
            merged.updatedAt = now
            persist(merged)
            apply(merged)
            return true
        }
        // Even if the requested change was a no-op, adopt any newer rebased state we discovered.
        if merged != local { writeLocalState(merged) }
        if let sharedStore, shared != merged, merged.updatedAt > 0 { sharedStore.write(merged) }
        if merged != state || merged.liveWords != words {
            apply(merged)
        }
        return false
    }

    private func persist(_ newState: StoredState) {
        writeLocalState(newState)
        sharedStore?.write(newState)
    }

    private func readLocalState() -> StoredState {
        if let data = defaults.data(forKey: Self.stateKey),
           let decoded = try? JSONDecoder().decode(StoredState.self, from: data) {
            return decoded
        }
        let legacyWords = defaults.stringArray(forKey: Self.wordsKey) ?? []
        let legacyUpdated = defaults.double(forKey: Self.updatedAtKey)
        guard !legacyWords.isEmpty || legacyUpdated > 0 else { return .empty }
        var entries = [String: StoredState.Entry]()
        let stamp = legacyUpdated > 0 ? legacyUpdated : 1
        for raw in legacyWords {
            guard let normalized = Self.normalize(raw) else { continue }
            entries[normalized.lowercased()] = StoredState.Entry(word: normalized, updatedAt: stamp)
        }
        return StoredState(entries: entries, clearedAt: 0, updatedAt: stamp)
    }

    private func writeLocalState(_ newState: StoredState) {
        if let data = try? JSONEncoder().encode(newState) {
            defaults.set(data, forKey: Self.stateKey)
        }
        defaults.set(newState.liveWords, forKey: Self.wordsKey)
        defaults.set(newState.updatedAt, forKey: Self.updatedAtKey)
    }

    private func apply(_ newState: StoredState) {
        state = newState
        let sorted = newState.liveWords
        words = sorted
        var map = [String: String](minimumCapacity: sorted.count)
        var buckets = [Int: [SwipeLexicon.Entry]]()
        for word in sorted {
            map[word.lowercased()] = word
            if let item = Self.swipeEntry(for: word) {
                buckets[item.bucket, default: []].append(item.entry)
            }
        }
        lowerToWord = map
        swipeBuckets = buckets
        version &+= 1
    }

    func swipeBuckets(for language: KeyboardLanguage) -> [Int: [SwipeLexicon.Entry]] {
        if language == .english { return swipeBuckets }
        let alphabet = language.alphabet
        let alphaCount = alphabet.count
        var buckets = [Int: [SwipeLexicon.Entry]]()
        for word in words {
            let keys = alphabet.swipeKeys(for: word)
            guard keys.count >= 2, let start = keys.first, let end = keys.last else { continue }
            let bucket = Int(start) * alphaCount + Int(end)
            buckets[bucket, default: []].append(SwipeLexicon.Entry(word: word, keys: keys, prior: 0.25))
        }
        return buckets
    }

    private static func swipeEntry(for word: String) -> (bucket: Int, entry: SwipeLexicon.Entry)? {
        var keys = [UInt8]()
        for byte in word.utf8 {
            let lower = byte | 32
            guard (97...122).contains(lower), keys.last != lower - 97 else { continue }
            keys.append(lower - 97)
        }
        guard keys.count >= 2, let start = keys.first, let end = keys.last else { return nil }
        return (Int(start) * 26 + Int(end), SwipeLexicon.Entry(word: word, keys: keys, prior: 0.25))
    }

    private static func shouldResetFromArguments(_ defaults: UserDefaults) -> Bool {
        let args = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        guard let raw = args[resetArgumentKey] else { return false }
        if let value = raw as? Bool { return value }
        if let value = raw as? NSNumber { return value.boolValue }
        if let value = raw as? String { return (value as NSString).boolValue }
        return false
    }
}

/// Syncs the user dictionary between the app and keyboard extension using the shared keychain access group.
private final class KeychainUserDictionaryStore: UserDictionarySharedStore {
    private static let service = "xyz.depollsoft.monkeykeyboard.dictionary"
    private static let account = "userWords"

    func read() -> UserDictionary.StoredState? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(UserDictionary.StoredState.self, from: data)
    }

    func write(_ state: UserDictionary.StoredState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { _, new in new }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }
}
