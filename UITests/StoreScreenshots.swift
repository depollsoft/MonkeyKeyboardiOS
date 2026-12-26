import XCTest

/// Captures the raw images for the App Store screenshots. `Scripts/store-screenshots.sh` runs this
/// and then frames and annotates the results. It is skipped in ordinary test runs.
///
/// Every scene drives the real practice keyboard and checks the text it produces, so a caption
/// can't promise something the keyboard didn't do. Each image is saved with the positions of the
/// keys on screen, which is what the annotations point at. The script sets light or dark mode.
@MainActor
final class StoreScreenshots: XCTestCase {
    private struct Scene {
        var arguments = [String]()
        var environment = [String: String]()
        /// The message already in the field.
        var draft = ""
        let run: (StoreScreenshots) throws -> Void
    }

    private var app = XCUIApplication()
    private var draft = ""
    private var output = URL(fileURLWithPath: "/")
    private var editor: XCUIElement { app.textViews["sample"] }

    func testCapture() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["MB_SCREENSHOT_DIR"], !folder.isEmpty else {
            throw XCTSkip("Run Scripts/store-screenshots.sh to capture App Store screenshots.")
        }
        continueAfterFailure = false
        // An iPad's split keyboard fills the frame when it is held sideways.
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        output = URL(fileURLWithPath: folder)
        for name in (environment["MB_SCREENSHOT_SCENES"] ?? "").split(separator: ",").map(String.init) {
            let scene = try XCTUnwrap(scene(named: name), "Unknown scene \(name)")
            try XCTContext.runActivity(named: name) { _ in
                // An iPad has room for a longer message.
                let pad = UIDevice.current.userInterfaceIdiom == .pad
                draft = scene.draft.isEmpty ? "" : pad ? "Hi both,\n\n\(scene.draft)\n\n" : "\(scene.draft) "
                try launch(scene, text: draft)
                try scene.run(self)
                app.terminate()
            }
        }
    }

    /// Both capture paths use the same private practice editor and key-frame probe.
    private func launch(_ scene: Scene, text: String) throws {
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "YES", "-resetUITestState", "YES", "-uiTestPrivateClipboard"]
            + scene.arguments
        if UIDevice.current.userInterfaceIdiom == .pad {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        app.launchEnvironment = scene.environment.merging(["MONKEY_UI_TEST_TEXT": text]) { $1 }
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        findDisplay()
        try waitForKeys()
    }

    // MARK: Display

    /// The unfolded iPhone Duo shows the app on a second screen, held sideways.
    private var display = XCUIScreen.main
    /// Touches use the screen's own coordinates, which stay upright when the app is sideways.
    private var onScreen = CGAffineTransform.identity

    private func findDisplay() {
        let window = app.windows.firstMatch.frame.size
        display = XCUIScreen.screens.first { abs($0.screenshot().image.size.width - window.width) < 2 } ?? .main
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let zero = corner.screenPoint
        let right = corner.withOffset(CGVector(dx: 100, dy: 0)).screenPoint
        let down = corner.withOffset(CGVector(dx: 0, dy: 100)).screenPoint
        onScreen = CGAffineTransform(
            a: (right.x - zero.x) / 100, b: (right.y - zero.y) / 100,
            c: (down.x - zero.x) / 100, d: (down.y - zero.y) / 100, tx: zero.x, ty: zero.y
        )
    }

    // MARK: Scenes

    private let spoken = "um , can we meet on Friday , I mean , Thursday at 4 ?"

    private func scene(named name: String) -> Scene? {
        if name.hasPrefix("theme.") {
            // For example "theme.dark.iterm2-nord".
            let parts = name.split(separator: ".", maxSplits: 2).map(String.init)
            let slot = parts[1]
            return Scene(arguments: ["-\(slot)ColorTheme", parts[2]]) { test in
                try test.type("pick a color")
                try test.expectText("Pick a color")
                try test.save(name)
            }
        }
        switch name {
        case "symbols":
            return Scene(draft: "The banana stand is open.") { test in
                try test.type("6 bananas for ")
                try test.touch([test.key("d")], hold: 1.6) {}
                try test.type("3")
                try test.expectText(test.draft + "6 bananas for $3")
                try test.touch([test.key("m")], hold: 5) {
                    try test.save(name, touches: [test.key("m")])
                }
                try test.expectText(test.draft + "6 bananas for $3?")
            }
        case "swipe":
            return Scene(draft: "It's freezing out here and I'm ten minutes early.") { test in
                try test.type("lets get ")
                try test.expectText(test.draft + "Let's get ")
                let path = curve(through: try "cofe".map { try test.key(String($0)) })
                try test.touch(path, hold: 5) {
                    try test.save(name, touches: path)
                }
                try test.expectText(test.draft + "Let's get coffee")
                try test.save("\(name).after")
            }
        case "autocorrect":
            return Scene(draft: "I ordered 600 bananas instead of 6.") { test in
                try test.type("i made a misatkee")
                try test.expectText(test.draft + "I made a misatkee")
                XCTAssertTrue(test.app.buttons["Insert mistake"].waitForExistence(timeout: 5))
                try test.save(name)
                try test.type(" ")
                try test.expectText(test.draft + "I made a mistake ")
                try test.save("\(name).after")
            }
        case "dictation":
            // The simulator has no microphone, so the app's test hook supplies the words that
            // speech recognition would. The keyboard's own cleanup turns them into the result.
            return Scene(environment: ["MONKEY_DICTATION_TEST_TRANSCRIPT": spoken]) { test in
                try test.type("hi coach. ")
                try test.expectText("Hi coach. ")
                test.app.keys["key.dictate"].firstMatch.tap()
                XCTAssertTrue(test.app.otherElements["dictation.panel"].waitForExistence(timeout: 5))
                test.settle()
                try test.save(name)
                test.app.buttons["dictation.action"].tap()
                try test.expectText("Hi coach. Can we meet on Thursday at 4?", timeout: 20)
                try test.save("\(name).after")
            }
        case "privacy":
            return Scene(draft: "Don't tell Grandma I bought the banana bread.") { test in
                try test.type("our secret")
                try test.expectText(test.draft + "Our secret")
                try test.save(name)
            }
        case "onehanded":
            return Scene(arguments: ["-oneHandedMode", "Right"], draft: "One hand for the bananas, one for the phone.") { test in
                try test.type("home soon")
                try test.expectText(test.draft + "Home soon")
                try test.save(name)
            }
        case "clipboard":
            let clips = ["Order number 20418", "Gate code 4471", "Banana stand at 7", "See you there"]
            return Scene { test in
                try test.openClipboard()
                test.app.switches["Save copied text"].tap()
                test.app.buttons["Back to keyboard"].tap()
                for clip in clips {
                    try test.type(clip.lowercased())
                    try test.expectText(clip)
                    test.app.buttons["Copy"].tap()
                    test.app.buttons["Clear"].tap()
                    try test.openClipboard()
                    XCTAssertTrue(test.app.cells["clipboard.item.0"].waitForExistence(timeout: 5))
                    test.app.buttons["Back to keyboard"].tap()
                }
                try test.type("here is everything for tonight. ")
                try test.openClipboard()
                XCTAssertTrue(test.app.cells["clipboard.item.3"].waitForExistence(timeout: 5))
                // These images are public, so nothing but the sample clips may show.
                XCTAssertFalse(test.app.cells["clipboard.item.4"].exists)
                for (index, clip) in clips.reversed().enumerated() {
                    let cell = test.app.cells["clipboard.item.\(index)"]
                    XCTAssertTrue(cell.label.contains(clip) || cell.staticTexts[clip].exists, cell.debugDescription)
                }
                try test.save(name)
            }
        case "unfolded", "folded":
            return Scene(draft: "Meet me at the banana stand.") { test in
                try test.type("almost there")
                try test.expectText(test.draft + "Almost there")
                try test.save(name)
            }
        default:
            return nil
        }
    }

    private func openClipboard() throws {
        try waitForKeys()
        try touch([key("pasteText")], hold: 0.8) {}
        XCTAssertTrue(app.switches["Save copied text"].waitForExistence(timeout: 5))
        settle()
    }

    // MARK: Keys

    private var frames = [String: CGRect]()

    /// Reads the key positions the app reports, once its language models have loaded.
    private func waitForKeys() throws {
        let deadline = Date().addingTimeInterval(20)
        while !readKeys() {
            if Date() > deadline { return XCTFail("The keyboard never reported its keys") }
            settle(0.1)
        }
    }

    private func readKeys() -> Bool {
        let probe = app.otherElements["uiTest.keyFrames"]
        let lines = ((probe.value as? String) ?? "").split(separator: "\n").map { $0.split(separator: "\t") }
        guard lines.contains(where: { $0 == ["lexicon", "1"] }), lines.count > 20 else { return false }
        frames = [:]
        for line in lines where line.count == 2 {
            let numbers = line[1].split(separator: ",").compactMap { Double($0) }
            guard numbers.count == 4 else { continue }
            let rect = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            let id = String(line[0])
            // The split keyboard has two of G, V and the space bar. Keep the left one plain.
            if let first = frames[id], first.minX != rect.minX {
                frames[id] = first.minX < rect.minX ? first : rect
                frames["\(id).right"] = first.minX < rect.minX ? rect : first
            } else {
                frames[id] = rect
            }
        }
        return true
    }

    private func key(_ id: String) throws -> CGPoint {
        let name = id == "pasteText" || id.hasPrefix("key.") ? id : "key.\(id)"
        let rect = try XCTUnwrap(frames[name], "No key \(name) on screen")
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func type(_ text: String) throws {
        let taps = try text.map { try [key($0 == " " ? "space" : String($0))] }
        let finished = try TouchSynthesizer.start(
            taps.map { $0.map { $0.applying(onScreen) } }, spacing: 0.15, hold: 0.05, on: display
        )
        wait(for: [finished], timeout: Double(taps.count) * 0.15 + 15)
        settle(0.3)
    }

    /// Drags through `points`, holds still at the end, and runs `during` while the finger is down.
    private func touch(_ points: [CGPoint], hold: TimeInterval, during: () throws -> Void) throws {
        let finished = try TouchSynthesizer.start(
            [points.map { $0.applying(onScreen) }], spacing: 0, hold: hold, on: display
        )
        settle(points.count > 1 ? TouchSynthesizer.duration(of: points) + 0.6 : 1.2)
        try during()
        wait(for: [finished], timeout: hold + 10)
        settle(0.3)
    }

    private func expectText(_ text: String, timeout: TimeInterval = 5) throws {
        let matched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: editor)
        if XCTWaiter.wait(for: [matched], timeout: timeout) != .completed {
            XCTAssertEqual(editor.value as? String, text)
        }
    }

    private func settle(_ seconds: TimeInterval = 0.6) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: Saving

    private func save(_ name: String, touches: [CGPoint] = []) throws {
        let image = display.screenshot()
        // Reading the probe can wait for the app to be idle, which a held finger prevents.
        if touches.isEmpty { _ = readKeys() }
        var elements = frames
        if touches.isEmpty {
            for id in ["dictation.transcript", "dictation.action", "dictation.mode", "dictation.panel", "key.dictate"] {
                let element = app.descendants(matching: .any)[id].firstMatch
                if element.exists { elements[id] = element.frame }
            }
            for index in 0..<4 where app.cells["clipboard.item.\(index)"].exists {
                elements["clipboard.item.\(index)"] = app.cells["clipboard.item.\(index)"].frame
            }
        }
        elements["editor"] = elements["editor"] ?? editorFrame
        let marks = Marks(
            scale: image.image.scale,
            elements: elements.mapValues { [$0.minX, $0.minY, $0.width, $0.height] },
            touches: touches.map { [$0.x, $0.y] }
        )
        // The unfolded Duo and a turned iPad store their pixels sideways. Save them upright.
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.image.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: image.image.size, format: format).pngData { _ in
            image.image.draw(at: .zero)
        }
        try upright.write(to: output.appendingPathComponent("\(name).png"))
        try JSONEncoder().encode(marks).write(to: output.appendingPathComponent("\(name).json"))
    }

    private lazy var editorFrame: CGRect = editor.frame

    private struct Marks: Encodable {
        let scale: CGFloat
        let elements: [String: [CGFloat]]
        let touches: [[CGFloat]]
    }
}

/// A smooth path through the points, rounding corners the way a finger does.
private func curve(through points: [CGPoint]) -> [CGPoint] {
    guard points.count > 2 else { return points }
    // Leave each point heading from the one before toward the one after. The shorter neighbor
    // limits how far that pulls the path, so a long stroke can't bulge over other keys.
    let tangents = points.indices.map { index -> CGVector in
        guard index > 0, index < points.count - 1 else { return .zero }
        let before = points[index - 1], point = points[index], after = points[index + 1]
        let heading = CGVector(dx: after.x - before.x, dy: after.y - before.y)
        let reach = min(
            80, hypot(point.x - before.x, point.y - before.y), hypot(after.x - point.x, after.y - point.y)
        )
        let scale = reach / max(1, hypot(heading.dx, heading.dy))
        return CGVector(dx: heading.dx * scale, dy: heading.dy * scale)
    }
    var result = [points[0]]
    for index in 0..<(points.count - 1) {
        let start = points[index], end = points[index + 1], out = tangents[index], into = tangents[index + 1]
        let steps = max(4, Int(hypot(end.x - start.x, end.y - start.y) / 7))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let toEnd = t * t * (3 - 2 * t), leaving = t * (1 - t) * (1 - t), arriving = t * t * (t - 1)
            result.append(CGPoint(
                x: start.x + (end.x - start.x) * toEnd + out.dx * leaving + into.dx * arriving,
                y: start.y + (end.y - start.y) * toEnd + out.dy * leaving + into.dy * arriving
            ))
        }
    }
    return result
}

/// Sends touches with several points, or without waiting for them to finish.
///
/// XCTest's public gestures only drag in a straight line and block until the finger lifts. These
/// are the private classes underneath them, looked up by name so nothing else links to them.
@MainActor
private enum TouchSynthesizer {
    /// Points per second, about the pace of an unhurried swipe.
    private static let speed: CGFloat = 520

    static func duration(of points: [CGPoint]) -> TimeInterval {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) / speed }
    }

    static func start(
        _ strokes: [[CGPoint]], spacing: TimeInterval, hold: TimeInterval, on display: XCUIScreen
    ) throws -> XCTestExpectation {
        let screen = display.value(forKey: "displayID") as? Int ?? 1
        let record = try make(
            "XCSynthesizedEventRecord", "initWithName:displayID:"
        ) { object, selector, imp in
            typealias Function = @convention(c) (AnyObject, Selector, NSString, Int64) -> Unmanaged<AnyObject>
            return unsafeBitCast(imp, to: Function.self)(object, selector, "Store screenshot", Int64(screen))
        }
        for (index, points) in strokes.enumerated() {
            var time = Double(index) * spacing
            let path = try make("XCPointerEventPath", "initForTouchAtPoint:offset:") { object, selector, imp in
                typealias Function = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
                return unsafeBitCast(imp, to: Function.self)(object, selector, points[0], time)
            }
            for (from, to) in zip(points, points.dropFirst()) {
                time += hypot(to.x - from.x, to.y - from.y) / speed
                try call(path, "moveToPoint:atOffset:") { selector, imp in
                    typealias Function = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
                    unsafeBitCast(imp, to: Function.self)(path, selector, to, time)
                }
            }
            try call(path, "liftUpAtOffset:") { selector, imp in
                typealias Function = @convention(c) (AnyObject, Selector, Double) -> Void
                unsafeBitCast(imp, to: Function.self)(path, selector, time + hold)
            }
            _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        }
        let finished = XCTestExpectation(description: "Touches finished")
        let synthesizer = try XCTUnwrap(XCUIDevice.shared.perform(NSSelectorFromString("eventSynthesizer"))?.takeUnretainedValue())
        let completion: @convention(block) (Bool, NSError?) -> Void = { success, error in
            XCTAssertTrue(success, error?.localizedDescription ?? "Couldn't send touches")
            finished.fulfill()
        }
        try call(synthesizer, "synthesizeEvent:completion:") { selector, imp in
            typealias Function = @convention(c) (AnyObject, Selector, AnyObject, Any) -> Void
            unsafeBitCast(imp, to: Function.self)(synthesizer, selector, record, completion)
        }
        return finished
    }

    private static func make(
        _ className: String, _ initializer: String,
        _ body: (AnyObject, Selector, IMP) -> Unmanaged<AnyObject>
    ) throws -> NSObject {
        let type = try XCTUnwrap(NSClassFromString(className) as? NSObject.Type, "\(className) is missing in this Xcode")
        let selector = NSSelectorFromString(initializer)
        let method = try XCTUnwrap(class_getInstanceMethod(type, selector), "\(className) lacks \(initializer)")
        let object = try XCTUnwrap((type as AnyObject).perform(NSSelectorFromString("alloc")))
        return try XCTUnwrap(body(object.takeUnretainedValue(), selector, method_getImplementation(method)).takeUnretainedValue() as? NSObject)
    }

    private static func call(_ object: AnyObject, _ name: String, _ body: (Selector, IMP) -> Void) throws {
        let selector = NSSelectorFromString(name)
        let method = try XCTUnwrap(class_getInstanceMethod(type(of: object), selector), "Missing \(name) in this Xcode")
        body(selector, method_getImplementation(method))
    }
}

// MARK: - App Preview recordings

extension StoreScreenshots {
    /// The Mac records only while this test is between the ready and done markers.
    /// The app stays in the foreground until simctl has closed each movie.
    func testPreview() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["MB_PREVIEW_DIR"], let scenes = env["MB_PREVIEW_SCENES"] else {
            throw XCTSkip("Run Scripts/store-previews.sh to record App Store previews.")
        }
        continueAfterFailure = false
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let directory = URL(fileURLWithPath: folder)
        for name in scenes.split(separator: ",").map(String.init) {
            let scene = try XCTUnwrap(previewScene(name, pad: pad), "Unknown preview scene \(name)")
            try launch(scene, text: scene.draft)
            settle()
            func signal(_ marker: String, waitFor reply: String) throws {
                try Data().write(to: directory.appendingPathComponent("\(name).\(marker)"))
                let deadline = Date().addingTimeInterval(20)
                let path = directory.appendingPathComponent("\(name).\(reply)").path
                while !FileManager.default.fileExists(atPath: path) {
                    if Date() > deadline { return XCTFail("Recorder didn't send \(reply) for \(name)") }
                    settle(0.04)
                }
            }
            try signal("ready", waitFor: "go")
            try scene.run(self)
            settle(0.85)
            try signal("done", waitFor: "stop")
            app.terminate()
        }
    }

    private func previewScene(_ name: String, pad: Bool) -> Scene? {
        switch name {
        case "symbols":
            return Scene(draft: "6 bananas ") { test in
                try test.type("for ")
                try test.touch([test.key("d")], hold: 0.88) {}
                try test.type("3")
                try test.touch([test.key("m")], hold: 0.88) {}
                try test.expectText("6 bananas for $3?")
            }
        case "swipe":
            return Scene(draft: "Let's ") { test in
                try test.type("get ")
                let path = curve(through: try "cofe".map { try test.key(String($0)) })
                try test.touch(path, hold: 0.2) {}
                try test.expectText("Let's get coffee")
            }
        case "correction":
            return Scene(draft: "I made a ") { test in
                try test.type("misatkee")
                try test.expectText("I made a misatkee")
                XCTAssertTrue(test.app.buttons["Insert mistake"].waitForExistence(timeout: 4))
                test.settle(0.5)
                try test.type(" ")
                try test.expectText("I made a mistake ")
                test.settle(0.55)
                try test.touch([test.key("delete")], hold: 0.08) {}
                try test.expectText("I made a misatkee")
            }
        case "layout":
            return Scene { test in
                if pad {
                    try test.pinch(join: true)
                    try test.type("home ")
                    try test.pinch(join: false)
                } else {
                    let path = curve(through: try [test.key("emoji"), test.key("dismiss")])
                    try test.touch(path, hold: 0.02) {}
                    XCTAssertTrue(test.app.buttons["key.oneHanded.expand"].waitForExistence(timeout: 4))
                    try test.waitForKeys()
                    try test.type("home ")
                    test.app.buttons["key.oneHanded.switch"].tap()
                    test.settle(0.4)
                    try test.waitForKeys()
                }
                try test.type("soon")
                try test.expectText("Home soon")
            }
        case "cleanup":
            // As in the screenshot test, supply the transcript. Run the actual Clean and Insert actions.
            return Scene(environment: ["MONKEY_DICTATION_TEST_TRANSCRIPT": spoken], draft: "Hi coach. ") { test in
                test.app.keys["key.dictate"].firstMatch.tap()
                let action = test.app.buttons["dictation.action"]
                XCTAssertTrue(action.waitForExistence(timeout: 5))
                test.settle(1.65)
                action.tap()
                try test.expectText("Hi coach. Can we meet on Thursday at 4?", timeout: 20)
                test.settle(0.5)
            }
        case "day":
            return Scene(arguments: ["-lightColorTheme", "iterm2-iterm2-solarized-light"]) { test in
                try test.type("meet me ")
                try test.expectText("Meet me ")
            }
        case "dusk":
            return Scene(arguments: ["-darkColorTheme", "iterm2-nord"], draft: "Meet me ") { test in
                try test.type("at the ")
                try test.expectText("Meet me at the ")
            }
        case "night":
            return Scene(arguments: ["-darkColorTheme", "iterm2-dracula"], draft: "Meet me at the ") { test in
                try test.type("stand.")
                try test.expectText("Meet me at the stand.")
            }
        default:
            return nil
        }
    }

    private func pinch(join: Bool) throws {
        let center = app.windows.firstMatch.frame.midX
        let y = try key("f").y
        let strokes = [-1.0, 1.0].map { side in
            curve(through: (join ? [230, 100] : [100, 230]).map {
                CGPoint(x: center + CGFloat($0) * side, y: y).applying(onScreen)
            })
        }
        let finished = try TouchSynthesizer.start(strokes, spacing: 0, hold: 0.04, on: display)
        wait(for: [finished], timeout: 5)
        settle(0.55)
        try waitForKeys()
        XCTAssertEqual(frames["key.g.right"] == nil, join)
    }
}
