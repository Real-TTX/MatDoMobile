import MatTestSupport
import XCTest

/// The attachments on the page of a task, on the phone and in the column of the iPad: attach files (`MATDO_SAMPLE_FILES=1`: a letter, a picture and a program,
/// which is refused) and a photo of the library, look at one, remove one; German and light, English and dark with large letters, and a MatDo server
/// (`MATDO_SERVER` + `MATDO_TOKEN`). `SCREENSHOT_DIR` is where the PNGs go.
final class AttachmentScreenshotTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
        _ = XCUIApplication.noWaitForCrashReports
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ language: String, _ locale: String, _ look: String, server: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale] + extra
        app.launchEnvironment["MATDO_NO_ASK"] = "1"
        app.launchEnvironment["MATDO_SAMPLE_FILES"] = "1"
        app.launchEnvironment["MATDO_APPEARANCE"] = look
        if server {
            for name in ["MATDO_SERVER", "MATDO_TOKEN"] { app.launchEnvironment[name] = environment[name] }
            app.launchEnvironment["MATDO_SHOW"] = "test-matdo"
        } else {
            app.launchEnvironment["MATDO_RESET"] = "1"
        }
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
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

    /// A new task for today, its page open and scrolled to the attachments.
    private func openNewTask(_ app: XCUIApplication, _ title: String, day: String) {
        let add = app.buttons["add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()
        let text = app.textViews["quickText"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("\(title) \(day)")
        app.buttons["addTask"].tap()
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let task = item(app, "task", title)
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        sleep(1)
        task.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForExistence(timeout: 5))
        reach(app, item(app, "attach"))
    }

    /// Scrolls the page of the task until something is in sight – in the column of the iPad, not in the list beside it.
    private func reach(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0 ..< 6 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 60) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.85 : 0.5, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
        }
        XCTAssertTrue(element.exists, "in sight")
        sleep(1)
    }

    private func attachSamples(_ app: XCUIApplication) {
        item(app, "attach").tap()
        let choose = app.buttons["attachFiles"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        sleep(1)
    }

    func test1Local() throws {
        let app = launch("de", "de_DE", "light")
        XCTAssertTrue(app.buttons["startLocal"].waitForExistence(timeout: 20))
        app.buttons["startLocal"].tap()
        openNewTask(app, "Gartenzaun erneuern", day: "heute")
        shot(app, "80-no-attachment")
        attachSamples(app)
        shot(app, "81-attach-menu")
        app.buttons["attachFiles"].tap()
        let refused = app.alerts.firstMatch
        XCTAssertTrue(refused.waitForExistence(timeout: 10), "what is refused is said over the page")
        XCTAssertTrue(refused.staticTexts.matching(NSPredicate(format: "label CONTAINS 'setup.exe' AND label CONTAINS 'Programme und Skripte'")).firstMatch.exists)
        sleep(1)
        shot(app, "82-refused")
        refused.buttons.firstMatch.tap()
        XCTAssertTrue(refused.waitForNonExistence(timeout: 5))
        let letter = item(app, "attachment", "Angebot Gartenzaun.pdf")
        XCTAssertTrue(letter.waitForExistence(timeout: 5))
        XCTAssertTrue(item(app, "attachment", "Zaun hinten links.jpg").exists)
        XCTAssertFalse(item(app, "attachment", "setup.exe").exists)
        reach(app, item(app, "attach"))
        sleep(2)
        shot(app, "83-attachments")

        letter.tap()
        sleep(4)
        shot(app, "84-look")
        let done = app.buttons.matching(NSPredicate(format: "label IN {'Fertig', 'Schließen', 'Done', 'Close'}")).firstMatch
        XCTAssertTrue(done.exists, "QuickLook: \(app.navigationBars.debugDescription.prefix(3000))")
        done.tap()
        XCTAssertTrue(letter.waitForExistence(timeout: 5))
        sleep(1)

        letter.swipeLeft()
        let remove = app.buttons["removeAttachment"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        shot(app, "85-swipe")
        remove.tap()
        let confirm = app.alerts.buttons["Entfernen"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the question")
        XCTAssertTrue(letter.exists, "still there until it is answered")
        sleep(1)
        shot(app, "86-remove")
        confirm.tap()
        XCTAssertTrue(letter.waitForNonExistence(timeout: 5))
        XCTAssertTrue(item(app, "attachment", "Zaun hinten links.jpg").exists)
    }

    /// A photo of the library: the picker is iOS's own.
    func test2Photo() throws {
        let app = launch("de", "de_DE", "light")
        XCTAssertTrue(app.buttons["startLocal"].waitForExistence(timeout: 20))
        app.buttons["startLocal"].tap()
        openNewTask(app, "Gartenzaun erneuern", day: "heute")
        item(app, "attach").tap()
        XCTAssertTrue(app.buttons["attachPhotos"].waitForExistence(timeout: 5))
        app.buttons["attachPhotos"].tap()
        let photos = app.scrollViews.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'"))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 30), "the photos of the simulator")
        sleep(2)
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        sleep(1)
        shot(app, "87-photos")
        // the picker is a process of iOS's own, whose buttons XCUITest finds one moment and not the next: its check mark by its place
        app.coordinate(withNormalizedOffset: isPad ? CGVector(dx: 0.812, dy: 0.143) : CGVector(dx: 0.9, dy: 0.119)).tap()
        XCTAssertTrue(item(app, "attachment").waitForExistence(timeout: 30))
        let both = app.descendants(matching: .any).matching(identifier: "attachment").element(boundBy: 1)
        XCTAssertTrue(both.waitForExistence(timeout: 30))
        reach(app, item(app, "attach"))
        sleep(2)
        shot(app, "88-photo-attached")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func test3DarkAndLarge() throws {
        let app = launch("en", "en_US", "dark", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.buttons["startLocal"].waitForExistence(timeout: 20))
        app.buttons["startLocal"].tap()
        openNewTask(app, "New garden fence", day: "today")
        attachSamples(app)
        app.buttons["attachFiles"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        app.alerts.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(item(app, "attachment", "Angebot Gartenzaun.pdf").waitForExistence(timeout: 5))
        reach(app, item(app, "attach"))
        sleep(2)
        shot(app, "89-dark-large")
    }

    /// The same against a real MatDo: what is attached arrives there; the task is deleted again.
    func test4MatDo() throws {
        try XCTSkipIf((environment["MATDO_SERVER"] ?? "").isEmpty || (environment["MATDO_TOKEN"] ?? "").isEmpty, "no test MatDo")
        let app = launch("de", "de_DE", "light", server: true)
        let title = "Zaun \(Int(Date().timeIntervalSince1970) % 100_000)"
        openNewTask(app, title, day: "heute")
        attachSamples(app)
        app.buttons["attachFiles"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        app.alerts.firstMatch.buttons.firstMatch.tap()
        let sent = item(app, "attachment", "Admin")
        XCTAssertTrue(sent.waitForExistence(timeout: 30), "MatDo has it and says whose it is")
        reach(app, item(app, "attach"))
        sleep(2)
        shot(app, "90-matdo")
        reach(app, app.buttons["Aufgabe löschen"].firstMatch)
        app.buttons["Aufgabe löschen"].firstMatch.tap()
        let confirm = app.alerts.buttons["Löschen"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["saveTask"].waitForNonExistence(timeout: 5))
    }
}
