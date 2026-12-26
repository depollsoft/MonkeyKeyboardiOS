import Foundation

/// Offline QWERTY replay. Inputs are normalized to the three letter rows.
@main
struct SwipeBenchmark {
    private struct Recording: Decodable {
        struct Point: Decodable { let x, y: Double }
        let id: Int
        let word, sentence: String
        let word_idx: Int
        let data: [Point]
    }

    private struct Score {
        var total = 0, first = 0, topThree = 0, empty = 0

        mutating func add(_ choices: [String], target: String) {
            total += 1
            if choices.first == target { first += 1 }
            if choices.contains(target) { topThree += 1 }
            if choices.isEmpty { empty += 1 }
        }

        var summary: String {
            func percent(_ n: Int) -> String {
                String(format: "%.2f%%", 100 * Double(n) / Double(total))
            }
            return "\(total) swipes, first \(first) (\(percent(first))), top 3 \(topThree) (\(percent(topThree))), empty \(empty)"
        }
    }

    private let lexicon: SwipeLexicon
    private let model = ContextLanguageModel.shared
    private let words: Set<String>
    private let verbose: Bool
    private let useContext: Bool
    private var scores = [String: Score]()
    private var times = [UInt64]()
    private var skipped = 0
    private var falseSwipes = 0
    private var controls = 0

    private init(verbose: Bool, useContext: Bool) {
        self.verbose = verbose
        self.useContext = useContext
        let lexicon = SwipeLexicon.shared
        self.lexicon = lexicon
        words = Set(lexicon.entries.map { lexicon.word(atOffset: $0.wordOffset, length: $0.wordLength).lowercased() })
    }

    private mutating func score(_ points: [CGPoint], decoder: SwipeDecoder, word: String,
                                before: String?, id: String, groups: [String] = []) {
        let context = useContext ? before.map { SurroundingContext.extract(before: $0, after: "") } : nil
        let start = DispatchTime.now().uptimeNanoseconds
        let candidates = decoder.candidates(for: points, lexicon: lexicon, context: context, contextModel: model)
        times.append(DispatchTime.now().uptimeNanoseconds - start)
        let choices = candidates.map { $0.lowercased() }
        scores["all", default: Score()].add(choices, target: word)
        if words.contains(word) {
            let length = word.count < 4 ? "2–3" : word.count < 7 ? "4–6" : "7+"
            for group in groups + ["in vocabulary", "\(length) characters"] {
                scores[group, default: Score()].add(choices, target: word)
            }
            if zip(word, word.dropFirst()).contains(where: ==) {
                scores["doubled letters", default: Score()].add(choices, target: word)
            }
        } else {
            scores["out of vocabulary", default: Score()].add(choices, target: word)
        }
        if verbose && choices.first != word {
            print("\(id)\t\(word)\t\(choices.joined(separator: " "))")
        }
    }

    // Pitch is 40 by 50 points. A 200-point gap separates the two
    // copies of G and V in the synthetic split keyboard.
    private static func keyboard(split: Bool) -> [(String, CGRect)] {
        var keys = [(String, CGRect)]()
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                let x = 20 * (10 - letters.count) + 40 * column
                let frame = CGRect(x: x, y: row * 50, width: 40, height: 50)
                if !split || x <= 180 { keys.append((String(letter), frame)) }
                if split && x >= 180 { keys.append((String(letter), frame.offsetBy(dx: 200, dy: 0))) }
            }
        }
        return keys
    }

    private mutating func replay(_ path: String) throws {
        let decoder = SwipeDecoder(keys: Self.keyboard(split: false))
        let json = JSONDecoder()
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        for (index, line) in data.split(separator: 10).enumerated() {
            let row: Recording
            do {
                row = try json.decode(Recording.self, from: line)
            } catch {
                print("Invalid recording at row \(index + 1): \(error)")
                exit(2)
            }
            let word = row.word.lowercased().replacingOccurrences(of: "’", with: "'")
                .trimmingCharacters(in: .punctuationCharacters)
            guard !word.isEmpty, word.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else {
                skipped += 1
                continue
            }
            let points = row.data.map { CGPoint(x: 400 * $0.x, y: 150 * $0.y) }
            if word.count == 1 {
                controls += 1
                if !decoder.candidates(for: points, lexicon: lexicon).isEmpty { falseSwipes += 1 }
                continue
            }
            // Never give the decoder the target or text to its right. Some
            // collections contain rows with a mismatched sentence index.
            let tokens = row.sentence.split(whereSeparator: \.isWhitespace)
            let aligned = tokens.indices.contains(row.word_idx) && tokens[row.word_idx] == row.word
            let before = aligned ? tokens.prefix(row.word_idx).joined(separator: " ") : nil
            score(points, decoder: decoder, word: word, before: before, id: String(row.id))
        }
    }

    private static let messages = [
        "can you give me five minutes", "we're going to meet at the station",
        "I'll bring coffee and eggs", "there was too much traffic on the bridge",
        "thanks for the lovely evening", "please save the file on my laptop",
        "they have a very good view", "what's the address again",
        "she's already waiting outside", "that sounds like a great idea",
        "did you get my message", "I'll see you tomorrow morning",
        "don't forget your phone charger", "it's sunny but getting colder",
        "he left his keys in the kitchen", "let's pick up pizza after work",
        "this keyboard feels different", "the meeting moved to next Friday",
        "which movie should we watch", "call when you're on your way home"
    ]

    private mutating func synthetic(vocabulary: Bool) throws {
        var messages = Self.messages
        if vocabulary {
            // Use the harness checkout for both runs so a revision's word
            // list cannot change the targets, or hide missing words.
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            let list = try String(contentsOf: root.appendingPathComponent("Keyboard/English.txt"), encoding: .utf8)
                .split(separator: "\n")
            guard list.count >= 4000 else {
                print("Need at least 4,000 vocabulary entries")
                exit(2)
            }
            let common = list.prefix(2000).map(String.init)
            let rest = (0..<2000).map { String(list[2000 + $0 * (list.count - 2000) / 2000]) }
            messages = common + rest
        }
        for split in [false, true] {
            let keys = Self.keyboard(split: split)
            let decoder = SwipeDecoder(keys: keys)
            let layout = split ? "split" : "continuous"
            for (_, frame) in keys {
                let center = CGPoint(x: frame.midX, y: frame.midY)
                for dx in [-14.0, 14.0] {
                    let roll = CGPoint(x: center.x + dx, y: center.y + 6)
                    controls += 1
                    if !decoder.candidates(for: [center, roll, center], lexicon: lexicon).isEmpty { falseSwipes += 1 }
                }
            }
            for (index, message) in messages.enumerated() {
                var before = ""
                for (position, token) in message.split(separator: " ").enumerated() {
                    let word = token.lowercased()
                    defer { before += token + " " }
                    guard word.count > 1 else { continue }
                    for variant in 0..<(vocabulary ? 3 : 4) {
                        let seed = index * 79 + before.count * 43
                        let points = Self.trace(word, keys: keys, seed: seed, variant: variant)
                        let group = variant == 0 ? "centered" : "drift"
                        let frequency = index < 2000 ? "common" : "less frequent"
                        let name = "\(layout) \(group)"
                        score(points, decoder: decoder, word: word, before: before,
                              id: "\(layout)-\(index)-\(position)-\(variant)",
                              groups: vocabulary ? [name, "\(name) \(frequency)"] : [name])
                    }
                }
            }
        }
    }

    private static func trace(_ word: String, keys: [(String, CGRect)], seed: Int, variant: Int) -> [CGPoint] {
        var centers = [CGPoint]()
        for ch in word where ch.isLetter {
            let choices = keys.filter { $0.0 == String(ch) }
            let frame = (variant.isMultiple(of: 2) ? choices.first! : choices.last!).1
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if centers.last != center { centers.append(center) }
        }
        var points = [CGPoint]()
        for (i, center) in centers.enumerated() {
            // Round interior turns and add repeatable independent
            // aim errors. Interpolate in physical space across the gap.
            let phase = Double(seed + variant * 29 + i * 17)
            var p = center
            if variant > 0 {
                p.x += 15 * sin(phase)
                p.y += 14 * cos(phase * 3.7)
                if i > 0 && i + 1 < centers.count {
                    let dx = (centers[i - 1].x + centers[i + 1].x) / 2 - center.x
                    let dy = (centers[i - 1].y + centers[i + 1].y) / 2 - center.y
                    let scale = min(0.25, 19 / max(1, hypot(dx, dy)))
                    p.x += dx * scale
                    p.y += dy * scale
                }
            }
            if let last = points.last {
                let count = max(1, Int(ceil(hypot(p.x - last.x, p.y - last.y) / 14)))
                for j in 1..<count {
                    let t = Double(j) / Double(count)
                    points.append(CGPoint(x: last.x + t * (p.x - last.x), y: last.y + t * (p.y - last.y)))
                }
            }
            points.append(p)
        }
        return points
    }

    static func main() throws {
        var args = Array(CommandLine.arguments.dropFirst())
        var run = SwipeBenchmark(verbose: args.contains("--verbose"), useContext: !args.contains("--no-context"))
        let vocabulary = args.contains("--vocabulary")
        args.removeAll { ["--verbose", "--no-context", "--vocabulary"].contains($0) }
        guard args.count <= (vocabulary ? 0 : 1), args.first?.hasPrefix("-") != true else {
            print("Usage: Scripts/benchmark-swipes.sh [--revision REV] [--no-context] [--verbose] [--vocabulary | FILE.jsonl]")
            exit(2)
        }
        #if HAS_SWIPE_MODEL
        guard run.lexicon.swipeModel != nil else {
            print("Could not load SwipeModel.bin")
            exit(2)
        }
        #endif
        guard run.model.isLoaded, run.lexicon.predictor != nil, !run.words.isEmpty else {
            print("Missing vocabulary or language models")
            exit(2)
        }
        print(run.useContext ? "Using left context" : "No context")
        if let path = args.first { try run.replay(path) } else { try run.synthetic(vocabulary: vocabulary) }
        guard !run.times.isEmpty else {
            print("No swipe examples")
            exit(2)
        }
        for key in run.scores.keys.sorted() { print("\(key): \(run.scores[key]!.summary)") }
        if run.controls > 0 { print("Controls returning words: \(run.falseSwipes)/\(run.controls)") }
        if run.skipped > 0 { print("Unsupported tokens: \(run.skipped)") }
        run.times.sort()
        let n = run.times.count
        print("Decoder µs: median \(run.times[n / 2] / 1000), p95 \(run.times[n * 95 / 100] / 1000)")
    }
}
