import XCTest
import UIKit

// XCTest schedules whole classes on separate workers. Keep the expensive
// language-pack traversals in separate suites, with the same reset after each test.
class MultilingualTestCase: XCTestCase {
    override func tearDown() {
        SwipeLexicon.setActiveLanguage(.english)
        super.tearDown()
    }
}

final class MultilingualResourceTests: MultilingualTestCase {
    func testAllTwentyLanguagesMetadataAndAlphabetInvariants() {
        XCTAssertEqual(KeyboardLanguage.allCases.count, 20)
        for lang in KeyboardLanguage.allCases {
            let alphabet = lang.alphabet
            XCTAssertGreaterThanOrEqual(alphabet.count, 25, "\(lang) should have at least 25 keys")
            XCTAssertLessThanOrEqual(alphabet.count, 32, "\(lang) must fit 32-key bitmask budget")
            XCTAssertEqual(Set(alphabet.keys).count, alphabet.count, "\(lang) keys must be unique")
            XCTAssertEqual(alphabet.coordinates.count, alphabet.count)
            XCTAssertEqual(alphabet.adjacentKeys.count, alphabet.count)
            XCTAssertFalse(lang.nativeName.isEmpty)
            XCTAssertFalse(lang.speechLocaleIdentifier.isEmpty)
            XCTAssertFalse(lang.textCheckerLanguage.isEmpty)
            // Every base key must map back to its exact index.
            for (idx, ch) in alphabet.keys.enumerated() {
                XCTAssertEqual(alphabet.keyIndex(for: ch), idx, "\(lang) key \(ch)")
                XCTAssertFalse(alphabet.adjacentKeys[idx].isEmpty, "\(lang) key \(ch) should have neighbors")
            }
        }
        // English preserves legacy resource names.
        XCTAssertEqual(KeyboardLanguage.english.vocabularyResource, "English")
        XCTAssertEqual(KeyboardLanguage.english.contextModelResource, "ContextModel")
        XCTAssertEqual(KeyboardLanguage.english.predictorResource, "EnglishPredictor")
        XCTAssertEqual(KeyboardLanguage.english.swipeModelResource, "SwipeModel")
        XCTAssertTrue(KeyboardLanguage.arabic.isRightToLeft)
        XCTAssertTrue(KeyboardLanguage.persian.isRightToLeft)
        XCTAssertTrue(KeyboardLanguage.hebrew.isRightToLeft)
        XCTAssertFalse(KeyboardLanguage.arabic.hasCase)
        XCTAssertFalse(KeyboardLanguage.persian.hasCase)
        XCTAssertFalse(KeyboardLanguage.hebrew.hasCase)
        XCTAssertEqual(KeyboardLanguage.persian.noCaseShiftLabels?.off, "آژئ")
        XCTAssertEqual(KeyboardLanguage.hebrew.noCaseShiftLabels?.off, "׳״")
        XCTAssertTrue(KeyboardLanguage.german.preservesCapitalizationInLexicon)
        XCTAssertTrue(KeyboardLanguage.turkish.usesTurkishCase)
        XCTAssertTrue(KeyboardLanguage.ukrainian.allowsApostropheInWords)
        // Greek π is a letter in Greek, while remaining a symbol on the default .more page.
        XCTAssertFalse(Key.text("π").isLetter)
        XCTAssertTrue(Key.text("π").isLetter(in: .greek))
        XCTAssertFalse(Key.text("π").isLetter(in: .english))
    }

    func testAllTwentyLayoutsHaveNoOverlapAndSymmetricSplitDuo() {
        for lang in KeyboardLanguage.allCases {
            for width in [320.0, 390.0, 801.0] {
                for numberRow in [false, true] {
                    let layout = KeyboardLayout(
                        size: CGSize(width: width, height: 260),
                        layer: .letters,
                        showsGlobe: width > 640,
                        language: lang,
                        shifted: false,
                        numberRow: numberRow
                    )
                    let grid = layout.placements().filter { $0.frame.minY >= 16 }
                    for (i, a) in grid.enumerated() {
                        for b in grid[(i + 1)...] {
                            XCTAssertFalse(
                                a.frame.insetBy(dx: 0.25, dy: 0.25).intersects(b.frame.insetBy(dx: 0.25, dy: 0.25)),
                                "\(lang) w=\(width) overlaps \(a.key) \(a.frame) with \(b.key) \(b.frame)"
                            )
                        }
                    }
                    // Every letter key of the language must appear on the board.
                    let placedTexts = Set(grid.compactMap { placement -> String? in
                        if case let .text(s) = placement.key { return s }
                        return nil
                    })
                    for row in lang.letterRows {
                        for ch in row {
                            XCTAssertTrue(placedTexts.contains(String(ch)), "\(lang) missing key \(ch)")
                        }
                    }
                    if width > 640 {
                        // Split Duo must have two space bars (left and right thumb halves).
                        let spaces = grid.filter { $0.key == .space }
                        XCTAssertEqual(spaces.count, 2, "\(lang) split should have 2 space bars")
                    }
                }
            }
        }
        // Shifted secondary layers for no-case scripts render distinct keys without overlapping.
        for (lang, expectedKeys) in [
            (KeyboardLanguage.arabic, ["أ", "إ", "آ"]),
            (KeyboardLanguage.persian, ["آ", "ژ", "ئ"]),
            (KeyboardLanguage.hebrew, ["׳", "״", "₪"])
        ] {
            let shifted = KeyboardLayout(
                size: CGSize(width: 801, height: 260),
                layer: .letters,
                showsGlobe: true,
                language: lang,
                shifted: true
            )
            let keys = Set(shifted.placements().compactMap { p -> String? in
                if case let .text(s) = p.key { return s }
                return nil
            })
            for expected in expectedKeys {
                XCTAssertTrue(keys.contains(expected), "\(lang) shifted layer missing \(expected)")
            }
        }
    }

    func testLongPressHoldPickersCombineSymbolsAndDiacritics() throws {
        // Spanish includes inverted punctuation and accents while keeping Pixel symbol hints.
        let esA = try XCTUnwrap(KeyboardLanguage.spanish.hold(for: .text("a"), row: 1, columnIndex: 0))
        XCTAssertEqual(esA.symbol, "@")
        XCTAssertTrue(esA.picker?.first?.contains("á") == true)
        let esPeriod = try XCTUnwrap(KeyboardLanguage.spanish.hold(for: .text(".")))
        XCTAssertTrue(esPeriod.picker?.flatMap { $0 }.contains("¿") == true)
        XCTAssertTrue(esPeriod.picker?.flatMap { $0 }.contains("¡") == true)

        // French includes accented e and guillemets.
        let frE = try XCTUnwrap(KeyboardLanguage.french.hold(for: .text("e"), row: 0, columnIndex: 2))
        XCTAssertEqual(frE.symbol, "|")
        XCTAssertTrue(frE.picker?.first?.contains("é") == true)
        XCTAssertTrue(frE.picker?.first?.contains("è") == true)

        // German includes umlauts and ß.
        let deS = try XCTUnwrap(KeyboardLanguage.german.hold(for: .text("s"), row: 1, columnIndex: 1))
        XCTAssertTrue(deS.picker?.first?.contains("ß") == true)

        // Russian includes ё and ъ.
        let ruE = try XCTUnwrap(KeyboardLanguage.russian.hold(for: .text("е"), row: 0, columnIndex: 4))
        XCTAssertTrue(ruE.picker?.first?.contains("ё") == true)

        // Arabic includes hamza variants and Arabic question mark.
        let arAlef = try XCTUnwrap(KeyboardLanguage.arabic.hold(for: .text("ا"), row: 1, columnIndex: 5))
        XCTAssertTrue(arAlef.picker?.first?.contains("أ") == true)
        XCTAssertTrue(arAlef.picker?.first?.contains("إ") == true)
        let arPeriod = try XCTUnwrap(KeyboardLanguage.arabic.hold(for: .text(".")))
        XCTAssertTrue(arPeriod.picker?.flatMap { $0 }.contains("؟") == true)
    }

    func testTurkishLocaleCasingAndArabicNoCase() {
        var trState = TypingState()
        trState.language = .turkish
        _ = trState.press(.shift, before: "", smartPeriod: false, at: 1)
        let upperI = trState.press(.text("i"), before: "", smartPeriod: false, at: 2)
        XCTAssertEqual(upperI, .insert("İ"))
        XCTAssertEqual(KeyboardLanguage.turkish.lowercased("İSTANBUL"), "istanbul")
        XCTAssertEqual(KeyboardLanguage.turkish.lowercased("I"), "ı")
        XCTAssertEqual(KeyboardLanguage.turkish.uppercased("ı"), "I")

        var arState = TypingState()
        arState.language = .arabic
        arState.updateCapitalization(before: "", style: .sentences)
        XCTAssertEqual(arState.shift, .off)

        var heState = TypingState()
        heState.language = .hebrew
        heState.updateCapitalization(before: "", style: .sentences)
        XCTAssertEqual(heState.shift, .off)

        var elState = TypingState()
        elState.language = .greek
        _ = elState.press(.shift, before: "", smartPeriod: false, at: 1)
        XCTAssertEqual(elState.press(.text("π"), before: "", smartPeriod: false, at: 2), .insert("Π"))
    }

    func testAllTwentyLanguageResourcesLoadCleanly() {
        defer { _ = EmojiCatalog.shared(for: .english) }
        for lang in KeyboardLanguage.allCases {
            SwipeLexicon.setActiveLanguage(lang)
            let lexicon = SwipeLexicon.shared(for: lang)
            XCTAssertGreaterThan(lexicon.entries.count, 10_000, "\(lang) lexicon should load >10k words")
            XCTAssertNotNil(lexicon.predictor, "\(lang) neural predictor should load")
            XCTAssertNotNil(lexicon.swipeModel, "\(lang) swipe model should load")
            let context = ContextLanguageModel.shared(for: lang)
            XCTAssertTrue(context.isLoaded, "\(lang) context model should load")
            let emoji = EmojiCatalog.shared(for: lang)
            XCTAssertGreaterThan(emoji.entries.count, 1_000, "\(lang) emoji catalog should load")
        }
        SwipeLexicon.setActiveLanguage(.english)
    }

    func testSingleActiveLanguageCacheEviction() {
        SwipeLexicon.setActiveLanguage(.spanish)
        _ = SwipeLexicon.shared(for: .spanish)
        _ = ContextLanguageModel.shared(for: .spanish)
        XCTAssertEqual(SwipeLexicon.activeLanguage, .spanish)
        XCTAssertEqual(ContextLanguageModel.activeLanguage, .spanish)

        SwipeLexicon.setActiveLanguage(.russian)
        XCTAssertFalse(SwipeLexicon.isLoaded, "Switching language must evict previous lexicon before loading new one")
        XCTAssertFalse(ContextLanguageModel.isSharedLoaded, "Switching language must evict previous context model")
        let ruLex = SwipeLexicon.shared(for: .russian)
        XCTAssertEqual(ruLex.language, .russian)
    }
}

final class MultilingualCorrectionTests: MultilingualTestCase {
    @MainActor
    func testAutocorrectAndDiacriticRestorationAcrossLanguages() throws {
        let suite = UserDefaults(suiteName: "MultilingualTests.\(UUID().uuidString)")!
        let dict = UserDictionary(defaults: suite, syncShared: false)
        let completions = Completions(userDictionary: dict)

        func checkFix(_ lang: KeyboardLanguage, before: String, typed: String, expected: String, file: StaticString = #filePath, line: UInt = #line) {
            SwipeLexicon.setActiveLanguage(lang)
            guard let ctx = WordContext(before: before + typed, after: "", selected: false, shift: .off, language: lang) else {
                XCTFail("Failed to build WordContext for \(lang) \(typed)", file: file, line: line)
                return
            }
            let fix = completions.correction(for: ctx, tapPoints: nil, keyMap: nil)
            XCTAssertEqual(fix, expected, "[\(lang)] '\(before)\(typed)' expected '\(expected)' got '\(fix ?? "nil")'", file: file, line: line)
        }

        // Spanish: accents & ñ restoration + typo recovery
        checkFix(.spanish, before: "Hasta ", typed: "manana", expected: "mañana")
        checkFix(.spanish, before: "Yo ", typed: "tambien", expected: "también")
        checkFix(.spanish, before: "Muchas ", typed: "gracais", expected: "gracias")

        // French: elisions & accents
        checkFix(.french, before: "Oui ", typed: "cest", expected: "c'est")
        checkFix(.french, before: "Moi ", typed: "jai", expected: "j'ai")
        checkFix(.french, before: "Un ", typed: "cafe", expected: "café")

        // German: umlauts & German noun capitalization
        checkFix(.german, before: "Das ist ", typed: "fuer", expected: "für")
        checkFix(.german, before: "Das ", typed: "haus", expected: "Haus")
        checkFix(.german, before: "Keine ", typed: "zeit", expected: "Zeit")

        // Portuguese: tilde, circumflex, cedilla
        checkFix(.portuguese, before: "Eu ", typed: "nao", expected: "não")
        checkFix(.portuguese, before: "Como ", typed: "voce", expected: "você")
        checkFix(.portuguese, before: "Meu ", typed: "coracao", expected: "coração")

        // Italian: accents
        checkFix(.italian, before: "Dimmi ", typed: "perche", expected: "perché")
        checkFix(.italian, before: "Una grande ", typed: "citta", expected: "città")

        // Russian: Cyrillic transposition / typo
        checkFix(.russian, before: "", typed: "привте", expected: "привет")

        // Arabic: Hamza restoration
        checkFix(.arabic, before: "", typed: "انا", expected: "أنا")

        // Turkish: Diacritics
        checkFix(.turkish, before: "Çok ", typed: "guzel", expected: "güzel")
        checkFix(.turkish, before: "Çok ", typed: "tesekkur", expected: "teşekkür")

        // Indonesian: Typo recovery
        checkFix(.indonesian, before: "", typed: "selmat", expected: "selamat")

        // Vietnamese: Diacritic / tone restoration
        checkFix(.vietnamese, before: "Tôi ", typed: "khong", expected: "không")
        checkFix(.vietnamese, before: "Xin ", typed: "chao", expected: "chào")

        // Dutch: Typo recovery
        checkFix(.dutch, before: "Heel ", typed: "bedaknt", expected: "bedankt")

        // Polish: Diacritic restoration
        checkFix(.polish, before: "Bardzo ", typed: "dziekuje", expected: "dziękuję")

        // Persian: Alef-madda restoration
        checkFix(.persian, before: "", typed: "انها", expected: "آنها")

        // Ukrainian: Apostrophe & typo recovery
        checkFix(.ukrainian, before: "", typed: "пять", expected: "п'ять")

        // Swedish: Typo recovery
        checkFix(.swedish, before: "", typed: "tackk", expected: "tack")

        // Hebrew: Typo recovery
        checkFix(.hebrew, before: "", typed: "תדוה", expected: "תודה")

        // Greek: Tonos restoration
        checkFix(.greek, before: "", typed: "ευχαριστω", expected: "ευχαριστώ")
        checkFix(.greek, before: "", typed: "καλημερα", expected: "καλημέρα")

        // Czech: Diacritic restoration
        checkFix(.czech, before: "Moc ", typed: "dekuji", expected: "děkuji")

        // Romanian: Diacritic restoration (comma-below ș/ț)
        checkFix(.romanian, before: "", typed: "multumesc", expected: "mulțumesc")
    }

    @MainActor
    func testMisspellingsAreCorrectedInEveryLanguage() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "MultilingualMisspellings.\(UUID().uuidString)"))
        let engine = Completions(userDictionary: UserDictionary(defaults: suite, syncShared: false))
        defer { SwipeLexicon.setActiveLanguage(.english) }
        let misspelled: [KeyboardLanguage: [String: String]] = [
            .spanish: ["Es una exepcion": "excepción", "Lo hemos resivido": "recibido"],
            .french: ["C'est une discution": "discussion", "Ils vivent enssenble": "ensemble"],
            .german: ["Er hat mich korregiert": "korrigiert", "Das ist garnicht": "gar nicht"],
            .portuguese: ["Não está desponivel": "disponível", "A casa propia": "própria"],
            .italian: ["Sono in ospidale": "ospedale"], .dutch: ["Een nieuw produkt": "product"],
            .swedish: ["Han sitter brevid": "bredvid"], .russian: ["Это наш призедент": "президент"]
        ]
        // Rare spellings, English words and informal forms that people choose stay as typed.
        let literal: [KeyboardLanguage: String] = [
            .spanish: "Vive tranquilamente", .french: "Il fait du shopping", .german: "Das ist krass",
            .turkish: "Sen nerde", .italian: "Ho visto un film"
        ]
        // Close to a common word, but with a meaning of their own.
        let ownMeaning: [KeyboardLanguage: String] = [
            .arabic: "ثم نضيف", .turkish: "Bu kurala tabi", .dutch: "De verassing", .polish: "Ona jest niema",
            .romanian: "Pentru a mia", .portuguese: "A cruz que encima", .hebrew: "היה יותר משהוא",
            .greek: "Συγνώμη", .italian: "Io dò"
        ]
        var failures = [String]()
        for language in KeyboardLanguage.allCases {
            SwipeLexicon.setActiveLanguage(language)
            func correction(_ text: String) throws -> String? {
                let context = try XCTUnwrap(WordContext(before: text, after: "", selected: false, shift: .off, language: language))
                return engine.correction(for: context, tapPoints: nil, keyMap: nil)
            }
            for (text, expected) in misspelled[language] ?? [:] {
                XCTAssertEqual(try correction(text), expected, "\(language) \(text)")
            }
            if let text = literal[language] { XCTAssertNil(try correction(text), "\(language) \(text)") }
            if let text = ownMeaning[language] { XCTAssertNil(try correction(text), "\(language) \(text)") }
            XCTAssertGreaterThanOrEqual(language.everydayMisspellings.count, 9, "\(language)")
            for (typed, meant) in language.everydayMisspellings {
                if typed != language.lowercased(typed) || language.everydayMisspellings[language.lowercased(meant)] != nil {
                    failures.append("\(language) \(typed) can't be looked up")
                }
                let fix = try correction("x, " + typed)
                if fix?.lowercased() != meant.lowercased() { failures.append("\(language) \(typed) became \(fix ?? "nil")") }
            }
        }
        XCTAssertEqual(failures, [])
    }

    @MainActor
    func testPhraseSuggestionKeepsTheCasingOfBothWords() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "PhraseCasing.\(UUID().uuidString)"))
        let engine = Completions(userDictionary: UserDictionary(defaults: suite, syncShared: false))
        defer { SwipeLexicon.setActiveLanguage(.english) }
        for (language, text, typed, phrase) in [
            (KeyboardLanguage.italian, "Questo e VERO", "e VERO", "è VERO"), (.italian, "Questo e Vero", "e Vero", "è Vero"),
            (.italian, "Questo e vero", "e vero", "è vero"), (.english, "I think id GO", "id GO", "I'd GO")
        ] {
            SwipeLexicon.setActiveLanguage(language)
            var context = try XCTUnwrap(WordContext(before: text, after: "", selected: false, shift: .off, language: language))
            context.phraseCorrection = try XCTUnwrap(engine.precedingFix(before: text, current: context), text)
            let suggestions = engine.suggestions(for: context, autoCorrect: true)
            let index = try XCTUnwrap(suggestions.autoCorrectIndex, text)
            XCTAssertEqual(suggestions.words[index], phrase, text)
            // The whole phrase is replaced, not just the word being typed.
            XCTAssertEqual(context.edit(for: suggestions.words[index]).deletions, typed.count, text)
        }
    }
}

final class MultilingualKeyboardTests: MultilingualTestCase {
    func testSwipeDecodingAcrossAllTwentyLanguagesContinuousAndSplit() {
        let samples: [(KeyboardLanguage, String)] = [
            (.english, "hello"),
            (.spanish, "gracias"),
            (.french, "bonjour"),
            (.german, "danke"),
            (.portuguese, "obrigado"),
            (.italian, "grazie"),
            (.russian, "привет"),
            (.arabic, "مرحبا"),
            (.turkish, "merhaba"),
            (.indonesian, "selamat"),
            (.vietnamese, "không"),
            (.dutch, "bedankt"),
            (.polish, "dziękuję"),
            (.persian, "سلام"),
            (.ukrainian, "привіт"),
            (.swedish, "tack"),
            (.hebrew, "שלום"),
            (.greek, "καλημέρα"),
            (.czech, "děkuji"),
            (.romanian, "mulțumesc")
        ]

        for (lang, target) in samples {
            SwipeLexicon.setActiveLanguage(lang)
            let lexicon = SwipeLexicon.shared(for: lang)
            let contextModel = ContextLanguageModel.shared(for: lang)
            for width in [390.0, 801.0] {
                let layout = KeyboardLayout(
                    size: CGSize(width: width, height: 255),
                    layer: .letters,
                    showsGlobe: false,
                    language: lang
                )
                let letterPlacements: [(String, CGRect)] = layout.placements().compactMap { placement in
                    guard case let .text(s) = placement.key, placement.key.isLetter(in: lang) else { return nil }
                    return (s, placement.frame)
                }
                let decoder = SwipeDecoder(keys: letterPlacements, language: lang)
                let alphabet = lang.alphabet
                let seq = alphabet.swipeKeys(for: target)
                var byIdx = [Int: CGPoint]()
                for (label, frame) in letterPlacements {
                    if let first = label.first, let idx = alphabet.keyIndex(for: first), byIdx[idx] == nil {
                        byIdx[idx] = CGPoint(x: frame.midX, y: frame.midY)
                    }
                }
                let anchors = seq.compactMap { byIdx[Int($0)] }
                XCTAssertEqual(anchors.count, seq.count, "\(lang) missing swipe anchor for \(target)")
                var points = [CGPoint]()
                for i in 0..<(anchors.count - 1) {
                    let a = anchors[i], b = anchors[i + 1]
                    for step in 0..<5 {
                        let t = CGFloat(step) / 5.0
                        points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                    }
                }
                points.append(anchors.last!)
                let candidates = decoder.candidates(for: points, lexicon: lexicon, contextModel: contextModel)
                    .map { lang.lowercased($0) }
                XCTAssertTrue(
                    candidates.contains(lang.lowercased(target)),
                    "\(lang) width=\(width) swipe '\(target)' got \(candidates)"
                )
            }
        }
    }

    func testLocalizedEmojiSearchAcrossAllTwentyLanguages() {
        let queries: [(KeyboardLanguage, String)] = [
            (.english, "smile"),
            (.spanish, "sonrisa"),
            (.french, "sourire"),
            (.german, "lächeln"),
            (.portuguese, "sorriso"),
            (.italian, "sorriso"),
            (.russian, "улыбка"),
            (.arabic, "ابتسامة"),
            (.turkish, "gülümseme"),
            (.indonesian, "senyum"),
            (.vietnamese, "cười"),
            (.dutch, "glimlach"),
            (.polish, "uśmiech"),
            (.persian, "لبخند"),
            (.ukrainian, "усмішка"),
            (.swedish, "leende"),
            (.hebrew, "חיוך"),
            (.greek, "χαμόγελο"),
            (.czech, "úsměv"),
            (.romanian, "zâmbet")
        ]
        defer { _ = EmojiCatalog.shared(for: .english) }
        for (lang, query) in queries {
            let catalog = EmojiCatalog.shared(for: lang)
            let results = catalog.search(query)
            XCTAssertFalse(results.isEmpty, "\(lang) emoji search for '\(query)' should return matches")
        }
    }

    @MainActor
    func testPreferencesPersistenceAndLanguageSwitchingInKeyboardView() throws {
        let suiteName = "MultilingualPrefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        var prefs = KeyboardPreferences(defaults: defaults, preferredLanguages: ["en-US"])
        XCTAssertEqual(prefs.activeLanguage, .english)
        prefs.activeLanguage = .french
        prefs.enabledLanguages = [.english, .french, .russian]
        prefs.save(to: defaults)

        let reloaded = KeyboardPreferences(defaults: defaults, preferredLanguages: ["en-US"])
        XCTAssertEqual(reloaded.activeLanguage, .french)
        XCTAssertEqual(reloaded.enabledLanguages, [.english, .french, .russian])

        // Launch argument override works cleanly.
        let overridden = KeyboardPreferences.load(defaults: defaults, arguments: ["activeLanguage": "ar"])
        XCTAssertEqual(overridden.activeLanguage, .arabic)

        // Switching language inside KeyboardView rebuilds the layout with the new keys.
        let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 255))
        keyboard.persistsPreferences = false
        keyboard.layoutIfNeeded()
        keyboard.setActiveLanguage(.russian)
        keyboard.layoutIfNeeded()
        XCTAssertEqual(keyboard.preferences.activeLanguage, .russian)
        let buttons = keyboard.subviews.compactMap { $0 as? KeyButton }
        XCTAssertTrue(buttons.contains { $0.key == .text("й") })

        // Opening the language picker shows the supported languages.
        keyboard.showLanguagePicker()
        let picker = keyboard.subviews.compactMap { $0 as? LanguageSwitcherPanel }.first
        XCTAssertNotNil(picker)
        keyboard.setActiveLanguage(.english)
    }

    @MainActor
    func testSpaceBarTitleOnlyShowsWhenActiveLanguageDiffersFromDeviceDefault() throws {
        // Pure rule checks across English and non-English device defaults.
        XCTAssertNil(KeyboardLanguage.spaceBarTitle(for: .english, deviceDefault: .english))
        XCTAssertEqual(KeyboardLanguage.spaceBarTitle(for: .spanish, deviceDefault: .english), "Español")
        XCTAssertNil(KeyboardLanguage.spaceBarTitle(for: .spanish, deviceDefault: .spanish))
        XCTAssertEqual(KeyboardLanguage.spaceBarTitle(for: .english, deviceDefault: .spanish), "English")
        XCTAssertNil(KeyboardLanguage.spaceBarTitle(for: .hebrew, deviceDefault: .hebrew))
        XCTAssertEqual(KeyboardLanguage.spaceBarTitle(for: .hebrew, deviceDefault: .english), "עברית")

        // On KeyboardView, switching away from the device default shows the language on Space,
        // and switching back hides it again even when multiple languages remain enabled.
        let deviceDefault = KeyboardLanguage.systemDefault()
        let alternate: KeyboardLanguage = deviceDefault == .russian ? .spanish : .russian

        let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 255))
        keyboard.persistsPreferences = false
        keyboard.setActiveLanguage(deviceDefault)
        keyboard.layoutIfNeeded()

        let initialSpace = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyButton }.first { $0.key == .space })
        XCTAssertNil(initialSpace.spaceTitle)
        XCTAssertEqual(initialSpace.accessibilityLabel, "Space")

        keyboard.setActiveLanguage(alternate)
        keyboard.layoutIfNeeded()
        let alternateSpace = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyButton }.first { $0.key == .space })
        XCTAssertEqual(alternateSpace.spaceTitle, alternate.nativeName)
        XCTAssertEqual(alternateSpace.accessibilityLabel, "Space, \(alternate.nativeName)")

        keyboard.setActiveLanguage(deviceDefault)
        keyboard.layoutIfNeeded()
        XCTAssertGreaterThan(keyboard.preferences.enabledLanguages.count, 1)
        let restoredSpace = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyButton }.first { $0.key == .space })
        XCTAssertNil(restoredSpace.spaceTitle)
        XCTAssertEqual(restoredSpace.accessibilityLabel, "Space")
    }

    func testSystemLanguageDefaultingFromPreferredLanguages() {
        let suiteName = "MultilingualSystemDefault.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!

        // Bilingual phone defaults to first supported preferred language and enables all matching ones.
        let bilingual = KeyboardPreferences(defaults: defaults, preferredLanguages: ["es-MX", "en-US"])
        XCTAssertEqual(bilingual.activeLanguage, .spanish)
        XCTAssertEqual(bilingual.enabledLanguages, [.spanish, .english])

        // Underscore region codes and unsupported languages in between are handled cleanly.
        let mixed = KeyboardPreferences(defaults: defaults, preferredLanguages: ["ja-JP", "pt_BR", "fr-CA"])
        XCTAssertEqual(mixed.activeLanguage, .portuguese)
        XCTAssertEqual(mixed.enabledLanguages, [.portuguese, .french])

        // Legacy Indonesian ("in") and Hebrew ("iw") ISO codes map cleanly.
        let legacyID = KeyboardPreferences(defaults: defaults, preferredLanguages: ["in-ID"])
        XCTAssertEqual(legacyID.activeLanguage, .indonesian)
        XCTAssertEqual(legacyID.enabledLanguages, [.indonesian])

        let legacyHE = KeyboardPreferences(defaults: defaults, preferredLanguages: ["iw-IL"])
        XCTAssertEqual(legacyHE.activeLanguage, .hebrew)
        XCTAssertEqual(legacyHE.enabledLanguages, [.hebrew])

        // Unsupported preferred languages fall back to English.
        let fallback = KeyboardPreferences(defaults: defaults, preferredLanguages: ["ja-JP", "ko-KR"])
        XCTAssertEqual(fallback.activeLanguage, .english)
        XCTAssertEqual(fallback.enabledLanguages, [.english])

        // Once the user saves an explicit choice, it takes precedence over system preferred languages.
        var explicit = bilingual
        explicit.activeLanguage = .german
        explicit.save(to: defaults)
        let saved = KeyboardPreferences(defaults: defaults, preferredLanguages: ["es-MX", "en-US"])
        XCTAssertEqual(saved.activeLanguage, .german)
    }

    @MainActor
    func testMultilingualDictationCleanupAndSpeechLocaleResolution() {
        // Polish / Swedish lowercase "i" ("and" / "in") must NOT be uppercased to English "I".
        XCTAssertEqual(
            RuleBasedDictationCleaner.cleanSmart("kot i pies", sentenceStart: true, language: .polish),
            "Kot i pies"
        )
        XCTAssertEqual(
            RuleBasedDictationCleaner.cleanSmart("i huset", sentenceStart: false, language: .swedish),
            "i huset"
        )
        // Turkish sentence-start "i" capitalizes to dotted "İ".
        XCTAssertEqual(
            RuleBasedDictationCleaner.cleanSmart("istanbul güzel", sentenceStart: true, language: .turkish),
            "İstanbul güzel"
        )
        // Greek semicolon acts as a question mark / sentence boundary.
        let greekCtx = DictationCleanupContext(beforeCursor: "Πάμε σινεμά; ", language: .greek)
        XCTAssertTrue(greekCtx.isSentenceStart)
        // Hebrew / Arabic / Persian have no case, so mid-sentence insertion never mutates casing.
        let hebrewCtx = DictationCleanupContext(beforeCursor: "שלום ", language: .hebrew)
        XCTAssertFalse(hebrewCtx.isSentenceStart)
        // Speech locale resolver matches same-language variants without silently falling back to English.
        let mockSupported: Set<Locale> = [Locale(identifier: "en-US"), Locale(identifier: "es-MX"), Locale(identifier: "he-IL"), Locale(identifier: "uk-UA")]
        XCTAssertEqual(
            OnDeviceSpeechEngine.resolveSFSpeechLocale(for: Locale(identifier: "es-ES"), supported: mockSupported)?.identifier,
            "es-MX"
        )
        XCTAssertEqual(
            OnDeviceSpeechEngine.resolveSFSpeechLocale(for: Locale(identifier: "iw-IL"), supported: mockSupported)?.identifier,
            "he-IL"
        )
        XCTAssertNil(
            OnDeviceSpeechEngine.resolveSFSpeechLocale(for: Locale(identifier: "fa-IR"), supported: mockSupported)
        )
    }

    @MainActor
    func testLanguagePackManagerOnDemandResourcesContract() async {
        XCTAssertEqual(LanguagePackManager.tag(for: .spanish), "lang-es")
        XCTAssertEqual(LanguagePackManager.tag(for: .vietnamese), "lang-vi")
        XCTAssertEqual(LanguagePackManager.tag(for: .hebrew), "lang-he")

        // In the unit test bundle (all packs directly bundled), English is .bundled and others are .installed.
        let testBundleManager = LanguagePackManager()
        XCTAssertEqual(testBundleManager.state(for: .english), .bundled)
        XCTAssertTrue(testBundleManager.state(for: .english).isReady)
        XCTAssertEqual(testBundleManager.state(for: .spanish), .installed)
        XCTAssertEqual(testBundleManager.state(for: .romanian), .installed)

        // Against an empty bundle without language files, English stays bundled while others need ODR.
        let emptyManager = LanguagePackManager(bundle: Bundle(for: NSString.self))
        XCTAssertEqual(emptyManager.state(for: .english), .bundled)
        XCTAssertEqual(emptyManager.state(for: .vietnamese), .notDownloaded)
        XCTAssertTrue(emptyManager.statusSubtitle(for: .vietnamese).contains("Download"))
        let okWithoutNetwork = await emptyManager.ensureDownloaded(.vietnamese, allowsNetwork: false)
        XCTAssertFalse(okWithoutNetwork)
        if case .failed = emptyManager.state(for: .vietnamese) {
            // Expected graceful failure message when network/Full Access is disabled.
        } else {
            XCTFail("Expected .failed state when network is disallowed and pack is not cached")
        }
    }

    @MainActor
    func testEmbeddedODRAssetPackLookupFromHostAndExtensionBundles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("EmbeddedODRTest-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: root)
            KeyboardLanguage.clearEmbeddedODRCache()
        }

        let appURL = root.appendingPathComponent("MonkeyBoard.app", isDirectory: true)
        let extURL = appURL.appendingPathComponent("PlugIns/KeyboardExtension.appex", isDirectory: true)
        let packURL = appURL.appendingPathComponent("OnDemandResources/xyz.depollsoft.monkeykeyboard.lang-es-1234.assetpack", isDirectory: true)
        try fm.createDirectory(at: extURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: packURL, withIntermediateDirectories: true)

        let minimalPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>xyz.depollsoft.test</string>
            <key>CFBundleExecutable</key><string>Test</string>
        </dict></plist>
        """
        try minimalPlist.write(to: appURL.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        try minimalPlist.write(to: extURL.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

        let wordsURL = packURL.appendingPathComponent("Words_es.txt")
        try "hola\ngracias\n".write(to: wordsURL, atomically: true, encoding: .utf8)
        let swipeModelURL = packURL.appendingPathComponent("SwipeModel_es.bin")
        try Data([0x4D, 0x4B, 0x53, 0x32]).write(to: swipeModelURL)

        let appBundle = try XCTUnwrap(Bundle(url: appURL))
        let extBundle = try XCTUnwrap(Bundle(url: extURL))

        KeyboardLanguage.clearEmbeddedODRCache()
        XCTAssertEqual(
            KeyboardLanguage.resourceURL(forResource: "Words_es", withExtension: "txt", in: appBundle)?.standardizedFileURL,
            wordsURL.standardizedFileURL
        )
        XCTAssertEqual(
            KeyboardLanguage.resourceURL(forResource: "Words_es", withExtension: "txt", in: extBundle)?.standardizedFileURL,
            wordsURL.standardizedFileURL
        )
        XCTAssertEqual(
            KeyboardLanguage.resourceURL(forResource: "SwipeModel_es", withExtension: "bin", in: extBundle)?.standardizedFileURL,
            swipeModelURL.standardizedFileURL
        )

        let manager = LanguagePackManager(bundle: appBundle)
        XCTAssertEqual(manager.state(for: .spanish), .installed)
        XCTAssertEqual(manager.state(for: .french), .notDownloaded)

        // Locale-aware swipe formatting: Turkish dotted İ and Arabic no-case + question mark spacing.
        let turkish = try XCTUnwrap(SwipeInsertion(
            words: ["istanbul"], before: nil, after: nil, shift: .once, selected: false, language: .turkish
        ))
        XCTAssertEqual(turkish.text, "İstanbul")
        let turkishLocked = try XCTUnwrap(SwipeInsertion(
            words: ["istanbul"], before: nil, after: nil, shift: .locked, selected: false, language: .turkish
        ))
        XCTAssertEqual(turkishLocked.text, "İSTANBUL")
        let arabic = try XCTUnwrap(SwipeInsertion(
            words: ["مرحبا"], before: "كيف؟", after: nil, shift: .once, selected: false, language: .arabic
        ))
        XCTAssertEqual(arabic.text, " مرحبا")
    }

    @MainActor
    func testKeyboardViewCommitSwipeAcrossMultilingualScripts() throws {
        final class SwipeHost: KeyboardHost {
            var text = ""
            var switchCount = 0
            var beforeCursor: String? { text }
            var afterCursor: String? { nil }
            var hasSelection: Bool { false }
            var capitalization: UITextAutocapitalizationType { .none }
            var smartPeriod: Bool { true }
            var allowsCorrection: Bool { true }
            var returnType: UIReturnKeyType { .default }
            var isPreview: Bool { true }
            var hasFullAccess: Bool { true }
            func applyKeyboardSize(_ preferences: KeyboardPreferences) {}
            func dismissKeyboard() {}
            func apply(_ edit: TypingState.Edit) {
                switch edit {
                case .insert(let s): text += s
                case .delete: if !text.isEmpty { text.removeLast() }
                case .replaceSpaceWithPeriod:
                    if !text.isEmpty { text.removeLast() }
                    text += ". "
                }
            }
            func moveCursor(by offset: Int) {}
            func configureGlobe(_ button: UIControl) {}
            func switchToNextKeyboard() { switchCount += 1 }
        }

        let host = SwipeHost()
        let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 266))
        keyboard.persistsPreferences = false
        keyboard.host = host
        keyboard.layoutIfNeeded()

        let samples: [(KeyboardLanguage, String, String)] = [
            (.spanish, "gracias", "gracias"),
            (.french, "bonjour", "bonjour"),
            (.german, "danke", "danke"),
            (.russian, "привет", "привет"),
            (.arabic, "مرحبا", "مرحبا"),
            (.persian, "سلام", "سلام"),
            (.hebrew, "שלום", "שלום"),
            (.greek, "καλημερα", "καλημέρα"),
            (.vietnamese, "khong", "không"),
            (.turkish, "merhaba", "merhaba")
        ]

        for (lang, keyPath, expected) in samples {
            host.text = ""
            keyboard.setActiveLanguage(lang)
            keyboard.layoutIfNeeded()
            let buttons = keyboard.subviews.compactMap { $0 as? KeyButton }
            let letterButtons = buttons.filter { !$0.isHidden && $0.key.isLetter(in: lang) }
            XCTAssertFalse(letterButtons.isEmpty, "\(lang) should render letter keys")
            for button in letterButtons {
                XCTAssertNotNil(button.onStroke, "\(lang) letter key \(button.key) must wire swipe tracking")
            }

            var centers = [Character: CGPoint]()
            for button in letterButtons {
                if case .text(let label) = button.key, let ch = lang.lowercased(label).first {
                    centers[ch] = CGPoint(x: button.frame.midX, y: button.frame.midY)
                }
            }
            let waypoints: [CGPoint] = keyPath.compactMap { centers[$0] }
            XCTAssertEqual(waypoints.count, keyPath.count, "\(lang) missing keys for \(keyPath)")
            var points = [CGPoint]()
            for idx in 0..<(waypoints.count - 1) {
                let a = waypoints[idx], b = waypoints[idx + 1]
                for step in 0..<8 {
                    let t = CGFloat(step) / 8.0
                    points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
            if let last = waypoints.last { points.append(last) }

            XCTAssertTrue(keyboard.commitSwipe(points), "\(lang) commitSwipe should succeed for \(keyPath)")
            XCTAssertEqual(
                lang.alphabet.fold(lang.lowercased(host.text)),
                lang.alphabet.fold(lang.lowercased(expected)),
                "\(lang) swipe inserted '\(host.text)' instead of '\(expected)'"
            )
        }
        keyboard.setActiveLanguage(.english)
    }

    @MainActor
    func testSettingsLongPressOpensLanguagePicker() throws {
        let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 390, height: 266))
        keyboard.persistsPreferences = false
        keyboard.showsGlobe = true
        keyboard.layoutIfNeeded()

        let settings = try XCTUnwrap(keyboard.subviews.first { $0.accessibilityLabel == "Keyboard settings" })
        XCTAssertEqual(settings.accessibilityHint, "Hold to switch language")
        let switchAction = try XCTUnwrap(settings.accessibilityCustomActions?.first { $0.name == "Switch language" })
        XCTAssertTrue(switchAction.actionHandler?(switchAction) == true)
        XCTAssertNotNil(keyboard.subviews.first { $0 is LanguageSwitcherPanel })

        // Tapping Settings still opens KeyboardSettings cleanly.
        XCTAssertTrue(settings.accessibilityActivate())
        XCTAssertNotNil(keyboard.subviews.first { $0 is KeyboardSettings })

        // Globe stays native (no custom hold recognizer attached).
        let globe = try XCTUnwrap(keyboard.subviews.compactMap { $0 as? KeyButton }.first { $0.key == .globe })
        XCTAssertNil(globe.accessibilityHint)
    }

    @MainActor
    func testHebrewShalomCornerCutAndFinalLetterFallbackAndPersianBounceSwipe() throws {
        // Hebrew: realistic corner-cut swipe across ש -> ל -> ו -> ם and fallback ending on regular מ.
        let heLayout = KeyboardLayout(
            size: CGSize(width: 390, height: 266), layer: .letters, showsGlobe: false,
            language: .hebrew, shifted: false, tools: .toolbar, safeInset: 0,
            splitEnabled: false, numberRow: true
        )
        let heKeys: [(String, CGRect)] = heLayout.placements().compactMap { p in
            guard case .text(let s) = p.key, p.key.isLetter(in: .hebrew) else { return nil }
            return (s, p.frame)
        }
        var heCenters = [Character: CGPoint]()
        for (label, frame) in heKeys {
            if let ch = label.first { heCenters[ch] = CGPoint(x: frame.midX, y: frame.midY) }
        }
        let heDecoder = SwipeDecoder(keys: heKeys, language: .hebrew)
        let heLexicon = SwipeLexicon.shared(for: .hebrew)
        let heContext = ContextLanguageModel.shared(for: .hebrew)

        func trace(_ letters: [Character], cutL: CGFloat = 0) throws -> [CGPoint] {
            var anchors = try letters.map { try XCTUnwrap(heCenters[$0]) }
            if cutL > 0, anchors.count == 4 {
                // Simulate cutting the sharp ל corner slightly inward toward ח/ו.
                anchors[1].x -= cutL
                anchors[1].y -= cutL * 0.25
            }
            var pts = [CGPoint]()
            for i in 0..<(anchors.count - 1) {
                let a = anchors[i], b = anchors[i + 1]
                for step in 0..<8 {
                    let u = CGFloat(step) / 8.0
                    let t = u * u * (3 - 2 * u)
                    pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
            pts.append(anchors.last!)
            return pts
        }

        let viaFinal = heDecoder.candidates(for: try trace(Array("שלום"), cutL: 24), lexicon: heLexicon, contextModel: heContext)
        XCTAssertEqual(viaFinal.first, "שלום", "Corner-cut Hebrew swipe for שלום should rank first (got \(viaFinal))")

        let viaRegularMem = heDecoder.candidates(for: try trace(Array("שלומ")), lexicon: heLexicon, contextModel: heContext)
        XCTAssertEqual(viaRegularMem.first, "שלום", "Hebrew swipe ending on regular מ should rescue שלום (got \(viaRegularMem))")

        // Persian bounce word کمک (start == end on adjacent keys ک-م-ک) must not be rejected as tap jitter.
        let faLayout = KeyboardLayout(
            size: CGSize(width: 390, height: 266), layer: .letters, showsGlobe: false,
            language: .persian, shifted: false, tools: .toolbar, safeInset: 0,
            splitEnabled: false, numberRow: true
        )
        let faKeys: [(String, CGRect)] = faLayout.placements().compactMap { p in
            guard case .text(let s) = p.key, p.key.isLetter(in: .persian) else { return nil }
            return (s, p.frame)
        }
        var faCenters = [Character: CGPoint]()
        for (label, frame) in faKeys {
            if let ch = label.first { faCenters[ch] = CGPoint(x: frame.midX, y: frame.midY) }
        }
        let faDecoder = SwipeDecoder(keys: faKeys, language: .persian)
        let faLexicon = SwipeLexicon.shared(for: .persian)
        let k = try XCTUnwrap(faCenters["ک"])
        let m = try XCTUnwrap(faCenters["م"])
        var faPts = [CGPoint]()
        for (a, b) in [(k, m), (m, k)] {
            for s in 0..<6 {
                let t = CGFloat(s) / 6.0
                faPts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        faPts.append(k)
        let faRes = faDecoder.candidates(for: faPts, lexicon: faLexicon, contextModel: ContextLanguageModel.shared(for: .persian))
        XCTAssertTrue(faRes.contains("کمک"), "Persian bounce word کمک should decode cleanly (got \(faRes))")
    }

    @MainActor
    func testPRReviewFixesAcrossLanguages() throws {
        // 1. Stale language-specific loads never overwrite activeLanguage in SwipeLexicon or ContextLanguageModel.
        SwipeLexicon.setActiveLanguage(.french)
        _ = SwipeLexicon.shared(for: .spanish)
        _ = ContextLanguageModel.shared(for: .spanish)
        XCTAssertEqual(SwipeLexicon.activeLanguage, .french)
        XCTAssertEqual(ContextLanguageModel.activeLanguage, .french)
        SwipeLexicon.setActiveLanguage(.english)

        // 2. Spanish opening punctuation ¿ / ¡ allows WordContext suggestions and correction.
        let spanishQ = try XCTUnwrap(WordContext(before: "¿como", after: nil, selected: false, shift: .off, language: .spanish))
        XCTAssertEqual(spanishQ.prefix, "como")
        let spanishEx = try XCTUnwrap(WordContext(before: "¡hola", after: nil, selected: false, shift: .off, language: .spanish))
        XCTAssertEqual(spanishEx.prefix, "hola")

        // 3. Greek ';' acts as a sentence boundary in TypingState capitalization and EnglishPredictor history.
        var greekState = TypingState(language: .greek)
        greekState.updateCapitalization(before: "Πάμε; ", style: .sentences)
        XCTAssertEqual(greekState.shift, .once)
        let greekHistory = EnglishPredictor.history(in: "Πάμε σινεμά; Ναι ", language: .greek)
        XCTAssertEqual(greekHistory, ["ναι"])

        // 4. Shifted Latin/Cyrillic layouts keep their language-specific accent/symbol holds.
        let shiftedES = KeyboardLayout(
            size: CGSize(width: 390, height: 266), layer: .letters, showsGlobe: false,
            language: .spanish, shifted: true, tools: .toolbar
        ).placements()
        let aPlacement = try XCTUnwrap(shiftedES.first { $0.key == .text("a") })
        XCTAssertNotNil(aPlacement.hold?.picker, "Shifted Spanish layout must retain accent pickers")

        // 5. Vietnamese vowel pickers expose tone-marked shaped vowels (ắ, ậ, ế, ớ, ự).
        let viA = try XCTUnwrap(KeyboardLanguage.vietnamese.hold(for: .text("a"))?.picker?.flatMap { $0 })
        XCTAssertTrue(viA.contains("ắ") && viA.contains("ậ"))
        let viE = try XCTUnwrap(KeyboardLanguage.vietnamese.hold(for: .text("e"))?.picker?.flatMap { $0 })
        XCTAssertTrue(viE.contains("ế"))
        let viO = try XCTUnwrap(KeyboardLanguage.vietnamese.hold(for: .text("o"))?.picker?.flatMap { $0 })
        XCTAssertTrue(viO.contains("ớ"))
        let viU = try XCTUnwrap(KeyboardLanguage.vietnamese.hold(for: .text("u"))?.picker?.flatMap { $0 })
        XCTAssertTrue(viU.contains("ự"))

        // 6. Turkish UserDictionary & PhraseLearning normalize İ/i consistently.
        let udDefaults = UserDefaults(suiteName: "TurkishUD.\(UUID().uuidString)")!
        let ud = UserDictionary(defaults: udDefaults, syncShared: false)
        XCTAssertTrue(ud.add("İpek"))
        XCTAssertTrue(ud.contains("ipek", language: .turkish))
        XCTAssertEqual(ud.canonicalWord(for: "ipek", language: .turkish), "İpek")
        XCTAssertEqual(ud.completions(forPrefix: "ip", language: .turkish, limit: 2), ["İpek"])

        let learner = PhraseLearning()
        for _ in 0..<2 {
            let run = PhraseLearning.Input()
            learner.edit(run, inserting: "İstanbul güzel ", language: .turkish)
        }
        let trCtx = try XCTUnwrap(WordContext(before: "İstanbul g", after: nil, selected: false, shift: .off, language: .turkish))
        XCTAssertTrue(learner.suggestions(for: trCtx).contains("güzel"))

        // 7. Pending correction is never hidden by two user-dictionary prefix completions.
        let frUD = UserDictionary(defaults: UserDefaults(suiteName: "FrenchUD.\(UUID().uuidString)")!, syncShared: false)
        frUD.add("cestina")
        frUD.add("cestino")
        let frEngine = Completions(userDictionary: frUD, contextModel: ContextLanguageModel.shared(for: .french))
        let frCtx = try XCTUnwrap(WordContext(before: "oui cest", after: nil, selected: false, shift: .off, language: .french))
        let frSug = frEngine.suggestions(for: frCtx, autoCorrect: true)
        XCTAssertTrue(frSug.words.contains("c'est"), "Pending correction c'est must stay visible despite 2 user-dictionary completions (got \(frSug.words))")

        // 8. Dictation spacing removes space before Arabic ؟ and smart clean preserves French reflexive "nous nous".
        XCTAssertEqual(DictationSpacing.normalize("مرحبا ؟"), "مرحبا؟")
        XCTAssertEqual(
            RuleBasedDictationCleaner.cleanSmart("nous nous sommes rencontrés", sentenceStart: true, language: .french),
            "Nous nous sommes rencontrés"
        )

        // 9. EmojiPanel initializes its search TypingState with the active language.
        var trPrefs = KeyboardPreferences()
        trPrefs.activeLanguage = .turkish
        defer { _ = EmojiCatalog.shared(for: .english) }
        let emojiPanel = EmojiPanel(preferences: trPrefs)
        XCTAssertEqual(emojiPanel.typingState.language, .turkish)
    }
}
