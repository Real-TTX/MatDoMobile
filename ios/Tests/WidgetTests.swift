import MatKit
import XCTest
@testable import MatDo

/// The widgets' snapshot (what the app writes), the views of a widget, and a check-off in a widget made by the store of a list on this iPhone.
@MainActor
final class WidgetTests: XCTestCase {
    var folder: URL!
    let today = LocalDate(2026, 10, 19)!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetTests-\(UUID().uuidString)", isDirectory: true)
        WidgetFeed.folderOverride = folder.appendingPathComponent("Widgets", isDirectory: true)
    }

    override func tearDown() async throws {
        WidgetFeed.folderOverride = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func store() -> ListStore {
        let connection = Connection(id: "widget-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder.appendingPathComponent("Lists"), token: { nil })
        store.today = { self.today }
        return store
    }

    func testTheSnapshotCarriesTheOpenTasksAndAWidgetSelectsItsView() throws {
        let store = store()
        let dentist = try XCTUnwrap(store.quickAdd("Zahnarzt anrufen heute um 9 Uhr p1"))
        let plants = try XCTUnwrap(store.quickAdd("Blumen gießen jeden Tag @haus"))
        let late = try XCTUnwrap(store.quickAdd("Steuer abgeben"))
        store.setDue(late, today.adding(days: -2))
        let next = try XCTUnwrap(store.quickAdd("Reifen wechseln übermorgen"))
        let garden = store.addProject(name: "Garten", color: "#2e7d32")
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden", defaults: QuickDefaults(projectId: garden)))
        store.complete(try XCTUnwrap(store.quickAdd("Erledigt heute")))

        WidgetFeed.write(WidgetSync.snapshot([store], current: store.connection.id))
        let snapshot = WidgetFeed.read()
        let list = try XCTUnwrap(snapshot.list(nil))
        XCTAssertEqual(list.kind, "local")
        XCTAssertEqual(list.inbox, "inbox")
        XCTAssertEqual(Set(list.tasks.map(\.id)), [dentist, plants, late, next, hedge], "open tasks only")
        XCTAssertEqual(list.projects.map(\.name), ["Garten"])
        XCTAssertTrue(list.tasks.first { $0.id == plants }?.recurring == true)

        let todayView = WidgetSelection.make(list, view: .today, filter: nil, today: today)
        XCTAssertEqual(todayView.tasks.map(\.id), [late, dentist, plants], "overdue first, then by time (none last)")
        XCTAssertEqual(todayView.overdue, 1)
        XCTAssertEqual(todayView.today, 2)
        XCTAssertEqual(WidgetSelection.make(list, view: .upcoming, filter: nil, today: today).tasks.map(\.id), [dentist, plants, next])
        XCTAssertEqual(WidgetSelection.make(list, view: .project, filter: garden, today: today).tasks.map(\.id), [hedge])
        let label = try XCTUnwrap(list.labels.first { $0.name == "haus" })
        XCTAssertEqual(WidgetSelection.make(list, view: .label, filter: label.id, today: today).tasks.map(\.id), [plants])
        XCTAssertEqual(Set(WidgetSelection.make(list, view: .inbox, filter: nil, today: today).tasks.map(\.id)), [dentist, plants, late, next])
        let checked = WidgetOccurrence(list: list.id, task: dentist, due: today)
        XCTAssertEqual(WidgetSelection.make(list, view: .today, filter: nil, today: today, hidden: [checked]).tasks.map(\.id), [late, plants])
    }

    /// Checked off for one day, a repeating task is shown again for the next one – the app has made the check-off meanwhile, or the widget has not heard of it yet.
    func testOnlyTheDayThatWasCheckedOffIsLeftOut() throws {
        let store = store()
        let plants = try XCTUnwrap(store.quickAdd("Blumen gießen jeden Tag"))
        let list = WidgetSync.list(store)
        func shown(_ hidden: WidgetOccurrence) -> [String] {
            WidgetSelection.make(list, view: .today, filter: nil, today: today, hidden: [hidden]).tasks.map(\.id)
        }

        XCTAssertEqual(shown(WidgetOccurrence(list: list.id, task: plants, due: today)), [])
        XCTAssertEqual(shown(WidgetOccurrence(list: list.id, task: plants, due: today.adding(days: -1))), [plants], "yesterday's was done, today's is not")
        XCTAssertEqual(shown(WidgetOccurrence(list: "another", task: plants, due: today)), [plants], "another list may have the same id")
    }

    /// Two days later the app is opened: the check-off counts from the day it was made.
    func testACheckOffInAWidgetCountsFromItsDay() throws {
        let store = store()
        let made = try XCTUnwrap(Calendar.current.date(byAdding: .hour, value: 9, to: today.date()))
        let opened = made.addingTimeInterval(2 * 86_400)
        let plants = try XCTUnwrap(store.quickAdd("Blumen gießen jeden Tag"))
        XCTAssertEqual(store.task(plants)?.dueDate, today)
        store.today = { self.today.adding(days: 2) }
        store.now = { opened }

        var action = WidgetAction(list: store.connection.id, task: plants, due: today)
        action.at = made
        XCTAssertEqual(WidgetSync.apply([action], stores: [store.connection.id: store]), 1)
        let task = try XCTUnwrap(store.task(plants))
        XCTAssertEqual(task.dueDate, today.adding(days: 1), "the day after it was done, not after the app was opened")
        XCTAssertEqual(try XCTUnwrap(task.completions.first?.at).timeIntervalSince(made), 0, accuracy: 1, "the history says when it was done")
        XCTAssertEqual(try XCTUnwrap(task.updatedAt).timeIntervalSince(opened), 0, accuracy: 1, "but the record is as new as its last change: an older one would lose")
    }

    /// What a team gave somebody else is not on the person's day – in a project it is there.
    func testATaskOfSomebodyElseIsNotOnThePersonsDay() async throws {
        let matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: "widgets-matdo.test")
        defer { FakeServerProtocol.unregister(host: "widgets-matdo.test") }
        matdo.makeTeamProject("2")
        let bens = matdo.addTask("Bad putzen", project: "2", due: today, assignee: "5")
        let mine = matdo.addTask("Müll rausbringen", project: "2", due: today, assignee: "1")
        let nobodys = matdo.addTask("Fenster putzen", project: "2", due: today.adding(days: -1))
        let connection = Connection(id: "widget-matdo", kind: .matdo, name: "Firma", server: "https://widgets-matdo.test", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        await store.sync()

        WidgetFeed.write(WidgetSync.snapshot([store], current: connection.id))
        let list = try XCTUnwrap(WidgetFeed.read().list(nil))
        let day = WidgetSelection.make(list, view: .today, filter: nil, today: today)
        XCTAssertEqual(Set(day.tasks.map(\.id)), [mine, nobodys])
        XCTAssertEqual(day.today, 1)
        XCTAssertEqual(day.overdue, 1)
        XCTAssertEqual(WidgetSelection.make(list, view: .upcoming, filter: nil, today: today).tasks.map(\.id), [mine])
        XCTAssertEqual(Set(WidgetSelection.make(list, view: .project, filter: "2", today: today).tasks.map(\.id)), [bens, mine, nobodys], "a project shows everybody's")
    }

    func testACheckOffInAWidgetIsMadeOnceByTheStore() throws {
        let store = store()
        let plants = try XCTUnwrap(store.quickAdd("Blumen gießen jeden Tag"))
        let snapshot = WidgetSync.list(store)
        let shown = try XCTUnwrap(snapshot.tasks.first { $0.id == plants })

        // the widget's check (CompleteTaskIntent): a file for the app, the task left out at once
        let intent = CompleteTaskIntent(list: store.connection.id, task: shown)
        WidgetFeed.add(WidgetAction(list: intent.list, task: intent.task, due: intent.due.flatMap(LocalDate.init(iso:))))
        // tapped twice before the app ran: the second one is for the same day
        WidgetFeed.add(WidgetAction(list: intent.list, task: intent.task, due: intent.due.flatMap(LocalDate.init(iso:))))
        XCTAssertEqual(WidgetFeed.hiddenTasks(), [WidgetOccurrence(list: store.connection.id, task: plants, due: today)])
        XCTAssertEqual(WidgetFeed.pending().count, 2)

        // the app: through the store, with its rules (a repeating task moves on), once
        XCTAssertEqual(WidgetSync.apply(WidgetFeed.take(), stores: [store.connection.id: store]), 1)
        XCTAssertTrue(WidgetFeed.pending().isEmpty)
        XCTAssertEqual(store.data.tasks[plants]?.dueDate, today.adding(days: 1))
        XCTAssertEqual(store.data.tasks[plants]?.completions.count, 1)
        XCTAssertTrue(WidgetFeed.hiddenTasks().isEmpty)

        // an action for a list that is gone does nothing
        WidgetFeed.add(WidgetAction(list: "gone", task: plants, due: today.adding(days: 1)))
        XCTAssertEqual(WidgetSync.apply(WidgetFeed.take(), stores: [store.connection.id: store]), 0)
    }

    /// iOS counts how often an app has its widgets drawn: only something they show is a reason.
    func testOnlyWhatAWidgetShowsMakesItNew() throws {
        let store = store()
        let id = try XCTUnwrap(store.quickAdd("Zahnarzt anrufen"))
        var before = WidgetSync.snapshot([store], current: store.connection.id)
        before.written = Date(timeIntervalSinceNow: -600)
        store.addComment(id, text: "Nummer liegt am Telefon")
        XCTAssertTrue(before.shows(sameAs: WidgetSync.snapshot([store], current: store.connection.id)))
        XCTAssertFalse(before.shows(sameAs: WidgetSync.snapshot([store], current: nil)), "another list is shown")
        store.update(id, ["priority": 1])
        XCTAssertFalse(before.shows(sameAs: WidgetSync.snapshot([store], current: store.connection.id)))
    }

    func testTheLinksOfTheWidgets() {
        XCTAssertEqual(WidgetLink.url("task", "abc", list: "l1").absoluteString, "matdo://task/abc?list=l1")
        XCTAssertEqual(WidgetLink.view(.today, filter: nil, list: nil).absoluteString, "matdo://today")
        XCTAssertEqual(WidgetLink.view(.project, filter: "p1", list: "l1").absoluteString, "matdo://project/p1?list=l1")
    }
}
