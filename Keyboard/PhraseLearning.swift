import CryptoKit
import Foundation

/// The practice keyboard and extension each have their own switch and cache.
/// Keep the switch in local preferences so a cache purge preserves opt-outs.
@MainActor
final class PhraseLearning {
    static let shared = PhraseLearning(url: URL.cachesDirectory.appending(path: "PhraseLearning.plist"), defaults: .standard)
    private static let writer = DispatchQueue(label: "PhraseLearning", qos: .utility)
    private static let enabledKey = "learnPhrases"
    private let storage: (url: URL, defaults: UserDefaults)?
    private var pendingSave: Task<Void, Never>?
    private var state = State()
    private(set) var enabled: Bool
    private(set) var generation = 0

    /// A keyboard owns its current run. Remember only a short suffix for new
    /// matches and the positions and fingerprints needed to reverse older ones.
    final class Input {
        fileprivate var suffix = ""
        fileprivate var contributions = [Contribution]()
        fileprivate(set) var length = 0
    }

    fileprivate struct Contribution {
        let offset: Int
        let hash: Int
        let fingerprint: Data

        init(offset: Int, phrase: String) {
            self.offset = offset
            hash = phrase.hashValue
            fingerprint = Self.fingerprint(for: phrase)
        }

        func matches(_ phrase: String) -> Bool {
            phrase.hashValue == hash && Self.fingerprint(for: phrase) == fingerprint
        }

        private static func fingerprint(for phrase: String) -> Data {
            Data(SHA256.hash(data: Data(phrase.utf8)).prefix(16))
        }
    }

    private struct State: Codable, Sendable {
        // One use is not enough to keep the words or suggest them.
        var seenOnce = [Data]()
        var counts = [String: Int]()

        private mutating func makeRoom() {
            guard counts.count >= 512 else { return }
            // Retire the weakest phrases in batches and age the survivors
            // so new habits can overtake old ones.
            for entry in counts.sorted(by: { $0.value < $1.value }).prefix(64) {
                counts.removeValue(forKey: entry.key)
            }
            counts = counts.mapValues { max(2, $0 / 2) }
        }

        mutating func record(_ phrase: String, fingerprint: Data) {
            if let count = counts[phrase] {
                counts[phrase] = min(255, count + 1)
            } else if let index = seenOnce.firstIndex(of: fingerprint) {
                seenOnce.remove(at: index)
                makeRoom()
                counts[phrase] = 2
            } else {
                rememberOnce(fingerprint)
            }
        }

        mutating func retract(_ entry: Contribution) {
            if let index = seenOnce.firstIndex(of: entry.fingerprint) {
                seenOnce.remove(at: index)
            } else if let word = counts.keys.first(where: entry.matches),
                      let count = counts[word] {
                if count > 2 {
                    counts[word] = count - 1
                } else {
                    counts.removeValue(forKey: word)
                    rememberOnce(entry.fingerprint)
                }
            }
        }

        private mutating func rememberOnce(_ fingerprint: Data) {
            seenOnce.append(fingerprint)
            if seenOnce.count > 2048 { seenOnce.removeFirst(256) }
        }

        func write(to url: URL) throws {
            try PropertyListEncoder().encode(self).write(to: url, options: .protectedCache)
        }
    }

    /// Standalone keyboards can learn without sharing or persisting their input.
    init() {
        storage = nil
        enabled = true
    }

    init(url: URL, defaults: UserDefaults) {
        storage = (url, defaults)
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        guard enabled else { return }
        let saved = Self.writer.sync { () -> State? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? PropertyListDecoder().decode(State.self, from: data)
        }
        state = saved ?? State()
    }

    func setEnabled(_ value: Bool) throws {
        guard enabled != value else { return }
        // Serialize deletion with any in-flight write. A delayed save must
        // never recreate the file after the person turns learning off.
        if let (url, defaults) = storage {
            try Self.writer.sync {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            }
            defaults.set(value, forKey: Self.enabledKey)
        }
        pendingSave?.cancel()
        pendingSave = nil
        state = State()
        enabled = value
        generation += 1
    }

    func flush() {
        guard let url = storage?.url, pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        Self.writer.async { [state, url] in try? state.write(to: url) }
    }

    /// Each contribution belongs to its terminating delimiter. Revisit
    /// punctuation when the next tap might turn it into part of an address.
    func edit(_ input: Input = Input(), deleting count: Int = 0, inserting text: String,
              language: KeyboardLanguage = .english) {
        guard enabled, count <= input.length else { return }
        let retained = String(input.suffix.dropLast(count))
        let updated = retained + text
        let punctuation = retained.last.map { ".,!?;:…،؛؟".contains($0) } == true
        let offset = retained.count - (punctuation ? 1 : 0)
        let start = input.length - count - retained.count
        var changed = false
        while let last = input.contributions.last, last.offset >= start + offset {
            state.retract(input.contributions.removeLast())
            changed = true
        }
        // If the left edge clipped a word, skip it until the next space.
        let skip = start == 0 ? 0 : updated.prefix(while: { !$0.isWhitespace }).count
        for (index, phrase) in Self.phrases(in: String(updated.dropFirst(skip)), after: max(0, offset - skip), language: language) {
            let entry = Contribution(offset: start + skip + index, phrase: phrase)
            state.record(phrase, fingerprint: entry.fingerprint)
            input.contributions.append(entry)
            changed = true
        }
        input.length = start + updated.count
        input.suffix = String(updated.suffix(100))
        // Bound undo memory separately from the text window and disk cache.
        if input.contributions.count > 4096 { input.contributions.removeFirst(512) }
        if changed, storage != nil, pendingSave == nil {
            pendingSave = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { self?.flush() }
            }
        }
    }

    private static func phrases(in text: String, after offset: Int, language: KeyboardLanguage = .english) -> [(Int, String)] {
        let delimiters = " .,!?;:…،؛؟\n"
        guard offset < text.count, text.dropFirst(offset).contains(where: delimiters.contains) else { return [] }
        var result = [(Int, String)]()
        var words = [String]()
        var token = ""
        let characters = Array(text)
        for (index, ch) in characters.enumerated() {
            let boundary = ch.isWhitespace || (delimiters.contains(ch) &&
                (index + 1 == characters.count || delimiters.contains(characters[index + 1])))
            guard boundary else {
                token.append(ch == "’" ? "'" : ch)
                continue
            }
            let word = language.lowercased(token)
            token = ""
            if (1...24).contains(word.count), word.first?.isLetter == true, word.last?.isLetter == true,
               word.allSatisfy({ $0.isLetter || $0 == "'" }),
               !SwipeLexicon.isExcludedCompletion(word) {
                words.append(word)
                if index >= offset {
                    for length in [2, 3] where words.count >= length {
                        result.append((index, words.suffix(length).joined(separator: " ")))
                    }
                }
            } else {
                words.removeAll()
            }
            if ch != " " { words.removeAll() }
        }
        return result
    }

    func suggestions(for context: WordContext) -> [String] {
        guard enabled, context.atEnd, context.timeSuggestions.isEmpty else { return [] }
        let prefix = context.language.lowercased(context.prefix).replacingOccurrences(of: "’", with: "'")
        let history = context.history
        let pair = history.count >= 2 ? history.suffix(2).joined(separator: " ") + " " : nil
        let last = history.last.map { $0 + " " }
        var matches = [(value: String, depth: Int, count: Int)]()
        for (phrase, count) in state.counts {
            let value: String
            let depth: Int
            if let pair, phrase.hasPrefix(pair) {
                value = String(phrase.dropFirst(pair.count))
                depth = 2
            } else if let last, phrase.hasPrefix(last) {
                value = String(phrase.dropFirst(last.count))
                depth = 1
            } else if history.isEmpty, prefix.count >= 2, phrase.hasPrefix(prefix),
                      phrase.split(separator: " ").count == 2 {
                value = phrase
                depth = 0
            } else {
                continue
            }
            guard value.hasPrefix(prefix), value != prefix else { continue }
            matches.append((value, depth, count))
        }
        matches.sort {
            if $0.depth != $1.depth { return $0.depth > $1.depth }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.value < $1.value
        }
        var result = [String]()
        for match in matches where !result.contains(match.value) {
            result.append(match.value)
            if result.count == 2 { break }
        }
        return result
    }
}
