import UIKit

/// Multi-language autocorrection, diacritic/hamza restoration, German noun casing,
/// layout-aware tap-position decoding, next-word prediction, and prefix completion
/// for Spanish, French, German, Portuguese, Italian, Russian, Arabic, Turkish, and Indonesian.
extension Completions {
    struct MultilingualTuning: Sendable {
        /// Minimum score advantage for restoring an ambiguous diacritic/accent pair (e.g. esta -> está).
        var ambiguousDiacriticMargin: Double = 1.6
        /// Maximum edit distance cost for single-edit automatic correction.
        var maxSingleEditCost: Double = 2.6
        /// Minimum language score advantage over literal/unknown threshold for tap-position decoding.
        var tapLeadMargin: Double = 1.4
        /// Maximum edit cost for two-slip automatic correction on words >= 5 letters.
        var maxTwoSlipCost: Double = 2.4
        /// Whether to automatically capitalize German nouns from the lexicon.
        var restoreLexiconCapitalization: Bool = false

        static func forLanguage(_ language: KeyboardLanguage) -> MultilingualTuning {
            var t = MultilingualTuning()
            switch language {
            case .german:
                t.restoreLexiconCapitalization = true
                t.ambiguousDiacriticMargin = 1.65
            case .spanish, .french, .portuguese, .italian:
                t.ambiguousDiacriticMargin = 1.35
            case .polish, .czech:
                t.ambiguousDiacriticMargin = 1.25
            case .greek:
                t.ambiguousDiacriticMargin = 1.20
            case .romanian:
                t.ambiguousDiacriticMargin = 1.65
            case .vietnamese:
                t.ambiguousDiacriticMargin = 2.05
            case .arabic, .persian:
                t.ambiguousDiacriticMargin = 1.15
            case .russian, .ukrainian:
                t.ambiguousDiacriticMargin = 1.55
            case .turkish, .swedish:
                t.ambiguousDiacriticMargin = 1.35
            case .indonesian, .dutch, .hebrew, .english:
                break
            }
            return t
        }
    }

    private func activeModels(for language: KeyboardLanguage) -> (lexicon: SwipeLexicon, context: ContextLanguageModel) {
        let lexicon = SwipeLexicon.shared(for: language)
        let model = injectedContextModel ?? ContextLanguageModel.shared(for: language)
        return (lexicon, model)
    }

    private func computeMultilingualPrediction(for context: WordContext,
                                               lexicon: SwipeLexicon,
                                               model: ContextLanguageModel) -> EnglishPredictor.Prediction? {
        let surrounding = context.surrounding
        guard model.isLoaded, surrounding.next1 == nil, !surrounding.beforeClauseBreak,
              let predictor = lexicon.predictor else { return nil }
        if context.history.isEmpty && context.prefix.count >= 2 {
            return predictor.unconditioned
        }
        return predictor.predict(history: context.predictionHistory)
    }

    private static func multilingualTapCost(_ distanceSquared: Double) -> Double {
        -log(0.97 * exp(-distanceSquared / 0.17) + 0.03 * exp(-distanceSquared) + 1e-5)
    }

    /// Layout-aware Damerau-Levenshtein edit cost (returns nil if > 1 edit).
    private static func singleEditCost(_ typed: String, _ candidate: String, alphabet: KeyboardAlphabet) -> Double? {
        let a = Array(typed)
        let b = Array(candidate)
        let n = a.count, m = b.count
        guard abs(n - m) <= 1, n >= 2, m >= 2 else { return nil }

        if n == m {
            var diffs = [Int]()
            for i in 0..<n where a[i] != b[i] {
                diffs.append(i)
                if diffs.count > 2 { return nil }
            }
            if diffs.isEmpty { return 0 }
            if diffs.count == 1 {
                let i = diffs[0]
                let dist = alphabet.keyDistance(alphabet.keyIndex(for: a[i]) ?? -1,
                                                alphabet.keyIndex(for: b[i]) ?? -1)
                if dist == 0 { return 0.12 } // Diacritic/hamza variant on same key!
                return dist <= 1.45 ? 0.55 + 0.35 * dist : 1.75 + min(1.5, 0.25 * dist)
            }
            // Adjacent transposition (very high-confidence human typing slip)
            if diffs[1] == diffs[0] + 1 && a[diffs[0]] == b[diffs[1]] && a[diffs[1]] == b[diffs[0]] {
                return 0.42
            }
            return nil
        }

        if n + 1 == m {
            // Omission (missing letter in typed)
            var i = 0, j = 0, skipped = -1
            while i < n && j < m {
                if a[i] == b[j] {
                    i += 1; j += 1
                } else if skipped == -1 {
                    skipped = j; j += 1
                } else {
                    return nil
                }
            }
            return 1.10
        }

        if n == m + 1 {
            // Extra letter (doubled or stray neighbor)
            var i = 0, j = 0, extra = -1
            while i < n && j < m {
                if a[i] == b[j] {
                    i += 1; j += 1
                } else if extra == -1 {
                    extra = i; i += 1
                } else {
                    return nil
                }
            }
            if extra == -1 { extra = n - 1 }
            if a[extra] == "'" && ((extra > 0 && a[extra - 1] == "'") || (extra + 1 < n && a[extra + 1] == "'")) {
                return 0.30
            }
            let doubled = (extra > 0 && a[extra] == a[extra - 1]) || (extra + 1 < n && a[extra] == a[extra + 1])
            if doubled { return 0.50 }
            let nearLeft = extra > 0 && alphabet.keyDistanceSquared(a[extra], a[extra - 1]) <= 2.15
            let nearRight = extra + 1 < n && alphabet.keyDistanceSquared(a[extra], a[extra + 1]) <= 2.15
            let initialPenalty = extra == 0 ? 0.35 : 0.0
            return ((nearLeft || nearRight) ? 0.85 : 1.65) + initialPenalty
        }
        return nil
    }

    /// Bounded two-slip edit cost for words >= 5 characters (substitutions / transpositions / omissions).
    private static func twoEditCost(_ typed: String, _ candidate: String, alphabet: KeyboardAlphabet) -> Double? {
        let a = Array(typed)
        let b = Array(candidate)
        let n = a.count, m = b.count
        guard n >= 5, m >= 5, abs(n - m) <= 1 else { return nil }
        if n == m {
            var diffs = [Int]()
            for i in 0..<n where a[i] != b[i] {
                diffs.append(i)
                if diffs.count > 2 { return nil }
            }
            guard diffs.count == 2 else { return nil }
            let d0 = alphabet.keyDistance(alphabet.keyIndex(for: a[diffs[0]]) ?? -1,
                                          alphabet.keyIndex(for: b[diffs[0]]) ?? -1)
            let d1 = alphabet.keyDistance(alphabet.keyIndex(for: a[diffs[1]]) ?? -1,
                                          alphabet.keyIndex(for: b[diffs[1]]) ?? -1)
            guard d0 <= 1.55 && d1 <= 1.55 else { return nil }
            return 0.9 + 0.45 * (d0 + d1)
        }
        return nil
    }

    /// Evaluates language score combining neural WordPredictor, ContextLanguageModel, and vocabulary rank.
    private static func wordLanguageScore(
        _ lower: String,
        lexicon: SwipeLexicon,
        model: ContextLanguageModel,
        surrounding: SurroundingContext,
        prediction: EnglishPredictor.Prediction?
    ) -> Double {
        let rank = lexicon.commonWords[lower]
        let fit = model.isLoaded ? model.contextualFit(for: lower, in: surrounding) : 0
        if let prediction {
            return prediction.languageScore(lower, rank: rank, fit: fit)
        }
        let freq = -log(Double((rank ?? 35_000) + 6) * 10.0)
        return freq + 0.55 * fit
    }

    /// Tap-position decoding across the language's entire vocabulary using the active key layout.
    private func multilingualTapMatches(
        for lower: String,
        context: WordContext,
        lexicon: SwipeLexicon,
        model: ContextLanguageModel,
        prediction: EnglishPredictor.Prediction?,
        tapPoints: [CGPoint]?,
        keyMap: KeyboardKeyMap?
    ) -> [(word: String, score: Double, cost: Double)] {
        let alphabet = lexicon.alphabet
        let alphaCount = alphabet.count
        let keys = alphabet.keyIndices(for: lower)
        guard let tapPoints, let keyMap, context.atEnd, (2...20).contains(keys.count),
              tapPoints.count == keys.count else { return [] }

        var costs = [Float](repeating: 0, count: keys.count * alphaCount)
        var literal = 0.0
        for (i, point) in tapPoints.enumerated() {
            for letter in 0..<alphaCount {
                let ch = alphabet.keys[letter]
                guard let distance = keyMap.normalizedDistanceSquared(from: point, to: ch) else { return [] }
                if letter == Int(keys[i]), distance > 0.85 { return [] }
                costs[i * alphaCount + letter] = Float(Self.multilingualTapCost(distance))
            }
            literal += Double(costs[i * alphaCount + Int(keys[i])])
        }

        let isValid = lexicon.commonWords[lower] != nil || lexicon.containsSpelling(lower)
        let limit = keys.count == 2 || isValid ? 3.2 : 6.8
        var spellings = [(word: String, rank: Int, cost: Double)]()
        lexicon.forEachSpelling(nearTaps: costs, limit: Float(literal + limit)) { word, rank, cost in
            guard word != lower else { return }
            spellings.append((word, rank, cost - literal))
        }
        guard !spellings.isEmpty else { return [] }

        let nearby = spellings.map { item in
            let priorHint = prediction?.logProbabilities(for: item.word)?.context ?? -log(Double(item.rank + 20) * 30.0)
            return (word: item.word, rank: item.rank, cost: item.cost, order: item.cost - 0.55 * priorHint)
        }.sorted { ($0.order, $0.word) < ($1.order, $1.word) }

        var scored = nearby.prefix(12).map { item -> (word: String, score: Double, cost: Double) in
            let langScore = Self.wordLanguageScore(
                item.word, lexicon: lexicon, model: model,
                surrounding: context.surrounding, prediction: prediction
            )
            return (item.word, langScore - item.cost, item.cost)
        }
        scored.sort { ($1.score, $0.word) < ($0.score, $1.word) }
        return scored
    }

    /// Restores missing diacritics, Arabic hamzas, or German noun capitalization.
    private func diacriticOrCaseRestoration(
        raw: String,
        lower: String,
        context: WordContext,
        lexicon: SwipeLexicon,
        model: ContextLanguageModel,
        prediction: EnglishPredictor.Prediction?,
        tuning: MultilingualTuning
    ) -> (auto: String?, alternatives: [String]) {
        let language = context.language
        let folded = lexicon.alphabet.fold(lower)

        // 1. German noun capitalization from the vocabulary (e.g. "haus" -> "Haus").
        if tuning.restoreLexiconCapitalization, raw == lower,
           let canonical = lexicon.canonicalForms[lower], canonical != lower {
            return (canonical, [canonical])
        }

        // 2. Ambiguous diacritic pairs (e.g. esta/está, si/sí, a/à, ou/où, e/è, schon/schön).
        if let accented = language.ambiguousDiacriticPairs[lower] {
            let accentedLower = language.lowercased(accented)
            let bareScore = Self.wordLanguageScore(
                lower, lexicon: lexicon, model: model,
                surrounding: context.surrounding, prediction: prediction
            )
            let accentedScore = Self.wordLanguageScore(
                accentedLower, lexicon: lexicon, model: model,
                surrounding: context.surrounding, prediction: prediction
            )
            if accentedScore >= bareScore + tuning.ambiguousDiacriticMargin {
                return (accented, [accented])
            }
            return (nil, [accented])
        }

        // 3. Explicit high-confidence substitutions (contractions, elisions, common unaccented forms).
        if let sub = language.substitutions[lower], language.lowercased(sub) != lower || sub != raw {
            let subLower = language.lowercased(sub)
            let bareRank = lexicon.commonWords[lower]
            let subRank = lexicon.commonWords[subLower]
            if bareRank == nil || lower == subLower || (subRank != nil && subRank! * 4 < bareRank!) {
                return (sub, [sub])
            }
        }

        // 4. General folded-form restoration from the lexicon (e.g. "telefono" -> "teléfono", "انا" -> "أنا").
        // Only run when the user typed the bare/unaccented form (lower == folded) so we NEVER
        // overwrite an explicitly typed accent or Arabic hamza (e.g. "إن" must never become "أن").
        if lower == folded, let candidates = lexicon.foldedSpellings[folded], !candidates.isEmpty {
            let bareRank = lexicon.commonWords[lower]
            // Score all canonical accented candidates in context.
            let ranked = candidates.map { display -> (display: String, lower: String, score: Double) in
                let candLower = language.lowercased(display)
                let score = Self.wordLanguageScore(
                    candLower, lexicon: lexicon, model: model,
                    surrounding: context.surrounding, prediction: prediction
                )
                return (display, candLower, score)
            }.sorted { $0.score > $1.score }

            if let best = ranked.first {
                let bestRank = lexicon.commonWords[best.lower] ?? 20_000
                // If bare spelling isn't a top-12k common word, restore an accented common word even if
                // an unaccented subtitle variant exists in the rare tail (e.g. lagrimas -> lágrimas).
                if bareRank == nil && bestRank < 12_000 {
                    if ranked.count == 1 || best.score >= ranked[1].score + 0.5 {
                        return (best.display, ranked.map(\.display))
                    }
                    return (nil, ranked.map(\.display))
                }
                if bareRank == nil && !lexicon.containsSpelling(lower) {
                    if ranked.count == 1 || best.score >= ranked[1].score + 0.6 {
                        return (best.display, ranked.map(\.display))
                    }
                    return (nil, ranked.map(\.display))
                }
                // Both bare and accented spellings exist in commonWords (e.g. pasara/pasará, change/changé):
                // let context + neural predictor disambiguate when evidence is decisive.
                let bareScore = Self.wordLanguageScore(
                    lower, lexicon: lexicon, model: model,
                    surrounding: context.surrounding, prediction: prediction
                )
                let margin = (bareRank != nil && bareRank! >= 1_500 && bestRank * 4 < bareRank!)
                    ? max(0.85, tuning.ambiguousDiacriticMargin - 0.45)
                    : tuning.ambiguousDiacriticMargin
                if best.score >= bareScore + margin {
                    return (best.display, ranked.map(\.display))
                }
                return (nil, ranked.map(\.display))
            }
        }
        return (nil, [])
    }

    private static let checkerProbes: [KeyboardLanguage: String] = [
        .spanish: "xzqwkjv", .french: "xzqwkjv", .german: "xzqwkjv",
        .portuguese: "xzqwkjv", .italian: "xzqwkjv", .turkish: "xzqwkjv", .indonesian: "xzqwkjv",
        .vietnamese: "xzqwkjv", .dutch: "xzqwkjv", .polish: "xzqwkjv",
        .swedish: "xzqwkjv", .czech: "xzqwkjv", .romanian: "xzqwkjv",
        .russian: "йцкнгшщзх", .ukrainian: "йцкнгшщзх",
        .arabic: "ضصثقفغعهخ", .persian: "ضصثقفغعهخ",
        .hebrew: "קראטוןםפץ", .greek: "ςρτθπλξχψ"
    ]

    /// Cache whether UITextChecker actually rejects nonsense for each language on this OS.
    /// If the OS lacks a dictionary for a language (e.g. Arabic on some builds), UITextChecker
    /// returns NSNotFound for every string; we must not mistake that for a valid word.
    @MainActor
    private static var workingCheckerCache = [KeyboardLanguage: Bool]()

    private func hasWorkingSpellChecker(for language: KeyboardLanguage) -> Bool {
        if let cached = Self.workingCheckerCache[language] { return cached }
        guard let probe = Self.checkerProbes[language] else { return false }
        let range = NSRange(probe.startIndex..., in: probe)
        let works = checker.rangeOfMisspelledWord(in: probe, range: range, startingAt: 0, wrap: false,
                                                  language: language.textCheckerLanguage).location != NSNotFound
        Self.workingCheckerCache[language] = works
        return works
    }

    /// Checks whether a word is considered valid in the language's vocabulary or system spell checker.
    private func isValidMultilingualWord(_ lower: String, language: KeyboardLanguage, lexicon: SwipeLexicon) -> Bool {
        if lexicon.commonWords[lower] != nil { return true }
        if lower.count > 3 && lexicon.containsSpelling(lower) { return true }
        guard hasWorkingSpellChecker(for: language) else { return false }
        let range = NSRange(lower.startIndex..., in: lower)
        return checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0, wrap: false,
                                             language: language.textCheckerLanguage).location == NSNotFound
    }

    private func multilingualCheckerGuesses(for lower: String, language: KeyboardLanguage) -> [String]? {
        guard hasWorkingSpellChecker(for: language) else { return [] }
        let range = NSRange(lower.startIndex..., in: lower)
        let misspelled = checker.rangeOfMisspelledWord(in: lower, range: range, startingAt: 0, wrap: false,
                                                       language: language.textCheckerLanguage)
        guard misspelled.location != NSNotFound else { return nil }
        return checker.guesses(forWordRange: range, in: lower, language: language.textCheckerLanguage) ?? []
    }

    /// Finds single-edit and transposition candidates using the language's layout geometry and spell checker.
    private func multilingualEditCandidates(
        for lower: String,
        context: WordContext,
        lexicon: SwipeLexicon,
        model: ContextLanguageModel,
        prediction: EnglishPredictor.Prediction?,
        checkerGuesses: [String]
    ) -> [(word: String, display: String, score: Double, cost: Double)] {
        let language = context.language
        let alphabet = lexicon.alphabet
        var seen = Set<String>()
        var rawCandidates = [(lower: String, display: String, cost: Double)]()

        func consider(_ candidateDisplay: String) {
            let candLower = language.lowercased(candidateDisplay)
            guard candLower != lower, seen.insert(candLower).inserted else { return }
            if let cost = Self.singleEditCost(lower, candLower, alphabet: alphabet) {
                rawCandidates.append((candLower, lexicon.displayWord(for: candLower), cost))
            }
        }

        // 1. System spell-checker guesses for this language.
        for guess in checkerGuesses.prefix(12) {
            consider(guess)
        }

        // 2. Local lexicon single-edit neighbors (transpositions, adjacent substitutions, omissions, extras).
        let chars = Array(lower)
        let n = chars.count
        let ranks = lexicon.commonWords

        // Adjacent transpositions (full 36k lexicon for agglutinative/inflected languages)
        if n >= 2 {
            for i in 0..<(n - 1) where chars[i] != chars[i + 1] {
                var copy = chars
                copy.swapAt(i, i + 1)
                let cand = String(copy)
                if ranks[cand] != nil || (cand.count >= 4 && lexicon.containsSpelling(cand)) { consider(cand) }
                else if let folded = lexicon.foldedSpellings[alphabet.fold(cand)] {
                    for f in folded { consider(f) }
                }
            }
        }

        // Adjacent key substitutions on THIS language's layout (AZERTY, QWERTZ, Cyrillic, Arabic, etc.)
        if n >= 3 {
            for i in 0..<n {
                guard let keyIdx = alphabet.keyIndex(for: chars[i]) else { continue }
                for neighbor in alphabet.adjacentKeys[keyIdx] {
                    var copy = chars
                    copy[i] = alphabet.keys[neighbor]
                    let cand = String(copy)
                    if ranks[cand] != nil || (cand.count >= 4 && lexicon.containsSpelling(cand)) { consider(cand) }
                    else if let folded = lexicon.foldedSpellings[alphabet.fold(cand)] {
                        for f in folded { consider(f) }
                    }
                }
            }
        }

        // Deletion (extra character in typed)
        if n >= 4 {
            for i in 0..<n {
                var copy = chars
                copy.remove(at: i)
                let cand = String(copy)
                if ranks[cand] != nil || (cand.count >= 4 && lexicon.containsSpelling(cand)) { consider(cand) }
                else if let folded = lexicon.foldedSpellings[alphabet.fold(cand)] {
                    for f in folded { consider(f) }
                }
            }
        }

        // Apostrophe / elision repairs (e.g. French "n''est" -> "n'est", "c'es" -> "c'est", "k'est" -> "n'est")
        if lower.contains("'") {
            let collapsed = lower.replacingOccurrences(of: "''", with: "'")
            if collapsed != lower && ranks[collapsed] != nil {
                consider(collapsed)
            }
            for comp in lexicon.completions(forPrefix: lower, limit: 4) where comp.word.count == lower.count + 1 {
                consider(comp.word)
            }
        }

        // Omission (missing character) via typoCompletions for words >= 3 chars
        if n >= 3 {
            let foldedLower = alphabet.fold(lower)
            let typoMatches = lexicon.typoCompletions(for: lower, limit: 24) { probe in
                guard abs(probe.count - foldedLower.count) <= 1 else { return nil }
                return Self.singleEditCost(foldedLower, probe, alphabet: alphabet)
            }
            for match in typoMatches {
                consider(match.word)
            }
        }

        var scored = rawCandidates.map { item -> (word: String, display: String, score: Double, cost: Double) in
            let langScore = Self.wordLanguageScore(
                item.lower, lexicon: lexicon, model: model,
                surrounding: context.surrounding, prediction: prediction
            )
            return (item.lower, item.display, langScore - 1.65 * item.cost, item.cost)
        }
        scored.sort { ($1.score, $0.word) < ($0.score, $1.word) }
        return scored
    }

    /// Finds missing-space or accidental-bottom-row-key bigram splits for a language.
    private func multilingualBigramSplit(
        for lower: String,
        lexicon: SwipeLexicon,
        model: ContextLanguageModel,
        surrounding: SurroundingContext
    ) -> String? {
        let chars = Array(lower)
        let n = chars.count
        guard (4...24).contains(n) else { return nil }
        let ranks = lexicon.commonWords
        let bottom = lexicon.alphabet.bottomRowIndices
        var best: (phrase: String, score: Double)?

        func evalPair(_ left: String, _ right: String, penalty: Double) {
            guard left.count >= 1, right.count >= 2,
                  let r1 = ranks[left], let r2 = ranks[right],
                  r1 < 2_500, r2 < 4_000 else { return }
            let pairGain = model.isLoaded ? model.bigramGain(left, right) : 0
            guard pairGain > 1.2 || (r1 < 200 && r2 < 400) else { return }
            let score = pairGain - 0.18 * log(Double(r1 + 5)) - 0.18 * log(Double(r2 + 5)) - penalty
            if best == nil || score > best!.score {
                let d1 = lexicon.displayWord(for: left)
                let d2 = lexicon.displayWord(for: right)
                best = ("\(d1) \(d2)", score)
            }
        }

        // Omitted space
        for i in 1..<n {
            evalPair(String(chars[..<i]), String(chars[i...]), penalty: 0.4)
        }
        // Bottom-row key accidentally hit instead of Space
        if n >= 5 {
            for i in 1..<(n - 1) {
                if let keyIdx = lexicon.alphabet.keyIndex(for: chars[i]), bottom.contains(keyIdx) {
                    evalPair(String(chars[..<i]), String(chars[(i + 1)...]), penalty: 0.7)
                }
            }
        }
        return best?.phrase
    }

    func multilingualCorrection(
        for context: WordContext,
        tapPoints: [CGPoint]?,
        keyMap: KeyboardKeyMap?,
        precomputedPrediction: EnglishPredictor.Prediction? = nil
    ) -> String? {
        let language = context.language
        let raw = context.prefix
        guard context.canCorrect, (1...28).contains(raw.count) else { return nil }
        if userDictionary.contains(raw, language: language) { return nil }

        let lower = language.lowercased(raw)
        if userDictionary.contains(lower, language: language) { return nil }
        guard raw.allSatisfy({ language.isLanguageLetter($0) }) else { return nil }

        let (lexicon, model) = activeModels(for: language)
        let tuning = MultilingualTuning.forLanguage(language)
        let prediction = precomputedPrediction ?? computeMultilingualPrediction(for: context, lexicon: lexicon, model: model)
        let activeTaps = tapPoints?.count == raw.count ? tapPoints : nil

        let deliberate = language.hasCase && raw != lower && !context.surrounding.atSentenceStart
            || context.surrounding.recentWords.contains(lower)
        if !deliberate, let word = language.everydayMisspellings[lower] {
            let styled = context.styled(word)
            return styled == raw ? nil : styled
        }

        // 1. Diacritic, hamza, elision, or German noun capitalization restoration (includes 1-char pairs like a->à, e->è/é).
        let restoration = diacriticOrCaseRestoration(
            raw: raw, lower: lower, context: context,
            lexicon: lexicon, model: model, prediction: prediction, tuning: tuning
        )
        if let autoRestore = restoration.auto {
            let styled = context.styled(autoRestore)
            if styled != raw { return styled }
        }
        guard raw.count >= 2 else { return nil }

        // 2. If word is already valid, only replace on strong tap-position evidence, OR when
        // an obscure non-common spelling (absent from top 12k) is 1 edit away from a very common word.
        let isCommon = lexicon.commonWords[lower] != nil
        // The rare end of a vocabulary includes misspellings. The system dictionary can tell.
        let checkerGuesses = isCommon ? nil : multilingualCheckerGuesses(for: lower, language: language)
        func misspelling(over slip: String?) -> String? {
            guard !isCommon, !deliberate, lower.count >= 5, let checkerGuesses,
                  let prediction = prediction ?? lexicon.predictor?.unconditioned else { return nil }
            return self.misspelling(of: lower, guesses: checkerGuesses,
                                    isVerified: hasWorkingSpellChecker(for: language), slip: slip, language: language,
                                    surrounding: context.surrounding, prediction: prediction, model: model)?.word
        }
        let isValid = isCommon || isValidMultilingualWord(lower, language: language, lexicon: lexicon)
        if isValid {
            if hasWorkingSpellChecker(for: language), let word = misspelling(over: nil) {
                let styled = context.styled(lexicon.displayWord(for: word))
                return styled == raw ? nil : styled
            }
            guard raw == lower || !language.hasCase else { return nil }
            let tapCandidates = multilingualTapMatches(
                for: lower, context: context, lexicon: lexicon, model: model,
                prediction: prediction, tapPoints: activeTaps, keyMap: keyMap
            )
            if let bestTap = tapCandidates.first,
               tapCandidates.count == 1 || bestTap.score > tapCandidates[1].score + tuning.tapLeadMargin {
                let literalScore = Self.wordLanguageScore(
                    lower, lexicon: lexicon, model: model,
                    surrounding: context.surrounding, prediction: prediction
                )
                if bestTap.score > literalScore + 4.8 {
                    let styled = context.styled(lexicon.displayWord(for: bestTap.word))
                    return styled == raw ? nil : styled
                }
            }
            if !isCommon && lower.count >= 3 {
                let edits = multilingualEditCandidates(
                    for: lower, context: context, lexicon: lexicon, model: model,
                    prediction: prediction, checkerGuesses: []
                )
                if let bestEdit = edits.first,
                   let rank = lexicon.commonWords[bestEdit.word] {
                    let allowedRank = bestEdit.cost <= 0.50 ? 2_500 : 1_000
                    let margin = bestEdit.cost <= 0.50 ? 3.8 : 4.2
                    if bestEdit.cost <= 1.20 && rank < allowedRank {
                        let literalScore = Self.wordLanguageScore(
                            lower, lexicon: lexicon, model: model,
                            surrounding: context.surrounding, prediction: prediction
                        )
                        if bestEdit.score > literalScore + margin {
                            let styled = context.styled(bestEdit.display)
                            return styled == raw ? nil : styled
                        }
                    }
                }
            }
            return nil
        }

        // Protect deliberate mid-sentence capitalized proper names.
        if language.hasCase && raw != lower && !context.surrounding.atSentenceStart {
            return nil
        }

        // 3. Tap-position near-miss decoding for misspellings (handles multi-slip near misses!).
        let tapCandidates = multilingualTapMatches(
            for: lower, context: context, lexicon: lexicon, model: model,
            prediction: prediction, tapPoints: activeTaps, keyMap: keyMap
        )

        // 4. Single-edit + transposition + spell-checker recovery.
        let edits = multilingualEditCandidates(
            for: lower, context: context, lexicon: lexicon, model: model,
            prediction: prediction, checkerGuesses: checkerGuesses ?? []
        )

        // Compare best tap-position match against best edit match.
        if let bestTap = tapCandidates.first,
           tapCandidates.count == 1 || bestTap.score > tapCandidates[1].score + tuning.tapLeadMargin {
            let unknownFloor = lower.count == 2 ? -8.0 : -7.5 - Double(lower.count)
            if bestTap.score > unknownFloor {
                if let bestEdit = edits.first {
                    if bestTap.word == bestEdit.word || bestTap.score > bestEdit.score + 1.8 {
                        let styled = context.styled(lexicon.displayWord(for: bestTap.word))
                        return styled == raw ? nil : styled
                    }
                } else {
                    let styled = context.styled(lexicon.displayWord(for: bestTap.word))
                    return styled == raw ? nil : styled
                }
            }
        }

        // 5. A misspelling that no single slip explains.
        if let word = misspelling(over: edits.first?.word) {
            let styled = context.styled(lexicon.displayWord(for: word))
            return styled == raw ? nil : styled
        }

        if let bestEdit = edits.first, bestEdit.cost <= tuning.maxSingleEditCost {
            // Avoid guessing between two nearly tied rare words on 2-letter inputs.
            if lower.count == 2 && (lexicon.commonWords[bestEdit.word] ?? .max) > 250 {
                return nil
            }
            let styled = context.styled(bestEdit.display)
            return styled == raw ? nil : styled
        }

        // 6. Missing-space / bottom-row-key bigram split.
        if let split = multilingualBigramSplit(for: lower, lexicon: lexicon, model: model, surrounding: context.surrounding) {
            let styled = context.styled(split)
            return styled == raw ? nil : styled
        }

        // 7. Two-slip recovery on longer misspellings (>= 5 chars).
        if (5...18).contains(lower.count) {
            var bestTwo: (display: String, score: Double)?
            var secondTwo = -Double.infinity
            lexicon.forEachSimilarSpelling(to: lower) { candidate in
                guard let cost = Self.twoEditCost(lower, candidate, alphabet: lexicon.alphabet),
                      cost <= tuning.maxTwoSlipCost else { return }
                let score = Self.wordLanguageScore(
                    candidate, lexicon: lexicon, model: model,
                    surrounding: context.surrounding, prediction: prediction
                ) - 1.8 * cost
                if bestTwo == nil || score > bestTwo!.score {
                    secondTwo = bestTwo?.score ?? -Double.infinity
                    bestTwo = (lexicon.displayWord(for: candidate), score)
                } else if score > secondTwo {
                    secondTwo = score
                }
            }
            if let winner = bestTwo, winner.score > secondTwo + 1.2, winner.score > -11.5 {
                let styled = context.styled(winner.display)
                return styled == raw ? nil : styled
            }
        }

        return nil
    }

    func multilingualSuggestions(
        for context: WordContext,
        autoCorrect: Bool,
        tapPoints: [CGPoint]? = nil,
        keyMap: KeyboardKeyMap? = nil,
        precomputedPrediction: EnglishPredictor.Prediction? = nil
    ) -> Suggestions {
        let language = context.language
        let (lexicon, model) = activeModels(for: language)
        let tuning = MultilingualTuning.forLanguage(language)
        let prediction = precomputedPrediction ?? computeMultilingualPrediction(for: context, lexicon: lexicon, model: model)
        let raw = context.prefix

        let learned = (phraseLearning?.suggestions(for: context) ?? []).map { phrase in
            phrase.split(separator: " ").map {
                userDictionary.canonicalWord(for: String($0)) ?? lexicon.displayWord(for: String($0))
            }.joined(separator: " ")
        }

        // Next-word predictions when starting a new word.
        if raw.isEmpty {
            var predicted = [String]()
            var seen = Set<String>()
            func add(_ word: String) {
                let key = language.lowercased(word)
                guard predicted.count < 3, !key.isEmpty, seen.insert(key).inserted else { return }
                predicted.append(lexicon.displayWord(for: key))
            }
            for item in learned { add(item) }
            if model.isLoaded || prediction != nil {
                let phrases = model.isLoaded ? model.nextWordPredictions(in: context.surrounding, limit: 16) : []
                let neural = prediction?.mostLikely(limit: 20) ?? []
                var scored = [String: Double]()
                for w in phrases + neural {
                    let lower = language.lowercased(w)
                    guard scored[lower] == nil else { continue }
                    if !context.surrounding.afterClauseBreak && lower == context.surrounding.previous1 { continue }
                    let fit = model.isLoaded ? model.contextualFit(for: lower, in: context.surrounding) : 0
                    if let prediction {
                        scored[lower] = prediction.continuationScore(
                            lower, rank: lexicon.commonWords[lower], fit: fit,
                            context: context.surrounding, contextModel: model
                        )
                    } else {
                        scored[lower] = fit - 0.15 * log(Double((lexicon.commonWords[lower] ?? 20_000) + 10))
                    }
                }
                for item in scored.sorted(by: { $0.value > $1.value }).prefix(6) {
                    add(item.key)
                }
            }
            for fallback in language.fallbackFollowing[context.previous] ?? [] {
                add(fallback)
            }
            // Fallback high-frequency starters from lexicon top entries.
            for entry in lexicon.entries.prefix(20) where predicted.count < 3 {
                add(lexicon.word(atOffset: entry.wordOffset, length: entry.wordLength))
            }
            return Suggestions(words: predicted.map(context.styled), autoCorrectIndex: nil)
        }

        let lower = language.lowercased(raw)
        let activeTaps = tapPoints?.count == raw.count ? tapPoints : nil
        let pending = autoCorrect
            ? context.phraseCorrection?.replacement
                ?? multilingualCorrection(for: context, tapPoints: activeTaps, keyMap: keyMap, precomputedPrediction: prediction)
            : nil

        var words = [raw]
        var seenKeys = Set<String>([lower])
        func append(_ value: String) {
            let styled = context.styled(value)
            let key = language.lowercased(styled)
            guard words.count < 3, !styled.isEmpty, styled != raw else { return }
            guard seenKeys.insert(key).inserted || (styled != raw && !words.contains(styled)) else { return }
            words.append(styled)
        }

        // Reserve a slot for the pending Space autocorrection so user-dictionary completions never hide it.
        if let phrase = context.phraseCorrection?.replacement, phrase == pending {
            // Both words already have their casing.
            words.append(phrase)
            seenKeys.insert(language.lowercased(phrase))
        } else if let pending, pending != raw {
            append(pending)
        }
        if let canonical = userDictionary.canonicalWord(for: raw, language: language), canonical != raw {
            append(canonical)
        }
        for match in userDictionary.completions(forPrefix: lower, language: language, limit: 2) {
            append(match)
        }

        // Offer diacritic / ambiguous-pair alternatives even when not auto-committing.
        let restoration = diacriticOrCaseRestoration(
            raw: raw, lower: lower, context: context,
            lexicon: lexicon, model: model, prediction: prediction, tuning: tuning
        )
        for alt in restoration.alternatives {
            append(alt)
        }
        for match in learned { append(match) }

        // Gather prefix completions from neural predictor, context model, and lexicon.
        var pool = [String: (display: String, score: Double)]()
        func addPool(_ display: String, penalty: Double = 0) {
            let candLower = language.lowercased(display)
            guard candLower != lower, !seenKeys.contains(candLower) else { return }
            let score = -Self.wordLanguageScore(
                candLower, lexicon: lexicon, model: model,
                surrounding: context.surrounding, prediction: prediction
            ) + penalty
            if pool[candLower] == nil || score < pool[candLower]!.score {
                pool[candLower] = (lexicon.displayWord(for: candLower), score)
            }
        }

        let lexMatches = lexicon.completions(forPrefix: lower, limit: 12)
        for match in lexMatches {
            addPool(match.word)
        }
        if model.isLoaded && context.surrounding.hasNeighborWords {
            for item in model.prefixPredictions(for: lower, in: context.surrounding, limit: 8) {
                addPool(item.word)
            }
        }
        if let prediction {
            for w in prediction.mostLikely(prefix: lower, limit: 12) {
                addPool(w)
            }
        }

        // Prefix typo repair & spelling alternatives when exact completions are sparse.
        if lower.count >= 3 && (lexMatches.count < 2 || !isValidMultilingualWord(lower, language: language, lexicon: lexicon)) {
            let foldedLower = lexicon.alphabet.fold(lower)
            for repair in lexicon.typoCompletions(for: lower, limit: 12, cost: { probe in
                guard probe.count >= foldedLower.count else { return nil }
                let head = String(probe.prefix(foldedLower.count))
                return Self.singleEditCost(foldedLower, head, alphabet: lexicon.alphabet)
            }) {
                addPool(repair.word, penalty: 1.4 + repair.cost)
            }
            if let activeTaps, let keyMap {
                for tap in multilingualTapMatches(for: lower, context: context, lexicon: lexicon, model: model,
                                                  prediction: prediction, tapPoints: activeTaps, keyMap: keyMap).prefix(2) {
                    addPool(lexicon.displayWord(for: tap.word), penalty: 1.1 + tap.cost)
                }
            }
            if let guesses = multilingualCheckerGuesses(for: lower, language: language) {
                for guess in guesses.prefix(4) {
                    addPool(guess, penalty: 1.8)
                }
            }
        }

        for item in pool.values.sorted(by: { ($0.score, $0.display) < ($1.score, $1.display) }) {
            append(item.display)
            if words.count >= 3 { break }
        }

        // System spell-checker partial completions fallback.
        if words.count < 3 {
            let range = NSRange(lower.startIndex..., in: lower)
            let sysMatches = checker.completions(forPartialWordRange: range, in: lower,
                                                 language: language.textCheckerLanguage) ?? []
            for m in sysMatches.prefix(6) {
                append(m)
                if words.count >= 3 { break }
            }
        }

        let autoCorrectIndex = pending.flatMap { word in
            words.dropFirst().firstIndex(of: word)
                ?? words.dropFirst().firstIndex(where: { language.lowercased($0) == language.lowercased(word) })
        }
        return Suggestions(words: words, autoCorrectIndex: autoCorrectIndex)
    }
}
