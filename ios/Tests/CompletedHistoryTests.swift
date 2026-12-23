import MatKit
import XCTest
@testable import MatDo

/// "Load older" on Erledigt (`CompletedHistory`): MatDo's feed brings the tasks completed in the last 30 days, the ones before are asked for and kept by the page.
@MainActor
final class CompletedHistoryTests: XCTestCase {
    var matdo: FakeMatDo!
    private let host = "history-matdo.test"

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func store() -> ListStore {
        let monday = matdo.today
        let store = ListStore(connection: Connection(id: "history", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin"),
                              session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { monday }
        return store
    }

    private func titles(_ history: CompletedHistory, _ store: ListStore) -> [String] {
        history.entries(of: store).map(\.task.content)
    }

    func testWhatTheFeedLeavesOutComesWithLoadOlderOnce() async throws {
        for (title, days) in [("Gestern", 1), ("Vor 29 Tagen", 29), ("Vor 40 Tagen", 40), ("Vor einem Jahr", 365)] {
            matdo.complete(matdo.addTask(title), at: matdo.noon(daysAgo: days))
        }
        matdo.addTask("Offen")
        let store = store()
        await store.sync()
        let history = CompletedHistory(limit: 500)
        XCTAssertEqual(titles(history, store), ["Gestern", "Vor 29 Tagen"])
        XCTAssertTrue(history.hasMore(than: 2, in: store))

        await history.loadOlder(from: store)
        XCTAssertEqual(titles(history, store), ["Gestern", "Vor 29 Tagen", "Vor 40 Tagen", "Vor einem Jahr"], "each of them once")
        XCTAssertFalse(history.hasMore(than: 4, in: store), "that was all")
        XCTAssertNil(history.problem)
        XCTAssertNil(store.data.tasks.values.first { $0.content == "Vor 40 Tagen" }, "kept by the page, not by the list")
        XCTAssertEqual(matdo.count("GET tasks/completed"), 1)
    }

    /// More than one answer holds, many of them of the same moment – a task is completed with its sub-tasks.
    func testNothingIsLeftOutBetweenTwoAnswers() async throws {
        let moment = matdo.noon(daysAgo: 60)
        for number in 0 ..< 450 {
            matdo.complete(matdo.addTask("Aufgabe \(number)"), at: moment.addingTimeInterval(-Double(number / 30)))
        }
        let store = store()
        await store.sync()
        let history = CompletedHistory(limit: 1000)
        var rounds = 0
        while history.hasMore(than: history.entries(of: store).count, in: store), rounds < 10 {
            await history.loadOlder(from: store)
            rounds += 1
        }

        XCTAssertEqual(Set(titles(history, store)).count, 450)
        XCTAssertEqual(history.entries(of: store).count, 450)
        XCTAssertLessThan(rounds, 10, "it comes to an end")
    }

    /// A project's page: the older ones of other projects do not count, it goes on until one of its own comes.
    func testAPageAsksUntilSomethingOfItsOwnComes() async throws {
        for number in 0 ..< 250 {
            matdo.complete(matdo.addTask("Andere \(number)"), at: matdo.noon(daysAgo: 50).addingTimeInterval(-Double(number)))
        }
        matdo.complete(matdo.addTask("Bericht", project: "2"), at: matdo.noon(daysAgo: 90))
        let store = store()
        await store.sync()
        let history = CompletedHistory(limit: 200)
        let own: (DoTask, DoCompletion) -> Bool = { task, _ in task.projectId == "2" }
        XCTAssertEqual(history.entries(of: store, own).count, 0)
        await history.loadOlder(from: store, own)
        XCTAssertEqual(history.entries(of: store, own).map(\.task.content), ["Bericht"])
        XCTAssertFalse(history.hasMore(than: 1, in: store))
    }

    func testWithoutTheNetworkItSaysSoAndCanBeTriedAgain() async throws {
        matdo.complete(matdo.addTask("Vor 40 Tagen"), at: matdo.noon(daysAgo: 40))
        let store = store()
        await store.sync()
        let history = CompletedHistory(limit: 500)
        matdo.offline = true
        await history.loadOlder(from: store)
        XCTAssertNotNil(history.problem)
        XCTAssertTrue(history.hasMore(than: 0, in: store))
        matdo.offline = false
        await history.loadOlder(from: store)
        XCTAssertNil(history.problem)
        XCTAssertEqual(titles(history, store), ["Vor 40 Tagen"])
    }

    func testAnOlderTaskCanBeOpenedAndTakenBack() async throws {
        let id = matdo.addTask("Vor 40 Tagen")
        matdo.complete(id, at: matdo.noon(daysAgo: 40))
        let store = store()
        await store.sync()
        XCTAssertNil(store.task(id))
        let history = CompletedHistory(limit: 500)
        await history.loadOlder(from: store)
        let entry = try XCTUnwrap(history.entries(of: store).first)

        history.handOver(entry.task, to: store)
        XCTAssertNotNil(TaskDraft(store: store, taskID: id).task, "its page has something to show")
        XCTAssertEqual(titles(history, store), ["Vor 40 Tagen"], "still there, and once")
        store.reopen(id)
        await store.sync()
        XCTAssertEqual(matdo.task(id)?.isCompleted, false)
        XCTAssertEqual(store.index.open.map(\.id), [id])
        XCTAssertNil(store.message)
    }

    /// A list on this iPhone has everything itself: "Load older" only shows more of it.
    func testAListOnThisIPhoneShowsItInSteps() async throws {
        let store = ListStore(connection: Connection(id: "history-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil), folder: nil, token: { nil })
        for number in 0 ..< 5 {
            store.complete(try XCTUnwrap(store.quickAdd("Aufgabe \(number)")))
        }
        let history = CompletedHistory(limit: 2)
        XCTAssertEqual(history.entries(of: store).count, 5)
        XCTAssertTrue(history.hasMore(than: 5, in: store))
        await history.loadOlder(from: store)
        await history.loadOlder(from: store)
        XCTAssertEqual(history.limit, 6)
        XCTAssertFalse(history.hasMore(than: 5, in: store))
        XCTAssertNil(history.problem)
    }
}
