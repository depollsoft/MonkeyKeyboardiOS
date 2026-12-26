import XCTest
import StoreKitTest

@MainActor
private func waitFor(_ element: XCUIElement, timeout: TimeInterval = 4) -> Bool {
    element.exists || element.waitForExistence(timeout: timeout)
}

@MainActor
private enum SharedAppSession {
    static var app: XCUIApplication?
    static let defaultLaunchArguments = ["-uiTesting", "YES", "-resetUITestState", "YES", "-resetUserDictionary", "YES"]
    static let defaultLaunchEnvironment = [
        "MONKEY_DICTATION_TEST_TRANSCRIPT": "um , can we meet on Friday , I mean , Thursday at 4 ? Replace Thursday with Monday.",
        "MONKEY_DICTATION_TEST_PROMPT_RESPONSE": "Dear Coach,\n\nI'm so sorry I was late to practice today.\n\nBest,\nAlex",
        "MONKEY_DICTATION_TEST_PROMPT_REWRITE_RESPONSE": "Hi Coach,\n\nApologies for arriving late today. I'll be on time next session."
    ]

    static func launchOrReset(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if let existing = app, existing.state == .runningForeground {
            let reset = existing.buttons["uiTest.reset"]
            if reset.isHittable {
                reset.tap()
                let editor = existing.textViews["sample"]
                if (editor.value as? String)?.isEmpty == true {
                    return existing
                }
            }
            existing.terminate()
            _ = existing.wait(for: .notRunning, timeout: 5)
            app = nil
        }
        let fresh = XCUIApplication()
        fresh.launchArguments = defaultLaunchArguments
        fresh.launchEnvironment = defaultLaunchEnvironment
        fresh.launch()
        app = fresh
        let editor = fresh.textViews["sample"]
        XCTAssertTrue(waitFor(editor, timeout: 15), file: file, line: line)
        return fresh
    }
}

@MainActor
private final class KeyboardDriver {
    let app: XCUIApplication
    let editor: XCUIElement
    private var frames = [String: CGRect]()
    // On the unfolded Duo the application still reports portrait coordinates.
    // The main window uses the same display coordinates as the key frame probe.
    private lazy var origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)

    init(app: XCUIApplication) {
        self.app = app
        self.editor = app.textViews["sample"]
    }

    @discardableResult
    func refreshFrames(
        waitForLexicon: Bool = false,
        timeout: TimeInterval = 12,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> [String: CGRect] {
        let probe = app.otherElements["uiTest.keyFrames"]
        let deadline = Date().addingTimeInterval(timeout)
        var parsed = [String: CGRect]()
        var lexiconReady = false
        while true {
            if let raw = probe.value as? String, !raw.isEmpty {
                parsed.removeAll(keepingCapacity: true)
                for item in raw.split(separator: "\n") {
                    let parts = item.split(separator: "\t", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    let key = String(parts[0])
                    if key == "lexicon" {
                        lexiconReady = parts[1] == "1"
                        continue
                    }
                    let nums = parts[1].split(separator: ",").compactMap { Double($0) }
                    if nums.count == 4 {
                        parsed[key] = CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3])
                    }
                }
                if !parsed.isEmpty && (!waitForLexicon || lexiconReady) {
                    frames = parsed
                    return parsed
                }
            }
            if Date() >= deadline {
                XCTFail(
                    "Timed out reading uiTest.keyFrames (lexiconReady=\(lexiconReady), keys=\(parsed.count))",
                    file: file, line: line
                )
                frames = parsed
                return parsed
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func invalidateFrames() {
        frames.removeAll(keepingCapacity: true)
    }

    func frame(for id: String, file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        let fullID = (id.hasPrefix("key.") || id == "pasteText" || id.hasPrefix("completion.")) ? id : "key." + id
        if let cached = frames[fullID] { return cached }
        refreshFrames(file: file, line: line)
        if let found = frames[fullID] { return found }
        let element = fullID == "pasteText" ? app.otherElements[fullID].firstMatch : app.keys[fullID].firstMatch
        XCTAssertTrue(waitFor(element, timeout: 4), "Missing key \(fullID)", file: file, line: line)
        let rect = element.frame
        frames[fullID] = rect
        return rect
    }

    func coordinate(
        for id: String,
        offset: CGVector = CGVector(dx: 0.5, dy: 0.5),
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUICoordinate {
        let rect = frame(for: id, file: file, line: line)
        return origin.withOffset(CGVector(
            dx: rect.minX + rect.width * offset.dx,
            dy: rect.minY + rect.height * offset.dy
        ))
    }

    func tapKey(
        _ id: String,
        offset: CGVector = CGVector(dx: 0.5, dy: 0.5),
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        coordinate(for: id, offset: offset, file: file, line: line).tap()
    }

    // A sheet or keyboard dismissal detaches the input view. Tap the live key
    // after it returns and discard the old coordinates for subsequent gestures.
    func tapAfterReattachment(_ key: String, file: StaticString = #filePath, line: UInt = #line) {
        invalidateFrames()
        let target = app.keys["key.\(key)"].firstMatch
        guard target.wait(for: \.isHittable, toEqual: true, timeout: 8) else {
            XCTFail("Keyboard did not reattach for \(key)", file: file, line: line)
            return
        }
        target.tap()
    }

    func typeKeys(_ keys: [String], file: StaticString = #filePath, line: UInt = #line) {
        for id in keys {
            tapKey(id, file: file, line: line)
        }
    }

    func typeWord(_ word: String, file: StaticString = #filePath, line: UInt = #line) {
        for ch in word {
            tapKey(ch == " " ? "space" : String(ch), file: file, line: line)
        }
    }

    func holdKey(
        _ id: String,
        duration: TimeInterval = 0.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        coordinate(for: id, file: file, line: line).press(forDuration: duration)
    }

    func swipe(
        from: String,
        fromOffset: CGVector = CGVector(dx: 0.5, dy: 0.5),
        to: String,
        toOffset: CGVector = CGVector(dx: 0.5, dy: 0.5),
        holdDuration: TimeInterval = 0.01,
        velocity: XCUIGestureVelocity = .fast,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let start = coordinate(for: from, offset: fromOffset, file: file, line: line)
        let end = coordinate(for: to, offset: toOffset, file: file, line: line)
        start.press(forDuration: holdDuration, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: 0)
    }

    func assertEditor(
        _ expected: String,
        timeout: TimeInterval = 4,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if (editor.value as? String) == expected { return }
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: editor)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        if result != .completed {
            XCTAssertEqual(editor.value as? String, expected, message, file: file, line: line)
        }
    }

    func assertEditorNonEmpty(
        timeout: TimeInterval = 4,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let current = (editor.value as? String) ?? ""
        if !current.isEmpty { return }
        let predicate = NSPredicate(format: "value != '' AND value != nil")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: editor)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        if result != .completed {
            XCTAssertFalse(((editor.value as? String) ?? "").isEmpty, message, file: file, line: line)
        }
    }
}

@MainActor
private extension XCTestCase {
    func makeDriver(waitForLexicon: Bool = false) -> KeyboardDriver {
        let app = SharedAppSession.launchOrReset()
        let driver = KeyboardDriver(app: app)
        driver.refreshFrames(waitForLexicon: waitForLexicon)
        return driver
    }

    func capturePanel(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

@MainActor
final class KeyboardCoreUITests: XCTestCase {
    func testTapsHoldsAndEditing() {
        let kb = makeDriver()
        let app = kb.app

        kb.tapKey("m")
        kb.holdKey("n", duration: 0.5)
        kb.holdKey("m", duration: 0.5)
        kb.holdKey("c", duration: 0.5)
        kb.holdKey("v", duration: 0.5)
        kb.assertEditor("M!?':")
        kb.typeKeys(["delete", "1", ",", ".", "space", "a"])
        kb.assertEditor("M!?'1,. A")
        kb.tapKey("123")
        kb.invalidateFrames()
        kb.tapKey("#+=")
        kb.invalidateFrames()
        kb.tapKey("~")
        kb.tapKey("abc")
        kb.invalidateFrames()
        kb.tapKey("b")
        kb.assertEditor("M!?'1,. A~b")
        app.buttons["Copy"].tap()
        app.buttons["Clear"].tap()
        kb.tapKey("pasteText")
        XCTAssertTrue(waitFor(app.buttons["Clear"], timeout: 4))
        kb.assertEditor("M!?'1,. A~b")
        app.buttons["Clear"].tap()
        kb.holdKey("f", duration: 0.5)
        kb.holdKey("h", duration: 0.5)
        kb.assertEditor("_-")
        // Holding period opens the Gboard-style punctuation picker (default '?').
        kb.holdKey(".", duration: 0.5)
        kb.assertEditor("_-?")
        // Holding period and sliding right selects '!' in the punctuation picker.
        let periodOrigin = kb.coordinate(for: ".", offset: CGVector(dx: 0.5, dy: 0.5))
        let rightCell = kb.coordinate(for: ".", offset: CGVector(dx: 1.35, dy: -0.6))
        periodOrigin.press(forDuration: 0.5, thenDragTo: rightCell, withVelocity: .default, thenHoldForDuration: 0.05)
        kb.assertEditor("_-?!")
        kb.tapKey("delete")
        kb.tapKey("delete")
        XCTAssertTrue(app.buttons["Hide keyboard"].exists)
        kb.holdKey("123", duration: 0.6)
        let typing = app.buttons["Typing"]
        XCTAssertTrue(waitFor(typing, timeout: 4))
        typing.tap()
        XCTAssertTrue(waitFor(app.switches["Swipe typing"], timeout: 3))
        XCTAssertTrue(app.switches["Auto-Correction"].exists)
        app.buttons["Layout"].tap()
        app.buttons["Toolbar"].tap()
        app.buttons["Done"].tap()
        kb.invalidateFrames()
        kb.tapKey("m")
        kb.assertEditor("_-m")
        kb.holdKey("123", duration: 0.6)
        let outerEdges = app.buttons["Outer edges"]
        XCTAssertTrue(waitFor(outerEdges, timeout: 4))
        outerEdges.tap()
        app.buttons["Done"].tap()
    }

    func testEnglishContractionsAndUndo() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeKeys(["l", "e", "t", "s", "space"])
        kb.assertEditor("Let's ")
        kb.typeKeys(["g", "o", ".", "space", "i", "l", "l", "space", "b", "e", "space"])
        kb.assertEditor("Let's go. I'll be ")
        kb.tapKey("delete")
        kb.assertEditor("Let's go. Ill be")
        kb.tapKey("space")
        kb.assertEditor("Let's go. Ill be ")
    }

    func testCompleteAcrossATypoAndKeepARealWord() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeKeys(["s", "e", "e", "space", "y", "o", "u", "space", "t", "o", "m", "r", "o"])
        let tomorrow = kb.app.buttons["Insert tomorrow"]
        XCTAssertTrue(waitFor(tomorrow))
        tomorrow.tap()
        kb.assertEditor("See you tomorrow ")
        kb.typeKeys([".", "space", "d", "i", "d", "space", "y", "o", "u", "space", "n", "o", "w"])
        XCTAssertTrue(waitFor(kb.app.buttons["Insert know"]))
        kb.tapKey("space")
        kb.assertEditor("See you tomorrow. Did you now ")
    }

    func testChooseSwappedPrefixAndKeepAValidSpelling() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeWord("a cup of ocff")
        let coffee = kb.app.buttons["Insert coffee"]
        XCTAssertTrue(waitFor(coffee))
        coffee.tap()
        kb.assertEditor("A cup of coffee ")
        kb.typeKeys([".", "space"])
        kb.typeWord("i have to pay")
        XCTAssertTrue(waitFor(kb.app.buttons["Insert play"]))
        kb.tapKey("space")
        kb.assertEditor("A cup of coffee. I have to pay ")
    }

    func testDroppedFirstLetterAndContextualEnding() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeWord("see you omo")
        let tomorrow = kb.app.buttons["Insert tomorrow"]
        XCTAssertTrue(waitFor(tomorrow))
        tomorrow.tap()
        kb.assertEditor("See you tomorrow ")
        kb.typeKeys([".", "space"])
        kb.typeWord("i was signin ")
        kb.assertEditor("See you tomorrow. I was signing ")
        kb.tapKey("delete")
        kb.assertEditor("See you tomorrow. I was signin")
    }

    func testShortWordAtTheEdgeAndCenterOfAKey() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeWord("i want t")
        kb.tapKey("p", offset: CGVector(dx: 0.06, dy: 0.5))
        kb.tapKey("space")
        kb.assertEditor("I want to ")
        kb.typeWord("go")
        kb.typeKeys([".", "space"])
        kb.typeWord("i want tp ")
        kb.assertEditor("I want to go. I want tp ")
    }

    func testDoubleSlipCorrectionAndUndo() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeWord("i made a misatkee")
        let correction = kb.app.buttons["Insert mistake"]
        XCTAssertTrue(waitFor(correction))
        kb.tapKey("space")
        kb.assertEditor("I made a mistake ")
        kb.tapKey("delete")
        kb.assertEditor("I made a misatkee")
        kb.tapKey("space")
        kb.assertEditor("I made a misatkee ")
    }

    func testNearMissTapsCorrectOnSpace() {
        let kb = makeDriver(waitForLexicon: true)
        kb.typeWord("i know th")
        // Land on the side of U nearest I, but clearly within U.
        kb.tapKey("u", offset: CGVector(dx: 0.8, dy: 0.5))
        kb.tapKey("s")
        XCTAssertTrue(waitFor(kb.app.buttons["Insert this"]))
        kb.tapKey("space")
        kb.assertEditor("I know this ")
        kb.tapKey("delete")
        kb.assertEditor("I know thus")
    }

    func testCompleteThenPunctuate() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app

        kb.typeKeys(["h", "e", "l"])
        let complete = app.buttons["completion.1"]
        XCTAssertTrue(waitFor(complete, timeout: 4))
        XCTAssertEqual(complete.label, "Insert Hello")
        complete.tap()
        kb.assertEditor("Hello ")
        kb.holdKey("n", duration: 0.5)
        kb.assertEditor("Hello!")
    }

    private func switchToSystemKeyboard(in app: XCUIApplication) {
        let inline = app.keys["key.next keyboard"].firstMatch
        let globe = inline.exists ? inline : app.buttons["Use system keyboard"]
        // During rotation the switch can move from the dock to the header.
        XCTAssertTrue(globe.wait(for: \.isHittable, toEqual: true, timeout: 4))
        globe.tap()
    }

    func testPlaygroundSwitchRemainsReachableInLandscape() {
        let kb = makeDriver()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original == .unknown ? .portrait : original }
        device.orientation = .landscapeLeft
        switchToSystemKeyboard(in: kb.app)
        let back = kb.app.buttons["Back to playground"]
        XCTAssertTrue(waitFor(back))
        XCTAssertTrue(kb.app.buttons["openPro"].isHittable)
        back.tap()
        XCTAssertTrue(waitFor(kb.app.keys["key.q"].firstMatch))
    }

    func testPlaygroundGlobePreservesTextAndRestoresPracticeKeyboard() {
        let kb = makeDriver()
        let app = kb.app
        let initial = kb.frame(for: "q")
        kb.tapKey("q")
        switchToSystemKeyboard(in: app)
        let back = app.buttons["Back to playground"]
        XCTAssertTrue(waitFor(back))
        kb.assertEditor("Q")

        // On a simulator with MonkeyBoard selected, exercise the actual remote
        // view. The top of the button is transparent, above the painted icon.
        let emoji = app.buttons["key.emoji"]
        if emoji.waitForExistence(timeout: 3) {
            let start = emoji.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            let end = start.withOffset(CGVector(dx: 90, dy: 0))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            let expand = app.buttons["key.oneHanded.expand"]
            XCTAssertTrue(waitFor(expand))
            expand.tap()
        }
        back.tap()
        kb.invalidateFrames()
        XCTAssertEqual(kb.frame(for: "q").minY, initial.minY, accuracy: 1)
        kb.tapKey("q")
        kb.assertEditor("Qq")
    }

    func testPlaygroundHeightChangesResizeTheLiveKeyboard() {
        let kb = makeDriver()
        let app = kb.app
        let standard = kb.frame(for: "q")
        let bottom = kb.frame(for: "space").maxY

        for height in ["Short", "Tall", "Standard"] {
            app.buttons["Keyboard settings"].tap()
            app.buttons[height].tap()
            app.buttons["Done"].tap()
            kb.invalidateFrames()
            let q = kb.frame(for: "q")
            switch height {
            case "Short": XCTAssertGreaterThan(q.minY, standard.minY + 10)
            case "Tall": XCTAssertLessThan(q.minY, standard.minY - 10)
            default: XCTAssertEqual(q.minY, standard.minY, accuracy: 1)
            }
            XCTAssertEqual(kb.frame(for: "space").maxY, bottom, accuracy: 1)
            kb.tapKey("q")
        }
        kb.assertEditor("Qqq")
    }

    func testSwipeAlternativesAndDelete() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app

        kb.swipe(from: "t", to: "o")
        kb.assertEditor("To")
        let replaceToo = app.buttons["Replace with Too"]
        XCTAssertTrue(waitFor(replaceToo, timeout: 4))
        replaceToo.tap()
        kb.assertEditor("Too")
        kb.swipe(from: "h", to: "i")
        kb.assertEditor("Too hi")
        kb.tapKey("delete")
        kb.assertEditor("Too ")
        kb.tapKey("delete")
        kb.holdKey("n", duration: 0.5)
        kb.assertEditor("Too!")

        // Swiping finishes the word tapped before it.
        app.buttons["Clear"].tap()
        kb.typeKeys(["n", "o", "w", "space", "i"])
        kb.swipe(from: "h", to: "i")
        kb.assertEditor("Now I hi")
    }

    func testSwipeStartingBetweenKeys() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app

        // 1. Gap between two adjacent letter keys (right edge of R -> O = "To").
        kb.swipe(from: "r", fromOffset: CGVector(dx: 0.99, dy: 0.5), to: "o")
        kb.assertEditor("To")

        // 2. Gap between B and Space right after a word (bottom edge of B -> Y = "by").
        kb.swipe(from: "b", fromOffset: CGVector(dx: 0.5, dy: 0.96), to: "y")
        kb.assertEditor("To by")

        // 3. Top edge of Space directly under B -> Y = "by".
        app.buttons["Clear"].tap()
        kb.swipe(from: "b", fromOffset: CGVector(dx: 0.5, dy: 1.05), to: "y")
        kb.assertEditor("By")

        // 4. Breathing gap between Shift and Z -> O = "So" / "Zoo" (must decode a word without toggling Shift).
        app.buttons["Clear"].tap()
        kb.swipe(from: "shift", fromOffset: CGVector(dx: 0.94, dy: 0.5), to: "o")
        kb.assertEditorNonEmpty("Swipe from Shift/Z gap should insert a word")

        // 5. Gap below M (top edge of period) -> Y = "My".
        app.buttons["Clear"].tap()
        kb.swipe(from: "m", fromOffset: CGVector(dx: 0.5, dy: 1.05), to: "y")
        kb.assertEditor("My")

        // 6. Breathing gap between M and Delete -> Y = "my" without deleting existing text.
        kb.swipe(from: "delete", fromOffset: CGVector(dx: 0.06, dy: 0.5), to: "y")
        kb.assertEditor("My my")

        // 7. Tapping the Delete breathing gap still deletes (deferred backspace preserves tap forgiveness).
        kb.tapKey("delete", offset: CGVector(dx: 0.06, dy: 0.5))
        kb.assertEditor("My ")
    }

    func testConsecutiveBackToBackSwipes() {
        let kb = makeDriver(waitForLexicon: true)

        // Rapid back-to-back swipes mixing standard words, bottom-row starts right after a swipe,
        // and short adjacent-key words.
        kb.swipe(from: "t", to: "o")
        kb.assertEditor("To")
        kb.swipe(from: "b", fromOffset: CGVector(dx: 0.5, dy: 0.85), to: "y")
        kb.assertEditor("To by")
        kb.swipe(from: "w", fromOffset: CGVector(dx: 0.72, dy: 0.5), to: "e")
        kb.assertEditor("To by we")
        kb.swipe(from: "m", fromOffset: CGVector(dx: 0.5, dy: 0.85), to: "y")
        kb.assertEditor("To by we my")
        kb.swipe(from: "h", to: "i")
        kb.assertEditor("To by we my hi")
    }

    func testEmojiSearchVariantsAndRecents() {
        let kb = makeDriver()
        let app = kb.app
        func emoji(_ glyph: String) -> XCUIElement {
            app.descendants(matching: .any)["emoji.\(glyph)"].firstMatch
        }
        capturePanel("toolbar")
        kb.tapKey("emoji")
        XCTAssertTrue(waitFor(emoji("😀")))
        capturePanel("picker")
        emoji("😀").tap()
        kb.assertEditor("😀")
        app.buttons["emoji.category.2"].tap()
        emoji("👋").press(forDuration: 0.6)
        XCTAssertTrue(waitFor(emoji("👋🏽")))
        capturePanel("tones")
        emoji("👋🏽").tap()
        kb.assertEditor("😀👋🏽")
        app.buttons["Delete"].tap()
        kb.assertEditor("😀")
        app.buttons["emoji.search"].tap()
        let searchFrames = kb.refreshFrames()
        XCTAssertTrue(searchFrames.keys.contains("key.shift"))
        XCTAssertTrue(searchFrames.keys.contains("key.space"))
        XCTAssertTrue(searchFrames.keys.contains("key.search"))
        kb.holdKey("m", duration: 0.5)
        XCTAssertTrue(waitFor(emoji("❓")))
        kb.tapKey("delete")
        kb.typeWord("rocket")
        kb.assertEditor("😀")
        capturePanel("search")
        XCTAssertTrue(waitFor(emoji("🚀")))
        emoji("🚀").tap()
        kb.assertEditor("😀🚀")
        kb.tapKey("search")
        XCTAssertTrue(waitFor(app.buttons["emoji.search"]))
        capturePanel("results")
        emoji("🚀").tap()
        kb.assertEditor("😀🚀🚀")
        app.buttons["emoji.search"].tap()
        app.buttons["Clear search"].tap()
        kb.typeWord("wave")
        emoji("👋").press(forDuration: 0.5)
        XCTAssertTrue(waitFor(emoji("👋🏽")))
        app.buttons["Cancel skin tone"].tap()
        XCTAssertTrue(waitFor(app.keys["key.search"]))
        app.buttons["Cancel search"].tap()
        XCTAssertTrue(waitFor(app.buttons["emoji.search"]))
        app.buttons["Back to keyboard"].tap()
        kb.tapKey("emoji")
        XCTAssertTrue(waitFor(emoji("🚀")))
        XCTAssertTrue(emoji("👋🏽").exists)
        app.buttons["Back to keyboard"].tap()
        kb.tapKey("a")
        kb.assertEditor("😀🚀🚀a")
    }

    func testPhraseLearningStartsOnAndCanBeDisabled() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app
        for _ in 0..<2 {
            kb.typeWord("red moon.")
            kb.assertEditor("Red moon.")
            app.buttons["Clear"].tap()
        }
        kb.typeWord("red ")
        let moon = app.buttons.matching(NSPredicate(format: "label == 'Insert moon'")).firstMatch
        XCTAssertTrue(waitFor(moon))
        moon.tap()
        kb.assertEditor("Red moon ")
        app.buttons["Keyboard settings"].tap()
        app.buttons["Typing"].tap()
        let toggle = app.switches["Learn phrases"]
        XCTAssertTrue(waitFor(toggle))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["Done"].tap()
    }
}

@MainActor
final class KeyboardFeaturesUITests: XCTestCase {
    private func makeStoreSession() throws -> SKTestSession {
        SharedAppSession.app?.terminate()
        SharedAppSession.app = nil
        let session = try SKTestSession(configurationFileNamed: "MonkeyBoard")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    func testProAndSetupFitAtLargestAccessibilitySize() {
        let app = XCUIApplication()
        app.launchArguments = SharedAppSession.defaultLaunchArguments + [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        defer { app.terminate() }
        let pro = app.buttons["openPro"]
        XCTAssertTrue(waitFor(pro, timeout: 12))
        let setup = app.buttons["Set Up"]
        capturePanel("Large text header")
        for button in [pro, setup] {
            XCTAssertTrue(button.isHittable)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame), button.label)
        }
        XCTAssertLessThanOrEqual(pro.frame.maxX, setup.frame.minX)
    }

    private func launchField(_ type: UIKeyboardType) -> KeyboardDriver {
        SharedAppSession.app?.terminate()
        SharedAppSession.app = nil
        let app = XCUIApplication()
        app.launchArguments = SharedAppSession.defaultLaunchArguments + ["-uiTestKeyboardType", "\(type.rawValue)"]
        app.launch()
        let driver = KeyboardDriver(app: app)
        driver.refreshFrames()
        return driver
    }

    func testEmailAndNumberFieldsGetTheirOwnKeys() {
        let email = launchField(.emailAddress)
        email.typeKeys(["z", "e", "d", "@", "g"])
        email.tapKey("completion.0")
        email.assertEditor("zed@gmail.com")
        email.app.buttons["Clear"].tap()
        email.typeKeys(["a", "@", "b"])
        email.holdKey(".")
        email.assertEditor("a@b.com")
        email.app.terminate()

        let number = launchField(.numberPad)
        capturePanel("Number pad")
        number.typeKeys(["4", "2", "0", "delete", "7"])
        number.assertEditor("427")
        number.app.terminate()
    }

    func testProAnnualTrialAndRestore() throws {
        let session = try makeStoreSession()
        defer { session.clearTransactions() }
        let app = makeDriver().app
        app.buttons["openPro"].tap()
        XCTAssertTrue(waitFor(app.buttons["pro.annual"], timeout: 12))
        app.buttons["pro.purchase"].tap()
        XCTAssertTrue(waitFor(app.buttons["Manage Subscription"], timeout: 10))
        XCTAssertTrue(app.buttons["Manage Subscription"].isHittable)
        XCTAssertTrue(session.allTransactions().contains { $0.productIdentifier.hasSuffix(".annual") })
        app.buttons["pro.restore"].tap()
        XCTAssertTrue(waitFor(app.staticTexts["pro.message"], timeout: 10))
        XCTAssertEqual(app.staticTexts["pro.message"].label, "Purchases restored.")
        app.buttons["pro.done"].tap()
    }

    func testProPurchasesExpirationAndRefund() throws {
        let session = try makeStoreSession()
        session.timeRate = .oneRenewalEveryTenSeconds
        defer {
            session.clearTransactions()
            SharedAppSession.app?.terminate()
            SharedAppSession.app = nil
        }
        let app = makeDriver().app
        app.buttons["openPro"].tap()
        XCTAssertTrue(waitFor(app.buttons["pro.monthly"]))
        app.buttons["pro.monthly"].tap()
        app.buttons["pro.purchase"].tap()
        XCTAssertTrue(waitFor(app.buttons["Manage Subscription"], timeout: 10))
        let monthly = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier.hasSuffix(".monthly") })
        try session.disableAutoRenewForTransaction(identifier: monthly.identifier)
        XCTAssertTrue(waitFor(app.buttons["pro.lifetime"], timeout: 25))
        app.buttons["pro.lifetime"].tap()
        app.buttons["pro.purchase"].tap()
        XCTAssertTrue(waitFor(app.descendants(matching: .any)["pro.active"], timeout: 10))
        XCTAssertFalse(app.buttons["Manage Subscription"].exists)
        let lifetime = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier.hasSuffix(".lifetime") })
        try session.refundTransaction(identifier: lifetime.identifier)
        XCTAssertTrue(waitFor(app.buttons["pro.annual"], timeout: 10))
    }

    func testProOffersAreInCompanionAndEditorRemainsFree() throws {
        let session = try makeStoreSession()
        defer { session.clearTransactions() }
        // Keep this capture separate. Tests of UIPasteControl need the general pasteboard.
        let app = XCUIApplication()
        app.launchArguments = SharedAppSession.defaultLaunchArguments + ["-uiTestPrivateClipboard"]
        app.launch()
        defer { app.terminate() }
        let kb = KeyboardDriver(app: app)
        kb.refreshFrames()
        let pro = app.buttons["openPro"]
        XCTAssertTrue(pro.isHittable)
        XCTAssertEqual(pro.frame.midY, app.buttons["Set Up"].frame.midY, accuracy: 2)
        capturePanel("Playground header")
        pro.tap()
        XCTAssertTrue(waitFor(app.buttons["pro.annual"], timeout: 12))
        XCTAssertTrue(app.buttons["pro.annual"].isSelected)
        XCTAssertTrue(app.buttons["pro.purchase"].isHittable)
        XCTAssertTrue(app.buttons["pro.restore"].exists)
        XCTAssertTrue(app.buttons["pro.purchase"].label.contains("7 days"))
        capturePanel("Pro annual")
        app.buttons["pro.monthly"].tap()
        XCTAssertTrue(app.buttons["pro.monthly"].isSelected)
        XCTAssertFalse(app.buttons["pro.purchase"].label.contains("7 days"))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        capturePanel("Pro monthly")
        app.buttons["pro.lifetime"].tap()
        XCTAssertTrue(app.buttons["pro.purchase"].label.hasPrefix("Buy"))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        capturePanel("Pro lifetime")
        app.buttons["pro.done"].tap()
        XCTAssertTrue(waitFor(app.buttons["key.emoji"]))
        kb.holdKey("pasteText", duration: 0.7)
        XCTAssertTrue(waitFor(app.switches["Save copied text"]))
        app.buttons["Back to keyboard"].tap()
    }

    func testPracticeSheetsCloseHistoryAndResumeCaptureOnDismissal() {
        let kb = makeDriver()
        let app = kb.app
        kb.holdKey("pasteText", duration: 0.7)
        app.switches["Save copied text"].tap()
        for (index, buttons) in [("Set Up", "Done"), ("openDictionary", "dictionary.done")].enumerated() {
            app.buttons[buttons.0].tap()
            let close = app.buttons[buttons.1]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 4))
            close.tap()
            kb.tapAfterReattachment("a")
            kb.assertEditor(index == 0 ? "A" : "Aa")
            app.buttons["Copy"].tap()
            kb.holdKey("pasteText", duration: 0.7)
            XCTAssertTrue(waitFor(app.cells["clipboard.item.\(index)"]))
        }
        // Start empty so the tap to reopen the keyboard cannot reposition the caret in "Aa".
        app.buttons["Back to keyboard"].tap()
        app.buttons["Clear"].tap()
        kb.assertEditor("")
        XCTAssertTrue(waitFor(app.buttons["Hide keyboard"]))
        app.buttons["Hide keyboard"].tap()
        kb.editor.tap()
        kb.tapAfterReattachment("b")
        kb.assertEditor("B")
        app.buttons["Copy"].tap()
        kb.holdKey("pasteText", duration: 0.7)
        XCTAssertTrue(waitFor(app.cells["clipboard.item.2"]))
        app.switches["Save copied text"].tap()
        app.buttons["Back to keyboard"].tap()
    }

    func testClipboardCaptureReuseAndClear() {
        let kb = makeDriver()
        let app = kb.app
        kb.holdKey("pasteText", duration: 0.7)
        let toggle = app.switches["Save copied text"]
        XCTAssertTrue(waitFor(toggle))
        capturePanel("clipboard-off")
        toggle.tap()
        app.buttons["Back to keyboard"].tap()
        for word in ["cat", "dog"] {
            kb.typeKeys(word.map(String.init))
            app.buttons["Copy"].tap()
            app.buttons["Clear"].tap()
            // Opening history saves the current copy. The hold must not also paste it.
            kb.holdKey("pasteText", duration: 0.7)
            XCTAssertTrue(waitFor(app.cells["clipboard.item.0"]))
            app.buttons["Back to keyboard"].tap()
            kb.assertEditor("")
        }
        kb.holdKey("pasteText", duration: 0.7)
        let older = app.cells["clipboard.item.1"]
        XCTAssertTrue(waitFor(older))
        capturePanel("history")
        older.tap()
        kb.assertEditor("Cat")
        kb.holdKey("pasteText", duration: 0.7)
        app.buttons["Remove clip"].firstMatch.tap()
        XCTAssertFalse(older.exists)
        app.buttons["Clear clipboard history"].tap()
        XCTAssertFalse(app.cells["clipboard.item.0"].exists)
        toggle.tap()
        app.buttons["Back to keyboard"].tap()
        kb.tapKey("pasteText")
        kb.assertEditor("CatDog")
    }

    func testOnDeviceDictationCleanupRawToggleAndUndo() {
        let kb = makeDriver()
        let app = kb.app
        let mic = app.keys["key.dictate"]
        XCTAssertTrue(waitFor(mic, timeout: 8))

        // Open on-device dictation panel and cancel back to keyboard.
        mic.tap()
        let panel = app.otherElements["dictation.panel"]
        XCTAssertTrue(waitFor(panel, timeout: 4))
        let preview = app.textViews["dictation.transcript"]
        XCTAssertEqual(preview.value as? String, "um, can we meet on Friday, I mean, Thursday at 4? Replace Thursday with Monday.")
        XCTAssertFalse(app.buttons["Back to Monkey"].exists)
        app.buttons["Cancel dictation"].tap()
        XCTAssertTrue(waitFor(mic, timeout: 4))

        // Open dictation again, insert cleaned text, toggle raw/cleaned, then undo.
        mic.tap()
        XCTAssertTrue(waitFor(panel, timeout: 4))
        XCTAssertTrue(app.segmentedControls["dictation.mode"].exists)
        app.buttons["dictation.action"].tap()
        XCTAssertTrue(waitFor(mic, timeout: 20))
        let cleanedValue = "Can we meet on Monday at 4?"
        kb.assertEditor(cleanedValue)

        let useRaw = app.buttons["Use raw transcript"]
        XCTAssertTrue(waitFor(useRaw, timeout: 4))
        useRaw.tap()
        kb.assertEditor("Um, can we meet on Friday, I mean, Thursday at 4? Replace Thursday with Monday.")

        let useCleaned = app.buttons["Use cleaned transcript"]
        XCTAssertTrue(waitFor(useCleaned, timeout: 4))
        useCleaned.tap()
        kb.assertEditor(cleanedValue)

        let undo = app.buttons["Undo dictation"]
        XCTAssertTrue(waitFor(undo, timeout: 4))
        undo.tap()
        kb.assertEditor("")

        kb.tapKey("m")
        kb.assertEditor("M")
    }

    func testOnDeviceDictationPromptModeRewriteAndUndo() {
        let kb = makeDriver()
        let app = kb.app
        let mic = app.keys["key.dictate"]
        XCTAssertTrue(waitFor(mic, timeout: 8))

        // Open dictation, switch to Prompt mode, pick a context preset, and generate an authored letter.
        mic.tap()
        let panel = app.otherElements["dictation.panel"]
        XCTAssertTrue(waitFor(panel, timeout: 4))
        let modeControl = app.segmentedControls["dictation.mode"]
        XCTAssertTrue(modeControl.exists)
        modeControl.buttons["Prompt"].tap()

        // Inline context preset chip starts on Auto and switches inline without expanding keyboard height.
        let contextChip = app.buttons["dictation.contextChip"]
        XCTAssertTrue(waitFor(contextChip, timeout: 4))
        XCTAssertTrue(contextChip.label.hasPrefix("Context: Auto"))
        contextChip.tap()
        let slackPreset = app.buttons["dictation.preset.slack"]
        XCTAssertTrue(waitFor(slackPreset, timeout: 4))
        slackPreset.tap()
        XCTAssertTrue(waitFor(contextChip, timeout: 4))
        XCTAssertEqual(contextChip.label, "Context: Slack message")

        let action = app.buttons["dictation.action"]
        XCTAssertEqual(action.label, "Write")
        action.tap()
        XCTAssertTrue(waitFor(mic, timeout: 20))
        kb.assertEditor("Dear Coach,\n\nI'm so sorry I was late to practice today.\n\nBest,\nAlex")

        // Rewrite with model replaces the draft with a fresh take.
        let rewrite = app.buttons["Rewrite with model"]
        XCTAssertTrue(waitFor(rewrite, timeout: 4))
        rewrite.tap()
        XCTAssertTrue(waitFor(mic, timeout: 20))
        kb.assertEditor("Hi Coach,\n\nApologies for arriving late today. I'll be on time next session.")

        // Undo removes the whole generated letter cleanly.
        let undo = app.buttons["Undo dictation"]
        XCTAssertTrue(waitFor(undo, timeout: 4))
        undo.tap()
        kb.assertEditor("")

        // Re-opening dictation with a normal tap returns to Clean mode and resets the context preset to Auto.
        mic.tap()
        XCTAssertTrue(waitFor(panel, timeout: 4))
        XCTAssertEqual(app.buttons["dictation.action"].label, "Insert")
        modeControl.buttons["Prompt"].tap()
        XCTAssertTrue(waitFor(contextChip, timeout: 4))
        XCTAssertTrue(contextChip.label.hasPrefix("Context: Auto"))
        app.buttons["Cancel dictation"].tap()
        XCTAssertTrue(waitFor(mic, timeout: 4))
    }

    func testLearnMisspelledWordAndEditInDictionary() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app

        // Type an unknown word and explicitly select the quoted literal word in the suggestion bar.
        kb.typeWord("zqxk")
        let keepLiteral = app.buttons["completion.0"]
        XCTAssertTrue(waitFor(keepLiteral, timeout: 4))
        XCTAssertEqual(keepLiteral.label, "Keep Zqxk")
        keepLiteral.tap()
        kb.assertEditor("Zqxk ")

        // Typing its prefix now autocompletes the learned word.
        kb.typeWord("zqx")
        let suggestion = app.buttons["completion.1"]
        XCTAssertTrue(waitFor(suggestion, timeout: 4))
        XCTAssertEqual(suggestion.label, "Insert zqxk")
        suggestion.tap()
        kb.assertEditor("Zqxk zqxk ")

        // Open the Dictionary in the app, verify the learned word, add a word, edit one, and delete one.
        let openDictionary = app.buttons["openDictionary"]
        XCTAssertTrue(waitFor(openDictionary, timeout: 4))
        openDictionary.tap()

        let learnedRow = app.buttons["dictionary.word.zqxk"]
        XCTAssertTrue(waitFor(learnedRow, timeout: 4))

        let addField = app.textFields["dictionary.addField"]
        XCTAssertTrue(waitFor(addField, timeout: 4))
        addField.tap()
        addField.typeText("quuxify")
        app.buttons["dictionary.addButton"].tap()
        let addedRow = app.buttons["dictionary.word.quuxify"]
        XCTAssertTrue(waitFor(addedRow, timeout: 4))

        // Edit "zqxk" to "Zqxk".
        learnedRow.tap()
        let editAlert = app.alerts["Edit word"]
        XCTAssertTrue(waitFor(editAlert, timeout: 4))
        let alertField = editAlert.textFields.firstMatch
        alertField.tap()
        alertField.typeKey("a", modifierFlags: .command)
        alertField.typeText("Zqxk")
        let editedField = editAlert.textFields.matching(NSPredicate(format: "value == %@", "Zqxk")).firstMatch
        guard editedField.waitForExistence(timeout: 5) else {
            XCTFail("The dictionary editor did not show the replacement word")
            return
        }
        let saveButton = editAlert.buttons["Save"]
        XCTAssertTrue(waitFor(saveButton, timeout: 4))
        if !(saveButton.isEnabled && saveButton.isHittable) {
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true AND hittable == true"),
                object: saveButton
            )
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 4), .completed)
        }
        saveButton.tap()
        XCTAssertTrue(waitFor(app.buttons["dictionary.word.Zqxk"], timeout: 4))

        // Delete "quuxify" via swipe-to-delete.
        addedRow.swipeLeft()
        let deleteButton = app.buttons["Delete"]
        XCTAssertTrue(waitFor(deleteButton, timeout: 4))
        deleteButton.tap()
        XCTAssertFalse(addedRow.exists)

        // Close Dictionary and verify the edited capitalization takes effect in the playground.
        app.buttons["dictionary.done"].tap()
        app.buttons["Clear"].tap()
        kb.tapAfterReattachment("a")
        kb.typeWord(" zqx")
        kb.assertEditor("A zqx")
        XCTAssertTrue(suggestion.wait(for: \.label, toEqual: "Insert Zqxk", timeout: 4))

        // Verify Clear Dictionary flow and clean up state.
        openDictionary.tap()
        let clearAll = app.buttons["dictionary.clearAll"]
        XCTAssertTrue(waitFor(clearAll, timeout: 4))
        clearAll.tap()
        let confirmRemove = app.buttons["Remove All Words"]
        XCTAssertTrue(waitFor(confirmRemove, timeout: 4))
        confirmRemove.tap()
        XCTAssertTrue(waitFor(app.staticTexts["No saved words"], timeout: 4))
        app.buttons["dictionary.done"].tap()
    }

    func testToolbarRowButtonsRespondToEdgeAndSeamTaps() {
        let kb = makeDriver(waitForLexicon: true)
        let app = kb.app

        // 1. Settings responds to a tap at its very top edge.
        let settings = app.buttons["Keyboard settings"]
        XCTAssertTrue(waitFor(settings, timeout: 8))
        settings.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.02)).tap()
        XCTAssertTrue(waitFor(app.buttons["Done"], timeout: 4))
        app.buttons["Done"].tap()

        // 2. Dictate responds to a tap at its upper-right edge without Dismiss stealing it.
        let mic = app.keys["key.dictate"]
        XCTAssertTrue(waitFor(mic, timeout: 4))
        kb.tapKey("dictate", offset: CGVector(dx: 0.90, dy: 0.02))
        let panel = app.otherElements["dictation.panel"]
        XCTAssertTrue(waitFor(panel, timeout: 4))
        app.buttons["Cancel dictation"].tap()
        XCTAssertTrue(waitFor(mic, timeout: 4))

        // 3. Suggestion bar button responds to a tap at its very top seam.
        kb.typeKeys(["h", "e", "l"])
        let complete = app.buttons["Insert Hello"]
        XCTAssertTrue(waitFor(complete, timeout: 4))
        complete.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).tap()
        kb.assertEditor("Hello ")

        // 4. Paste responds to an edge tap and rescued outer-margin / top-seam / bottom-seam taps
        //    without falling through to Paste help.
        let clear = app.buttons["Clear"]
        app.buttons["Copy"].tap()
        clear.tap()
        kb.assertEditor("")

        let pasteCases: [(CGVector, String)] = [
            (CGVector(dx: 0.08, dy: 0.5), "Edge tap on Paste should paste"),
            (CGVector(dx: -0.08, dy: 0.5), "Outer left margin tap beside Paste should paste"),
            (CGVector(dx: 0.5, dy: 0.02), "Top-edge tap on Paste should paste"),
            (CGVector(dx: 0.5, dy: 0.96), "Bottom-edge tap on Paste should paste"),
        ]
        for (index, (offset, message)) in pasteCases.enumerated() {
            if index > 0 {
                clear.tap()
                kb.assertEditor("")
            }
            kb.tapKey("pasteText", offset: offset)
            XCTAssertTrue(waitFor(clear, timeout: 6), message)
            kb.assertEditor("Hello ", message)
        }
    }

    func testVersionAndBuildVisibleInSetupAndSettings() {
        let kb = makeDriver()
        let app = kb.app

        let setupButton = app.buttons["Set Up"]
        XCTAssertTrue(waitFor(setupButton, timeout: 8))
        setupButton.tap()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(waitFor(list, timeout: 4))
        let pro = list.buttons["setup.openPro"]
        XCTAssertTrue(pro.isHittable)
        XCTAssertLessThan(pro.frame.midY, list.buttons["Open Settings"].frame.midY)
        capturePanel("Setup")
        pro.tap()
        XCTAssertTrue(waitFor(app.buttons["pro.done"]))
        app.buttons["pro.done"].tap()
        XCTAssertTrue(waitFor(list.descendants(matching: .any)["setup.dictation"].firstMatch, timeout: 4))
        let versionRow = list.descendants(matching: .any)["about.version"].firstMatch
        let buildRow = list.descendants(matching: .any)["about.build"].firstMatch
        let dragStart = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.90))
        let dragEnd = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        dragStart.press(forDuration: 0.01, thenDragTo: dragEnd, withVelocity: .fast, thenHoldForDuration: 0.05)
        for _ in 0..<4 where !buildRow.exists {
            dragStart.press(forDuration: 0.01, thenDragTo: dragEnd, withVelocity: .fast, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(waitFor(versionRow, timeout: 4))
        XCTAssertTrue(buildRow.exists || buildRow.waitForExistence(timeout: 4))

        let versionText = (versionRow.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let buildText = (buildRow.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        XCTAssertFalse(versionText.isEmpty, "Version row should display a version string")
        XCTAssertNotEqual(versionText, "Unknown")
        XCTAssertFalse(buildText.isEmpty, "Build row should display a build number")
        XCTAssertNotEqual(buildText, "Unknown")

        let credits = list.buttons["about.credits"]
        if !credits.exists || !credits.isHittable { list.swipeUp() }
        XCTAssertTrue(credits.wait(for: \.isHittable, toEqual: true, timeout: 4))
        credits.tap()
        let creditsBar = app.navigationBars["Data and Licenses"]
        XCTAssertTrue(waitFor(creditsBar))
        capturePanel("Data credits")
        let license = app.buttons["credits.license.Apache-2.0"]
        for _ in 0..<8 where !license.exists || !license.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitFor(license))
        license.tap()
        let licenseText = app.staticTexts["license.paragraph.0"]
        XCTAssertTrue(waitFor(licenseText), "The license text should be bundled")
        XCTAssertTrue(licenseText.label.contains("Apache License"), licenseText.label)
        capturePanel("Bundled license")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(waitFor(creditsBar))
        creditsBar.buttons.firstMatch.tap()
        XCTAssertTrue(waitFor(credits))

        // Scrolling the folded Duo's setup list can collapse the navigation bar.
        let done = app.buttons["Done"]
        if !done.exists || !done.isHittable { list.swipeDown() }
        XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 4))
        done.tap()

        let settings = app.buttons["Keyboard settings"]
        XCTAssertTrue(waitFor(settings, timeout: 8))
        settings.tap()
        app.buttons["Typing"].tap()

        let settingsVersion = app.staticTexts["settings.version"]
        XCTAssertTrue(waitFor(settingsVersion, timeout: 4))
        XCTAssertEqual(settingsVersion.label, "Version \(versionText) (\(buildText))")
        app.buttons["Done"].tap()
    }

    func testOneHandedToolbarSwipeAndSideRailControls() {
        let kb = makeDriver()
        let app = kb.app

        let initialQ = kb.frame(for: "q")
        let initialP = kb.frame(for: "p")
        let expand = app.buttons["key.oneHanded.expand"]
        let switchSide = app.buttons["key.oneHanded.switch"]
        XCTAssertFalse(expand.exists)

        // A short slow horizontal thumb roll (~18 pt) on a toolbar button still triggers its tap
        // instead of being cancelled by the toolbar swipe recognizer.
        let settings = app.buttons["Keyboard settings"]
        XCTAssertTrue(waitFor(settings, timeout: 4))
        let settingsStart = settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let shortRollEnd = settingsStart.withOffset(CGVector(dx: 18, dy: 0))
        settingsStart.press(forDuration: 0.01, thenDragTo: shortRollEnd, withVelocity: .slow, thenHoldForDuration: 0.02)
        XCTAssertTrue(waitFor(app.buttons["Done"], timeout: 4))
        app.buttons["Done"].tap()
        XCTAssertFalse(expand.exists)

        // Swipe right across the toolbar to dock one notch to the right.
        let leftToolbar = kb.coordinate(for: "emoji")
        let rightToolbar = kb.coordinate(for: "dismiss")
        leftToolbar.press(forDuration: 0.01, thenDragTo: rightToolbar, withVelocity: .fast, thenHoldForDuration: 0.02)

        XCTAssertTrue(waitFor(expand, timeout: 4))
        XCTAssertTrue(waitFor(switchSide, timeout: 4))
        kb.invalidateFrames()
        let rightDockedQ = kb.frame(for: "q")
        XCTAssertGreaterThan(rightDockedQ.minX, initialQ.minX + 40)

        // Typing works normally while docked right.
        kb.tapKey("a")
        kb.assertEditor("A")

        // Emoji keyboard follows one-handed mode and keeps side-rail controls accessible.
        kb.tapKey("emoji")
        let emojiSearch = app.buttons["emoji.search"]
        XCTAssertTrue(waitFor(emojiSearch, timeout: 4))
        XCTAssertTrue(expand.exists)
        XCTAssertTrue(switchSide.exists)
        let rightEmojiSearchX = emojiSearch.frame.minX
        switchSide.tap()
        let leftEmojiSearchX = emojiSearch.frame.minX
        XCTAssertLessThan(leftEmojiSearchX, rightEmojiSearchX - 30)
        app.buttons["Back to keyboard"].tap()
        kb.invalidateFrames()
        let leftDockedP = kb.frame(for: "p")
        XCTAssertLessThan(leftDockedP.maxX, initialP.maxX - 40)
        kb.tapKey("b")
        kb.assertEditor("Ab")

        // Swipe right across the toolbar to move one notch back to full width.
        let dockedLeftToolbar = kb.coordinate(for: "emoji")
        let dockedRightToolbar = kb.coordinate(for: "dismiss")
        dockedLeftToolbar.press(forDuration: 0.01, thenDragTo: dockedRightToolbar, withVelocity: .fast, thenHoldForDuration: 0.02)
        let expandGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: expand
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expandGone], timeout: 4), .completed)
        kb.invalidateFrames()
        XCTAssertEqual(kb.frame(for: "q").minX, initialQ.minX, accuracy: 2)
        XCTAssertEqual(kb.frame(for: "p").maxX, initialP.maxX, accuracy: 2)

        // Swipe left across the toolbar to dock one notch to the left, then tap expand.
        kb.coordinate(for: "dismiss").press(
            forDuration: 0.01,
            thenDragTo: kb.coordinate(for: "emoji"),
            withVelocity: .fast,
            thenHoldForDuration: 0.02
        )
        XCTAssertTrue(waitFor(expand, timeout: 4))
        expand.tap()
        let expandGoneAgain = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: expand
        )
        XCTAssertEqual(XCTWaiter.wait(for: [expandGoneAgain], timeout: 4), .completed)
    }

    /// The theme grids are lazy, so a card below the fold may not exist until it scrolls near the screen.
    private func scrollToThemeCard(_ card: XCUIElement) {
        let sheet = XCUIApplication().scrollViews.containing(.button, identifier: "themes.slot.light").firstMatch
        for _ in 0..<4 where !card.exists || !card.isHittable {
            let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let end = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
    }

    func testThemeBrowserAndKeyboardSettingsThemes() throws {
        let session = try makeStoreSession()
        defer { session.clearTransactions() }
        let kb = makeDriver()
        let app = kb.app

        // Open the companion app's Theme Pack browser and pick Light and Dark palettes.
        let themesButton = app.buttons["openThemes"]
        XCTAssertTrue(waitFor(themesButton, timeout: 4))
        themesButton.tap()

        let lightSlot = app.buttons["themes.slot.light"]
        let darkSlot = app.buttons["themes.slot.dark"]
        XCTAssertTrue(waitFor(lightSlot, timeout: 4))
        XCTAssertTrue(darkSlot.exists)

        // Without Pro, the Theme Browser surfaces the Pro offer while keeping practice themes free to try.
        let proBannerButton = app.buttons["themes.openPro"]
        XCTAssertTrue(waitFor(proBannerButton, timeout: 6))
        proBannerButton.tap()
        XCTAssertTrue(waitFor(app.buttons["pro.done"], timeout: 6))
        app.buttons["pro.done"].tap()
        XCTAssertTrue(waitFor(lightSlot, timeout: 4))

        // The Per-App Themes Shortcuts guide opens cleanly from the Theme Browser.
        let perAppGuide = app.buttons["themes.perAppGuide"]
        XCTAssertTrue(waitFor(perAppGuide, timeout: 4))
        perAppGuide.tap()
        XCTAssertTrue(waitFor(app.buttons["themes.openShortcuts"], timeout: 4))
        app.buttons["themes.perAppGuide.done"].tap()
        XCTAssertTrue(waitFor(lightSlot, timeout: 4))

        lightSlot.tap()
        let lightFilter = app.buttons["themes.filter.light"]
        XCTAssertTrue(waitFor(lightFilter, timeout: 4))
        XCTAssertTrue(lightFilter.isSelected)
        let monkeyLightCard = app.buttons["themes.card.monkey-light"]
        scrollToThemeCard(monkeyLightCard)
        XCTAssertTrue(waitFor(monkeyLightCard, timeout: 4))
        XCTAssertFalse(app.buttons["themes.card.iterm2-dracula"].exists)
        monkeyLightCard.tap()
        XCTAssertTrue(monkeyLightCard.isSelected)

        for _ in 0..<4 where !darkSlot.isHittable { app.swipeDown(velocity: .slow) }
        darkSlot.tap()
        let darkFilter = app.buttons["themes.filter.dark"]
        XCTAssertTrue(waitFor(darkFilter, timeout: 4))
        XCTAssertTrue(darkFilter.isSelected)
        let draculaCard = app.buttons["themes.card.iterm2-dracula"]
        scrollToThemeCard(draculaCard)
        XCTAssertTrue(waitFor(draculaCard, timeout: 4))
        XCTAssertFalse(app.buttons["themes.card.monkey-light"].exists)
        draculaCard.tap()
        XCTAssertTrue(draculaCard.isSelected)

        app.buttons["themes.done"].tap()
        XCTAssertTrue(waitFor(app.buttons["Keyboard settings"], timeout: 4))

        // Typing continues to work with a color theme active, and the in-keyboard Themes tab switches Light/Dark slots.
        kb.invalidateFrames()
        kb.tapKey("q")
        kb.assertEditor("Q")

        app.buttons["Keyboard settings"].tap()
        let settingsTabs = app.segmentedControls["settings.tabs"]
        XCTAssertTrue(waitFor(settingsTabs, timeout: 4))
        let themesTab = settingsTabs.buttons["Themes"]
        XCTAssertTrue(waitFor(themesTab, timeout: 4))
        themesTab.tap()

        let slotSwitcher = app.segmentedControls["settings.themes.slot"]
        XCTAssertTrue(waitFor(slotSwitcher, timeout: 4))
        slotSwitcher.buttons["Light"].tap()
        XCTAssertTrue(waitFor(app.buttons["settings.theme.monkey-light"], timeout: 4))
        XCTAssertFalse(app.buttons["settings.theme.iterm2-dracula"].exists)
        let systemOption = app.buttons["settings.theme.system"]
        XCTAssertTrue(waitFor(systemOption, timeout: 4))
        systemOption.tap()

        slotSwitcher.buttons["Dark"].tap()
        XCTAssertTrue(waitFor(app.buttons["settings.theme.iterm2-dracula"], timeout: 4))
        XCTAssertFalse(app.buttons["settings.theme.monkey-light"].exists)
        systemOption.tap()

        app.buttons["Done"].tap()
        kb.tapKey("a")
        kb.assertEditor("Qa")
    }

    func testLanguageSwitchingInSettingsAndTyping() {
        let kb = makeDriver()
        let app = kb.app

        // Switch to Spanish via Settings -> Typing -> Languages.
        app.buttons["Keyboard settings"].tap()
        let typingTab = app.buttons["Typing"]
        XCTAssertTrue(waitFor(typingTab, timeout: 4))
        typingTab.tap()

        let spanishOption = app.buttons["settings.language.es"]
        for _ in 0..<4 where !spanishOption.isHittable { app.swipeUp() }
        XCTAssertTrue(waitFor(spanishOption, timeout: 4))
        spanishOption.tap()
        app.buttons["Done"].tap()

        // Spanish layout shows dedicated ñ key and Español label on Space.
        let enye = app.keys["key.ñ"].firstMatch
        XCTAssertTrue(waitFor(enye, timeout: 4))
        kb.invalidateFrames()
        kb.tapKey("ñ")
        kb.assertEditor("Ñ")

        // Switch back to English via Settings -> Typing -> Languages.
        app.buttons["Keyboard settings"].tap()
        XCTAssertTrue(waitFor(app.buttons["Typing"], timeout: 4))
        app.buttons["Typing"].tap()
        let englishOption = app.buttons["settings.language.en"]
        for _ in 0..<4 where !englishOption.isHittable { app.swipeUp() }
        XCTAssertTrue(waitFor(englishOption, timeout: 4))
        englishOption.tap()
        app.buttons["Done"].tap()
        XCTAssertFalse(app.keys["key.ñ"].exists)
    }

    func testKeyBackgroundsToggleSyncsBetweenSettingsAndThemeBrowser() throws {
        let kb = makeDriver()
        let app = kb.app

        app.buttons["Keyboard settings"].tap()
        let settingsToggle = app.switches["Key backgrounds"]
        if !settingsToggle.isHittable {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(waitFor(settingsToggle, timeout: 4))
        XCTAssertEqual(settingsToggle.value as? String, "1")
        settingsToggle.tap()
        XCTAssertEqual(settingsToggle.value as? String, "0")
        app.buttons["Done"].tap()

        kb.invalidateFrames()
        kb.tapKey("h")
        kb.tapKey("i")
        kb.assertEditor("Hi")

        let themesButton = app.buttons["openThemes"]
        XCTAssertTrue(waitFor(themesButton, timeout: 4))
        themesButton.tap()

        let themesToggle = app.switches["themes.keyBackgroundsToggle"]
        XCTAssertTrue(waitFor(themesToggle, timeout: 4))
        XCTAssertEqual(themesToggle.value as? String, "0")
        themesToggle.tap()
        XCTAssertEqual(themesToggle.value as? String, "1")
        app.buttons["themes.done"].tap()

        app.buttons["Keyboard settings"].tap()
        if !settingsToggle.isHittable {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(waitFor(settingsToggle, timeout: 4))
        XCTAssertEqual(settingsToggle.value as? String, "1")
        app.buttons["Done"].tap()
    }
}
