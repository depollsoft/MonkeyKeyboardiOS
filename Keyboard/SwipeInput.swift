import UIKit

extension UITouch {
    /// Coalescing is optional. Always include the delivered position, even if the
    /// event has no samples or its last sample predates this move or lift. Samples before
    /// `start` or from `end` on belong to other fingers that UIKit reported through this touch.
    func keyboardSamples(in event: UIEvent?, since start: TimeInterval = -.infinity,
                         before end: TimeInterval = .infinity) -> [UITouch] {
        var samples = event?.coalescedTouches(for: self) ?? []
        if samples.last.map({ $0.timestamp < timestamp }) ?? true { samples.append(self) }
        return samples.filter { $0.timestamp >= start && $0.timestamp < end }
    }
}

/// When and where a touch last reported. UIKit can miss a lift. It then keeps the old touch
/// down and reports the next finger as that touch's moves, still sent to the key the old
/// finger pressed, so every later tap looks like a swipe from that key.
struct TouchActivity {
    /// A swipe silent for this long is abandoned once another finger lands.
    static let abandonedSwipeAge: TimeInterval = 1.5
    /// A moving finger reports every 8 to 17 ms. UIKit keeps those samples and their times even
    /// when the main thread stalls, so a longer gap means the finger rested or lifted.
    private static let restGap: TimeInterval = 0.05

    private(set) var point: CGPoint
    private(set) var time: TimeInterval
    private var speed: CGFloat = 0

    @MainActor
    init(_ touch: UITouch, in view: UIView?) {
        point = touch.location(in: view)
        time = touch.timestamp
    }

    /// A new finger's first sample, and when and where the finger before it last reported.
    struct Landing {
        let sample: UITouch
        let lastReport: TimeInterval
        let lastPoint: CGPoint
    }

    /// Records a move or lift. Stops where a different finger lands and returns that landing.
    /// Call it again for the rest of the event.
    @MainActor
    mutating func follow(_ touch: UITouch, event: UIEvent?, in view: UIView?, keyPitch: CGFloat) -> Landing? {
        // Near a screen edge iOS holds a new touch back while it checks for a system gesture. It then
        // delivers the landing event again as a move or lift, without the samples in between.
        let skipsSamples = event.map { $0.timestamp < touch.timestamp } ?? false
        for sample in touch.keyboardSamples(in: event, since: time) {
            var next = TouchActivity(sample, in: view)
            let gap = next.time - time
            guard gap > 0 else { continue }
            let distance = hypot(next.point.x - point.x, next.point.y - point.y)
            next.speed = distance / gap
            // A resting finger speeds up through nearby points. It can't reach another key in one
            // step. Two thumbs can swap within the gap, and the old finger can shift just before it
            // lifts, so also catch a longer leap from near standstill.
            let leapt = gap >= Self.restGap
                ? distance >= max(40, keyPitch * 0.9)
                : distance >= max(64, keyPitch * 1.6) && speed < next.speed / 4
            if leapt, !skipsSamples {
                let landing = Landing(sample: sample, lastReport: time, lastPoint: point)
                next.speed = 0
                self = next
                return landing
            }
            self = next
        }
        return nil
    }

    /// The touch can hold a newer time than the last move handled here, because UIKit may
    /// deliver another finger's landing before this one's move in the same event.
    @MainActor
    func isAbandoned(_ touch: UITouch, at now: TimeInterval) -> Bool {
        now - max(time, touch.timestamp) >= Self.abandonedSwipeAge
    }
}

/// A correction the next Delete can take back while the cursor stays right after it.
struct WordCorrection {
    let original: String
    let replacement: String
    let context: String
    let following: String
}

/// A swipe inserts one word. Alternatives and whole-word delete are valid only
/// while that insertion is still immediately before the unchanged cursor.
struct SwipeInsertion {
    let choices: [String]
    private let leading: String
    private var prior: String
    private let following: String
    private(set) var index = 0
    /// What Delete removes. The space before the word stays, as it does on the system keyboard.
    var word: String { choices[index] }
    var text: String { leading + word }
    var addsSpace: Bool { !leading.isEmpty }
    /// The word went in right before another one. The cursor stays between the word and this space.
    let addsSpaceAfter: Bool
    /// Once the word is deleted, another Delete can still take back a correction the swipe made.
    var correction: WordCorrection?
    /// How the word before this one reads with each choice, if a choice can settle it: "I'd go" but "id to".
    var precedings = [Preceding]()

    struct Preceding {
        let text: String
        let prior: String
        let correction: WordCorrection?
    }

    static func needsSpace(after text: String?, in language: KeyboardLanguage = .english) -> Bool {
        guard let text, let last = text.last else { return false }
        if last.isLetter || last.isNumber || ".,?!;:…)]}&”،؛؟".contains(last) { return true }
        // A quote mark closes when it follows a word and opens after a space. Outside English an
        // apostrophe joins what follows, as in "l'homme" or "İstanbul'da". Italian "po'" is a whole word.
        if language == .italian, let word = text.split(whereSeparator: { !$0.isLetter && !"'’".contains($0) }).last,
           text.hasSuffix(word), ["po'", "po’"].contains(word.lowercased()) { return true }
        let quotes = language == .english ? "\"'’“»" : "\"“»"
        guard quotes.contains(last), let previous = text.dropLast().last else { return false }
        return !previous.isWhitespace && !"([{".contains(previous)
    }

    /// `addsSpace` says whether a space goes before the word. Without it, `before` decides.
    init?(words: [String], before: String?, after: String?, shift: TypingState.Shift, selected: Bool,
          joinsWords: Bool = false, addsSpace: Bool? = nil, language: KeyboardLanguage = .english) {
        guard !words.isEmpty else { return nil }
        let previous = before ?? ""
        leading = !selected && !joinsWords && addsSpace ?? Self.needsSpace(after: previous, in: language) ? " " : ""
        addsSpaceAfter = !selected && !joinsWords && after?.first.map { $0.isLetter || $0.isNumber } == true
        prior = String(previous.suffix(20))
        following = String(((addsSpaceAfter ? " " : "") + (after ?? "")).prefix(20))
        choices = words.map { word in
            guard language.hasCase else { return word }
            switch shift {
            case .locked:
                return language.uppercased(word)
            case .once:
                return word.dropFirst().contains(where: \.isUppercase) ? word : language.capitalizedFirst(word)
            case .off:
                return word
            }
        }
    }

    func matches(before: String?, after: String?, selected: Bool) -> Bool {
        guard let before, !selected else { return false }
        return before.hasSuffix(prior + text) && (after ?? "").prefix(20) == following
    }

    /// Switches to another choice and returns the edit that puts it in the text.
    @discardableResult
    mutating func select(_ position: Int) -> (deletions: Int, text: String) {
        let old = (text: text, word: word, index: index)
        index = position
        guard precedings.count == choices.count, precedings[position].text != precedings[old.index].text else {
            return (old.word.count, word)
        }
        let preceding = precedings[position]
        prior = preceding.prior
        correction = preceding.correction
        return (precedings[old.index].text.count + old.text.count, preceding.text + text)
    }
}

/// Remembers when each point of a stroke arrived so the trail can fade by age.
struct SwipeTrailStroke {
    private(set) var samples = [(point: CGPoint, time: TimeInterval)]()

    /// Takes the whole stroke so far. Keys thin a long stroke by dropping every other point, so
    /// known samples are thinned the same way until they line up. Later points are new.
    mutating func update(_ points: [CGPoint], at now: TimeInterval) {
        while !isPrefix(of: points) {
            guard samples.count > 1 else {
                samples.removeAll()
                break
            }
            samples = stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
        }
        samples += points[samples.count...].map { ($0, now) }
    }

    private func isPrefix(of points: [CGPoint]) -> Bool {
        samples.count <= points.count && zip(samples, points).allSatisfy { $0.point == $1 }
    }

    /// One smoothed curve through the whole stroke. Every fading layer trims this same curve,
    /// so they stay on one line through corners.
    var curve: [CurveSegment] {
        guard let first = samples.first, let last = samples.last else { return [] }
        var segments = [CurveSegment]()
        var start = first
        for (sample, next) in zip(samples, samples.dropFirst()) {
            let end = (point: sample.point.mixed(with: next.point, 0.5), time: (sample.time + next.time) / 2)
            segments.append(CurveSegment(start: start.point, control: sample.point, end: end.point,
                                         startTime: start.time, endTime: end.time))
            start = end
        }
        segments.append(CurveSegment(start: start.point, control: start.point, end: last.point,
                                     startTime: start.time, endTime: last.time))
        return segments
    }

    struct CurveSegment {
        var start: CGPoint
        var control: CGPoint
        let end: CGPoint
        var startTime: TimeInterval
        let endTime: TimeInterval

        /// Cuts off the part before the cutoff without changing the shape of the rest.
        func trimmed(before cutoff: TimeInterval) -> CurveSegment {
            guard startTime < cutoff, cutoff < endTime else { return self }
            let progress = (cutoff - startTime) / (endTime - startTime)
            var rest = self
            rest.control = control.mixed(with: end, progress)
            rest.start = start.mixed(with: control, progress).mixed(with: rest.control, progress)
            rest.startTime = cutoff
            return rest
        }
    }

    /// The part of the curve newer than the cutoff.
    static func path(of curve: [CurveSegment], after cutoff: TimeInterval) -> CGPath? {
        guard let index = curve.firstIndex(where: { $0.endTime > cutoff }) else { return nil }
        let first = curve[index].trimmed(before: cutoff)
        let path = CGMutablePath()
        path.move(to: first.start)
        path.addQuadCurve(to: first.end, control: first.control)
        for segment in curve[(index + 1)...] {
            path.addQuadCurve(to: segment.end, control: segment.control)
        }
        return path
    }
}

private extension CGPoint {
    func mixed(with other: CGPoint, _ amount: CGFloat) -> CGPoint {
        CGPoint(x: x + (other.x - x) * amount, y: y + (other.y - y) * amount)
    }
}

/// Draws the active swipe, fading each stretch out soon after the finger passes.
/// With Reduce Motion the whole path stays until the lift. Points are kept only
/// for the gesture's lifetime.
@MainActor
final class SwipeTrail {
    /// How long a point takes to fade away.
    static let lifetime: TimeInterval = 0.6

    /// Stacked strokes that all end at the finger but reach back different distances.
    /// Their opacities add up to the full color at the finger, so the fade has no seams
    /// and a path crossing itself does not darken.
    @MainActor
    private final class FadingLine {
        private static let steps = 12
        let container = CALayer()
        private let layers = (0..<steps).map { _ in CAShapeLayer() }

        init(width: CGFloat, zPosition: CGFloat) {
            container.zPosition = zPosition
            for layer in layers {
                layer.fillColor = nil
                layer.lineWidth = width
                layer.lineCap = .round
                layer.lineJoin = .round
                container.addSublayer(layer)
            }
        }

        func setColor(_ color: CGColor?) {
            var below: CGFloat = 0
            for (index, layer) in layers.enumerated() {
                guard let color else { layer.strokeColor = nil; continue }
                let total = color.alpha * CGFloat(index + 1) / CGFloat(layers.count)
                layer.strokeColor = color.copy(alpha: 1 - (1 - total) / (1 - below))
                below = total
            }
        }

        func setPaths(_ paths: [CGPath?]) {
            for (layer, path) in zip(layers, paths) { layer.path = path }
        }

        func clearPaths() {
            layers.forEach { $0.path = nil }
        }

        static func paths(for stroke: SwipeTrailStroke, at now: TimeInterval, lifetime: TimeInterval) -> [CGPath?] {
            let curve = stroke.curve
            return (0..<steps).map { step in
                let age = lifetime * Double(steps - step) / Double(steps)
                return SwipeTrailStroke.path(of: curve, after: now - age)
            }
        }
    }

    /// CADisplayLink retains its target, so it gets this instead of the trail.
    @MainActor
    private final class Ticker: NSObject {
        weak var trail: SwipeTrail?

        @objc func tick(_ link: CADisplayLink) {
            guard let trail else { return link.invalidate() }
            trail.render(at: CACurrentMediaTime())
        }
    }

    private static let defaultStrokeColor = UIColor(red: 0.02, green: 0.63, blue: 0.57, alpha: 0.78)
    private let outline = FadingLine(width: 9, zPosition: 2.9)
    private let line = FadingLine(width: 6, zPosition: 3)
    private var strokes = [ObjectIdentifier: SwipeTrailStroke]()
    private var current: ObjectIdentifier?
    private var displayLink: CADisplayLink?

    init() {
        outline.container.isHidden = true
        line.container.name = "swipeTrail"
        line.setColor(Self.defaultStrokeColor.cgColor)
    }

    func applyAppearance(_ appearance: KeyboardAppearance) {
        line.setColor((appearance.palette?.swipeTrail ?? Self.defaultStrokeColor).cgColor)
        let outlineColor = appearance.palette?.swipeTrailOutline
        outline.setColor(outlineColor?.cgColor)
        outline.container.isHidden = outlineColor == nil
        if outlineColor == nil { outline.clearPaths() }
    }

    func draw(_ points: [CGPoint], for source: ObjectIdentifier, over view: UIView,
              at now: TimeInterval = CACurrentMediaTime()) {
        guard !points.isEmpty else { return }
        strokes[source, default: SwipeTrailStroke()].update(points, at: now)
        current = source
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for container in [outline.container, line.container] {
            if container.superlayer == nil { view.layer.addSublayer(container) }
            container.removeAllAnimations()
            container.opacity = 1
        }
        CATransaction.commit()
        if render(at: now), displayLink == nil, !UIAccessibility.isReduceMotionEnabled {
            let ticker = Ticker()
            ticker.trail = self
            let link = CADisplayLink(target: ticker, selector: #selector(Ticker.tick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    /// Forgets strokes that ended while another finger is still swiping.
    func keepOnly(_ sources: some Collection<ObjectIdentifier>) {
        strokes = strokes.filter { sources.contains($0.key) }
    }

    /// Returns false, and stops ticking, once a resting finger's trail has faded away.
    @discardableResult
    func render(at now: TimeInterval) -> Bool {
        guard let current, let stroke = strokes[current] else {
            stopTicking()
            return false
        }
        let lifetime = UIAccessibility.isReduceMotionEnabled ? .infinity : Self.lifetime
        let paths = FadingLine.paths(for: stroke, at: now, lifetime: lifetime)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !outline.container.isHidden { outline.setPaths(paths) }
        line.setPaths(paths)
        CATransaction.commit()
        let visible = paths.contains { $0 != nil }
        if !visible { stopTicking() }
        return visible
    }

    private func stopTicking() {
        displayLink?.invalidate()
        displayLink = nil
    }

    func clear(animated: Bool) {
        stopTicking()
        strokes.removeAll()
        current = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for fading in [outline, line] {
            fading.container.opacity = 0
            if animated && !UIAccessibility.isReduceMotionEnabled {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = 0.18
                fading.container.add(fade, forKey: "fade")
            } else {
                fading.container.removeAllAnimations()
                fading.clearPaths()
            }
        }
        CATransaction.commit()
    }
}
