import MatTestSupport
import XCTest

/// The iPad's layout with the demo list (`MATDO_DEMO=1`, a ThixCloud in memory; `SCREENSHOT_CLASS=IPadScreenshotTests`, on an iPad simulator of its
/// own): the sidebar beside Heute, a task in the column at the right, the quick add by ⌘N, a project as a board and as a calendar across the width,
/// ⌘2 Demnächst – held across and upright, light and dark – and a narrow window with the tabs of the phone (`MATDO_NARROW=1`).
final class IPadScreenshotTests: IPadScreenshotCase {
    override var prefix: String { "MATDO_" }

    private func launchDemo(_ look: String, narrow: Bool = false) -> XCUIApplication {
        launch(look, narrow: narrow, extra: ["MATDO_DEMO": "1", "MATDO_NO_ASK": "1", "MATDO_SHOW": "demo-cloud"])
    }

    func test1Light() throws {
        tour("light")
    }

    func test2Dark() throws {
        tour("dark")
    }

    func test3Narrow() throws {
        let app = launchDemo("light", narrow: true)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "a narrow window shows the tabs")
        XCTAssertFalse(item(app, "sidebar.today").exists)
        XCTAssertTrue(item(app, "task").waitForExistence(timeout: 30))
        sleep(1)
        shot(app, "ipad-30-narrow")
    }

    /// Drag and drop (`TaskDrag`): a task of Heute onto a project of the sidebar, then a task of a project's list onto another section, a long press
    /// that only opens the menu (the list takes taps again), a card of the board onto a card of another column. While the task is
    /// held over its target the test writes `<SCREENSHOT_DIR>/<name>.hold` – a screenshot of the simulator taken from outside then shows the target lit
    /// (XCUITest itself waits until the gesture is over).
    func test4Drag() throws {
        let app = launchDemo("light")
        XCUIDevice.shared.orientation = .landscapeLeft
        let bike = app.staticTexts["Fahrrad reparieren"].firstMatch
        expect(bike, in: app, "ipad-12-drag", timeout: 30)
        sleep(1)

        // onto "Arbeit" of the sidebar: it moves into that project
        let work = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sidebar.project' AND label CONTAINS 'Arbeit'")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 5), "the project in the sidebar")
        hold("ipad-12-drag-sidebar")
        bike.press(forDuration: 1.2, thenDragTo: work, withVelocity: .slow, thenHoldForDuration: 5)
        sleep(1)
        work.tap()
        XCTAssertTrue(app.navigationBars["Arbeit"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fahrrad reparieren"].waitForExistence(timeout: 5), "dropped onto Arbeit: the task is in it")

        // a project's list: from Planung onto a task of Draußen – into that section, before that task
        let home = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sidebar.project' AND label CONTAINS 'Haus und Garten'")).firstMatch
        home.tap()
        let shed = app.staticTexts["Gartenhaus streichen"].firstMatch
        let hedge = app.staticTexts["Hecke schneiden"].firstMatch
        XCTAssertTrue(shed.waitForExistence(timeout: 5))
        XCTAssertTrue(hedge.exists)
        let outside = app.staticTexts["Draußen"].firstMatch
        XCTAssertLessThan(shed.frame.minY, outside.frame.minY, "Gartenhaus streichen is in Planung, above Draußen")
        sleep(1)
        hold("ipad-13-drag-section")
        shed.press(forDuration: 1.2, thenDragTo: hedge, withVelocity: .default, thenHoldForDuration: 5)
        sleep(2)
        XCTAssertGreaterThan(shed.frame.minY, outside.frame.minY, "dropped onto Hecke schneiden: Gartenhaus streichen is in Draußen")
        XCTAssertLessThan(shed.frame.minY, hedge.frame.minY, "before Hecke schneiden (the manual order)")
        shot(app, "ipad-14-dropped-section")

        // a long press without a drag (the menu) leaves nothing of a drag over the list: a tap still opens a task
        hedge.press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Bearbeiten"].firstMatch.waitForExistence(timeout: 5), "the menu of the task")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.95)).tap()
        XCTAssertTrue(app.buttons["Bearbeiten"].firstMatch.waitForNonExistence(timeout: 5), "the menu closes")
        // no wait of its own: a lift that did not move is over after 1.5 s (`TaskDrag.stillLimit`), before the menu is closed
        hedge.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5), "a tap opens the task")
        app.buttons["cancelTask"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5), "the task closes")
        sleep(1)

        // the board: a card onto a card of another column goes into that section, before it
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["Kanban"].firstMatch.tap()
        XCTAssertTrue(item(app, "board").waitForExistence(timeout: 5))
        let card = { (title: String) in
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'boardCard' AND label CONTAINS %@", title)).firstMatch
        }
        let bin = card("Müll rausbringen")
        let fence = card("Angebote für Zaun einholen")
        XCTAssertTrue(bin.waitForExistence(timeout: 5))
        sleep(1)
        hold("ipad-18-drag-board")
        // XCUITest's press on a card of the board (a scroll view across) now and then starts no drag at all (the app is not asked for the item):
        // once more then
        for _ in 0..<2 where abs(bin.frame.midX - fence.frame.midX) > 40 {
            bin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 1.2, thenDragTo: fence.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)), withVelocity: .slow, thenHoldForDuration: 5)
            sleep(2)
        }
        XCTAssertEqual(bin.frame.midX, fence.frame.midX, accuracy: 40, "in the column of Planung")
        XCTAssertLessThan(bin.frame.minY, fence.frame.minY, "before the card it was dropped on")
        shot(app, "ipad-15-dropped-board")
    }

    /// The sign for a screenshot taken from outside while a drag holds still (`xcrun simctl io <udid> screenshot` on the Mac).
    private func hold(_ name: String) {
        guard let folder = environment["SCREENSHOT_DIR"], !folder.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder + "/" + name + ".hold", contents: Data())
    }

    private func tour(_ look: String) {
        let app = launchDemo(look)
        XCUIDevice.shared.orientation = .landscapeLeft
        expect(item(app, "task"), in: app, "ipad-01-today-across-\(look)", timeout: 30)
        XCTAssertTrue(item(app, "sidebar.today").waitForExistence(timeout: 5), "held across, the sidebar is shown")
        sleep(1)
        shot(app, "ipad-01-today-across-\(look)")

        // a task: the column at the right, the list stays beside it
        item(app, "task").tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5), "the task opens beside the list")
        sleep(1)
        shot(app, "ipad-02-task-across-\(look)")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        if !app.buttons["saveTask"].exists {
            item(app, "task").tap()
            sleep(2)
        }
        shot(app, "ipad-03-task-upright-\(look)")
        app.buttons["cancelTask"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5), "the column closes")
        sleep(1)
        shot(app, "ipad-04-today-upright-\(look)")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)

        // ⌘N: the quick add, a sheet of a form's size
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5), "⌘N opens the quick add")
        app.textViews.firstMatch.typeText("Rasen mähen morgen 10 Uhr #Haus")
        sleep(1)
        shot(app, "ipad-05-quick-add-across-\(look)")
        app.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForNonExistence(timeout: 5), "the quick add closes")

        // a project from the sidebar as a board, then as a calendar: the width is used
        let home = app.staticTexts["Haus und Garten"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        shot(app, "ipad-06-project-across-\(look)")
        menu.tap()
        app.buttons["Kanban"].firstMatch.tap()
        XCTAssertTrue(item(app, "board").waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "ipad-07-board-across-\(look)")
        menu.tap()
        app.buttons["Kalender"].firstMatch.tap()
        XCTAssertTrue(item(app, "calendar").waitForExistence(timeout: 5))
        let month = app.buttons["Monat"].firstMatch
        if month.waitForExistence(timeout: 3) && !month.isSelected {
            month.tap()
        }
        sleep(1)
        shot(app, "ipad-08-calendar-across-\(look)")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shot(app, "ipad-09-calendar-upright-\(look)")
        // back to the list (the layout is a field of the project)
        menu.tap()
        app.buttons["Liste"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)

        // ⌘2 Demnächst
        app.typeKey("2", modifierFlags: .command)
        sleep(2)
        shot(app, "ipad-10-upcoming-across-\(look)")

        // the rows with a number are chosen too (a badge after the tag made them deaf)
        item(app, "sidebar.inbox").tap()
        XCTAssertTrue(app.navigationBars["Eingang"].waitForExistence(timeout: 5), "Eingang of the sidebar")
        item(app, "sidebar.today").tap()
        XCTAssertTrue(app.navigationBars["Heute"].waitForExistence(timeout: 5), "Heute of the sidebar")

        // the settings: a sheet of a form's size
        item(app, "sidebar.settings").tap()
        sleep(2)
        shot(app, "ipad-11-settings-across-\(look)")
    }
}
