import MatTestSupport
import XCTest

/// The raw pictures of the App Store (`scripts/store-shots.sh`, on an iPhone Pro Max and an iPad Pro 13"): the same scenes in German and English against the demo
/// server of the App Review (invented data only; `MATDO_SERVER` + `MATDO_TOKEN`). `store/render.mjs` puts their headings above them.
final class StoreScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isEnglish: Bool { environment["SCREENSHOT_LANGUAGE"] == "en" }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(environment["SCREENSHOT_CLASS"] == "StoreScreenshotTests", "the pictures of the App Store: only when asked for")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func text(_ german: String, _ english: String) -> String { isEnglish ? english : german }

    private func launch(look: String = "light", _ variables: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        for (name, value) in environment where name.hasPrefix("MATDO_") { app.launchEnvironment[name] = value }
        for (name, value) in variables { app.launchEnvironment[name] = value }
        app.launchEnvironment["MATDO_APPEARANCE"] = look
        app.launchEnvironment["MATDO_NO_ASK"] = "1"
        app.launch(for: self)
        return app
    }

    private func item(_ app: XCUIApplication, _ identifier: String, _ label: String? = nil) -> XCUIElement {
        let all = app.descendants(matching: .any).matching(identifier: identifier)
        return label.map { all.matching(NSPredicate(format: "label CONTAINS %@", $0)).firstMatch } ?? all.firstMatch
    }

    private func expect(_ element: XCUIElement, _ app: XCUIApplication, _ name: String, timeout: TimeInterval = 40) {
        guard !element.waitForExistence(timeout: timeout) else { return }
        shot(name + "-failed")
        if let folder = environment["SCREENSHOT_DIR"] { try? app.debugDescription.write(toFile: folder + "/\(name)-failed.txt", atomically: true, encoding: .utf8) }
        XCTFail("\(name): \(element) did not appear")
    }

    private func shot(_ name: String) {
        guard let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty else { return XCTFail("SCREENSHOT_DIR is missing") }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: folder).appendingPathComponent("store-\(isPad ? "ipad" : "iphone")-\(isEnglish ? "en" : "de")-\(name).png")
        XCTAssertNoThrow(try IPadScreenshotCase.upright(XCUIScreen.main.screenshot()).write(to: file), "the picture was not saved: is the disk full?")
    }

    /// Heute with the tasks of the demo server; the look (list or timeline) is kept from one start to the next, so it is chosen every time.
    private func today(_ look: String, _ name: String, timeline: Bool) -> XCUIApplication {
        let app = launch(look: look, ["MATDO_NAME": "MatDo"])
        expect(app.buttons["dayLook"].firstMatch, app, name)
        // the button is called what it leads to
        let other = timeline ? text("Zeitleiste", "Timeline") : text("Liste", "List")
        for _ in 0..<3 where app.buttons["dayLook"].firstMatch.label == other {
            app.buttons["dayLook"].firstMatch.tap()
            sleep(1)
        }
        expect(item(app, timeline ? "dayBlock" : "task", text("Angebot für Falk", "Write the quote")), app, name)
        return app
    }

    private func project(_ app: XCUIApplication, _ title: String, _ name: String) {
        if isPad {
            let row = item(app, "sidebar.project", title)
            expect(row, app, name)
            row.tap()
        } else {
            app.tabBars.buttons.element(boundBy: 3).tap()
            let row = app.staticTexts[title].firstMatch
            expect(row, app, name)
            row.tap()
        }
    }

    func test1Today() throws {
        let app = today("light", "1-today", timeline: false)
        // (the iPad: the task beside the list)
        if isPad { item(app, "task", text("Mama anrufen", "Call Mum")).tap() }
        sleep(3)
        shot("1-today")
    }

    func test2Day() throws {
        let app = today("light", "2-day", timeline: true)
        // the day begins at the hour it is now: the morning comes to the top
        let meeting = item(app, "dayBlock", text("Team-Meeting", "Team meeting"))
        let top = app.frame.height * (isPad ? 0.3 : 0.4)
        for _ in 0..<4 where meeting.frame.minY > top + 30 || meeting.frame.minY < top - 60 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.45 : 0.06, dy: 0.62))
            let way = max(min(top - meeting.frame.minY, app.frame.height * 0.25), -app.frame.height * 0.3)
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: way)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        sleep(2)
        shot("2-day")
        app.buttons["dayLook"].firstMatch.tap()
    }

    func test3Quick() throws {
        let app = today("light", "3-quick", timeline: false)
        app.buttons["add"].firstMatch.tap()
        let field = app.textViews["quickText"]
        expect(field, app, "3-quick", timeout: 10)
        field.typeText(text("Zug nach Köln buchen morgen 18 Uhr p1 @wichtig #Arbeit ", "Book the train to York tomorrow 6 pm p1 @urgent #Work "))
        sleep(2)
        shot("3-quick")
    }

    func test4Board() throws {
        let app = today("light", "4-board", timeline: false)
        project(app, text("Umzug", "Moving house"), "4-board")
        expect(item(app, "board"), app, "4-board")
        if !isPad {
            // the second column, the first one with a name
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.7))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)))
        }
        sleep(3)
        shot("4-board")
    }

    func test5Task() throws {
        let app = today("light", "5-task", timeline: false)
        item(app, "task", text("Angebot für Falk", "Write the quote")).tap()
        expect(item(app, "title"), app, "5-task", timeout: 10)
        sleep(3)
        shot("5-task")
    }

    func test6Upcoming() throws {
        let app = today("dark", "6-upcoming", timeline: false)
        if isPad { item(app, "sidebar.upcoming").tap() } else { app.tabBars.buttons.element(boundBy: 1).tap() }
        // today is on the first picture already: tomorrow comes to the top
        let next = item(app, "task", text("Zahnarzttermin", "Book the dentist"))
        for _ in 0..<4 where !next.exists || next.frame.minY > app.frame.height * 0.45 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.45 : 0.5, dy: 0.7))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.45 : 0.5, dy: 0.42)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        expect(next, app, "6-upcoming", timeout: 5)
        sleep(3)
        shot("6-upcoming")
    }
}
