import MatTestSupport
import XCTest

/// The iPad's layout with the demo list (`MATDO_DEMO=1`, a MatCloud in memory; `SCREENSHOT_CLASS=IPadScreenshotTests`, on an iPad simulator of its
/// own): the sidebar beside Heute, a task in the column at the right, the quick add by ⌘N, a project as a board and as a calendar across the width,
/// ⌘2 Demnächst – held across and upright, light and dark – and a narrow window with the tabs of the phone (`MATDO_NARROW=1`).
final class IPadScreenshotTests: IPadScreenshotCase {
    override var prefix: String { "MATDO_" }

    // MatTestSupport starts the app
    override class func setUp() {
        super.setUp()
        _ = XCUIApplication.noWaitForCrashReports
    }

    private func launchDemo(_ look: String, narrow: Bool = false) -> XCUIApplication {
        launch(look, narrow: narrow, extra: ["MATDO_DEMO": "1", "MATDO_NO_ASK": "1", "MATDO_SHOW": "demo-cloud"])
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        shot(app, name)
        LayoutCheck.write(app, name, to: environment["SCREENSHOT_DIR"])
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
        keep(app, "ipad-30-narrow")
    }

    /// Signing in on the iPad (as `ScreenshotTests.test19SignIn`): its texts say iPad, the page of the server opens over the sheet, and the settings with Über.
    func test6SignIn() throws {
        let app = launch("light", extra: ["MATDO_RESET": "1", "MATDO_NO_ASK": "1", "MATDO_SIGN_IN_AT": "demo.matdo.invalid", "MATDO_SIGN_IN_PAGE": "1", "MATDO_SIGNS_IN": "8"])
        XCTAssertTrue(app.buttons["chooseCloud"].waitForExistence(timeout: 30))
        sleep(1)
        keep(app, "ipad-40-welcome")
        app.buttons["chooseCloud"].tap()
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-41-sign-in")
        app.buttons["connect"].tap()
        XCTAssertTrue(item(app, "pageCode").waitForExistence(timeout: 10))
        sleep(1)
        keep(app, "ipad-42-sign-in-page")
        XCTAssertTrue(item(app, "task").waitForExistence(timeout: 40), "the list of the account")
        item(app, "sidebar.settings").tap()
        XCTAssertTrue(app.buttons["connection"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-43-settings")
    }

    /// A team on the iPad, on a test MatDo that has one (`MATDO_SERVER` + `MATDO_TOKEN`; skipped without; as `ParityScreenshotTests` on the phone): a task of
    /// its project beside the list, who takes turns on a page of the column, then the team and its cleaning plan. Nothing is changed.
    func test7Team() throws {
        try XCTSkipIf((ProcessInfo.processInfo.environment["MATDO_TOKEN"] ?? "").isEmpty, "no test MatDo with a team")
        let app = launch("light", extra: ["MATDO_NO_ASK": "1", "MATDO_SHOW": "test-matdo"])
        XCUIDevice.shared.orientation = .landscapeLeft
        let household = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sidebar.project' AND label CONTAINS 'Haushalt'")).firstMatch
        XCTAssertTrue(household.waitForExistence(timeout: 30), "the project of the team")
        household.tap()
        let bath = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'task' AND label CONTAINS 'Bad putzen'")).firstMatch
        XCTAssertTrue(bath.waitForExistence(timeout: 10))
        bath.tap()
        XCTAssertTrue(app.buttons["saveTask"].firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        keep(app, "ipad-50-team-task")
        let turns = item(app, "rotation")
        for _ in 0..<3 where !(turns.exists && turns.isHittable) {
            item(app, "title").swipeUp()
            sleep(1)
        }

        XCTAssertTrue(turns.waitForExistence(timeout: 5), "who takes turns")
        turns.tap()
        sleep(1)
        keep(app, "ipad-51-turns-column")
        app.buttons["projectMenu"].firstMatch.tap()
        sleep(1)
        keep(app, "ipad-52-project-menu")
        app.buttons["Team und Mitglieder"].firstMatch.tap()
        XCTAssertTrue(item(app, "member").waitForExistence(timeout: 10), "the members")
        sleep(1)
        keep(app, "ipad-53-team")
        let plan = item(app, "putzplan")
        for _ in 0..<3 where !(plan.exists && plan.isHittable) {
            app.swipeUp()
            sleep(1)
        }

        plan.tap()
        sleep(3)
        keep(app, "ipad-54-plan")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        keep(app, "ipad-55-plan-upright")

        // the row chosen: its tag, too, is white on the red
        XCUIDevice.shared.orientation = .landscapeLeft
        let phone = app.descendants(matching: .any).matching(identifier: "sidebar.label").firstMatch
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        phone.tap()
        sleep(1)
        keep(app, "ipad-56-label")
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
        keep(app, "ipad-14-dropped-section")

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
        keep(app, "ipad-15-dropped-board")
    }

    /// The page of a task beside the list: going on to another task saves what was changed, closing it asks. And the page of a project that is deleted makes
    /// room for another one – as the root of its stack it cannot go by itself.
    func test5TaskBesideTheList() throws {
        let app = launchDemo("light")
        XCUIDevice.shared.orientation = .landscapeLeft
        let row = { (title: String) in
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'task' AND label CONTAINS %@", title)).firstMatch
        }
        XCTAssertTrue(row("Milch kaufen").waitForExistence(timeout: 30))
        sleep(1)
        row("Milch kaufen").tap()
        let title = item(app, "title")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(" und Brot")
        row("Mama anrufen").tap()
        XCTAssertTrue(row("Milch kaufen und Brot").waitForExistence(timeout: 5), "saved without a tap on Speichern")

        // the list's buttons stand on its side, the task's above the task
        let save = app.buttons["saveTask"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertLessThan(app.buttons["viewMenu"].firstMatch.frame.maxX, item(app, "title").frame.minX)
        XCTAssertGreaterThan(save.frame.minX, item(app, "title").frame.minX)

        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(" und Papa")

        // a page pushed in the column, and back: what was typed is still there
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Labels'")).allElementsBoundByIndex.last { $0.frame.minX > app.frame.width * 0.6 }?.tap()
        XCTAssertTrue(app.textFields["newLabel"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-24-labels-column")
        app.navigationBars["Labels"].buttons.firstMatch.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        app.buttons["cancelTask"].firstMatch.tap()
        let discard = app.buttons["Verwerfen"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "the question")
        sleep(1)
        keep(app, "ipad-19-discard")
        discard.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5), "the column closes")
        XCTAssertFalse(row("Mama anrufen und Papa").exists)

        let trip = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sidebar.project' AND label CONTAINS 'Urlaub'")).firstMatch
        trip.tap()
        XCTAssertTrue(app.navigationBars["Urlaub Gardasee"].waitForExistence(timeout: 5))
        app.buttons["projectMenu"].firstMatch.tap()
        app.buttons["Projekt löschen"].firstMatch.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Projekt löschen'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        sleep(1)
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Projekte"].staticTexts["Projekte"].waitForExistence(timeout: 5), "no page without a name")
        XCTAssertFalse(trip.exists)
        sleep(1)
        keep(app, "ipad-20-projects")

        // a page pushed onto that one: whole, and its tasks open, too (the column hung on the first page of the stack once)
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'project' AND label CONTAINS 'Arbeit'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Arbeit"].waitForExistence(timeout: 5))
        XCTAssertTrue(row("Steuererklärung").waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-21-pushed-across")
        reachesTheBottom(app)
        row("Steuererklärung").tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5), "a task of a pushed page opens")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        keep(app, "ipad-22-pushed-upright")
        isBesideTheTask(app, app.navigationBars["Arbeit"].staticTexts["Arbeit"].firstMatch)
        isBesideTheTask(app, row("Steuererklärung"))
        app.buttons["cancelTask"].firstMatch.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)

        // the search: its field stays with the list
        item(app, "sidebar.search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Mama")
        XCTAssertTrue(row("Mama anrufen").waitForExistence(timeout: 5))
        row("Mama anrufen").tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-23-search-task")
        isBesideTheTask(app, field)

        // and a filter pushed from there, after the keyboard of the search
        app.buttons["cancelTask"].firstMatch.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        app.buttons["Text löschen"].firstMatch.tap()
        sleep(1)
        keep(app, "ipad-25-search-empty")
        let filter = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Nächste 7 Tage'")).allElementsBoundByIndex
            .last { $0.frame.minX > app.frame.width * 0.25 }
        filter?.tap()
        XCTAssertTrue(app.navigationBars["Nächste 7 Tage"].waitForExistence(timeout: 5), "the filter opens")
        sleep(1)
        keep(app, "ipad-26-pushed-filter")
        reachesTheBottom(app)
    }

    /// All tasks from the search as a board with a column per project and as a calendar, upright too.
    func test8AllTasks() throws {
        let app = launchDemo("light")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(item(app, "sidebar.search").waitForExistence(timeout: 30))
        item(app, "sidebar.search").tap()
        let all = app.staticTexts.matching(NSPredicate(format: "label == 'Alle Aufgaben'")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(app.navigationBars["Alle Aufgaben"].waitForExistence(timeout: 5))
        for (layout, id, name) in [("Kanban", "board", "ipad-40-all-board"), ("Kalender", "calendar", "ipad-41-all-calendar")] {
            app.buttons["viewMenu"].firstMatch.tap()
            let choice = app.buttons[layout].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), "Ansicht offers \(layout)")
            choice.tap()
            XCTAssertTrue(item(app, id).waitForExistence(timeout: 5))
            sleep(1)
            keep(app, name)
        }

        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        keep(app, "ipad-42-all-calendar-upright")
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    /// A page pushed after the keyboard on the screen was up (`matPushedPage`): iPadOS laid it out as if the keyboard were still there. It shows only when the
    /// simulator has that keyboard, not in the first test after a start.
    private func reachesTheBottom(_ app: XCUIApplication) {
        XCTAssertGreaterThan(app.buttons["add"].firstMatch.frame.maxY, app.frame.height * 0.85, "the page reaches the bottom of the screen")
    }

    /// What belongs to the page stands over the page, not over the task in the column beside it.
    private func isBesideTheTask(_ app: XCUIApplication, _ element: XCUIElement) {
        XCTAssertTrue(element.exists, "\(element)")
        XCTAssertLessThan(element.frame.maxX, app.buttons["checkTask"].firstMatch.frame.minX, "\(element)")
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
        keep(app, "ipad-01-today-across-\(look)")

        // a task: the column at the right, the list stays beside it
        item(app, "task").tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5), "the task opens beside the list")
        sleep(1)
        keep(app, "ipad-02-task-across-\(look)")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        keep(app, "ipad-03-task-upright-\(look)")
        XCTAssertTrue(app.buttons["saveTask"].exists, "the task stays open when the iPad is turned")
        isBesideTheTask(app, app.navigationBars["Heute"].staticTexts["Heute"].firstMatch)
        isBesideTheTask(app, item(app, "task"))
        app.buttons["cancelTask"].firstMatch.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5), "the column closes")
        sleep(1)
        keep(app, "ipad-04-today-upright-\(look)")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)

        // ⌘N: the quick add, a sheet of a form's size
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5), "⌘N opens the quick add")
        app.textViews.firstMatch.typeText("Rasen mähen morgen 10 Uhr #Haus")
        sleep(1)
        keep(app, "ipad-05-quick-add-across-\(look)")
        app.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForNonExistence(timeout: 5), "the quick add closes")

        // a project from the sidebar as a board, then as a calendar: the width is used
        let home = app.staticTexts["Haus und Garten"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        keep(app, "ipad-06-project-across-\(look)")
        menu.tap()
        app.buttons["Kanban"].firstMatch.tap()
        XCTAssertTrue(item(app, "board").waitForExistence(timeout: 5))
        sleep(1)
        keep(app, "ipad-07-board-across-\(look)")
        // the head of a column with a menu is as high as one without: the cards begin on one line
        let tops = ["Müll rausbringen", "Gartenhaus streichen"].map { title in
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'boardCard' AND label CONTAINS %@", title)).firstMatch.frame.minY
        }
        XCTAssertEqual(tops[0], tops[1], accuracy: 1)
        menu.tap()
        app.buttons["Kalender"].firstMatch.tap()
        XCTAssertTrue(item(app, "calendar").waitForExistence(timeout: 5))
        let month = app.buttons["Monat"].firstMatch
        if month.waitForExistence(timeout: 3) && !month.isSelected {
            month.tap()
        }
        sleep(1)
        keep(app, "ipad-08-calendar-across-\(look)")
        let days = app.descendants(matching: .any).matching(identifier: "calendarDay")
        XCTAssertGreaterThan(days.element(boundBy: 6).frame.maxX, item(app, "calendar").frame.midX, "the month takes what the day beside it leaves")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        keep(app, "ipad-09-calendar-upright-\(look)")
        // nothing of the month is cut off
        let page = item(app, "calendar").frame
        for button in ["calendarBack", "calendarNext"] {
            XCTAssertTrue(app.buttons[button].isHittable, button)
            XCTAssertLessThanOrEqual(app.buttons[button].frame.maxX, page.maxX, button)
        }
        XCTAssertTrue(days.firstMatch.isHittable, "the first Monday")
        // back to the list (the layout is a field of the project)
        menu.tap()
        app.buttons["Liste"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)

        // ⌘2 Demnächst
        app.typeKey("2", modifierFlags: .command)
        sleep(2)
        keep(app, "ipad-10-upcoming-across-\(look)")

        // the rows with a number are chosen too (a badge after the tag made them deaf)
        item(app, "sidebar.inbox").tap()
        XCTAssertTrue(app.navigationBars["Eingang"].waitForExistence(timeout: 5), "Eingang of the sidebar")
        item(app, "sidebar.today").tap()
        XCTAssertTrue(app.navigationBars["Heute"].waitForExistence(timeout: 5), "Heute of the sidebar")

        // the settings: a sheet of a form's size; the last row of the sidebar, on a lower screen below its edge
        if !item(app, "sidebar.settings").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.3)))
        }
        XCTAssertTrue(item(app, "sidebar.settings").waitForExistence(timeout: 5))
        item(app, "sidebar.settings").tap()
        sleep(2)
        keep(app, "ipad-11-settings-across-\(look)")
    }
}
