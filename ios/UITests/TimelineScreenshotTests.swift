import MatTestSupport
import XCTest

/// The timeline of the day in Heute (a full day of the demo list, `MATDO_DAY=1`): the switch, a task dragged into the day, its lower edge, free time, a tap; light
/// on the phone in German, dark in English, and beside the sidebar on an iPad. `SCREENSHOT_DIR` is where the PNGs go.
final class TimelineScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ language: String, _ locale: String, _ look: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale] + extra
        app.launchEnvironment["MATDO_DEMO"] = "1"
        app.launchEnvironment["MATDO_DAY"] = "1"
        app.launchEnvironment["MATDO_NO_ASK"] = "1"
        app.launchEnvironment["MATDO_APPEARANCE"] = look
        app.launch(for: self)
        return app
    }

    private func item(_ app: XCUIApplication, _ identifier: String, _ title: String? = nil) -> XCUIElement {
        let all = app.descendants(matching: .any).matching(identifier: identifier)
        return (title.map { all.matching(NSPredicate(format: "label CONTAINS %@", $0)) } ?? all).firstMatch
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? IPadScreenshotCase.upright(screenshot).write(to: URL(fileURLWithPath: folder).appendingPathComponent((isPad ? "ipad-" : "") + name + ".png"))
            LayoutCheck.write(app, (isPad ? "ipad-" : "") + name, to: folder)
        }
    }

    /// The switch between the list and the timeline: a tap right after the iPad was turned does not always arrive.
    private func choose(_ look: XCUIElement, _ title: String) {
        for _ in 0..<3 {
            // the button leads to the other one: it no longer says the one that is shown
            guard look.label == title else { return }
            look.tap()
            sleep(1)
        }
        if look.label != title { return }
        XCTFail("\(title) was not chosen")
    }

    /// Carries a task to a place. XCUITest's press sometimes opens the menu of a long press instead of lifting the task (as `IPadScreenshotTests` at the board):
    /// the menu is closed then and the task lifted once more.
    private func carry(_ app: XCUIApplication, _ from: XCUICoordinate, to: XCUICoordinate, until done: () -> Bool) {
        for hold in [0.6, 0.55, 0.7, 0.9] {
            from.press(forDuration: hold, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 1)
            sleep(1)
            if done() { return }
            if app.buttons["Bearbeiten"].firstMatch.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.12)).tap()
                sleep(1)
            }
        }
    }

    func test1Day() throws {
        let app = launch("de", "de_DE", "light")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        let look = app.buttons["dayLook"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        choose(look, "Zeitleiste")
        let report = item(app, "dayBlock", "Bericht für Anna")
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(item(app, "dayCard", "Rechnungen prüfen").exists, "a task without a time stands beside the day")
        XCTAssertTrue(item(app, "dayCard", "Steuererklärung").exists, "an overdue one, too")
        let meeting = item(app, "dayBlock", "Team-Meeting")
        XCTAssertEqual(meeting.frame.width, report.frame.width, accuracy: 6, "at the same time: side by side")
        XCTAssertLessThan(meeting.frame.maxX, report.frame.minX + 1)
        sleep(1)
        shot(app, "60-day")

        // into the day: it gets the time of the place it is dropped on
        let bill = item(app, "dayCard", "Rechnungen prüfen")
        let planned = item(app, "dayBlock", "Rechnungen prüfen")
        carry(app, bill.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)),
              to: report.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 22))) { planned.exists }
        XCTAssertTrue(planned.exists, "dropped into the day")
        shot(app, "61-dropped")

        // a repeating one: only this time
        let start = meeting.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        let top = meeting.frame.minY
        carry(app, start, to: start.withOffset(CGVector(dx: 0, dy: -64))) {
            shot(app, "62-only-this-time")
            return meeting.frame.minY < top - 20
        }
        XCTAssertLessThan(meeting.frame.minY, top - 20, "moved to an earlier time")

        // the lower edge: how long it takes
        let before = report.frame.height
        let edge = report.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: -6))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 0, dy: 34)))
        sleep(1)
        XCTAssertGreaterThan(report.frame.height, before + 15, "longer")
        shot(app, "63-longer")

        // free time: a new task there (what is over is not offered: from 17:00 on the demo's day has none left)
        if Calendar.current.component(.hour, from: Date()) < 17 {
            item(app, "dayGap").tap()
            let text = app.textViews["quickText"]
            XCTAssertTrue(text.waitForExistence(timeout: 5))
            text.typeText("Lesen 30 Min.")
            sleep(1)
            shot(app, "64-free-time")
            app.buttons["addTask"].tap()
            sleep(1)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(item(app, "dayBlock", "Lesen").waitForExistence(timeout: 5), "at the free time")
        } else {
            XCTAssertFalse(item(app, "dayGap").exists, "free time that is over")
        }

        // a tap opens the task; its date sheet has the length
        report.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)).tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "65-task")
    }

    func test2Dark() throws {
        let app = launch("en", "en_US", "dark")
        if isPad { XCUIDevice.shared.orientation = .portrait }
        let look = app.buttons["dayLook"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        choose(look, "List")
        sleep(1)
        shot(app, "66-list-dark")
        choose(look, "Timeline")
        XCTAssertTrue(item(app, "dayBlock").waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "67-day-dark")
        app.swipeUp()
        sleep(1)
        shot(app, "68-day-evening-dark")
        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("Report tomorrow 9-10:30 p1")
        sleep(1)
        shot(app, "69-quick-dark")
        app.buttons["quickDate"].firstMatch.tap()
        sleep(1)
        shot(app, "70-schedule-dark")
    }

    /// Larger letters: the hours grow with them.
    func test3LargeLetters() throws {
        let app = launch("de", "de_DE", "light", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
        let look = app.buttons["dayLook"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        choose(look, "Zeitleiste")
        XCTAssertTrue(item(app, "dayBlock").waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "71-day-large")
        // two tasks beside each other: the narrowest place for their times
        item(app, "dayBlock", "Tabletten").press(forDuration: 0.05, thenDragTo: look)
        sleep(1)
        shot(app, "72-day-large-columns")
    }
}
