import Foundation

// Evaluate the actual suggestion strip and delimiter correction, using only text to the left.
// See Keyboard/Words.md for sampling, metrics and examples.
@main
struct PredictionBenchmark {
    struct Conversation: Decodable {
        struct Turn: Decodable { let message: String }
        let content: [Turn]
    }

    // Fixed seed and sorted inputs make both runs visit the same edits. Vary
    // the location independently of the edit, including the final letter.
    struct Edits {
        private var state: UInt64

        init(seed: UInt64 = 0x4d4b_454e) { state = seed }

        mutating func index(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 32) % UInt64(count))
        }

        mutating func neighbor(of key: Character) -> Character {
            let neighbors = Array("abcdefghijklmnopqrstuvwxyz").filter {
                $0 != key && KeyboardKeyMap.qwertyDistanceSquared($0, key) <= 1.3
            }
            return neighbors[index(neighbors.count)]
        }

        mutating func vary(_ letters: inout [Character], allowShort: Bool = false) -> String? {
            let kind = index(5)
            let i = index(letters.count - (kind == 0 ? 1 : 0))
            switch kind {
            case 0: letters.swapAt(i, i + 1)
            case 1:
                guard letters.count > 3 || allowShort else { return nil }
                letters.remove(at: i)
            case 2: letters.insert(letters[i], at: i)
            default:
                let letter = neighbor(of: letters[i])
                if kind == 3 { letters[i] = letter }
                else { letters.insert(letter, at: i + index(2)) }
            }
            return ["swap", "omission", "repeat", "neighbor", "extra"][kind]
        }

        // Keep an unchanged letter between slips so one cannot undo
        // the other. Exclude edits such as swapping identical keys.
        mutating func twoSlips(in word: String) -> String? {
            let letters = Array(word)
            guard letters.count >= 6 else { return nil }
            let pivot = 2 + index(letters.count - 4)
            var left = Array(letters[..<pivot]), right = Array(letters[(pivot + 1)...])
            guard vary(&left, allowShort: true) != nil, vary(&right, allowShort: true) != nil,
                  !left.elementsEqual(letters[..<pivot]),
                  !right.elementsEqual(letters[(pivot + 1)...]) else { return nil }
            let typed = String(left + [letters[pivot]] + right)
            return typed != word ? typed : nil
        }
    }

    // Supply points inside the keys that actually produced the input.
    // Jitter depends only on sample position. The separate short-word
    // probe below also simulates the direction of a boundary crossing.
    struct TouchSample {
        let map: KeyboardKeyMap

        init() {
            let rows = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
            var keys = [(Character, CGPoint)]()
            for (row, pair) in rows.enumerated() {
                for (column, letter) in pair.0.enumerated() {
                    keys.append((letter, CGPoint(x: (Double(column) + pair.1) * 39, y: Double(row * 48))))
                }
            }
            map = KeyboardKeyMap(pitch: 39, rowHeight: 48, keys: keys)
        }

        func points(for text: String, sample: Int) -> [CGPoint]? {
            var rng = Edits(seed: UInt64(sample))
            var points = [CGPoint]()
            for ch in text {
                guard let center = map.centers[ch]?.first else { return nil }
                let dx = CGFloat(rng.index(67) - 33) / 100
                let dy = CGFloat(rng.index(67) - 33) / 100
                points.append(CGPoint(x: center.x + dx * map.pitch, y: center.y + dy * map.rowHeight))
            }
            return points
        }

        // Two-letter words are outside the original edit sample. Test
        // an aimed tap that lands just beyond the boundary of either key.
        func shortSlip(_ word: String, sample: Int) -> (typed: String, points: [CGPoint]) {
            var rng = Edits(seed: UInt64(sample))
            var letters = Array(word)
            let i = rng.index(2)
            let neighbor = rng.neighbor(of: letters[i])
            let start = map.centers[letters[i]]!.first!
            let end = map.centers[neighbor]!.first!
            let fraction = CGFloat(51 + rng.index(16)) / 100
            var points = points(for: word, sample: sample)!
            points[i] = CGPoint(x: start.x + fraction * (end.x - start.x), y: start.y + fraction * (end.y - start.y))
            letters[i] = neighbor
            return (String(letters), points)
        }
    }

    struct Hits {
        var total = 0, first = 0, shown = 0

        mutating func record(_ word: String, in choices: ArraySlice<String>) {
            total += 1
            if choices.first == word { first += 1 }
            if choices.contains(word) { shown += 1 }
        }

        var summary: String { "first \(first)/\(total), either \(shown)/\(total)" }
    }

    struct Recovery {
        var hits = Hits()
        var correct = 0, wrong = 0

        mutating func record(_ word: String, in choices: ArraySlice<String>, replacement: String?) {
            hits.record(word, in: choices)
            if let replacement {
                if replacement.lowercased() == word { correct += 1 } else { wrong += 1 }
            }
        }

        var summary: String {
            "\(hits.total) typos, recovered \(correct), wrong \(wrong), kept \(hits.total - correct - wrong), strip \(hits.summary)"
        }
    }

    struct Timing {
        var samples = [UInt64]()

        mutating func measure<T>(_ block: () -> T) -> T {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = block()
            samples.append(DispatchTime.now().uptimeNanoseconds - start)
            return result
        }

        func report(_ label: String) {
            // Discard the first call, which can initialize the dictionary.
            let sorted = samples.dropFirst().sorted()
            guard !sorted.isEmpty else { return }
            func micros(_ percent: Int) -> UInt64 { sorted[(sorted.count - 1) * percent / 100] / 1_000 }
            print("\(label) (\(sorted.count) calls) median \(micros(50)) µs, p95 \(micros(95)) µs")
        }
    }

    struct Progress {
        var two = Hits(), three = Hits(), four = Hits(), noisyFour = Hits()
        var saved = 0, possible = 0

        // A suggestion tap replaces the space tap. Count remaining
        // characters only once, at the first opportunity to accept.
        mutating func record(_ target: String, typed: String, first: ArraySlice<String>,
                             choices: (String) -> ArraySlice<String>) {
            let count = typed.count
            possible += count + 1
            var found = first.contains(target)
            if found { saved += count - 1 }
            // Replay every prefix so timing samples are paired across builds.
            for n in 2..<count {
                let prefix = String(typed.prefix(n))
                let strip = choices(prefix)
                if n == 2 { two.record(target, in: strip) }
                if n == 3 { three.record(target, in: strip) }
                if n == 4 {
                    four.record(target, in: strip)
                    if !target.hasPrefix(prefix) { noisyFour.record(target, in: strip) }
                }
                if !found && strip.contains(target) {
                    saved += count - n
                    found = true
                }
            }
        }

        var summary: String { "Potential taps saved \(saved)/\(possible)" }
    }

    // Input from prepare-typing-replay.py. No dictionary or length
    // filter on the target. Preserve missed taps that produced a real word.
    struct Replay: Decodable {
        struct Word: Decodable {
            let before, target, typed: String
            let points: [CGPoint]
        }

        let pitch, height: CGFloat
        let centers: [String: CGPoint]
        let words: [Word]
        let skipped: Int

        @MainActor
        func run(_ engine: Completions, verbose: Bool) {
            guard !words.isEmpty, Set(centers.keys) == Set("abcdefghijklmnopqrstuvwxyz".map(String.init)),
                  pitch > 0, height > 0 else {
                print("Empty replay or invalid keyboard layout")
                exit(1)
            }
            let keys = centers.map { (Character($0.key), $0.value) }
            let map = KeyboardKeyMap(pitch: pitch, rowHeight: height, keys: keys)
            var slips = Recovery(), clean = 0, changed = 0
            var progress = Progress()
            for (index, word) in words.enumerated() {
                guard word.points.count == word.typed.count, word.typed.count == word.target.count,
                      !word.typed.isEmpty, word.typed.allSatisfy({ map.centers[$0] != nil }),
                      let full = WordContext(before: word.before + word.typed, after: "", selected: false, shift: .off),
                      full.prefix == word.typed else {
                    print("Invalid replay word \(index)")
                    exit(1)
                }
                func choices(_ text: String) -> ArraySlice<String> {
                    // The validated word starts at a boundary and every
                    // prefix is a nonempty sequence of keyboard letters.
                    let snapshot = WordContext(before: word.before + text, after: "", selected: false, shift: .off)!
                    let points = Array(word.points.prefix(text.count))
                    let strip = engine.suggestions(for: snapshot, autoCorrect: true, tapPoints: points, keyMap: map)
                    return strip.words.map { $0.lowercased() }.dropFirst()
                }
                let fix = engine.correction(for: full, tapPoints: word.points, keyMap: map)
                if word.typed == word.target {
                    clean += 1
                    if let fix, fix.lowercased() != word.target { changed += 1 }
                } else {
                    slips.record(word.target, in: choices(word.typed), replacement: fix)
                }
                if verbose && (fix ?? word.typed).lowercased() != word.target {
                    print("Replay \(index) \(word.typed) → \(word.target) got \(fix ?? "-")")
                }
                guard word.typed.count > 1 else { continue }
                let first = choices(String(word.typed.prefix(1)))
                progress.record(word.target, typed: word.typed, first: first, choices: choices)
            }
            print("Recorded words \(words.count), skipped incomplete \(skipped), changed clean \(changed)/\(clean)")
            print("Mistyped \(slips.summary)")
            print("Four taps \(progress.four.summary), mistyped \(progress.noisyFour.summary)")
            print(progress.summary)
        }
    }

    @MainActor
    static func main() throws {
        let flags = Set(CommandLine.arguments.dropFirst(2))
        let allowed: Set<String> = flags.contains("--recorded")
            ? ["--recorded", "--show-misses"]
            : ["--varied", "--taps", "--progressive", "--show-changes", "--show-misses"]
        guard CommandLine.arguments.count >= 2, flags.isSubset(of: allowed) else {
            print("Pass a Topical-Chat JSON, text messages or a recorded replay. See Keyboard/Words.md for flags.")
            exit(2)
        }
        let varied = flags.contains("--varied")
        let progressive = flags.contains("--progressive")
        let verbose = flags.contains("--show-misses")
        let taps = flags.contains("--taps") ? TouchSample() : nil
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let engine = Completions(userDictionary: UserDictionary(defaults: defaults, syncShared: false))
        let known = SwipeLexicon.shared.commonWords
        guard !known.isEmpty, SwipeLexicon.shared.predictor != nil, engine.contextModel.isLoaded else {
            print("Missing keyboard resources. Run Scripts/benchmark-predictions.sh.")
            exit(1)
        }

        if flags.contains("--recorded") {
            let replay = try JSONDecoder().decode(Replay.self, from: Data(contentsOf: url))
            replay.run(engine, verbose: verbose)
            return
        }
        let messages: [String]
        let stride: Int
        if url.pathExtension == "txt" {
            messages = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
            stride = 1
        } else {
            let conversations = try JSONDecoder().decode([String: Conversation].self, from: Data(contentsOf: url))
            messages = conversations.keys.sorted().flatMap { conversations[$0]!.content.map(\.message) }
            stride = 20
        }

        var position = 0, words = 0, nextHits = 0
        var variedPrefix = Hits(), one = Hits(), four = Hits(), swapped = Hits()
        var progress = Progress()
        var typos = Recovery(), doubles = Recovery(), short = Recovery()
        var byEdit = [String: Recovery](), partials = [String: Hits]()
        var knownWords = 0, changed = 0, uncommonWords = 0, uncommonChanged = 0
        var edits = Edits(), doubleEdits = Edits(), prefixEdits = Edits(seed: 0x4142_4344)
        var stripTime = Timing(), correctionTime = Timing()

        for message in messages {
            let message = message.lowercased().replacingOccurrences(of: "’", with: "'")
            for match in message.matches(of: /[a-z]+(?:'[a-z]+)*/) {
                let word = String(match.output)
                let leading = String(message[..<match.range.lowerBound])
                guard leading.last == " " || (varied && leading.isEmpty) else { continue }
                position += 1
                guard position.isMultiple(of: stride) else { continue }
                let sample = position / stride
                func context(_ typed: String) -> WordContext {
                    WordContext(before: leading + typed, after: "", selected: false, shift: .off)!
                }
                func suggestions(_ typed: String, points: [CGPoint]? = nil) -> [String] {
                    let snapshot = context(typed)
                    let points = points ?? taps?.points(for: typed, sample: position)
                    return stripTime.measure {
                        engine.suggestions(for: snapshot, autoCorrect: true, tapPoints: points, keyMap: taps?.map)
                    }.words.map { $0.lowercased() }
                }
                func correction(_ typed: String, points: [CGPoint]? = nil) -> String? {
                    let snapshot = context(typed)
                    let points = points ?? taps?.points(for: typed, sample: position)
                    return correctionTime.measure {
                        engine.correction(for: snapshot, tapPoints: points, keyMap: taps?.map)
                    }
                }

                words += 1
                if suggestions("").contains(word) { nextHits += 1 }
                let bare = word.filter { $0 != "'" }
                var fourth: ArraySlice<String>?
                if bare.count > 1 {
                    let first = suggestions(String(bare.prefix(1))).dropFirst()
                    one.record(word, in: first)
                    if progressive, word.count <= 24 {
                        progress.record(word, typed: word, first: first) { prefix in
                            let choices = suggestions(prefix).dropFirst()
                            if prefix.count == 4 { fourth = choices }
                            return choices
                        }
                    }
                }
                if bare.count >= 6, word.prefix(4).allSatisfy(\.isLetter) {
                    let clean = Array(word.prefix(4))
                    let swap = varied ? edits.index(3) : 2
                    if clean[swap] != clean[swap + 1] {
                        four.record(word, in: fourth ?? suggestions(String(clean)).dropFirst())
                        var prefix = clean
                        prefix.swapAt(swap, swap + 1)
                        swapped.record(word, in: suggestions(String(prefix)).dropFirst())
                    }
                    // Use an independent stream so adding prefix probes
                    // never changes the original whole-word edits.
                    var partial = clean
                    if varied, let kind = prefixEdits.vary(&partial), partial != clean {
                        let choices = suggestions(String(partial)).dropFirst()
                        variedPrefix.record(word, in: choices)
                        partials[kind, default: Hits()].record(word, in: choices)
                        if verbose && !choices.contains(word) {
                            print("Prefix \(sample) \(kind) \(String(partial)) → \(word) got \(choices)")
                        }
                    }
                }

                guard word.count <= 24 else { continue }
                let common = known[word] != nil
                if common { knownWords += 1 } else { uncommonWords += 1 }
                if let fix = correction(word), fix.lowercased() != word {
                    if common { changed += 1 } else { uncommonChanged += 1 }
                    if flags.contains("--show-changes") { print("Changed sample \(sample) \(word) → \(fix)") }
                }
                guard common else { continue }
                if varied, let taps, word.count == 2 {
                    let (typed, points) = taps.shortSlip(word, sample: position)
                    let choices = suggestions(typed, points: points).dropFirst()
                    let fix = correction(typed, points: points)
                    short.record(word, in: choices, replacement: fix)
                    if verbose && fix?.lowercased() != word {
                        print("Short \(sample) \(typed) → \(word) got \(fix ?? "-") \(choices)")
                    }
                }
                if varied, word == bare, let typed = doubleEdits.twoSlips(in: word) {
                    let choices = suggestions(typed).dropFirst()
                    let fix = correction(typed)
                    doubles.record(word, in: choices, replacement: fix)
                    if verbose && (fix != nil || !choices.contains(word)) {
                        print("Double \(sample) \(typed) → \(word) got \(fix ?? "-") \(choices)")
                    }
                }
                guard bare.count >= 3 else { continue }
                var typo = Array(bare)
                let kind: String
                if word != bare {
                    kind = "apostrophe"
                } else if varied {
                    guard let edit = edits.vary(&typo), String(typo) != word else { continue }
                    kind = edit
                } else {
                    let index = (sample / 3) % (typo.count - 1)
                    switch sample % 3 {
                    case 0:
                        kind = "swap"
                        typo.swapAt(index, index + 1)
                    case 1:
                        kind = "neighbor"
                        let row = Array(["qwertyuiop", "asdfghjkl", "zxcvbnm"].first { $0.contains(typo[index]) }!)
                        let column = row.firstIndex(of: typo[index])!
                        typo[index] = row[column + 1 < row.count ? column + 1 : column - 1]
                    default:
                        guard bare.count > 3 else { continue }
                        kind = "omission"
                        typo.remove(at: index)
                    }
                    guard String(typo) != word else { continue }
                }
                let typed = String(typo)
                let choices = suggestions(typed).dropFirst()
                let fix = correction(typed)
                typos.record(word, in: choices, replacement: fix)
                byEdit[kind, default: Recovery()].record(word, in: choices, replacement: fix)
                if verbose && fix?.lowercased() != word {
                    print("Miss \(sample) \(kind) \(typed) → \(word) got \(fix ?? "-") \(choices)")
                }
            }
        }
        guard words > 0 else {
            print("No eligible samples")
            exit(1)
        }
        print("Changed known \(changed)/\(knownWords), uncommon \(uncommonChanged)/\(uncommonWords)")
        print("Single slip \(typos.summary)")
        for kind in byEdit.keys.sorted() { print("  \(kind) \(byEdit[kind]!.summary)") }
        if varied && taps != nil { print("Two-letter boundary \(short.summary)") }
        if varied { print("Two slips \(doubles.summary)") }
        print("Next word in top three \(nextHits)/\(words)")
        print("One letter \(one.summary)")
        if progressive {
            print("Two letters \(progress.two.summary)")
            print("Three letters \(progress.three.summary)")
            print(progress.summary)
        }
        print("Four letters \(four.summary), transposed \(swapped.summary)")
        if varied { print("Varied prefix \(variedPrefix.summary)") }
        for kind in partials.keys.sorted() { print("  Prefix \(kind) \(partials[kind]!.summary)") }
        stripTime.report("Suggestions")
        correctionTime.report("Correction")
    }
}
