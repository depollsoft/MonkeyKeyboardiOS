import Foundation

private final class EmojiResources {}

struct EmojiCatalog: Sendable {
    struct Entry: Sendable {
        let name: String
        let category: String
        let glyphs: [String]
        let searchText: String
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var loaded: EmojiCatalog?
        private var loadedLanguage: KeyboardLanguage = .english

        func catalog(for language: KeyboardLanguage) -> EmojiCatalog {
            lock.withLock {
                if let loaded, loadedLanguage == language { return loaded }
                let catalog = EmojiCatalog(language: language)
                loaded = catalog
                loadedLanguage = language
                return catalog
            }
        }

        var current: EmojiCatalog {
            let lang = lock.withLock { loadedLanguage }
            return catalog(for: lang)
        }

        func clear() {
            lock.withLock { loaded = nil }
        }
    }

    private static let cache = Cache()
    static var shared: EmojiCatalog { cache.current }
    static func shared(for language: KeyboardLanguage) -> EmojiCatalog { cache.catalog(for: language) }
    static func clearCache() { cache.clear() }
    let language: KeyboardLanguage
    let entries: [Entry]
    private let index: [String: Int]

    private init(language: KeyboardLanguage = .english) {
        self.language = language
        var localized = [String: (name: String, keywords: String)]()
        if let overlayName = language.emojiOverlayResource,
           let overlayURL = KeyboardLanguage.resourceURL(
               forResource: overlayName,
               withExtension: "txt",
               in: Bundle(for: EmojiResources.self)
           ),
           let overlayData = try? Data(contentsOf: overlayURL, options: .mappedIfSafe),
           let overlayText = String(data: overlayData, encoding: .utf8) {
            for row in overlayText.split(separator: "\n") where !row.hasPrefix("#") {
                let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
                guard fields.count == 3 else { continue }
                localized[String(fields[0])] = (String(fields[1]), String(fields[2]))
            }
        }
        let url = Bundle(for: EmojiResources.self).url(forResource: "Emoji", withExtension: "txt")
        let data = url.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        var entries = [Entry]()
        var index = [String: Int]()
        for row in data.split(separator: "\n") where !row.hasPrefix("#") {
            let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4 else { continue }
            let glyphs = fields[3].split(separator: " ").compactMap(Self.supportedGlyph)
            guard !glyphs.isEmpty else { continue }
            for glyph in glyphs { index[glyph] = entries.count }
            let englishName = String(fields[1])
            let englishKeywords = String(fields[2])
            let loc = localized[glyphs[0]]
            let displayName = (loc?.name.isEmpty == false ? loc!.name : englishName)
            let combined = loc.map { "\($0.name) \($0.keywords) \(englishName) \(englishKeywords)" }
                ?? "\(englishName) \(englishKeywords)"
            let searchText = combined.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                              locale: language.locale)
            entries.append(Entry(name: displayName, category: String(fields[0]), glyphs: glyphs, searchText: searchText))
        }
        self.entries = entries
        self.index = index
    }

    private static func supportedGlyph(_ value: Substring) -> String? {
        if value.hasPrefix("17:") {
            guard #available(iOS 26.4, macCatalyst 26.4, *) else { return nil }
            return String(value.dropFirst(3))
        }
        if value.hasPrefix("16:") {
            guard #available(iOS 18.4, macCatalyst 18.4, *) else { return nil }
            return String(value.dropFirst(3))
        }
        return String(value)
    }

    subscript(glyph: String) -> Entry? {
        index[glyph].map { entries[$0] }
    }

    func search(_ query: String) -> [String] {
        let text = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: language.locale)
            .trimmingCharacters(in: .whitespaces)
        let terms = text.split(separator: " ")
        guard !terms.isEmpty else { return [] }
        var exact = [String](), prefixes = [String](), matches = [String]()
        for entry in entries where terms.allSatisfy({ entry.searchText.contains($0) }) {
            let glyph = entry.glyphs[0]
            let foldedName = entry.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: language.locale)
            if foldedName == text { exact.append(glyph) }
            else if entry.searchText.hasPrefix(text) { prefixes.append(glyph) }
            else { matches.append(glyph) }
        }
        return exact + prefixes + matches
    }
}

struct RecentEmoji {
    private let defaults: UserDefaults
    private let key = "recentEmoji"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var glyphs: [String] {
        (defaults.stringArray(forKey: key) ?? []).filter { EmojiCatalog.shared[$0] != nil }
    }

    func record(_ glyph: String) {
        guard EmojiCatalog.shared[glyph] != nil else { return }
        defaults.set([glyph] + glyphs.filter { $0 != glyph }.prefix(29), forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
