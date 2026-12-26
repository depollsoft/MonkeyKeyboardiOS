import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Supported keyboard languages across Latin, Cyrillic, Arabic/Persian, Hebrew, and Greek scripts.
/// English remains the default and retains its exact legacy resource names and behavior.
enum KeyboardLanguage: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case portuguese = "pt"
    case italian = "it"
    case russian = "ru"
    case arabic = "ar"
    case turkish = "tr"
    case indonesian = "id"
    case vietnamese = "vi"
    case dutch = "nl"
    case polish = "pl"
    case persian = "fa"
    case ukrainian = "uk"
    case swedish = "sv"
    case hebrew = "he"
    case greek = "el"
    case czech = "cs"
    case romanian = "ro"

    var id: String { rawValue }

    /// Maps a BCP-47 language identifier (for example, "es-MX", "pt_BR", "ar-EG", "in-ID", "iw-IL")
    /// to a supported keyboard language.
    static func matching(languageIdentifier: String) -> KeyboardLanguage? {
        let normalized = languageIdentifier
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        guard let code = normalized.split(separator: "-").first else { return nil }
        if code == "in" { return .indonesian }
        if code == "iw" { return .hebrew }
        return KeyboardLanguage(rawValue: String(code))
    }

    /// Returns the first supported language from the user's preferred iOS languages, falling back to English.
    static func systemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> KeyboardLanguage {
        for identifier in preferredLanguages {
            if let match = matching(languageIdentifier: identifier) {
                return match
            }
        }
        return .english
    }

    /// Returns all supported languages found in the user's preferred iOS languages list, in priority order.
    static func systemEnabledLanguages(preferredLanguages: [String] = Locale.preferredLanguages) -> [KeyboardLanguage] {
        var result = [KeyboardLanguage]()
        for identifier in preferredLanguages {
            if let match = matching(languageIdentifier: identifier), !result.contains(match) {
                result.append(match)
            }
        }
        return result.isEmpty ? [.english] : result
    }

    /// Returns the space bar language label only when the active language differs from the device default.
    static func spaceBarTitle(
        for activeLanguage: KeyboardLanguage,
        deviceDefault: KeyboardLanguage = systemDefault()
    ) -> String? {
        activeLanguage == deviceDefault ? nil : activeLanguage.nativeName
    }

    var nativeName: String {
        switch self {
        case .english: "English"
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        case .portuguese: "Português"
        case .italian: "Italiano"
        case .russian: "Русский"
        case .arabic: "العربية"
        case .turkish: "Türkçe"
        case .indonesian: "Bahasa Indonesia"
        case .vietnamese: "Tiếng Việt"
        case .dutch: "Nederlands"
        case .polish: "Polski"
        case .persian: "فارسی"
        case .ukrainian: "Українська"
        case .swedish: "Svenska"
        case .hebrew: "עברית"
        case .greek: "Ελληνικά"
        case .czech: "Čeština"
        case .romanian: "Română"
        }
    }

    var englishName: String {
        switch self {
        case .english: "English"
        case .spanish: "Spanish"
        case .french: "French"
        case .german: "German"
        case .portuguese: "Portuguese"
        case .italian: "Italian"
        case .russian: "Russian"
        case .arabic: "Arabic"
        case .turkish: "Turkish"
        case .indonesian: "Indonesian"
        case .vietnamese: "Vietnamese"
        case .dutch: "Dutch"
        case .polish: "Polish"
        case .persian: "Persian"
        case .ukrainian: "Ukrainian"
        case .swedish: "Swedish"
        case .hebrew: "Hebrew"
        case .greek: "Greek"
        case .czech: "Czech"
        case .romanian: "Romanian"
        }
    }

    var shortCode: String {
        rawValue.uppercased()
    }

    var layoutName: String {
        switch self {
        case .english, .portuguese, .italian, .turkish, .indonesian, .vietnamese, .dutch, .polish, .romanian: "QWERTY"
        case .spanish: "QWERTY + Ñ"
        case .swedish: "QWERTY + ÅÄÖ"
        case .french: "AZERTY"
        case .german, .czech: "QWERTZ"
        case .russian, .ukrainian: "ЙЦУКЕН"
        case .arabic: "العربية · RTL"
        case .persian: "فارسی · RTL"
        case .hebrew: "עברית · RTL"
        case .greek: "Ελληνικά"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .english: "en_US"
        case .spanish: "es_ES"
        case .french: "fr_FR"
        case .german: "de_DE"
        case .portuguese: "pt_BR"
        case .italian: "it_IT"
        case .russian: "ru_RU"
        case .arabic: "ar_SA"
        case .turkish: "tr_TR"
        case .indonesian: "id_ID"
        case .vietnamese: "vi_VN"
        case .dutch: "nl_NL"
        case .polish: "pl_PL"
        case .persian: "fa_IR"
        case .ukrainian: "uk_UA"
        case .swedish: "sv_SE"
        case .hebrew: "he_IL"
        case .greek: "el_GR"
        case .czech: "cs_CZ"
        case .romanian: "ro_RO"
        }
    }

    var speechLocaleIdentifier: String {
        switch self {
        case .english: "en-US"
        case .spanish: "es-ES"
        case .french: "fr-FR"
        case .german: "de-DE"
        case .portuguese: "pt-BR"
        case .italian: "it-IT"
        case .russian: "ru-RU"
        case .arabic: "ar-SA"
        case .turkish: "tr-TR"
        case .indonesian: "id-ID"
        case .vietnamese: "vi-VN"
        case .dutch: "nl-NL"
        case .polish: "pl-PL"
        case .persian: "fa-IR"
        case .ukrainian: "uk-UA"
        case .swedish: "sv-SE"
        case .hebrew: "he-IL"
        case .greek: "el-GR"
        case .czech: "cs-CZ"
        case .romanian: "ro-RO"
        }
    }

    var textCheckerLanguage: String {
        switch self {
        case .english: "en_US"
        case .spanish: "es"
        case .french: "fr"
        case .german: "de"
        case .portuguese: "pt_BR"
        case .italian: "it"
        case .russian: "ru"
        case .arabic: "ar"
        case .turkish: "tr"
        case .indonesian: "id"
        case .vietnamese: "vi"
        case .dutch: "nl"
        case .polish: "pl"
        case .persian: "fa"
        case .ukrainian: "uk"
        case .swedish: "sv"
        case .hebrew: "he"
        case .greek: "el"
        case .czech: "cs"
        case .romanian: "ro"
        }
    }

    var locale: Locale { Locale(identifier: localeIdentifier) }
    var speechLocale: Locale { Locale(identifier: speechLocaleIdentifier) }
    var isRightToLeft: Bool { self == .arabic || self == .persian || self == .hebrew }
    var hasCase: Bool { self != .arabic && self != .persian && self != .hebrew }
    var allowsApostropheInWords: Bool { self == .english || self == .french || self == .italian || self == .ukrainian }
    var preservesCapitalizationInLexicon: Bool { self == .german }
    var usesTurkishCase: Bool { self == .turkish }

    /// Labels for the secondary-layer toggle key on scripts without uppercase/lowercase.
    var noCaseShiftLabels: (off: String, on: String)? {
        switch self {
        case .arabic: ("أإآ", "ا ب")
        case .persian: ("آژئ", "ا ب")
        case .hebrew: ("׳״", "א ב")
        default: nil
        }
    }

    /// Bundled resource base names. English keeps its original filenames untouched.
    var vocabularyResource: String {
        self == .english ? "English" : "Words_\(rawValue)"
    }

    var contextModelResource: String {
        self == .english ? "ContextModel" : "ContextModel_\(rawValue)"
    }

    var predictorResource: String {
        self == .english ? "EnglishPredictor" : "Predictor_\(rawValue)"
    }

    var swipeModelResource: String {
        self == .english ? "SwipeModel" : "SwipeModel_\(rawValue)"
    }

    var emojiOverlayResource: String? {
        self == .english ? nil : "Emoji_\(rawValue)"
    }

    /// Resolves the containing host `.app` bundle when running inside the `.appex` keyboard extension.
    /// Apple On-Demand Resources are owned by the host app target rather than app extension targets.
    static func hostAppBundle(from bundle: Bundle) -> Bundle {
        if bundle.bundleURL.pathExtension == "appex" {
            let appURL = bundle.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            if let hostApp = Bundle(url: appURL) {
                return hostApp
            }
        }
        return bundle
    }

    private final class EmbeddedODRCache: @unchecked Sendable {
        private let lock = NSLock()
        private var indices: [URL: [String: URL]] = [:]

        func fileURL(named filename: String, in bundle: Bundle) -> URL? {
            let root = bundle.bundleURL.standardizedFileURL
            let map: [String: URL] = lock.withLock {
                if let existing = indices[root] { return existing }
                let built = Self.scan(bundleURL: root)
                indices[root] = built
                return built
            }
            return map[filename]
        }

        func clear() {
            lock.withLock { indices.removeAll() }
        }

        private static func scan(bundleURL: URL) -> [String: URL] {
            let fm = FileManager.default
            var roots = [URL]()
            let odrDir = bundleURL.appendingPathComponent("OnDemandResources", isDirectory: true)
            if fm.fileExists(atPath: odrDir.path) {
                roots.append(odrDir)
            }
            if let topItems = try? fm.contentsOfDirectory(
                at: bundleURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                roots.append(contentsOf: topItems.filter { $0.pathExtension == "assetpack" })
            }
            guard !roots.isEmpty else { return [:] }
            var map = [String: URL]()
            for root in roots {
                guard let enumerator = fm.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for case let item as URL in enumerator {
                    let name = item.lastPathComponent
                    guard !name.hasSuffix(".plist") else { continue }
                    if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        map[name] = item
                    }
                }
            }
            return map
        }
    }

    private static let embeddedODRCache = EmbeddedODRCache()

    static func clearEmbeddedODRCache() {
        embeddedODRCache.clear()
    }

    /// Locates a bundled or On-Demand Resource file in the caller's bundle or the containing host app bundle,
    /// including embedded `.assetpack` directories placed under `OnDemandResources/` in AdHoc and local builds.
    static func resourceURL(forResource name: String, withExtension ext: String, in bundle: Bundle) -> URL? {
        let filename = ext.isEmpty ? name : "\(name).\(ext)"
        if let direct = bundle.url(forResource: name, withExtension: ext) {
            return direct
        }
        if let embedded = embeddedODRCache.fileURL(named: filename, in: bundle) {
            return embedded
        }
        let host = hostAppBundle(from: bundle)
        if host !== bundle {
            if let fromHost = host.url(forResource: name, withExtension: ext) {
                return fromHost
            }
            if let hostEmbedded = embeddedODRCache.fileURL(named: filename, in: host) {
                return hostEmbedded
            }
        }
        return nil
    }

    /// Three letter rows for the primary letters layer (excluding the optional number row).
    var letterRows: [String] {
        switch self {
        case .english, .portuguese, .italian, .turkish, .indonesian, .vietnamese, .dutch, .polish, .romanian:
            ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        case .spanish:
            ["qwertyuiop", "asdfghjklñ", "zxcvbnm"]
        case .swedish:
            ["qwertyuiopå", "asdfghjklöä", "zxcvbnm"]
        case .french:
            ["azertyuiop", "qsdfghjklm", "wxcvbn'"]
        case .german, .czech:
            ["qwertzuiop", "asdfghjkl", "yxcvbnm"]
        case .russian:
            ["йцукенгшщзх", "фывапролджэ", "ячсмитьбю"]
        case .ukrainian:
            ["йцукенгшщзх", "фівапролджє", "ячсмитьбю"]
        case .arabic:
            ["ضصثقفغعهخحج", "شسيبلاتنمكط", "ذءرىةوزظد"]
        case .persian:
            ["ضصثقفغعهخحج", "شسیبلاتنمکگ", "ظطزرذدپوچ"]
        case .hebrew:
            ["קראטוןםפףץ", "שדגכעיחלךת", "זסבהנמצ"]
        case .greek:
            ["ςερτυθιοπ", "ασδφγηξκλ", "ζχψωβνμ"]
        }
    }

    /// Optional shifted letter rows for scripts without case (Arabic/Persian hamza & harakat, Hebrew niqqud & punctuation).
    /// Stored as explicit per-key strings so combining marks never merge into one grapheme cluster.
    var shiftedLetterRows: [[String]]? {
        switch self {
        case .arabic:
            [
                ["\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}", "\u{0650}", "\u{0652}", "\u{0651}", "\u{0640}", "«", "»"],
                ["أ", "إ", "آ", "ؤ", "ئ", "ل", "ا", "ى", "ة", "ك", "ط"],
                ["ذ", "ء", "ر", "؟", "،", "؛", "و", "ز", "ظ"]
            ]
        case .persian:
            [
                ["\u{0651}", "\u{064E}", "\u{0650}", "\u{064F}", "\u{064B}", "\u{064D}", "\u{064C}", "\u{0652}", "آ", "أ", "إ"],
                ["«", "»", "ئ", "ؤ", "ء", "ة", "\u{0640}", "،", "؛", "؟", "ژ"],
                ["ظ", "ط", "ژ", "ر", "ذ", "د", "پ", "و", "چ"]
            ]
        case .hebrew:
            [
                ["\u{05B0}", "\u{05B4}", "\u{05B5}", "\u{05B6}", "\u{05B7}", "\u{05B8}", "\u{05B9}", "\u{05BB}", "׳", "״"],
                ["₪", "–", "—", "„", "“", "”", "«", "»", "\u{05BC}", "\u{05C1}"],
                ["ז", "ס", "ב", "ה", "נ", "מ", "צ"]
            ]
        default:
            nil
        }
    }

    var columnCount: Int {
        max(10, letterRows.map(\.count).max() ?? 10)
    }

    var splitHalfColumns: Int {
        columnCount > 10 ? 6 : 5
    }

    var commaKey: String {
        (self == .arabic || self == .persian) ? "،" : ","
    }

    var commaAlternate: String {
        (self == .arabic || self == .persian) ? "؛" : "/"
    }

    var periodPicker: [[String]] {
        switch self {
        case .spanish:
            [
                ["(", ")", "/", "-", "¡", "¿"],
                ["…", "\"", "'", ",", "?", "!"]
            ]
        case .french, .russian, .ukrainian, .greek:
            [
                ["«", "»", "/", "-", ":", ";"],
                ["…", "\"", "'", ",", "?", "!"]
            ]
        case .german, .polish, .czech, .romanian:
            [
                ["„", "“", "/", "-", ":", ";"],
                ["…", "\"", "'", ",", "?", "!"]
            ]
        case .arabic, .persian:
            [
                ["(", ")", "/", "-", ":", "؛"],
                ["…", "\"", "'", "،", "؟", "!"]
            ]
        case .hebrew:
            [
                ["(", ")", "/", "-", "׳", "״"],
                ["…", "\"", "'", ",", "?", "!"]
            ]
        default:
            [
                ["(", ")", "/", "-", ":", ";"],
                ["…", "\"", "'", ",", "?", "!"]
            ]
        }
    }

    /// Positional Pixel-style alternate symbols matching MonkeyBoard's muscle memory.
    private static let positionalAlternates: [[String]] = [
        ["%", "\\", "|", "=", "[", "]", "<", ">", "{", "}", "~"],
        ["@", "#", "$", "_", "&", "-", "+", "(", ")", "/", "^"],
        ["*", "\"", "'", ":", ";", "!", "?", "`", "~"]
    ]

    /// Diacritics or script variants offered alongside the printed alternate symbol on hold.
    private var letterVariants: [String: [String]] {
        switch self {
        case .english, .indonesian:
            [:]
        case .spanish:
            [
                "a": ["á", "à", "ä"],
                "e": ["é", "è", "ë"],
                "i": ["í", "ì", "ï"],
                "o": ["ó", "ò", "ö"],
                "u": ["ú", "ü", "ù"],
                "n": ["ñ"]
            ]
        case .french:
            [
                "e": ["é", "è", "ê", "ë"],
                "a": ["à", "â", "æ", "ä"],
                "c": ["ç"],
                "u": ["ù", "û", "ü"],
                "o": ["ô", "œ", "ö"],
                "i": ["î", "ï"],
                "y": ["ÿ"]
            ]
        case .german:
            [
                "a": ["ä", "à", "á"],
                "o": ["ö", "ò", "ó"],
                "u": ["ü", "ù", "ú"],
                "s": ["ß"]
            ]
        case .portuguese:
            [
                "a": ["á", "ã", "â", "à"],
                "e": ["é", "ê", "è"],
                "i": ["í", "ì"],
                "o": ["ó", "õ", "ô", "ò"],
                "u": ["ú", "ü", "ù"],
                "c": ["ç"]
            ]
        case .italian:
            [
                "a": ["à", "á"],
                "e": ["è", "é"],
                "i": ["ì", "í", "î"],
                "o": ["ò", "ó"],
                "u": ["ù", "ú"]
            ]
        case .russian:
            [
                "е": ["ё"],
                "ь": ["ъ"]
            ]
        case .arabic:
            [
                "ا": ["أ", "إ", "آ", "ٱ"],
                "ي": ["ئ", "ى"],
                "و": ["ؤ"],
                "ة": ["ه"],
                "ه": ["ة"],
                "ء": ["ئ", "ؤ"],
                "ل": ["لا", "لأ", "لإ"]
            ]
        case .turkish:
            [
                "c": ["ç"],
                "g": ["ğ"],
                "i": ["ı", "î"],
                "o": ["ö", "ô"],
                "s": ["ş"],
                "u": ["ü", "û"]
            ]
        case .vietnamese:
            [
                "a": ["ă", "â", "á", "à", "ả", "ã", "ạ"],
                "e": ["ê", "é", "è", "ẻ", "ẽ", "ẹ"],
                "i": ["í", "ì", "ỉ", "ĩ", "ị"],
                "o": ["ô", "ơ", "ó", "ò", "ỏ", "õ", "ọ"],
                "u": ["ư", "ú", "ù", "ủ", "ũ", "ụ"],
                "y": ["ý", "ỳ", "ỷ", "ỹ", "ỵ"],
                "d": ["đ"]
            ]
        case .dutch:
            [
                "e": ["é", "ë", "è", "ê"],
                "a": ["á", "ä", "à", "â"],
                "i": ["ï", "í", "î"],
                "o": ["ó", "ö", "ò", "ô"],
                "u": ["ü", "ú", "ù", "û"]
            ]
        case .polish:
            [
                "a": ["ą"],
                "c": ["ć"],
                "e": ["ę"],
                "l": ["ł"],
                "n": ["ń"],
                "o": ["ó"],
                "s": ["ś"],
                "z": ["ż", "ź"]
            ]
        case .persian:
            [
                "ا": ["آ", "أ", "إ"],
                "ز": ["ژ"],
                "ی": ["ئ", "ي"],
                "ک": ["ك"],
                "و": ["ؤ"],
                "ه": ["ة", "ۀ"]
            ]
        case .ukrainian:
            [
                "і": ["ї"],
                "г": ["ґ"]
            ]
        case .swedish:
            [
                "a": ["á", "à"],
                "e": ["é", "è", "ê"],
                "o": ["ó", "ò"],
                "u": ["ü", "ú"]
            ]
        case .hebrew:
            [
                "ג": ["ג׳"],
                "ז": ["ז׳"],
                "צ": ["צ׳"],
                "ת": ["ת׳"]
            ]
        case .greek:
            [
                "α": ["ά"],
                "ε": ["έ"],
                "η": ["ή"],
                "ι": ["ί", "ϊ", "ΐ"],
                "ο": ["ό"],
                "υ": ["ύ", "ϋ", "ΰ"],
                "ω": ["ώ"],
                "σ": ["ς"]
            ]
        case .czech:
            [
                "a": ["á"],
                "c": ["č"],
                "d": ["ď"],
                "e": ["é", "ě"],
                "i": ["í"],
                "n": ["ň"],
                "o": ["ó"],
                "r": ["ř"],
                "s": ["š"],
                "t": ["ť"],
                "u": ["ú", "ů"],
                "y": ["ý"],
                "z": ["ž"]
            ]
        case .romanian:
            [
                "a": ["ă", "â"],
                "i": ["î"],
                "s": ["ș"],
                "t": ["ț"]
            ]
        }
    }

    #if canImport(UIKit)
    /// Returns the hold configuration for a key on the letters layer of this language.
    func hold(for key: Key, row: Int? = nil, columnIndex: Int? = nil) -> Key.Hold? {
        guard case let .text(value) = key else { return nil }
        if value == "." {
            return Key.Hold(symbol: "…", picker: periodPicker)
        }
        if value == "," || value == "،" {
            return Key.Hold(symbol: commaAlternate)
        }
        let symbol: String?
        if self == .english {
            symbol = key.alternate
        } else if let row, let col = columnIndex,
                  Self.positionalAlternates.indices.contains(row),
                  Self.positionalAlternates[row].indices.contains(col) {
            symbol = Self.positionalAlternates[row][col]
        } else {
            symbol = positionalAlternate(for: value) ?? key.alternate
        }
        guard let symbol else { return nil }
        if self == .vietnamese, let rows = Self.vietnameseVowelPicker(for: value, symbol: symbol) {
            return Key.Hold(symbol: symbol, picker: rows, defaultSelection: (rows.count - 1, 0))
        }
        if let variants = letterVariants[value], !variants.isEmpty {
            return Key.Hold(symbol: symbol, picker: [[symbol] + variants], defaultSelection: (0, 0))
        }
        return Key.Hold(symbol: symbol)
    }

    private static func vietnameseVowelPicker(for key: String, symbol: String) -> [[String]]? {
        switch key {
        case "a":
            [
                ["ă", "ắ", "ằ", "ẳ", "ẵ", "ặ"],
                ["â", "ấ", "ầ", "ẩ", "ẫ", "ậ"],
                [symbol, "á", "à", "ả", "ã", "ạ"]
            ]
        case "e":
            [
                ["ê", "ế", "ề", "ể", "ễ", "ệ"],
                [symbol, "é", "è", "ẻ", "ẽ", "ẹ"]
            ]
        case "o":
            [
                ["ô", "ố", "ồ", "ổ", "ỗ", "ộ"],
                ["ơ", "ớ", "ờ", "ở", "ỡ", "ợ"],
                [symbol, "ó", "ò", "ỏ", "õ", "ọ"]
            ]
        case "u":
            [
                ["ư", "ứ", "ừ", "ử", "ữ", "ự"],
                [symbol, "ú", "ù", "ủ", "ũ", "ụ"]
            ]
        default:
            nil
        }
    }
    #endif

    private func positionalAlternate(for keyText: String) -> String? {
        for (r, rowStr) in letterRows.enumerated() {
            for (c, ch) in rowStr.enumerated() where String(ch) == keyText {
                if Self.positionalAlternates.indices.contains(r),
                   Self.positionalAlternates[r].indices.contains(c) {
                    return Self.positionalAlternates[r][c]
                }
            }
        }
        return nil
    }

    /// Locale-aware lowercasing (preserving Turkish İ -> i and I -> ı).
    func lowercased(_ text: String) -> String {
        usesTurkishCase ? text.lowercased(with: locale) : text.lowercased()
    }

    /// Locale-aware uppercasing (preserving Turkish i -> İ and ı -> I).
    func uppercased(_ text: String) -> String {
        usesTurkishCase ? text.uppercased(with: locale) : text.uppercased()
    }

    /// Uppercases the first character using the language's locale.
    func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return uppercased(String(first)) + text.dropFirst()
    }

    /// Compiled fast alphabet lookup for this language.
    var alphabet: KeyboardAlphabet {
        KeyboardAlphabet.cached(for: self)
    }

    /// Fallback next-word suggestions used only when models are unavailable.
    var fallbackFollowing: [String: [String]] {
        switch self {
        case .english:
            [
                "i": ["am", "have", "will"], "i'm": ["going", "not", "in"], "can": ["you", "we", "I"],
                "thank": ["you", "everyone", "them"], "let": ["me", "us", "it"], "see": ["you", "the", "if"],
                "on": ["the", "my", "a"], "in": ["the", "a", "my"], "how": ["are", "do", "about"],
                "we": ["can", "are", "should"], "you": ["can", "are", "have"], "to": ["the", "be", "do"],
                "good": ["morning", "night", "luck"], "at": ["the", "home", "work"], "what": ["is", "do", "a"],
                "have": ["a", "to", "been"], "are": ["you", "we", "the"], "let's": ["meet", "go", "do"]
            ]
        case .spanish:
            [
                "hola": ["como", "qué", "todos"], "buenos": ["días", "aires"], "buenas": ["noches", "tardes"],
                "muchas": ["gracias", "veces", "cosas"], "por": ["favor", "qué", "eso"],
                "en": ["el", "la", "un"], "de": ["la", "los", "un"], "que": ["no", "se", "te"],
                "no": ["se", "te", "me"], "estoy": ["bien", "en", "aquí"], "vamos": ["a", "al", "con"]
            ]
        case .french:
            [
                "je": ["suis", "vais", "ne"], "tu": ["es", "vas", "as"], "il": ["est", "a", "va"],
                "nous": ["sommes", "avons", "allons"], "vous": ["êtes", "avez", "pouvez"],
                "merci": ["beaucoup", "bien", "pour"], "bonjour": ["tout", "à", "je"],
                "c'est": ["un", "une", "pas"], "dans": ["le", "la", "les"], "pour": ["le", "la", "vous"]
            ]
        case .german:
            [
                "ich": ["bin", "habe", "kann"], "wir": ["sind", "haben", "können"], "du": ["bist", "hast", "kannst"],
                "es": ["ist", "gibt", "war"], "das": ["ist", "war", "kann"], "in": ["der", "den", "einem"],
                "guten": ["Morgen", "Tag", "Abend"], "vielen": ["Dank", "Leuten", "Fällen"]
            ]
        case .portuguese:
            [
                "eu": ["estou", "vou", "tenho"], "você": ["está", "vai", "pode"], "bom": ["dia", "trabalho", "fim"],
                "boa": ["noite", "tarde", "sorte"], "muito": ["obrigado", "bem", "bom"],
                "não": ["sei", "posso", "tem"], "em": ["um", "uma", "casa"], "para": ["o", "a", "você"]
            ]
        case .italian:
            [
                "ciao": ["come", "a", "tutti"], "buon": ["giorno", "lavoro", "viaggio"],
                "grazie": ["mille", "mille!", "per"], "non": ["so", "posso", "ho"],
                "sono": ["qui", "in", "molto"], "che": ["cosa", "non", "sei"], "per": ["favore", "la", "il"]
            ]
        case .russian:
            [
                "привет": ["как", "я", "мы"], "как": ["дела", "ты", "вы"], "доброе": ["утро", "время"],
                "спасибо": ["большое", "за", "тебе"], "я": ["не", "буду", "хочу"], "мы": ["не", "будем", "можем"],
                "не": ["знаю", "могу", "буду"], "в": ["этом", "том", "доме"]
            ]
        case .arabic:
            [
                "السلام": ["عليكم"], "صباح": ["الخير", "النور"], "مساء": ["الخير", "النور"],
                "كيف": ["حالك", "حالكم", "يمكن"], "شكرا": ["لك", "جزيلا", "لكم"],
                "في": ["هذا", "هذه", "البيت"], "من": ["فضلك", "أجل", "هذا"], "لا": ["أعلم", "أعرف", "بأس"]
            ]
        case .turkish:
            [
                "merhaba": ["nasılsın", "ben", "arkadaşlar"], "günaydın": ["nasılsın", "herkese"],
                "çok": ["güzel", "teşekkür", "iyi"], "teşekkür": ["ederim", "ediyorum"],
                "ben": ["de", "bir", "şimdi"], "bu": ["bir", "çok", "gün"], "ne": ["zaman", "kadar", "var"]
            ]
        case .indonesian:
            [
                "selamat": ["pagi", "siang", "malam"], "terima": ["kasih"], "apa": ["kabar", "yang", "kamu"],
                "saya": ["tidak", "akan", "sudah"], "tidak": ["ada", "bisa", "tahu"],
                "di": ["rumah", "sini", "mana"], "untuk": ["itu", "kamu", "kita"]
            ]
        case .vietnamese:
            [
                "xin": ["chào", "lỗi", "cảm"], "cảm": ["ơn", "thấy", "xúc"], "tôi": ["không", "là", "có"],
                "bạn": ["có", "đang", "là"], "chúng": ["ta", "tôi", "mình"], "không": ["có", "thể", "biết"],
                "hôm": ["nay", "qua"], "ngày": ["mai", "nay", "hôm"]
            ]
        case .dutch:
            [
                "ik": ["ben", "heb", "kan"], "wij": ["zijn", "hebben", "kunnen"], "goedemorgen": ["hoe", "alles"],
                "dank": ["je", "u", "jewel"], "hoe": ["gaat", "is", "laat"], "het": ["is", "was", "kan"],
                "in": ["de", "het", "een"], "van": ["de", "het", "een"]
            ]
        case .polish:
            [
                "dzień": ["dobry"], "dobry": ["wieczór", "dzień"], "jak": ["się", "tam", "to"],
                "nie": ["wiem", "ma", "mogę"], "dziękuję": ["bardzo", "za", "ci"],
                "to": ["jest", "nie", "było"], "w": ["tym", "domu", "pracy"]
            ]
        case .persian:
            [
                "سلام": ["خوبی", "چطوری", "دوستان"], "صبح": ["بخیر"], "شب": ["بخیر"],
                "خیلی": ["ممنون", "خوب", "زیاد"], "من": ["هم", "به", "از"],
                "در": ["این", "مورد", "حال"], "به": ["شما", "من", "این"]
            ]
        case .ukrainian:
            [
                "привіт": ["як", "я", "ми"], "як": ["справи", "ти", "ви"], "добрий": ["день", "ранок", "вечір"],
                "дякую": ["велике", "за", "тобі"], "будь": ["ласка"], "я": ["не", "буду", "хочу"],
                "не": ["знаю", "можу", "буду"], "в": ["цьому", "тому", "мене"]
            ]
        case .swedish:
            [
                "god": ["morgon", "kväll", "natt"], "tack": ["så", "för", "skall"], "hur": ["mår", "är", "går"],
                "jag": ["är", "har", "kan"], "det": ["är", "var", "blir"], "vi": ["är", "har", "kan"],
                "inte": ["så", "bra", "att"]
            ]
        case .hebrew:
            [
                "בוקר": ["טוב"], "ערב": ["טוב"], "לילה": ["טוב"], "מה": ["שלומך", "קורה", "אתה"],
                "תודה": ["רבה", "לך", "לכם"], "אני": ["לא", "רוצה", "יודע"], "לא": ["יודע", "רוצה", "יכול"]
            ]
        case .greek:
            [
                "καλημέρα": ["τι", "πώς", "σε"], "ευχαριστώ": ["πολύ", "για", "σας"],
                "τι": ["κάνεις", "γίνεται", "έγινε"], "πώς": ["είσαι", "είστε", "πάει"],
                "δεν": ["ξέρω", "έχω", "μπορώ"], "θα": ["ήθελα", "είναι", "πάω"]
            ]
        case .czech:
            [
                "dobrý": ["den", "večer", "ráno"], "jak": ["se", "to", "jsi"], "děkuji": ["moc", "za", "ti"],
                "já": ["jsem", "se", "ne"], "to": ["je", "není", "bylo"], "se": ["máš", "máte", "stalo"]
            ]
        case .romanian:
            [
                "bună": ["ziua", "seara", "dimineața"], "ce": ["faci", "mai", "este"],
                "mulțumesc": ["mult", "frumos", "pentru"], "nu": ["știu", "pot", "am"],
                "să": ["fie", "fiu", "mergem"], "în": ["acest", "caz", "timp"]
            ]
        }
    }

    /// High-confidence automatic substitutions for each language (omitted apostrophes, common typos, diacritics).
    var substitutions: [String: String] {
        switch self {
        case .english:
            [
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
        case .spanish:
            [
                "tambien": "también", "manana": "mañana", "despues": "después", "aqui": "aquí",
                "asi": "así", "dia": "día", "dias": "días", "todavia": "todavía", "algun": "algún",
                "ningun": "ningún", "quiza": "quizá", "quizas": "quizás", "ademas": "además",
                "rapido": "rápido", "facil": "fácil", "dificil": "difícil", "ultimo": "último",
                "numero": "número", "telefono": "teléfono", "musica": "música", "pelicula": "película",
                "sabado": "sábado", "miercoles": "miércoles", "espanol": "español", "espana": "España"
            ]
        case .french:
            [
                "cest": "c'est", "jai": "j'ai", "nest": "n'est", "sest": "s'est", "quest": "qu'est",
                "quil": "qu'il", "quelle": "qu'elle", "dun": "d'un", "dune": "d'une",
                "aujourdhui": "aujourd'hui", "sil": "s'il", "peutetre": "peut-être",
                "ca": "ça", "deja": "déjà", "tres": "très", "apres": "après", "etre": "être",
                "ete": "été", "francais": "français", "garcon": "garçon", "voila": "voilà",
                "meme": "même", "bientot": "bientôt", "plutot": "plutôt", "hopital": "hôpital",
                "hotel": "hôtel", "idee": "idée", "annee": "année", "journee": "journée", "soiree": "soirée"
            ]
        case .german:
            [
                "fuer": "für", "fur": "für", "uber": "über", "ueber": "über", "konnen": "können",
                "koennen": "können", "mussen": "müssen", "muessen": "müssen", "mochte": "möchte",
                "moechte": "möchte", "naturlich": "natürlich", "natuerlich": "natürlich",
                "gluck": "Glück", "glueck": "Glück", "schon": "schön", "schoen": "schön",
                "groesser": "größer", "grosser": "größer", "strasse": "Straße", "heisst": "heißt",
                "weiss": "weiß", "zuruck": "zurück", "zurueck": "zurück", "spater": "später",
                "spaeter": "später", "wahr": "wahr", "grusse": "Grüße", "gruesse": "Grüße"
            ]
        case .portuguese:
            [
                "nao": "não", "voce": "você", "voces": "vocês", "tambem": "também", "ja": "já",
                "entao": "então", "ate": "até", "so": "só", "estao": "estão", "sao": "são",
                "irmao": "irmão", "coracao": "coração", "informacao": "informação", "atencao": "atenção",
                "situacao": "situação", "alguem": "alguém", "ninguem": "ninguém", "porem": "porém",
                "facil": "fácil", "dificil": "difícil", "rapido": "rápido", "ultimo": "último",
                "numero": "número", "sabado": "sábado", "manha": "manhã", "portugues": "português"
            ]
        case .italian:
            [
                "perche": "perché", "piu": "più", "cosi": "così", "gia": "già", "puo": "può",
                "cio": "ciò", "pero": "però", "citta": "città", "universita": "università",
                "verita": "verità", "liberta": "libertà", "felicita": "felicità", "caffe": "caffè",
                "lunedi": "lunedì", "martedi": "martedì", "mercoledi": "mercoledì",
                "giovedi": "giovedì", "venerdi": "venerdì", "poiche": "poiché", "finche": "finché"
            ]
        case .russian:
            [
                "еще": "ещё", "все": "всё", "ее": "её", "привет": "привет",
                "хорошо": "хорошо", "сейчас": "сейчас"
            ]
        case .arabic:
            [
                "انا": "أنا", "انت": "أنت", "ان": "أن", "الى": "إلى", "او": "أو",
                "ايضا": "أيضا", "اهلا": "أهلا", "انشاء": "إنشاء",
                "اكثر": "أكثر", "افضل": "أفضل", "احمد": "أحمد", "اريد": "أريد", "احب": "أحب"
            ]
        case .turkish:
            [
                "tesekkur": "teşekkür", "tesekkurler": "teşekkürler", "guzel": "güzel",
                "icin": "için", "degil": "değil", "cok": "çok", "simdi": "şimdi",
                "gunaydin": "günaydın", "turkiye": "Türkiye", "turkce": "Türkçe",
                "nasil": "nasıl", "nasilsin": "nasılsın", "gorusuruz": "görüşürüz",
                "ozur": "özür", "buyuk": "büyük", "kucuk": "küçük", "cunku": "çünkü",
                "baska": "başka", "soyle": "söyle", "ogrenmek": "öğrenmek"
            ]
        case .indonesian:
            [
                "yg": "yang", "tdk": "tidak", "dgn": "dengan", "utk": "untuk", "dlm": "dalam",
                "sdh": "sudah", "blm": "belum", "bgt": "banget", "bkn": "bukan", "sm": "sama",
                "krn": "karena", "tp": "tapi", "jg": "juga", "sy": "saya", "ak": "aku"
            ]
        case .vietnamese:
            [
                "khong": "không", "duoc": "được", "nguoi": "người", "nhung": "những",
                "nhieu": "nhiều", "chao": "chào", "tieng": "tiếng", "viet": "Việt",
                "thich": "thích", "phai": "phải", "biet": "biết", "muon": "muốn", "truoc": "trước",
                "nuoc": "nước", "giup": "giúp"
            ]
        case .dutch:
            [
                "ideeen": "ideeën", "cafe": "café", "belgie": "België",
                "nederland": "Nederland"
            ]
        case .polish:
            [
                "dziekuje": "dziękuję", "prosze": "proszę", "czesc": "cześć", "dzien": "dzień",
                "wieczor": "wieczór", "moze": "może", "juz": "już", "sie": "się",
                "czlowiek": "człowiek", "zycie": "życie", "swiat": "świat", "zrobic": "zrobić",
                "bedzie": "będzie", "miedzy": "między", "pozniej": "później", "wiecej": "więcej",
                "kiedys": "kiedyś", "cos": "coś", "ktos": "ktoś", "gdzie": "gdzie", "polska": "Polska"
            ]
        case .persian:
            [
                "انها": "آنها", "انجا": "آنجا", "ایا": "آیا", "امده": "آمده", "اخر": "آخر",
                "ارام": "آرام", "ازاد": "آزاد", "اسان": "آسان", "اشنا": "آشنا", "اقا": "آقا",
                "اب": "آب", "اتش": "آتش", "ادم": "آدم", "ارزو": "آرزو", "اموزش": "آموزش"
            ]
        case .ukrainian:
            [
                "украина": "Україна", "украинська": "українська", "киив": "Київ",
                "пять": "п'ять", "мясо": "м'ясо", "сімя": "сім'я", "обєкт": "об'єкт",
                "зїсти": "з'їсти", "їх": "їх", "її": "її"
            ]
        case .swedish:
            [
                "sverige": "Sverige", "stockholm": "Stockholm", "cafe": "café", "ide": "idé"
            ]
        case .hebrew:
            [:]
        case .greek:
            [
                "ειναι": "είναι", "ευχαριστω": "ευχαριστώ", "παρακαλω": "παρακαλώ",
                "καλημερα": "καλημέρα", "καλησπερα": "καλησπέρα", "καληνυχτα": "καληνύχτα",
                "σημερα": "σήμερα", "αυριο": "αύριο", "σπιτι": "σπίτι", "καλα": "καλά",
                "οχι": "όχι", "γιατι": "γιατί", "ελλαδα": "Ελλάδα", "ελληνικα": "ελληνικά",
                "πολυ": "πολύ", "μονο": "μόνο", "τωρα": "τώρα", "εδω": "εδώ", "εκει": "εκεί"
            ]
        case .czech:
            [
                "dekuji": "děkuji", "prosim": "prosím", "dobry": "dobrý", "vecer": "večer",
                "rano": "ráno", "zitra": "zítra", "vcera": "včera", "clovek": "člověk",
                "zivot": "život", "prace": "práce", "dum": "dům", "cas": "čas",
                "muze": "může", "muzete": "můžete", "kdyz": "když", "protoze": "protože",
                "jeste": "ještě", "takze": "takže", "vsechno": "všechno", "cesky": "český", "cestina": "čeština"
            ]
        case .romanian:
            [
                "multumesc": "mulțumesc", "buna": "bună", "dimineata": "dimineața", "maine": "mâine",
                "romania": "România", "romana": "română", "stiu": "știu", "esti": "ești",
                "asa": "așa", "putin": "puțin", "toti": "toți", "niste": "niște",
                "catre": "către", "pentru": "pentru", "fara": "fără", "dupa": "după",
                "pana": "până", "cand": "când", "inca": "încă", "intotdeauna": "întotdeauna"
            ]
        }
    }

    /// Words where both the bare and accented/apostrophe spelling are valid and require context.
    var ambiguousDiacriticPairs: [String: String] {
        switch self {
        case .english:
            ["ill": "I'll", "id": "I'd", "lets": "let's", "its": "it's", "well": "we'll", "were": "we're", "wed": "we'd"]
        case .spanish:
            ["esta": "está", "si": "sí", "se": "sé", "de": "dé", "te": "té", "que": "qué", "como": "cómo", "donde": "dónde", "cuando": "cuándo", "quien": "quién", "cual": "cuál", "mas": "más", "tu": "tú", "el": "él", "mi": "mí", "solo": "sólo", "este": "esté"]
        case .french:
            ["a": "à", "ou": "où", "la": "là", "des": "dès", "du": "dû", "sur": "sûr", "mur": "mûr"]
        case .german:
            ["schon": "schön", "konnte": "könnte", "wurde": "würde", "hatte": "hätte", "ware": "wäre", "uber": "über"]
        case .portuguese:
            ["e": "é", "esta": "está", "ate": "até", "pais": "país", "pode": "pôde", "por": "pôr", "tem": "têm", "vem": "vêm"]
        case .italian:
            ["e": "è", "si": "sì", "la": "là", "li": "lì", "da": "dà", "ne": "né", "se": "sé", "te": "tè"]
        case .russian:
            ["все": "всё", "еще": "ещё", "ее": "её", "узнаем": "узнаём"]
        case .arabic:
            ["ان": "أن", "او": "أو", "الى": "إلى", "انا": "أنا"]
        case .turkish:
            ["kar": "kâr", "hala": "hâlâ", "oldu": "öldü", "uc": "üç", "gore": "göre"]
        case .indonesian, .hebrew, .dutch, .vietnamese:
            // Vietnamese multi-way tone words are ranked across all foldedSpellings in context
            // rather than restricted to a single 1-to-1 pair.
            [:]
        case .polish:
            ["ze": "że", "sa": "są", "ma": "mą", "byc": "być", "miec": "mieć", "moc": "móc", "paczka": "pączka"]
        case .persian:
            ["ان": "آن", "ام": "آم", "از": "آز"]
        case .ukrainian:
            ["і": "ї", "іх": "їх", "іі": "її"]
        case .swedish:
            ["for": "för", "ar": "är", "pa": "på", "sa": "så", "har": "här"]
        case .greek:
            ["πως": "πώς", "που": "πού", "η": "ή", "οτι": "ότι", "απο": "από", "ενα": "ένα"]
        case .czech:
            ["ze": "že", "uz": "už", "byt": "být", "mam": "mám", "mas": "máš", "ma": "má", "vas": "váš", "nas": "náš"]
        case .romanian:
            ["si": "și", "ca": "că", "sa": "să", "poti": "poți", "ati": "ați"]
        }
    }

    /// Returns true if a scalar is a valid letter for this language's script.
    func isLanguageLetter(_ ch: Character) -> Bool {
        alphabet.keyIndex(for: ch) != nil || (allowsApostropheInWords && (ch == "'" || ch == "’"))
    }
}

/// Fast, immutable character-to-key-index mapping and layout geometry for a KeyboardLanguage.
/// Every supported language maps to at most 32 base keys so UInt32 / UInt64 bitmasks remain O(1).
struct KeyboardAlphabet: Sendable {
    let language: KeyboardLanguage
    /// Base key characters in deterministic order (0..<count, where count <= 32).
    let keys: [Character]
    let count: Int
    /// Normalized layout coordinates (x in 0..<cols, y in 0..<3) matching KeyboardLayout.
    let coordinates: [(x: Double, y: Double)]
    /// Adjacent key indices within Euclidean distance 1.45 on this language's layout.
    let adjacentKeys: [[Int]]
    /// Indices of keys on the bottom letter row (used for accidental-key-instead-of-space splits).
    let bottomRowIndices: Set<Int>
    /// Direct lookup table for ASCII bytes (0..<128); -1 means not mapped.
    private let asciiMap: [Int8]
    /// Lookup table for non-ASCII Unicode scalars (lowercased or uppercase or accented variants).
    private let unicodeMap: [UInt32: UInt8]
    /// Multi-key expansions for ligatures / digraph letters (e.g. ß -> ss, œ -> oe, æ -> ae).
    private let multiKeyExpansions: [UInt32: [UInt8]]
    /// Secondary folded character map for diacritic-stripped comparison (e.g. Spanish ñ -> n).
    private let asciiFoldMap: [UInt32: String]

    private static let cache: [KeyboardLanguage: KeyboardAlphabet] = {
        var result = [KeyboardLanguage: KeyboardAlphabet]()
        for language in KeyboardLanguage.allCases {
            result[language] = KeyboardAlphabet(language: language)
        }
        return result
    }()

    static func cached(for language: KeyboardLanguage) -> KeyboardAlphabet {
        cache[language]!
    }

    init(language: KeyboardLanguage) {
        self.language = language
        let rows = language.letterRows
        let cols = Double(language.columnCount)

        // For English, preserve exact a=0...z=25 ordering so legacy MKS1 SwipeModel
        // and all English index expectations match byte-for-byte.
        var orderedKeys = [Character]()
        var keyPositions = [Character: (x: Double, y: Double)]()
        var bottomChars = Set<Character>()

        for (rowIndex, rowStr) in rows.enumerated() {
            let chars = Array(rowStr)
            let rowInset = (cols - Double(chars.count)) / 2.0
            for (colIndex, ch) in chars.enumerated() {
                guard ch.isLetter else { continue }
                let x = rowInset + Double(colIndex) + 0.5
                let y = Double(rowIndex) + 0.5
                keyPositions[ch] = (x, y)
                if rowIndex == rows.count - 1 { bottomChars.insert(ch) }
            }
        }

        if language == .english {
            for scalar in UInt32(97)...UInt32(122) {
                orderedKeys.append(Character(UnicodeScalar(scalar)!))
            }
        } else if language.letterRows[0].first?.isASCII == true {
            // Latin layouts keep a=0...z=25 first, followed by any dedicated non-ASCII keys
            // in row order (e.g. Spanish ñ, Swedish å/ö/ä), matching train-language-models.py.
            for scalar in UInt32(97)...UInt32(122) {
                orderedKeys.append(Character(UnicodeScalar(scalar)!))
            }
            for rowStr in rows {
                for ch in rowStr where ch.isLetter {
                    if !orderedKeys.contains(ch) {
                        orderedKeys.append(ch)
                    }
                }
            }
        } else {
            // Non-Latin scripts (Cyrillic, Arabic, Persian, Hebrew, Greek): row-major order on the keyboard.
            for rowStr in rows {
                for ch in rowStr where ch.isLetter {
                    if !orderedKeys.contains(ch) {
                        orderedKeys.append(ch)
                    }
                }
            }
        }

        precondition(orderedKeys.count <= 32, "Alphabet size \(orderedKeys.count) exceeds 32-key bitmask limit")
        self.keys = orderedKeys
        self.count = orderedKeys.count

        var coords = [(x: Double, y: Double)]()
        var charToIdx = [Character: UInt8]()
        var bottomSet = Set<Int>()
        for (i, ch) in orderedKeys.enumerated() {
            charToIdx[ch] = UInt8(i)
            coords.append(keyPositions[ch] ?? (0, 0))
            if bottomChars.contains(ch) { bottomSet.insert(i) }
        }
        self.coordinates = coords
        self.bottomRowIndices = bottomSet

        var adj = Array(repeating: [Int](), count: orderedKeys.count)
        for i in 0..<orderedKeys.count {
            for j in 0..<orderedKeys.count where i != j {
                let dx = coords[i].x - coords[j].x
                let dy = coords[i].y - coords[j].y
                if hypot(dx, dy) <= 1.45 {
                    adj[i].append(j)
                }
            }
        }
        self.adjacentKeys = adj

        var ascii = Array(repeating: Int8(-1), count: 128)
        var uni = [UInt32: UInt8]()
        var multi = [UInt32: [UInt8]]()
        var fold = [UInt32: String]()

        func register(_ ch: Character, to idx: UInt8) {
            for variant in [String(ch), language.uppercased(String(ch)), language.lowercased(String(ch))] {
                guard variant.unicodeScalars.count == 1, let s = variant.unicodeScalars.first else { continue }
                if s.value < 128 {
                    ascii[Int(s.value)] = Int8(idx)
                } else {
                    uni[s.value] = idx
                }
            }
        }

        for (i, ch) in orderedKeys.enumerated() {
            register(ch, to: UInt8(i))
        }

        // Register language-specific diacritics, case variants, and script equivalents.
        func mapVariant(_ chars: String, to base: Character, foldTo: String? = nil) {
            guard let idx = charToIdx[base] else { return }
            let targetFold = foldTo ?? String(base)
            for ch in chars {
                register(ch, to: idx)
                for variant in [String(ch), language.uppercased(String(ch)), language.lowercased(String(ch))] {
                    if variant.unicodeScalars.count == 1, let s = variant.unicodeScalars.first {
                        fold[s.value] = targetFold
                    }
                }
            }
        }

        func mapMulti(_ ch: Character, to expansion: String) {
            var indices = [UInt8]()
            for c in expansion {
                if let idx = charToIdx[c] { indices.append(idx) }
            }
            guard !indices.isEmpty else { return }
            for variant in [String(ch), language.uppercased(String(ch)), language.lowercased(String(ch))] {
                if variant.unicodeScalars.count == 1, let s = variant.unicodeScalars.first {
                    multi[s.value] = indices
                    fold[s.value] = expansion
                    if let first = indices.first { uni[s.value] = first }
                }
            }
        }

        switch language {
        case .english, .indonesian:
            break
        case .spanish:
            mapVariant("áàäâ", to: "a")
            mapVariant("éèëê", to: "e")
            mapVariant("íìïî", to: "i")
            mapVariant("óòöô", to: "o")
            mapVariant("úùüû", to: "u")
            // Keep ñ as its own key (index 26), but also fold ñ -> n for diacritic-stripped matching.
            fold[UInt32("ñ".unicodeScalars.first!.value)] = "n"
            fold[UInt32("Ñ".unicodeScalars.first!.value)] = "n"
        case .french:
            mapVariant("àâäá", to: "a")
            mapVariant("éèêë", to: "e")
            mapVariant("îïíì", to: "i")
            mapVariant("ôöóò", to: "o")
            mapVariant("ùûüú", to: "u")
            mapVariant("ç", to: "c")
            mapVariant("ÿ", to: "y")
            mapMulti("œ", to: "oe")
            mapMulti("æ", to: "ae")
        case .german:
            mapVariant("äàáâ", to: "a")
            mapVariant("öòóô", to: "o")
            mapVariant("üùúû", to: "u")
            mapVariant("éèê", to: "e")
            mapMulti("ß", to: "ss")
        case .portuguese:
            mapVariant("áàâãä", to: "a")
            mapVariant("éèêë", to: "e")
            mapVariant("íìîï", to: "i")
            mapVariant("óòôõö", to: "o")
            mapVariant("úùûü", to: "u")
            mapVariant("ç", to: "c")
        case .italian:
            mapVariant("àáâä", to: "a")
            mapVariant("èéêë", to: "e")
            mapVariant("ìíîï", to: "i")
            mapVariant("òóôö", to: "o")
            mapVariant("ùúûü", to: "u")
        case .turkish:
            mapVariant("ç", to: "c")
            mapVariant("ğ", to: "g")
            mapVariant("ıîİ", to: "i")
            mapVariant("öô", to: "o")
            mapVariant("ş", to: "s")
            mapVariant("üû", to: "u")
            mapVariant("â", to: "a")
            // Explicitly ensure Turkish dotted/dotless I map to 'i' key index.
            if let iIdx = charToIdx["i"] {
                uni[0x0131] = iIdx // ı
                uni[0x0130] = iIdx // İ
                ascii[Int(Character("I").asciiValue!)] = Int8(iIdx)
                fold[0x0131] = "i"
                fold[0x0130] = "i"
            }
        case .russian:
            mapVariant("ё", to: "е")
            mapVariant("ъ", to: "ь")
        case .arabic:
            // Normalize alef/hamza variants to their primary keyboard key for swipe and fuzzy lookup.
            mapVariant("أإآٱ", to: "ا")
            mapVariant("ؤ", to: "و")
            mapVariant("ئ", to: "ي")
            // Keep ة and ى as distinct keyboard keys, while also folding for tolerant lookup.
            fold[UInt32("أ".unicodeScalars.first!.value)] = "ا"
            fold[UInt32("إ".unicodeScalars.first!.value)] = "ا"
            fold[UInt32("آ".unicodeScalars.first!.value)] = "ا"
            fold[UInt32("ٱ".unicodeScalars.first!.value)] = "ا"
            fold[UInt32("ؤ".unicodeScalars.first!.value)] = "و"
            fold[UInt32("ئ".unicodeScalars.first!.value)] = "ي"
            fold[UInt32("ى".unicodeScalars.first!.value)] = "ي"
            fold[UInt32("ة".unicodeScalars.first!.value)] = "ه"
        case .vietnamese:
            mapVariant("áàảãạăắằẳẵặâấầẩẫậ", to: "a")
            mapVariant("éèẻẽẹêếềểễệ", to: "e")
            mapVariant("íìỉĩị", to: "i")
            mapVariant("óòỏõọôốồổỗộơớờởỡợ", to: "o")
            mapVariant("úùủũụưứừửữự", to: "u")
            mapVariant("ýỳỷỹỵ", to: "y")
            mapVariant("đ", to: "d")
        case .dutch:
            mapVariant("áàäâ", to: "a")
            mapVariant("éèëê", to: "e")
            mapVariant("íìïî", to: "i")
            mapVariant("óòöô", to: "o")
            mapVariant("úùüû", to: "u")
            mapVariant("ç", to: "c")
            mapVariant("ñ", to: "n")
        case .polish:
            mapVariant("ą", to: "a")
            mapVariant("ć", to: "c")
            mapVariant("ę", to: "e")
            mapVariant("ł", to: "l")
            mapVariant("ń", to: "n")
            mapVariant("ó", to: "o")
            mapVariant("ś", to: "s")
            mapVariant("źż", to: "z")
        case .persian:
            mapVariant("آأإٱء", to: "ا")
            mapVariant("ژ", to: "ز")
            mapVariant("ئىي", to: "ی")
            mapVariant("ك", to: "ک")
            mapVariant("ؤ", to: "و")
            mapVariant("ةۀ", to: "ه")
        case .ukrainian:
            mapVariant("ї", to: "і")
            mapVariant("ґ", to: "г")
        case .swedish:
            mapVariant("áàâ", to: "a")
            mapVariant("éèêë", to: "e")
            mapVariant("óòô", to: "o")
            mapVariant("üúù", to: "u")
            // Keep å, ä, ö as dedicated keys (26, 27, 28) while also folding for bare-ASCII lookup.
            fold[UInt32("å".unicodeScalars.first!.value)] = "a"
            fold[UInt32("Å".unicodeScalars.first!.value)] = "a"
            fold[UInt32("ä".unicodeScalars.first!.value)] = "a"
            fold[UInt32("Ä".unicodeScalars.first!.value)] = "a"
            fold[UInt32("ö".unicodeScalars.first!.value)] = "o"
            fold[UInt32("Ö".unicodeScalars.first!.value)] = "o"
        case .hebrew:
            break
        case .greek:
            mapVariant("ά", to: "α")
            mapVariant("έ", to: "ε")
            mapVariant("ή", to: "η")
            mapVariant("ίϊΐ", to: "ι")
            mapVariant("ό", to: "ο")
            mapVariant("ύϋΰ", to: "υ")
            mapVariant("ώ", to: "ω")
        case .czech:
            mapVariant("á", to: "a")
            mapVariant("č", to: "c")
            mapVariant("ď", to: "d")
            mapVariant("éě", to: "e")
            mapVariant("í", to: "i")
            mapVariant("ň", to: "n")
            mapVariant("ó", to: "o")
            mapVariant("ř", to: "r")
            mapVariant("š", to: "s")
            mapVariant("ť", to: "t")
            mapVariant("úů", to: "u")
            mapVariant("ý", to: "y")
            mapVariant("ž", to: "z")
        case .romanian:
            mapVariant("ăâ", to: "a")
            mapVariant("î", to: "i")
            mapVariant("șş", to: "s")
            mapVariant("țţ", to: "t")
        }

        self.asciiMap = ascii
        self.unicodeMap = uni
        self.multiKeyExpansions = multi
        self.asciiFoldMap = fold
    }

    @inline(__always)
    func keyIndex(forASCII byte: UInt8) -> Int? {
        guard byte < 128 else { return nil }
        let idx = asciiMap[Int(byte)]
        return idx >= 0 ? Int(idx) : nil
    }

    @inline(__always)
    func keyIndex(for scalar: Unicode.Scalar) -> Int? {
        if scalar.value < 128 {
            let idx = asciiMap[Int(scalar.value)]
            return idx >= 0 ? Int(idx) : nil
        }
        return unicodeMap[scalar.value].map(Int.init)
    }

    @inline(__always)
    func keyIndex(for ch: Character) -> Int? {
        guard let first = ch.unicodeScalars.first else { return nil }
        return keyIndex(for: first)
    }

    /// Expands a word into its sequence of on-keyboard key indices (preserving repeats; skips apostrophes/harakat).
    func keyIndices(for word: String) -> [UInt8] {
        var result = [UInt8]()
        result.reserveCapacity(word.count)
        for scalar in word.unicodeScalars {
            if let expanded = multiKeyExpansions[scalar.value] {
                result.append(contentsOf: expanded)
            } else if let idx = keyIndex(for: scalar) {
                result.append(UInt8(idx))
            }
        }
        return result
    }

    /// Deduplicates consecutive repeated key indices for swipe paths.
    func swipeKeys(for word: String) -> [UInt8] {
        var result = [UInt8]()
        result.reserveCapacity(word.count)
        for scalar in word.unicodeScalars {
            if let expanded = multiKeyExpansions[scalar.value] {
                for code in expanded where result.last != code {
                    result.append(code)
                }
            } else if let idx = keyIndex(for: scalar) {
                let code = UInt8(idx)
                if result.last != code {
                    result.append(code)
                }
            }
        }
        return result
    }

    /// Produces a diacritic/hamza-folded lowercase key string for tolerant matching.
    func fold(_ word: String) -> String {
        let normalized = language == .vietnamese ? word.precomposedStringWithCanonicalMapping : word
        let lower = language.lowercased(normalized)
        var out = ""
        out.reserveCapacity(lower.count)
        for scalar in lower.unicodeScalars {
            // Skip Arabic/Persian harakat & tatweel or Hebrew niqqud combining marks.
            if (language == .arabic || language == .persian)
                && ((0x064B...0x065F).contains(scalar.value) || scalar.value == 0x0640 || scalar.value == 0x0670) {
                continue
            }
            if language == .hebrew && (0x0591...0x05C7).contains(scalar.value) {
                continue
            }
            if let folded = asciiFoldMap[scalar.value] {
                out.append(folded)
            } else if scalar.value == 0x2019 || scalar.value == 0x2018 {
                out.append("'")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Euclidean distance between two key indices on this language's layout.
    func keyDistance(_ a: Int, _ b: Int) -> Double {
        if a == b { return 0 }
        guard a >= 0, a < count, b >= 0, b < count else { return 5.0 }
        let pa = coordinates[a], pb = coordinates[b]
        return hypot(pa.x - pb.x, pa.y - pb.y)
    }

    func keyDistanceSquared(_ a: Character, _ b: Character) -> Double {
        guard let ia = keyIndex(for: a), let ib = keyIndex(for: b) else { return 9.0 }
        if ia == ib { return 0 }
        let pa = coordinates[ia], pb = coordinates[ib]
        let dx = pa.x - pb.x, dy = pa.y - pb.y
        return dx * dx + dy * dy
    }

    /// Two bits per letter encode presence and repetition for fast edit-distance pruning.
    func letterMask(_ word: String) -> UInt64 {
        var seen: UInt64 = 0
        var repeats: UInt64 = 0
        for code in keyIndices(for: word) {
            let bit = UInt64(1) << UInt64(code)
            repeats |= seen & bit
            seen |= bit
        }
        return seen | (repeats << 32)
    }
}
