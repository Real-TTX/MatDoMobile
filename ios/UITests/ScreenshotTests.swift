import XCTest

/// Walks through MatDo and keeps a screenshot of every screen (light and dark): a MatCloud list in memory with sample tasks (`MATDO_DEMO=1`), and with `MATDO_SERVER` + `MATDO_TOKEN` a test MatDo beside it. `SCREENSHOT_DIR` is where
/// the PNGs go.
final class ScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(reset: Bool = false, appearance: String = "light", show: String? = nil, gallery: Int? = nil,
                        extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(environment["SCREENSHOT_LANGUAGE"] ?? "de"))", "-AppleLocale", environment["SCREENSHOT_LOCALE"] ?? "de_DE"]
        if let size = environment["SCREENSHOT_SIZE"], !size.isEmpty { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        // no question of the system over the list
        app.launchEnvironment["MATDO_NO_ASK"] = "1"
        if reset {
            app.launchEnvironment["MATDO_RESET"] = "1"
        } else {
            for (name, value) in environment where name.hasPrefix("MATDO_") {
                app.launchEnvironment[name] = value
            }

            app.launchEnvironment["MATDO_DEMO"] = "1"
            app.launchEnvironment["MATDO_NO_ASK"] = "1"

            if let show {
                app.launchEnvironment["MATDO_SHOW"] = show
            }
        }

        app.launchEnvironment.merge(extra) { _, new in new }
        app.launchEnvironment["MATDO_APPEARANCE"] = appearance
        if let gallery {
            app.launchEnvironment["MATDO_WIDGET_GALLERY"] = "\(gallery)"
        }

        app.launch(for: self)
        return app
    }

    func test1Welcome() throws {
        let app = launch(reset: true)
        XCTAssertTrue(app.buttons["chooseCloud"].waitForExistence(timeout: 10))
        shot(app, "01-welcome")
        app.buttons["chooseCloud"].tap()
        XCTAssertTrue(app.textFields["server"].waitForExistence(timeout: 5))
        shot(app, "01b-sign-in-cloud")
    }

    /// Signing in: an address that is none, the code above the page of the server, the way back to the address – and the app goes on by itself, also while that
    /// page is open. (The page is one of a server that does not exist, so there is nothing on it.)
    func test19SignIn() throws {
        let app = launch(reset: true, extra: ["MATDO_SIGN_IN_AT": "demo.matdo.invalid", "MATDO_SIGN_IN_PAGE": "1", "MATDO_SIGNS_IN": "14"])
        XCTAssertTrue(app.buttons["chooseCloud"].waitForExistence(timeout: 10))
        app.buttons["chooseCloud"].tap()
        let field = app.textFields["server"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(" x")
        XCTAssertTrue(item(app, "addressProblem").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connect"].isEnabled)
        sleep(1)
        shot(app, "35-sign-in-address")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        XCTAssertFalse(item(app, "addressProblem").exists)
        app.buttons["connect"].tap()
        XCTAssertTrue(item(app, "pageCode").waitForExistence(timeout: 10), "the page of the server, with the code above it")
        sleep(2)
        shot(app, "36-sign-in-page")
        // its cross; what it is called depends on the version of iOS
        app.buttons.matching(NSPredicate(format: "label IN {'Fertig', 'Schließen', 'Done', 'Close'}")).firstMatch.tap()
        XCTAssertTrue(app.buttons["changeAddress"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "37-sign-in-code")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Abbrechen'")).count, 1, "one way out, and one back to the address")
        app.buttons["changeAddress"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "demo.matdo.invalid")
        app.buttons["connect"].tap()
        XCTAssertTrue(item(app, "pageCode").waitForExistence(timeout: 10))
        XCTAssertTrue(row(app, "Milch kaufen").waitForExistence(timeout: 40), "the list of the account")
        XCTAssertTrue(item(app, "pageCode").waitForNonExistence(timeout: 10), "the page closes by itself")
    }

    private func item(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The first start without an account: one tap makes a list on this iPhone and opens Heute.
    func test5Local() throws {
        try localTour(appearance: "light", suffix: "")
    }

    func test6LocalDark() throws {
        try localTour(appearance: "dark", suffix: "-dark")
    }

    private func localTour(appearance: String, suffix: String) throws {
        let app = launch(reset: true, appearance: appearance)
        let start = app.buttons["startLocal"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "12-local-welcome" + suffix)
        start.tap()
        XCTAssertTrue(app.buttons["add"].firstMatch.waitForExistence(timeout: 10), "Heute opens")
        XCTAssertTrue(app.tabBars.buttons.element(boundBy: 0).isSelected)
        sleep(1)
        shot(app, "13-local-today-empty" + suffix)

        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("Blumen gießen heute um 18 Uhr jeden Tag @haus p2")
        sleep(1)
        app.buttons["addTask"].tap()
        sleep(1)
        text.tap()
        text.typeText("Zahnarzt anrufen heute p1")
        app.buttons["addTask"].tap()
        sleep(1)
        app.swipeDown(velocity: .fast)
        if app.navigationBars.buttons.element(boundBy: 0).exists && app.textViews["quickText"].exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        let task = app.descendants(matching: .any).matching(identifier: "task").firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 5), "the task is on Heute")
        sleep(1)
        shot(app, "14-local-today" + suffix)

        app.buttons["settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "15-local-settings" + suffix)
        app.buttons["connection"].firstMatch.tap()
        XCTAssertTrue(app.buttons["deleteList"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "16-local-list" + suffix)

        // the sync with MatCloud: switched on, the sign-in opens (the demo cloud would answer – the tour stops at the address)
        app.switches["cloudSync"].coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["server"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "16b-local-sync" + suffix)
    }

    /// The widgets as the extension draws them (the app's gallery of them, fed from the demo list): home screen and lock screen, light and dark.
    func test7Widgets() throws {
        for (appearance, suffix) in [("light", ""), ("dark", "-dark")] {
            for (page, name) in [(1, "17-widgets"), (2, "18-widgets-lock")] {
                let app = launch(appearance: appearance, show: "demo-cloud", gallery: page)
                XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "widgetGallery").firstMatch.waitForExistence(timeout: 20))
                sleep(3)
                // the next start ends this one
                shot(app, name + suffix)
            }
        }
    }

    func test2Tour() throws {
        try tour(appearance: "light", suffix: "", show: "demo-cloud")
    }

    func test3Dark() throws {
        try tour(appearance: "dark", suffix: "-dark", show: "demo-cloud", short: true)
    }

    func test4MatDo() throws {
        try XCTSkipIf((environment["MATDO_TOKEN"] ?? "").isEmpty, "no test MatDo to walk through")
        try tour(appearance: "light", suffix: "-matdo", show: "test-matdo", short: true, quick: "Angebot an Müller morgen um 10 Uhr p2 @telefon")
    }

    private func tour(appearance: String, suffix: String, show: String, short: Bool = false,
                      quick: String = "Mama anrufen morgen um 17 Uhr #Arbeit @telefon p1") throws {
        let app = launch(appearance: appearance, show: show)
        let tabs = app.tabBars.buttons
        let task = app.descendants(matching: .any).matching(identifier: "task").firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 30), "no task on Today")
        sleep(1)
        shot(app, "02-today" + suffix)

        // the quick add with the marks of the parser
        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText(quick)
        sleep(2)
        shot(app, "03-quick-add" + suffix)
        app.buttons["addTask"].tap()
        sleep(1)
        app.swipeDown(velocity: .fast)
        if app.navigationBars.buttons.element(boundBy: 0).exists && app.textViews["quickText"].exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        sleep(1)

        tabs.element(boundBy: 1).tap()
        sleep(1)
        shot(app, "04-upcoming" + suffix)

        if short {
            tabs.element(boundBy: 3).tap()
            sleep(1)
            shot(app, "07-projects" + suffix)
            return
        }

        // a task: its page
        task.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "05-task")
        app.buttons["due"].tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "05b-date")
        app.buttons["dueDone"].tap()
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)

        // the long press menu
        let row = app.descendants(matching: .any).matching(identifier: "task").firstMatch
        row.press(forDuration: 1.2)
        sleep(1)
        shot(app, "06-menu")
        // beside the menu: with large letters it lies in the middle of the screen
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        if app.buttons.matching(identifier: "Dismiss context menu").firstMatch.exists {
            app.buttons.matching(identifier: "Dismiss context menu").firstMatch.tap()
        }
        sleep(1)

        // the menu may still be closing: a tap on the tabs does nothing until it is gone
        tabs.element(boundBy: 2).tap()
        if !app.navigationBars["Eingang"].waitForExistence(timeout: 5) {
            tabs.element(boundBy: 2).tap()
        }
        XCTAssertTrue(app.navigationBars["Eingang"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "06b-inbox")

        tabs.element(boundBy: 3).tap()
        XCTAssertTrue(app.navigationBars["Projekte"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "07-projects")
        app.staticTexts["Haus und Garten"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Haus und Garten"].waitForExistence(timeout: 5), "the page of the project")
        sleep(1)
        shot(app, "08-project")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)

        app.swipeUp()
        sleep(1)
        let completed = app.descendants(matching: .any).matching(identifier: "completed").firstMatch
        if completed.waitForExistence(timeout: 3) {
            completed.tap()
            sleep(1)
            shot(app, "09-completed")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }

        tabs.element(boundBy: 4).tap()
        sleep(1)
        shot(app, "10-search")

        app.buttons["settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "11-settings")
        // the page of the synced list, what disconnecting asks, and Über
        app.buttons["connection"].firstMatch.tap()
        XCTAssertTrue(app.switches["cloudSync"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "11b-synced-list")
        app.switches["cloudSync"].coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.alerts.buttons["Trennen"].firstMatch.waitForExistence(timeout: 5), "it asks first")
        sleep(1)
        shot(app, "11c-disconnect")
        app.alerts.buttons["Abbrechen"].firstMatch.tap()
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let about = item(app, "about")
        for _ in 0..<3 where !about.isHittable { app.swipeUp() }
        sleep(1)
        shot(app, "11d-settings-end")
        about.tap()
        XCTAssertTrue(item(app, "privacyPolicy").waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "11e-about")
    }

    /// Swipe left = "Planen" / "Löschen", the long press menu: a delete really deletes (the row goes, also from the inbox – in 0.1.0 the list only hid
    /// the row: its question was asked by the row the list had taken away), the schedule sheet moves a task and keeps its time.
    func test8SwipeAndSchedule() throws {
        let app = launch(show: "demo-cloud")
        let tabs = app.tabBars.buttons

        // swipe → Löschen → the question → gone, here and in the inbox
        let milk = row(app, "Milch kaufen")
        XCTAssertTrue(milk.waitForExistence(timeout: 30))
        sleep(1)
        bring(milk, in: app)
        swipeOpen(milk)
        XCTAssertTrue(app.buttons["Planen"].firstMatch.waitForExistence(timeout: 5), "the swipe offers Planen")
        shot(app, "19-swipe-actions")
        app.buttons["Löschen"].firstMatch.tap()
        confirmDelete(app)
        XCTAssertTrue(milk.waitForNonExistence(timeout: 5), "the row is gone")
        tabs.element(boundBy: 2).tap()
        XCTAssertTrue(row(app, "Ideen sammeln").waitForExistence(timeout: 5))
        XCTAssertFalse(row(app, "Milch kaufen").exists, "deleted, not hidden: the inbox has it no more")
        tabs.element(boundBy: 0).tap()
        sleep(1)

        // swipe → Planen → the sheet → Morgen: off Heute, in Demnächst tomorrow at its time
        let mama = row(app, "Mama anrufen")
        XCTAssertTrue(mama.waitForExistence(timeout: 5))
        bring(mama, in: app)
        swipeOpen(mama)
        app.buttons["Planen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5), "the schedule sheet opens")
        XCTAssertTrue(app.buttons["schedule.nextWeek"].exists)
        XCTAssertTrue(app.buttons["schedule.none"].exists)
        sleep(1)
        shot(app, "21-schedule")
        app.buttons["schedule.tomorrow"].tap()
        XCTAssertTrue(mama.waitForNonExistence(timeout: 5), "moved off Heute")
        tabs.element(boundBy: 1).tap()
        let moved = app.descendants(matching: .any).matching(identifier: "task")
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", "Mama anrufen", "Morgen", "18:00")).firstMatch
        bring(moved, in: app)
        XCTAssertTrue(moved.waitForExistence(timeout: 5), "tomorrow, still at 18:00")
        tabs.element(boundBy: 0).tap()
        sleep(1)

        // the long press: "Planen" opens the same sheet; "Löschen" asks and deletes
        let pills = row(app, "Tabletten nehmen")
        bring(pills, in: app)
        XCTAssertTrue(pills.waitForExistence(timeout: 5))
        pills.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Planen"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "22-menu")
        app.buttons["Planen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5), "the menu opens the schedule sheet")
        app.buttons["scheduleCancel"].tap()
        sleep(1)

        let bike = row(app, "Fahrrad reparieren")
        bring(bike, in: app)
        XCTAssertTrue(bike.waitForExistence(timeout: 5))
        bike.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Löschen"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Löschen"].firstMatch.tap()
        confirmDelete(app)
        XCTAssertTrue(bike.waitForNonExistence(timeout: 5), "deleted from the menu")
        tabs.element(boundBy: 2).tap()
        XCTAssertTrue(row(app, "Ideen sammeln").waitForExistence(timeout: 5))
        XCTAssertFalse(row(app, "Fahrrad reparieren").exists)

        // Heute › Überfällig › "Verschieben": the sheet of the swipe for all of them, only the day
        tabs.element(boundBy: 0).tap()
        let taxes = row(app, "Steuererklärung abgeben")
        bring(taxes, in: app)
        XCTAssertTrue(taxes.waitForExistence(timeout: 5))
        app.buttons["rescheduleOverdue"].tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5), "Verschieben opens the schedule sheet")
        XCTAssertTrue(app.buttons["schedule.nextWeek"].exists)
        XCTAssertFalse(app.switches["scheduleTime"].exists, "several tasks keep their own times")
        sleep(1)
        shot(app, "21b-reschedule-overdue")
        app.buttons["schedule.tomorrow"].tap()
        XCTAssertTrue(taxes.waitForNonExistence(timeout: 5), "no longer overdue")
        XCTAssertFalse(app.buttons["rescheduleOverdue"].exists, "nothing overdue left")
        tabs.element(boundBy: 1).tap()
        let tomorrow = app.descendants(matching: .any).matching(identifier: "task")
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Steuererklärung abgeben", "Morgen")).firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "moved to tomorrow")
    }

    /// The quick add with its buttons: a suggestion while typing #, a chip switched off, priority, labels, deadline, description, the project with a
    /// section – the task lands as chosen.
    func test10QuickAdd() throws {
        let app = launch(show: "demo-cloud")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("Steuern zahlen morgen p2 #Arb")
        let suggestion = app.buttons["#Arbeit"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "# offers the projects")
        sleep(1)
        shot(app, "03b-quick-suggestions")
        suggestion.tap()
        XCTAssertEqual(text.value as? String, "Steuern zahlen morgen p2 #Arbeit ")

        // the x of the date chip leaves "morgen" in the title – a tap beside the small sign counts, too
        let keep = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "als Text lassen")).firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 8, dy: 16)).tap()
        XCTAssertTrue(app.buttons["readAgain"].waitForExistence(timeout: 5))

        app.buttons["quickPriority"].tap()
        app.buttons["Priorität 1"].tap()
        app.buttons["quickLabels"].tap()
        app.buttons["telefon"].firstMatch.tap()
        app.buttons["labelsDone"].tap()
        app.buttons["quickDeadline"].tap()
        XCTAssertTrue(app.buttons["deadlineDone"].waitForExistence(timeout: 5))
        app.buttons["deadlineDone"].tap()
        let description = app.textFields["quickDescription"].exists ? app.textFields["quickDescription"] : app.textViews["quickDescription"]
        description.tap()
        description.typeText("Belege liegen im Ordner")
        sleep(1)
        shot(app, "03c-quick-buttons")

        app.buttons["quickProject"].tap()
        XCTAssertTrue(app.buttons["Haus und Garten"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "03d-quick-project")
        app.buttons["Haus und Garten"].tap()
        XCTAssertTrue(app.buttons["Planung"].waitForExistence(timeout: 5))
        app.buttons["Planung"].tap()
        XCTAssertTrue(app.buttons["quickProject"].label.contains("Haus und Garten / Planung"), app.buttons["quickProject"].label)
        app.buttons["addTask"].tap()

        // the list has changed under the sheet, which stays as it is: what was made, and the project for the next one
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quickAdded").firstMatch.waitForExistence(timeout: 5), "it says what was made")
        XCTAssertTrue(app.buttons["quickProject"].label.contains("Haus und Garten / Planung"), "the next one goes into the same project")
        text.typeText("Belege scannen")
        app.buttons["quickLabels"].tap()
        let newLabel = app.textFields["newLabel"]
        XCTAssertTrue(newLabel.waitForExistence(timeout: 5))
        newLabel.tap()
        newLabel.typeText("steuer")
        app.buttons["addNewLabel"].tap()
        app.buttons["labelsDone"].tap()
        XCTAssertTrue(app.buttons["quickLabels"].waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "Belege scannen", "a new label is a change of the list, too: what was typed stays")
        sleep(1)
        shot(app, "03f-quick-next")
        // "Fertig" does not leave the second one behind
        app.buttons["quickClose"].tap()

        // on Heute (the page's day: the text's date was switched off), with what was chosen
        let last = row(app, "Belege scannen")
        bring(last, in: app)
        XCTAssertTrue(last.waitForExistence(timeout: 5), "added by \u{201E}Fertig\u{201C}")
        let made = row(app, "Steuern zahlen morgen")
        bring(made, in: app)
        XCTAssertTrue(made.waitForExistence(timeout: 5), "the date words stay in the title")
        made.tap()
        XCTAssertTrue(app.staticTexts["Belege liegen im Ordner"].waitForExistence(timeout: 5) || app.textViews["Belege liegen im Ordner"].exists
                      || app.textFields.matching(NSPredicate(format: "value == %@", "Belege liegen im Ordner")).firstMatch.exists)
        sleep(1)
        shot(app, "03e-quick-made")
    }

    /// A link as a widget opens it, in the app that is running (`XCUIApplication.open` starts it anew: what was typed is gone then). iOS may ask first.
    private func follow(_ link: String) {
        XCUIDevice.shared.system.open(URL(string: link)!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.element(boundBy: 1)
        if ask.waitForExistence(timeout: 3) { ask.tap() }
    }

    /// A widget or a reminder leads somewhere else: what is open makes room, and what was typed in the quick add is there again.
    func test20RouteOverASheet() throws {
        let app = launch(show: "demo-cloud")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        app.buttons["add"].firstMatch.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("Kartons holen")
        // a swipe down does not throw it away
        let bar = app.navigationBars["Neue Aufgabe"]
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        sleep(1)
        XCTAssertEqual(text.value as? String, "Kartons holen")

        follow("matdo://upcoming")
        XCTAssertTrue(text.waitForNonExistence(timeout: 10), "the quick add makes room")
        XCTAssertTrue(app.navigationBars["Demnächst"].waitForExistence(timeout: 5))
        app.buttons["add"].firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "Kartons holen", "what was typed is there again")
        sleep(1)
        shot(app, "03g-quick-again")
        app.buttons["quickClose"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        app.buttons["add"].firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertNotEqual(text.value as? String, "Kartons holen", "Cancel drops it")
        app.buttons["quickClose"].tap()

        // the schedule sheet of a row, and the one of the overdue tasks
        let mama = row(app, "Mama anrufen")
        XCTAssertTrue(mama.waitForExistence(timeout: 5))
        swipeOpen(mama)
        app.buttons["Planen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5))
        follow("matdo://today")
        XCTAssertTrue(app.buttons["dueDone"].waitForNonExistence(timeout: 10), "the schedule sheet makes room")
        let reschedule = app.buttons["rescheduleOverdue"]
        XCTAssertTrue(reschedule.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "02h-overdue-heading")
        // a tap just above the small words counts, too
        reschedule.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -17)).tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5))
        follow("matdo://add")
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the quick add takes its place")
        app.buttons["quickClose"].tap()
    }

    /// The button "Ansicht" beside the settings: show completed on Heute, then a project sorted by priority with its check-offs.
    func test11View() throws {
        let app = launch(show: "demo-cloud")
        let tabs = app.tabBars.buttons
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "Heute has the button Ansicht")
        menu.tap()
        let showCompleted = app.buttons["Erledigte zeigen"].firstMatch
        XCTAssertTrue(showCompleted.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "24-view-menu")
        showCompleted.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "completedSection").firstMatch.waitForExistence(timeout: 5)
                      || app.staticTexts["Heute erledigt"].waitForExistence(timeout: 5), "the check-offs of today show")

        // a project: sorted by priority, with what was checked off
        tabs.element(boundBy: 3).tap()
        let work = app.staticTexts["Arbeit"].firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        work.tap()
        let projectMenu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(projectMenu.waitForExistence(timeout: 5))
        projectMenu.tap()
        app.buttons["Erledigte zeigen"].firstMatch.tap()
        XCTAssertTrue(row(app, "Rechnung bezahlt").waitForExistence(timeout: 5) || app.staticTexts["Rechnung bezahlt"].waitForExistence(timeout: 5),
                      "the project's check-offs show")
        projectMenu.tap()
        let sortBy = app.buttons["Sortieren nach"].firstMatch
        XCTAssertTrue(sortBy.waitForExistence(timeout: 5))
        sortBy.tap()
        app.buttons["Priorität"].firstMatch.tap()
        sleep(1)
        shot(app, "25-view-project")
        XCTAssertTrue(app.buttons["viewMenu"].firstMatch.exists)
    }

    /// A project as a board and a calendar (the layout in "Ansicht", kept with the project): a card moved to the next column by its menu, the calendar's
    /// month with the chosen day, its quick add with that day, the week.
    func test12Layouts() throws {
        try layoutsTour(appearance: "light", suffix: "")
    }

    func test13LayoutsDark() throws {
        try layoutsTour(appearance: "dark", suffix: "-dark")
    }

    private func layoutsTour(appearance: String, suffix: String) throws {
        let app = launch(appearance: appearance, show: "demo-cloud")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        app.tabBars.buttons.element(boundBy: 3).tap()
        let home = app.staticTexts["Haus und Garten"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()

        // the board: chosen in Ansicht
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let board = app.buttons["Kanban"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 5), "Ansicht offers the layouts")
        if suffix.isEmpty {
            shot(app, "26-view-layouts")
        }
        board.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "board").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ohne Abschnitt"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "27-board\(suffix)")
        if suffix.isEmpty {
            // a card into the next column by its menu
            let card = app.descendants(matching: .any).matching(identifier: "boardCard").containing(NSPredicate(format: "label CONTAINS %@", "Müll rausbringen")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            card.press(forDuration: 1.0)
            let next = app.buttons["Nach „Planung“"].firstMatch
            // on a busy Mac the menu takes its time
            XCTAssertTrue(next.waitForExistence(timeout: 30), "the menu moves a card to the next column")
            next.tap()
            sleep(1)
            app.swipeLeft()
            sleep(1)
            shot(app, "27b-board-planung")
        }

        // the calendar: the month, a day chosen, its quick add, the week
        menu.tap()
        let calendar = app.buttons["Kalender"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        calendar.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "calendar").firstMatch.waitForExistence(timeout: 5))
        let month = app.buttons["Monat"].firstMatch
        if month.waitForExistence(timeout: 3) && !month.isSelected {
            month.tap()
        }
        sleep(1)
        shot(app, "28-calendar\(suffix)")
        if suffix.isEmpty {
            let today = app.descendants(matching: .any).matching(identifier: "calendarDay").matching(NSPredicate(format: "selected == true")).firstMatch
            XCTAssertTrue(today.waitForExistence(timeout: 5), "today is chosen")
            XCTAssertGreaterThan(today.frame.width, 36, "the whole day takes a tap, not only its number")
            // beside the number of another day: that day is chosen
            let other = app.descendants(matching: .any).matching(identifier: "calendarDay").matching(NSPredicate(format: "selected == false")).element(boundBy: 9)
            let label = other.label
            other.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "calendarDay").matching(NSPredicate(format: "selected == true AND label == %@", label)).firstMatch
                .waitForExistence(timeout: 5), "a tap at the edge of a day chooses it")
            app.buttons["calendarToday"].firstMatch.tap()
            XCTAssertTrue(today.waitForExistence(timeout: 5))
            today.tap()
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5), "a tap on the chosen day opens the quick add")
            sleep(1)
            shot(app, "28b-calendar-add")
            app.buttons["Abbrechen"].firstMatch.tap()
        }

        app.buttons["Woche"].firstMatch.tap()
        sleep(1)
        shot(app, "29-calendar-week\(suffix)")
        app.buttons["Monat"].firstMatch.tap()

        // back to the list (the demo is seeded anew at every start anyway)
        menu.tap()
        app.buttons["Liste"].firstMatch.tap()
    }

    /// All tasks (the first filter of Projekte) as a board with a column per project and as a calendar; the choice stays with this iPhone.
    func test16AllTasks() throws {
        try allTasksTour(appearance: "light", suffix: "")
    }

    func test17AllTasksDark() throws {
        try allTasksTour(appearance: "dark", suffix: "-dark")
    }

    private func allTasksTour(appearance: String, suffix: String) throws {
        let app = launch(appearance: appearance, show: "demo-cloud")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        app.tabBars.buttons.element(boundBy: 3).tap()
        let all = app.staticTexts["Alle Aufgaben"].firstMatch
        XCTAssertTrue(app.staticTexts["Haus und Garten"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<6 where !all.exists || !all.isHittable { app.swipeUp() }
        sleep(1)
        shot(app, "31-projects-filters\(suffix)")
        all.tap()
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        func choose(_ layout: String) {
            menu.tap()
            let choice = app.buttons[layout].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), "Ansicht offers \(layout)")
            choice.tap()
        }
        if !app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 3) {
            choose("Liste")
        }
        sleep(1)
        shot(app, "32-all-list\(suffix)")

        choose("Kanban")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "board").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Eingang"].firstMatch.waitForExistence(timeout: 5), "the first column is the inbox")
        XCTAssertFalse(app.buttons["boardAddColumn"].exists, "a column is a project, none is added here")
        sleep(1)
        shot(app, "33-all-board\(suffix)")
        if suffix.isEmpty {
            app.swipeLeft()
            sleep(1)
            shot(app, "33b-all-board-next")
        }

        // in again: the choice stayed
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "board").firstMatch.waitForExistence(timeout: 5), "the board stays chosen")

        choose("Kalender")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "calendar").firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "34-all-calendar\(suffix)")
        app.buttons["Woche"].firstMatch.tap()
        sleep(1)
        shot(app, "35-all-calendar-week\(suffix)")
        app.buttons["Monat"].firstMatch.tap()
        choose("Liste")
    }

    func test14BoardTop() throws {
        try boardTop(appearance: "light", suffix: "")
    }

    func test15BoardTopDark() throws {
        try boardTop(appearance: "dark", suffix: "-dark")
    }

    /// Where the board starts (user 11.12.2026: "zu viel Abstand oben drüber"): the board has its title in the bar (it never scrolls up, so a large
    /// title would stay) and starts right under it – entered from the list and again from the projects.
    private func boardTop(appearance: String, suffix: String) throws {
        let app = launch(appearance: appearance, show: "demo-cloud")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "task").firstMatch.waitForExistence(timeout: 30))
        app.tabBars.buttons.element(boundBy: 3).tap()
        let home = app.staticTexts["Haus und Garten"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        let menu = app.buttons["viewMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "30-board-top-list\(suffix)")
        menu.tap()
        app.buttons["Kanban"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "board").firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        assertBoardUnderBar(app)
        shot(app, "30b-board-top-board\(suffix)")

        // back and in again: the board as the project's layout
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "board").firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        assertBoardUnderBar(app)
        shot(app, "30c-board-top-again\(suffix)")
        menu.tap()
        app.buttons["Liste"].firstMatch.tap()
    }

    /// The first column right under the bar: no band where a large title is or was. The picture counts too: the columns were drawn a whole bar lower than
    /// where the frames said they are.
    private func assertBoardUnderBar(_ app: XCUIApplication) {
        let bar = app.navigationBars.firstMatch.frame.maxY
        let head = app.staticTexts["Ohne Abschnitt"].firstMatch.frame.minY
        XCTAssertLessThan(head - bar, 40, "the board starts under the bar (bar ends at \(bar), the first column's head at \(head))")
        // the edge of the column, left of its text and its cards
        let picture = app.screenshot().image
        XCTAssertEqual(color(of: picture, x: 22, y: bar + 30, in: app), color(of: picture, x: 22, y: bar + 200, in: app), "the column is drawn under the bar")
    }

    /// The colour of a point of the screen in a picture of the app.
    private func color(of picture: UIImage, x: CGFloat, y: CGFloat, in app: XCUIApplication) -> [UInt8] {
        guard let image = picture.cgImage else { return [] }
        let scale = CGFloat(image.width) / app.frame.width
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: -(x * scale).rounded(), y: (y * scale).rounded() - CGFloat(image.height) + 1,
                                        width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel
    }

    /// A server signed this iPhone out: no question comes over the list, which goes on being used – the way back in stands above it, and in the settings.
    func test16SignedOut() throws {
        let app = launch(show: "demo-cloud", extra: ["MATDO_DEMO_SIGNED_OUT": "1"])
        let milk = row(app, "Milch kaufen")
        XCTAssertTrue(milk.waitForExistence(timeout: 30))
        sleep(1)
        check(milk)
        XCTAssertTrue(item(app, "syncBanner").waitForExistence(timeout: 15), "the first change finds out")
        sleep(1)
        shot(app, "31-signed-out")

        let bike = row(app, "Fahrrad reparieren")
        check(bike)
        XCTAssertTrue(bike.waitForNonExistence(timeout: 5), "the list can be used")
        app.tabBars.buttons.element(boundBy: 1).tap()
        sleep(1)
        app.tabBars.buttons.element(boundBy: 0).tap()
        sleep(2)
        XCTAssertFalse(app.alerts.firstMatch.exists, "nothing is asked")
        app.buttons["Neu verbinden"].firstMatch.tap()
        XCTAssertTrue(app.buttons["connect"].waitForExistence(timeout: 5), "the sign-in")
        sleep(1)
        shot(app, "31c-connect-again")
        app.navigationBars.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["connect"].waitForNonExistence(timeout: 5))

        app.buttons["settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["connection"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "31d-settings-signed-out")
        app.buttons["connection"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Neu verbinden"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "31e-list-signed-out")
        app.swipeUp()
        sleep(1)
        app.buttons["deleteList"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'gehen verloren'")).firstMatch.waitForExistence(timeout: 5), "what would be lost")
        sleep(1)
        shot(app, "31f-delete-with-changes")
    }

    /// The page of a task: what was changed is not lost without a question, "Speichern" takes the typed comment along, and the switch of an own repetition
    /// counts at once.
    func test17TaskPage() throws {
        let app = launch(show: "demo-cloud")
        let milk = row(app, "Milch kaufen")
        XCTAssertTrue(milk.waitForExistence(timeout: 30))
        sleep(1)
        bring(milk, in: app)
        milk.tap()
        let title = app.descendants(matching: .any).matching(identifier: "title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(" und Brot")
        app.buttons["cancelTask"].firstMatch.tap()
        let discard = app.buttons["Verwerfen"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "the question")
        sleep(1)
        shot(app, "32-discard")
        discard.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(row(app, "Milch kaufen und Brot").exists)

        milk.tap()
        XCTAssertTrue(app.buttons["due"].waitForExistence(timeout: 5))
        app.buttons["due"].tap()
        let repeats = app.buttons["scheduleRepeat"]
        for _ in 0 ..< 3 where !repeats.isHittable { app.swipeUp() }
        repeats.tap()
        let own = app.switches["ownRule"]
        XCTAssertTrue(own.waitForExistence(timeout: 5))
        own.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        shot(app, "33-own-rule")
        app.navigationBars["Wiederholen"].buttons.firstMatch.tap()
        XCTAssertTrue(repeats.waitForExistence(timeout: 5), "back on the sheet of the date")
        XCTAssertTrue(repeats.label.contains("Jede Woche"), repeats.label)
        app.buttons["dueDone"].tap()

        let comment = app.descendants(matching: .any).matching(identifier: "comment").firstMatch
        for _ in 0 ..< 5 where !comment.isHittable { app.swipeUp() }
        comment.tap()
        comment.typeText("Zwei Liter")
        app.buttons["saveTask"].tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5))
        milk.tap()
        XCTAssertTrue(app.buttons["due"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["due"].label.contains("Jede Woche"), "it repeats: \(app.buttons["due"].label)")
        let sent = app.staticTexts["Zwei Liter"].firstMatch
        for _ in 0 ..< 5 where !sent.isHittable { app.swipeUp() }
        XCTAssertTrue(sent.exists, "the comment was sent with \u{201E}Speichern\u{201C}")
        sleep(1)
        shot(app, "34-task-comment")
    }

    /// What cannot be taken back asks first – a label, a section –, and the colours of the editors.
    func test18EditorsAndQuestions() throws {
        let app = launch(show: "demo-cloud")
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        app.tabBars.buttons.element(boundBy: 3).tap()
        XCTAssertTrue(app.navigationBars["Projekte"].waitForExistence(timeout: 5))
        let label = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'label' AND label CONTAINS 'telefon'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        sleep(1)
        label.press(forDuration: 1.0)
        app.buttons["Label bearbeiten"].firstMatch.tap()
        XCTAssertTrue(app.textFields["labelName"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "35-label-editor")
        // longer than MatDo keeps: said while it is typed, and not saved
        app.textFields["labelName"].tap()
        app.textFields["labelName"].typeText(String(repeating: " und mehr", count: 7))
        XCTAssertTrue(app.staticTexts["tooLong"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "35b-label-too-long")
        app.buttons["Abbrechen"].firstMatch.tap()
        XCTAssertTrue(app.textFields["labelName"].waitForNonExistence(timeout: 5))
        sleep(1)

        label.press(forDuration: 1.0)
        app.buttons["Label löschen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Label „telefon“ löschen?"].waitForExistence(timeout: 5), "the question")
        sleep(1)
        shot(app, "36-delete-label")
        XCTAssertTrue(label.exists, "nothing is gone yet")
        app.alerts.buttons["Label löschen"].firstMatch.tap()
        XCTAssertTrue(label.waitForNonExistence(timeout: 5))

        app.staticTexts["Haus und Garten"].firstMatch.tap()
        let menu = app.buttons["sectionMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        sleep(1)
        menu.tap()
        app.buttons["Abschnitt löschen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Abschnitt „Planung“ löschen?"].waitForExistence(timeout: 5), "the question")
        sleep(1)
        shot(app, "37-delete-section")
        app.alerts.buttons["Abschnitt löschen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Planung"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(row(app, "Gartenhaus streichen").exists, "its tasks stay in the project")
    }

    /// The swipe and the schedule sheet in dark.
    func test9SwipeAndScheduleDark() throws {
        let app = launch(appearance: "dark", show: "demo-cloud")
        let mama = row(app, "Mama anrufen")
        XCTAssertTrue(mama.waitForExistence(timeout: 30))
        sleep(1)
        swipeOpen(mama)
        XCTAssertTrue(app.buttons["Planen"].firstMatch.waitForExistence(timeout: 5))
        shot(app, "19-swipe-actions-dark")
        app.buttons["Planen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["dueDone"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "21-schedule-dark")
        app.buttons["scheduleCancel"].tap()
    }

    /// Scrolls a list until the row stands between the bars: with large letters it begins below what the screen shows, and a tap would choose a tab.
    private func bring(_ row: XCUIElement, in app: XCUIApplication) {
        let top = app.navigationBars.firstMatch.frame.maxY, end = app.tabBars.firstMatch.frame.minY
        for step in 0 ..< 8 {
            if row.waitForExistence(timeout: 1) {
                if row.frame.midY > top && row.frame.midY < end { return }
                if row.frame.midY >= end { app.swipeUp() } else { app.swipeDown() }
            } else if step < 3 {
                app.swipeUp()
            } else {
                app.swipeDown()
            }
        }
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "task").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// Taps the round check of a row: one element for VoiceOver with the row, so it has no button of its own here.
    private func check(_ row: XCUIElement) {
        row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 11, dy: 12)).tap()
    }

    /// Opens the actions of a row without a full swipe (that would take the first action).
    private func swipeOpen(_ row: XCUIElement) {
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)))
        sleep(1)
    }

    /// The question before a delete: its "Löschen".
    private func confirmDelete(_ app: XCUIApplication) {
        let button = app.alerts.buttons["Löschen"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), "the question before the delete")
        button.tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            LayoutCheck.write(app, name, to: dir)
        }
    }
}
