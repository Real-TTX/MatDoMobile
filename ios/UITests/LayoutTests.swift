import MatTestSupport
import XCTest

/// Every page of the app, on the phone and on the iPad, at its top and with its rows scrolled under the bar: no two controls lie over one another, none is cut off
/// at the edge, nothing of a row shows between the buttons of the bar (user 26.12.2026: "teilweise sind die buttons in der ios app übereinander oder an der
/// falschen stelle"). What is wrong is said by `LayoutCheck`; all of it at the end, not only the first.
final class LayoutTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var wrong: [String] = []
    private var prefix = ""

    override func setUp() {
        continueAfterFailure = true
        wrong = []
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(wrong.isEmpty, "\n" + wrong.joined(separator: "\n"))
    }

    // each a start of its own: together they would take longer than a test may on a busy Mac
    func test1Today() throws { try today("a", Self.usual) }
    func test2Lists() throws { try lists("a", Self.usual) }
    func test3Project() throws { try project("a", Self.usual) }
    func test4Task() throws { try task("a", Self.usual) }
    func test5Settings() throws { try settings("a", Self.usual) }
    func test6TodayLargeLetters() throws { try today("b", Self.large) }
    func test7ListsLargeLetters() throws { try lists("b", Self.large) }
    func test8ProjectLargeLetters() throws { try project("b", Self.large) }
    func test9TaskLargeLetters() throws { try task("b", Self.large) }
    func test10SettingsLargeLetters() throws { try settings("b", Self.large) }
    func test11TwoLists() throws { try twoLists("a", Self.usual) }
    func test12TwoListsLargeLetters() throws { try twoLists("b", Self.large) }

    private static let usual = "UICTContentSizeCategoryL", large = "UICTContentSizeCategoryAccessibilityM"

    private func launch(_ size: String, more: [String: String] = [:]) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-UIPreferredContentSizeCategoryName", size]
        for (name, value) in ["MATDO_DEMO": "1", "MATDO_NO_ASK": "1", "MATDO_SHOW": "demo-cloud", "MATDO_DAY": "1",
                              "MATDO_APPEARANCE": environment["MATDO_APPEARANCE"] ?? "light"] {
            app.launchEnvironment[name] = value
        }
        for (name, value) in more { app.launchEnvironment[name] = value }
        app.launch(for: self)
        XCTAssertTrue(app.buttons["add"].firstMatch.waitForExistence(timeout: 30))
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        sleep(1)
        return app
    }

    // MARK: the pages

    private func today(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size)
        chooseDay(app, "Liste")
        look(app, "10-today")
        chooseDay(app, "Zeitleiste")
        XCTAssertTrue(item(app, "dayTrack").waitForExistence(timeout: 5), "the button leads to the timeline")
        look(app, "11-day")
    }

    private func lists(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size)
        go(app, "Demnächst", "sidebar.upcoming", 1)
        look(app, "12-upcoming")
        go(app, "Eingang", "sidebar.inbox", 2)
        look(app, "13-inbox")
        go(app, "Projekte", "sidebar.projects", 3)
        look(app, "14-projects")
        go(app, "Suche", "sidebar.search", 4)
        look(app, "15-search")
    }

    /// With a second list (a server that is not there; the one shown has a long name) the switcher stands in the bar of every page, beside its other buttons.
    private func twoLists(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size, more: ["MATDO_DEMO_NAME": "matdo.example.com", "MATDO_SERVER": "https://zwei.matdo.invalid", "MATDO_TOKEN": "none"])
        let switcher = app.buttons["listSwitcher"].firstMatch
        XCTAssertTrue(switcher.waitForExistence(timeout: 5), "two lists: the switcher")
        /// iOS puts what has no room in a bar away into a "…": then the button is not there at all.
        func bar(_ page: String, _ identifiers: [String]) {
            for one in identifiers { XCTAssertTrue(app.buttons[one].firstMatch.exists, "\(page): \(one) has room in the bar") }
        }

        bar("Heute", ["dayLook", "viewMenu", "listSwitcher"] + (isPad ? [] : ["settings"]))
        look(app, "40-today", steps: 2)
        bar("Heute, scrolled", ["dayLook", "viewMenu", "listSwitcher"] + (isPad ? [] : ["settings"]))
        for (index, page) in [("Demnächst", "sidebar.upcoming"), ("Eingang", "sidebar.inbox"), ("Projekte", "sidebar.projects"), ("Suche", "sidebar.search")].enumerated() {
            go(app, page.0, page.1, index + 1)
            look(app, "4\(index + 1)-\(page.1.dropFirst(8))", steps: 2)
            bar(page.0, ["listSwitcher"] + (isPad ? [] : ["settings"]) + (index < 2 ? ["viewMenu"] : []))
        }

        switcher.tap()
        XCTAssertTrue(app.buttons["Firma"].firstMatch.waitForExistence(timeout: 5), "the other list")
        look(app, "45-lists", steps: 1)
        app.buttons["Firma"].firstMatch.tap()
        look(app, "46-other-list", steps: 1)
    }

    private func project(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size)
        if !isPad { go(app, "Projekte", "sidebar.projects", 3) }
        app.staticTexts["Haus und Garten"].firstMatch.tap()
        XCTAssertTrue(app.buttons["projectMenu"].firstMatch.waitForExistence(timeout: 10), "the page of the project")
        look(app, "20-project")
        choose(app, "Kanban")
        look(app, "21-board")
        choose(app, "Kalender")
        if app.buttons["Monat"].firstMatch.waitForExistence(timeout: 3) { app.buttons["Monat"].firstMatch.tap() }
        look(app, "22-month", steps: 2)
        if !app.buttons["Woche"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["Woche"].firstMatch.tap()
        look(app, "23-week")
    }

    // MARK: what opens over them

    private func task(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size)
        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.typeText("Rasen mähen morgen 10 Uhr 30 Min. p2 @telefon #Haus")
        look(app, "30-quick-add", steps: 1)
        app.buttons["quickClose"].firstMatch.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        sleep(1)

        item(app, "task").tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 10))
        app.buttons["due"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5))
        look(app, "31-schedule")
        app.buttons["dueDone"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForNonExistence(timeout: 5))
        look(app, "32-task")
        // the question before a delete: in the middle, with its own way back
        app.buttons["Aufgabe löschen"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Abbrechen"].waitForExistence(timeout: 5), "the question")
        look(app, "33-delete", steps: 1)
        app.alerts.buttons["Abbrechen"].tap()
        XCTAssertTrue(app.buttons["saveTask"].exists, "nothing is gone")
    }

    private func settings(_ prefix: String, _ size: String) throws {
        self.prefix = prefix
        let app = try launch(size)
        if isPad {
            let settings = item(app, "sidebar.settings")
            for _ in 0..<4 where !settings.exists || !settings.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.3)))
            }
            settings.tap()
        } else {
            app.buttons["settings"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 10))
        app.buttons["connection"].firstMatch.tap()
        XCTAssertTrue(app.switches["cloudSync"].waitForExistence(timeout: 5))
        look(app, "35-list")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        look(app, "34-settings")
    }

    // MARK: helpers

    private func item(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func go(_ app: XCUIApplication, _ title: String, _ row: String, _ tab: Int) {
        for _ in 0..<3 {
            if isPad { item(app, row).tap() } else { app.tabBars.buttons.element(boundBy: tab).tap() }
            if app.navigationBars[title].waitForExistence(timeout: 3) { break }
        }
        sleep(1)
    }

    private func chooseDay(_ app: XCUIApplication, _ title: String) {
        let look = app.buttons["dayLook"].firstMatch
        if look.label == title { look.tap() }
        sleep(1)
    }

    private func choose(_ app: XCUIApplication, _ layout: String) {
        app.buttons["viewMenu"].firstMatch.tap()
        XCTAssertTrue(app.buttons[layout].firstMatch.waitForExistence(timeout: 5))
        app.buttons[layout].firstMatch.tap()
        sleep(1)
    }

    /// The page as it opens, a little scrolled (the rows under the bar) and at its end.
    private func look(_ app: XCUIApplication, _ name: String, steps: Int = 3) {
        sleep(1)
        check(app, name)
        guard steps > 1 else { return }
        // on the iPad the column of the task or the page beside the sidebar
        let x = isPad ? (app.buttons["saveTask"].exists ? 0.85 : 0.6) : 0.5
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.62))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        check(app, name + "-scrolled")
        guard steps > 2 else { return }
        for _ in 0..<3 { from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -420)), withVelocity: .fast, thenHoldForDuration: 0) }
        sleep(1)
        check(app, name + "-end")
    }

    private func check(_ app: XCUIApplication, _ name: String) {
        let name = "\(isPad ? "ipad-" : "")\(prefix)\(name)"
        let picture = XCUIScreen.main.screenshot()
        if let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? IPadScreenshotCase.upright(picture).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            LayoutCheck.write(app, name, to: folder)
        }
        guard let findings = try? LayoutCheck.findings(in: app) else { return XCTFail("\(name): no snapshot") }
        wrong += findings.filter(\.isWrong).map { "\(name) – \($0)" }
    }
}
