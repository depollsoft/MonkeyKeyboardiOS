import Foundation
import UIKit

/// Multi-language typing, diacritic restoration, tap-position decoding, next-word,
/// completion, and swipe recognition benchmark across all 10 supported languages.
@main
struct MultilingualBenchmark {
    struct RNG {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 32
        }
        mutating func index(_ count: Int) -> Int { Int(next() % UInt64(max(1, count))) }
        mutating func uniform(_ lo: Double, _ hi: Double) -> Double {
            lo + (hi - lo) * Double(next() & 0xFFFFFF) / Double(0x1000000)
        }
        mutating func gaussian() -> Double {
            let u1 = max(1e-9, uniform(0, 1))
            let u2 = uniform(0, 1)
            return sqrt(-2.0 * log(u1)) * cos(2.0 * .pi * u2)
        }
    }

    static func buildKeyboard(language: KeyboardLanguage, split: Bool) -> (keys: [(String, CGRect)], map: KeyboardKeyMap) {
        let rows = language.letterRows
        let cols = language.columnCount
        let halfCols = language.splitHalfColumns
        let pitch: CGFloat = 40
        let rowHeight: CGFloat = 50
        let gap: CGFloat = 200
        var keys = [(String, CGRect)]()
        var mapKeys = [(Character, CGPoint)]()

        for (r, rowStr) in rows.enumerated() {
            let chars = Array(rowStr)
            let inset = CGFloat(cols - chars.count) / 2.0
            for (c, ch) in chars.enumerated() {
                guard ch.isLetter else { continue }
                let col = CGFloat(c) + inset
                if !split || col < CGFloat(halfCols) {
                    let frame = CGRect(x: col * pitch, y: CGFloat(r) * rowHeight, width: pitch, height: rowHeight)
                    keys.append((String(ch), frame))
                    mapKeys.append((ch, CGPoint(x: frame.midX, y: frame.midY)))
                }
                let rightThreshold = cols > 10 ? CGFloat(halfCols - 1) : CGFloat(halfCols) - 0.5
                if split && col >= rightThreshold {
                    let rightCol = cols > 10 ? (col - CGFloat(halfCols - 1)) : (col - CGFloat(halfCols))
                    let x = CGFloat(halfCols) * pitch + gap + rightCol * pitch
                    let frame = CGRect(x: x, y: CGFloat(r) * rowHeight, width: pitch, height: rowHeight)
                    keys.append((String(ch), frame))
                    mapKeys.append((ch, CGPoint(x: frame.midX, y: frame.midY)))
                }
            }
        }
        return (keys, KeyboardKeyMap(pitch: pitch, rowHeight: rowHeight, keys: mapKeys))
    }

    static func synthesizeSwipe(word: String, language: KeyboardLanguage, keys: [(String, CGRect)],
                                seed: UInt64, noisy: Bool) -> [CGPoint]? {
        let alphabet = language.alphabet
        let seq = alphabet.swipeKeys(for: word)
        guard seq.count >= 2 else { return nil }
        var byIdx = [Int: [CGPoint]]()
        var pitch: CGFloat = 40, rowH: CGFloat = 50
        for (label, frame) in keys {
            pitch = frame.width; rowH = frame.height
            if let first = label.first, let idx = alphabet.keyIndex(for: first) {
                byIdx[idx, default: []].append(CGPoint(x: frame.midX, y: frame.midY))
            }
        }
        var rng = RNG(seed: seed)
        let aimSigma = noisy ? rng.uniform(0.18, 0.36) : 0.0
        let globalDrift = noisy ? rng.uniform(0.05, 0.18) : 0.0
        let gx = noisy ? rng.gaussian() * globalDrift * Double(pitch) : 0.0
        let gy = noisy ? rng.gaussian() * globalDrift * Double(rowH) : 0.0

        var rawAnchors = [CGPoint]()
        for code in seq {
            guard let locs = byIdx[Int(code)], !locs.isEmpty else { return nil }
            var chosen = locs.count > 1 ? locs[rng.index(locs.count)] : locs[0]
            if noisy {
                let s = (rawAnchors.isEmpty || rawAnchors.count == seq.count - 1) ? aimSigma * 0.85 : aimSigma * 1.15
                chosen.x += CGFloat(gx + rng.gaussian() * s * Double(pitch))
                chosen.y += CGFloat(gy + rng.gaussian() * s * Double(rowH))
            }
            rawAnchors.append(chosen)
        }
        var anchors = rawAnchors
        if noisy && anchors.count >= 3 {
            let cornerCut = rng.uniform(0.12, 0.34)
            let overshoot = rng.uniform(0.08, 0.24)
            for i in 1..<(anchors.count - 1) {
                let prev = rawAnchors[i - 1], cur = rawAnchors[i], next = rawAnchors[i + 1]
                let v1 = CGPoint(x: cur.x - prev.x, y: cur.y - prev.y)
                let v2 = CGPoint(x: next.x - cur.x, y: next.y - cur.y)
                let l1 = max(1, hypot(v1.x, v1.y)), l2 = max(1, hypot(v2.x, v2.y))
                let cosA = (v1.x * v2.x + v1.y * v2.y) / (l1 * l2)
                if rng.uniform(0, 1) < 0.30 && cosA < -0.15 {
                    let ov = CGFloat(rng.uniform(0.05, overshoot)) * pitch
                    anchors[i].x += (v1.x / l1) * ov
                    anchors[i].y += (v1.y / l1) * ov
                } else {
                    let mid = CGPoint(x: (prev.x + next.x) * 0.5, y: (prev.y + next.y) * 0.5)
                    let dx = mid.x - cur.x, dy = mid.y - cur.y
                    let dist = max(1, hypot(dx, dy))
                    let t = min(CGFloat(rng.uniform(0.08, cornerCut)), pitch * 0.65 / dist)
                    anchors[i].x += dx * t
                    anchors[i].y += dy * t
                }
            }
        }
        if noisy && rng.uniform(0, 1) < 0.22, let last = anchors.last {
            anchors.append(CGPoint(
                x: last.x + CGFloat(rng.gaussian() * 0.35) * pitch,
                y: last.y + CGFloat(rng.gaussian() * 0.35) * rowH
            ))
        }
        var path = [CGPoint]()
        let n = anchors.count
        for seg in 0..<(n - 1) {
            let p0 = anchors[max(0, seg - 1)], p1 = anchors[seg], p2 = anchors[seg + 1], p3 = anchors[min(n - 1, seg + 2)]
            let distKeys = Double(hypot((p2.x - p1.x) / pitch, (p2.y - p1.y) / rowH))
            let steps = noisy ? max(4, Int(round(3.5 + 3.2 * pow(max(0.2, distKeys), 0.58)))) : 6
            for s in 0..<steps {
                let u = Double(s) / Double(steps)
                let t = noisy ? CGFloat(u * u * (3 - 2 * u)) : CGFloat(u)
                let t2 = t * t, t3 = t2 * t
                let x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
                let y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
                path.append(CGPoint(x: x, y: y))
            }
        }
        path.append(anchors.last!)
        return path
    }

    static func tapPoints(for text: String, language: KeyboardLanguage, map: KeyboardKeyMap,
                          seed: UInt64, jitter: Double = 0.25) -> [CGPoint]? {
        let alphabet = language.alphabet
        var rng = RNG(seed: seed)
        var pts = [CGPoint]()
        for ch in text {
            guard let idx = alphabet.keyIndex(for: ch),
                  let center = map.centers[alphabet.keys[idx]]?.first else { return nil }
            let dx = CGFloat(rng.uniform(-jitter, jitter)) * map.pitch
            let dy = CGFloat(rng.uniform(-jitter, jitter)) * map.rowHeight
            pts.append(CGPoint(x: center.x + dx, y: center.y + dy))
        }
        return pts
    }

    static func mutateSingleSlip(_ word: String, language: KeyboardLanguage, rng: inout RNG) -> String? {
        let alphabet = language.alphabet
        var chars = Array(word)
        guard chars.count >= 3 else { return nil }
        let kind = rng.index(5)
        let i = rng.index(chars.count - (kind == 0 ? 1 : 0))
        switch kind {
        case 0:
            guard chars[i] != chars[i + 1] else { return nil }
            chars.swapAt(i, i + 1)
        case 1:
            guard chars.count >= 4 else { return nil }
            chars.remove(at: i)
        case 2:
            chars.insert(chars[i], at: i)
        default:
            guard let idx = alphabet.keyIndex(for: chars[i]) else { return nil }
            let adj = alphabet.adjacentKeys[idx]
            guard !adj.isEmpty else { return nil }
            let rep = alphabet.keys[adj[rng.index(adj.count)]]
            if kind == 3 { chars[i] = rep }
            else { chars.insert(rep, at: i + rng.index(2)) }
        }
        let mutated = String(chars)
        return mutated != word ? mutated : nil
    }

    @MainActor
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            fputs("Usage: benchmark-multilingual <lang|all|comma-list> <splits-dir-or-file> [--split dev|test] [--max-sentences N] [--show-misses] [--no-models]\n", stderr)
            exit(2)
        }
        let langArg = args[1]
        let pathArg = args[2]
        var splitName = "dev"
        var maxSentences = 350
        var showMisses = false
        var dropModels = false
        var i = 3
        while i < args.count {
            if args[i] == "--split", i + 1 < args.count {
                splitName = args[i + 1]; i += 2
            } else if args[i] == "--max-sentences", i + 1 < args.count, let n = Int(args[i + 1]) {
                maxSentences = n; i += 2
            } else if args[i] == "--show-misses" {
                showMisses = true; i += 1
            } else if args[i] == "--no-models" {
                dropModels = true; i += 1
            } else {
                i += 1
            }
        }

        let languages: [KeyboardLanguage]
        if langArg == "all" {
            languages = KeyboardLanguage.allCases.filter { $0 != .english }
        } else {
            languages = langArg.split(separator: ",").compactMap { KeyboardLanguage(rawValue: String($0)) }
        }
        guard !languages.isEmpty else {
            fputs("No valid languages in '\(langArg)'\n", stderr)
            exit(2)
        }

        for language in languages {
            let filePath: String
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: pathArg, isDirectory: &isDir), isDir.boolValue {
                filePath = "\(pathArg)/\(language.rawValue)/\(splitName).txt"
            } else {
                filePath = pathArg
            }
            run(language: language, path: filePath, maxSentences: maxSentences,
                showMisses: showMisses, dropModels: dropModels)
        }
    }

    @MainActor
    static func run(language: KeyboardLanguage, path: String, maxSentences: Int,
                    showMisses: Bool, dropModels: Bool) {

        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            fputs("Cannot read \(path)\n", stderr)
            exit(2)
        }
        let sentences = content.split(separator: "\n").map(String.init).prefix(maxSentences)

        SwipeLexicon.setActiveLanguage(language)
        let lexicon = SwipeLexicon.shared(for: language)
        let contextModel = ContextLanguageModel.shared(for: language)
        if dropModels {
            SwipeLexicon.dropPredictor()
        }
        let activeLexicon = SwipeLexicon.shared(for: language)
        let engine = Completions(userDictionary: UserDictionary(defaults: UserDefaults(suiteName: "bench.\(UUID().uuidString)")!, syncShared: false),
                                 contextModel: contextModel)

        let (contKeys, contMap) = buildKeyboard(language: language, split: false)
        let (splitKeys, _) = buildKeyboard(language: language, split: true)
        let contDecoder = SwipeDecoder(keys: contKeys, language: language)
        let splitDecoder = SwipeDecoder(keys: splitKeys, language: language)

        var rng = RNG(seed: 0x2026_1223 ^ UInt64(language.rawValue.utf8.reduce(0, { $0 * 31 + Int($1) })))
        var nextTotal = 0, nextHit = 0
        var comp1Total = 0, comp1Hit = 0
        var comp2Total = 0, comp2Hit = 0
        var comp3Total = 0, comp3Hit = 0
        var cleanTotal = 0, cleanChanged = 0
        var slipTotal = 0, slipRecovered = 0, slipWrong = 0, slipStrip = 0
        var diacriticTotal = 0, diacriticRecovered = 0, diacriticStrip = 0
        var swipeContTotal = 0, swipeCont1 = 0, swipeCont3 = 0
        var swipeSplitTotal = 0, swipeSplit1 = 0, swipeSplit3 = 0
        var swipeTimes = [UInt64]()
        var corrTimes = [UInt64]()
        var missesShown = 0

        let alphabet = language.alphabet

        for (sIdx, sentence) in sentences.enumerated() {
            let tokens = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
            var before = ""
            for (wIdx, rawToken) in tokens.enumerated() {
                defer { before += rawToken + " " }
                let trimmed = rawToken.trimmingCharacters(in: .punctuationCharacters)
                guard trimmed.count >= 2, trimmed.allSatisfy({ language.isLanguageLetter($0) }) else { continue }
                let lower = language.lowercased(trimmed)
                let inCommon = activeLexicon.commonWords[lower] != nil
                let isFirstWord = wIdx == 0

                // 1. Next-word prediction (after first word)
                if !isFirstWord && inCommon {
                    if let ctx = WordContext(before: before, after: "", selected: false, shift: .off, language: language) {
                        let sug = engine.suggestions(for: ctx, autoCorrect: true)
                        nextTotal += 1
                        if sug.words.contains(where: { language.lowercased($0) == lower }) { nextHit += 1 }
                    }
                }

                // 2. Prefix completions (1, 2, 3 chars) for words >= 4 chars
                if inCommon && lower.count >= 4 {
                    for pLen in 1...3 {
                        let prefix = String(lower.prefix(pLen))
                        if let ctx = WordContext(before: before + prefix, after: "", selected: false, shift: .off, language: language) {
                            let sug = engine.suggestions(for: ctx, autoCorrect: true)
                            let hit = sug.words.dropFirst().contains { language.lowercased($0) == lower }
                            if pLen == 1 { comp1Total += 1; if hit { comp1Hit += 1 } }
                            if pLen == 2 { comp2Total += 1; if hit { comp2Hit += 1 } }
                            if pLen == 3 { comp3Total += 1; if hit { comp3Hit += 1 } }
                        }
                    }
                }

                // 3. Clean word stability (should not corrupt clean common words)
                if inCommon && (language != .german || trimmed == lower) {
                    let typed = lower
                    if let ctx = WordContext(before: before + typed, after: "", selected: false, shift: .off, language: language) {
                        let pts = tapPoints(for: typed, language: language, map: contMap, seed: UInt64(sIdx * 997 + wIdx * 17))
                        let t0 = DispatchTime.now().uptimeNanoseconds
                        let fix = engine.correction(for: ctx, tapPoints: pts, keyMap: contMap)
                        corrTimes.append(DispatchTime.now().uptimeNanoseconds - t0)
                        cleanTotal += 1
                        if let fix, language.lowercased(fix) != lower {
                            cleanChanged += 1
                            if showMisses && missesShown < 12 {
                                print("  [clean-change] '\(before.suffix(30))' + '\(typed)' -> '\(fix)'")
                                missesShown += 1
                            }
                        }
                    }
                }

                // 4. Diacritic / hamza / German noun restoration
                let folded = alphabet.fold(lower)
                let needsDiacriticOrNoun = (folded != lower && inCommon)
                    || (language == .german && !isFirstWord && trimmed != lower && trimmed.first?.isUppercase == true && inCommon)
                if needsDiacriticOrNoun {
                    let bareInput = (folded != lower) ? folded : lower
                    if let ctx = WordContext(before: before + bareInput, after: "", selected: false, shift: .off, language: language) {
                        let pts = tapPoints(for: bareInput, language: language, map: contMap, seed: UInt64(sIdx * 541 + wIdx * 13))
                        let fix = engine.correction(for: ctx, tapPoints: pts, keyMap: contMap)
                        let sug = engine.suggestions(for: ctx, autoCorrect: true, tapPoints: pts, keyMap: contMap)
                        diacriticTotal += 1
                        let expected = (language == .german && !isFirstWord) ? trimmed : lower
                        let matchedFix = fix.map { language == .german ? ($0 == expected) : (language.lowercased($0) == lower) } ?? false
                        let matchedStrip = sug.words.dropFirst().contains { language == .german ? ($0 == expected) : (language.lowercased($0) == lower) }
                        if matchedFix { diacriticRecovered += 1 }
                        else if showMisses && missesShown < 20 {
                            print("  [diacritic-miss] '\(before.suffix(25))' + '\(bareInput)' -> fix=\(fix ?? "nil") strip=\(sug.words) want='\(expected)'")
                            missesShown += 1
                        }
                        if matchedStrip { diacriticStrip += 1 }
                    }
                }

                // 5. Single-slip typo recovery on common words >= 3 chars
                if inCommon && lower.count >= 3 && (sIdx + wIdx) % 2 == 0 {
                    if let typo = mutateSingleSlip(lower, language: language, rng: &rng),
                       activeLexicon.commonWords[typo] == nil,
                       let ctx = WordContext(before: before + typo, after: "", selected: false, shift: .off, language: language) {
                        let pts = tapPoints(for: typo, language: language, map: contMap, seed: UInt64(sIdx * 701 + wIdx * 29))
                        let fix = engine.correction(for: ctx, tapPoints: pts, keyMap: contMap)
                        let sug = engine.suggestions(for: ctx, autoCorrect: true, tapPoints: pts, keyMap: contMap)
                        slipTotal += 1
                        if let fix {
                            if language.lowercased(fix) == lower { slipRecovered += 1 }
                            else {
                                slipWrong += 1
                                if showMisses && missesShown < 28 {
                                    print("  [slip-wrong] '\(typo)' -> '\(fix)' want='\(lower)'")
                                    missesShown += 1
                                }
                            }
                        } else if showMisses && missesShown < 28 {
                            print("  [slip-kept] '\(typo)' strip=\(sug.words) want='\(lower)'")
                            missesShown += 1
                        }
                        if sug.words.dropFirst().contains(where: { language.lowercased($0) == lower }) {
                            slipStrip += 1
                        }
                    }
                }

                // 6. Swipe recognition (continuous + split, noisy strokes) on in-vocabulary words
                if inCommon && alphabet.swipeKeys(for: lower).count >= 2 && (sIdx + wIdx) % 3 == 0 {
                    let surr = SurroundingContext.extract(before: before, after: "", language: language)
                    if let path = synthesizeSwipe(word: lower, language: language, keys: contKeys,
                                                  seed: UInt64(sIdx * 313 + wIdx * 7), noisy: true) {
                        let t0 = DispatchTime.now().uptimeNanoseconds
                        let cands = contDecoder.candidates(for: path, lexicon: activeLexicon, context: surr, contextModel: contextModel)
                        swipeTimes.append(DispatchTime.now().uptimeNanoseconds - t0)
                        let lowerCands = cands.map { language.lowercased($0) }
                        swipeContTotal += 1
                        if lowerCands.first == lower { swipeCont1 += 1 }
                        if lowerCands.contains(lower) { swipeCont3 += 1 }
                    }
                    if let path = synthesizeSwipe(word: lower, language: language, keys: splitKeys,
                                                  seed: UInt64(sIdx * 317 + wIdx * 11), noisy: true) {
                        let cands = splitDecoder.candidates(for: path, lexicon: activeLexicon, context: surr, contextModel: contextModel)
                        let lowerCands = cands.map { language.lowercased($0) }
                        swipeSplitTotal += 1
                        if lowerCands.first == lower { swipeSplit1 += 1 }
                        if lowerCands.contains(lower) { swipeSplit3 += 1 }
                    }
                }
            }
        }

        func pct(_ a: Int, _ b: Int) -> String {
            b == 0 ? "n/a" : String(format: "%.1f%%", 100.0 * Double(a) / Double(b))
        }
        let sortedSwipe = swipeTimes.dropFirst().sorted()
        let swipeMed = sortedSwipe.isEmpty ? 0 : sortedSwipe[sortedSwipe.count / 2] / 1_000
        let sortedCorr = corrTimes.dropFirst().sorted()
        let corrMed = sortedCorr.isEmpty ? 0 : sortedCorr[sortedCorr.count / 2] / 1_000

        print("[\(language.rawValue) · \(language.englishName)]\(dropModels ? " (NO NEURAL)" : "")")
        print("  Single-slip autocorrect : \(slipRecovered)/\(slipTotal) (\(pct(slipRecovered, slipTotal))) wrong=\(slipWrong) (\(pct(slipWrong, slipTotal))) strip=\(pct(slipStrip, slipTotal))")
        print("  Diacritic/case restore  : \(diacriticRecovered)/\(diacriticTotal) (\(pct(diacriticRecovered, diacriticTotal))) strip=\(pct(diacriticStrip, diacriticTotal))")
        print("  Clean words changed     : \(cleanChanged)/\(cleanTotal) (\(pct(cleanChanged, cleanTotal)))")
        print("  Next-word top-3         : \(nextHit)/\(nextTotal) (\(pct(nextHit, nextTotal)))")
        print("  Completions (1/2/3 ch)  : \(pct(comp1Hit, comp1Total)) / \(pct(comp2Hit, comp2Total)) / \(pct(comp3Hit, comp3Total))")
        print("  Swipe continuous (1/3)  : \(pct(swipeCont1, swipeContTotal)) / \(pct(swipeCont3, swipeContTotal)) (\(swipeContTotal) strokes, med \(swipeMed) µs)")
        print("  Swipe split Duo  (1/3)  : \(pct(swipeSplit1, swipeSplitTotal)) / \(pct(swipeSplit3, swipeSplitTotal)) (\(swipeSplitTotal) strokes, corr med \(corrMed) µs)")
        _ = lexicon
    }
}
