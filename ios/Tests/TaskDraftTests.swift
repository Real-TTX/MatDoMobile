import MatKit
import XCTest
@testable import MatDo

/// The task that is open on its page (`TaskDraft`): what was changed there is saved when the page goes on to another task or closes, only "Discard" throws it away,
/// and nothing that happens to the task meanwhile – a check-off, another device, MatDo's number – takes it.
@MainActor
final class TaskDraftTests: XCTestCase {
    var matdo: FakeMatDo!
    private let host = "draft-matdo.test"
    private let today = LocalDate(2026, 10, 19)!

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func local() -> ListStore {
        let store = ListStore(connection: Connection(id: "draft-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil), folder: nil, token: { nil })
        store.today = { self.today }
        return store
    }

    private func server() -> ListStore {
        let store = ListStore(connection: Connection(id: "draft-matdo", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin"),
                              session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        return store
    }

    func testGoingOnToAnotherTaskSavesTheOneBefore() throws {
        let store = local()
        let first = try XCTUnwrap(store.quickAdd("Müll"))
        let second = try XCTUnwrap(store.quickAdd("Milch"))
        let draft = try XCTUnwrap(TaskDraft.open(first, after: nil, in: store))
        XCTAssertFalse(draft.hasChanges)
        draft.task?.content = "Müll rausbringen"
        draft.comment = "  Die gelbe Tonne  "
        XCTAssertTrue(draft.hasChanges)
        XCTAssertTrue(TaskDraft.open(first, after: draft, in: store) === draft, "the same task again leaves the page as it is")
        XCTAssertEqual(store.task(first)?.content, "Müll")

        let next = try XCTUnwrap(TaskDraft.open(second, after: draft, in: store))
        XCTAssertEqual(store.task(first)?.content, "Müll rausbringen")
        XCTAssertEqual(store.task(first)?.comments.map(\.text), ["Die gelbe Tonne"])
        XCTAssertEqual(next.task?.content, "Milch")

        next.task?.priority = 1
        XCTAssertNil(TaskDraft.open(nil, after: next, in: store), "the page closes")
        XCTAssertEqual(store.task(second)?.priority, 1)
    }

    func testOnlyDiscardThrowsSomethingAway() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Müll"))
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.content = "Milch"
        draft.comment = "Zwei Liter"
        draft.discard()
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(draft.task?.content, "Müll")
        draft.leave()
        XCTAssertEqual(store.task(id)?.content, "Müll")
        XCTAssertEqual(store.task(id)?.comments, [])
    }

    func testSaveSendsTheTypedComment() async throws {
        let id = matdo.addTask("Bericht")
        let store = server()
        await store.sync()
        let draft = TaskDraft(store: store, taskID: id)
        draft.comment = "Zahlen fehlen noch"
        draft.save()
        XCTAssertEqual(draft.comment, "")
        XCTAssertFalse(draft.hasChanges)
        await store.sync()
        XCTAssertEqual(matdo.task(id)?.comments.map(\.text), ["Zahlen fehlen noch"])
        XCTAssertEqual(matdo.count("PATCH tasks"), 0, "nothing else was changed")
    }

    func testOnlyWhatWasChangedGoesToMatDo() async throws {
        let id = matdo.addTask("Bericht", due: today)
        let store = server()
        await store.sync()
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.priority = 1
        // somebody else renames it, and this iPhone has not heard of it yet
        matdo.rename(id, "Bericht für Oktober")
        draft.save()
        await store.sync()
        XCTAssertEqual(matdo.task(id)?.content, "Bericht für Oktober")
        XCTAssertEqual(matdo.task(id)?.priority, 1)
        XCTAssertEqual(matdo.task(id)?.dueDate, today)
    }

    func testATitleIsNeverEmptyAndASpaceIsNoChange() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Müll"))
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.content = "Müll "
        XCTAssertFalse(draft.hasChanges)
        XCTAssertTrue(draft.canSave)
        draft.follow()
        XCTAssertEqual(draft.task?.content, "Müll ", "the space just typed stays, a word may follow")

        draft.task?.content = "  "
        draft.task?.priority = 2
        XCTAssertFalse(draft.canSave)
        draft.leave()
        XCTAssertEqual(store.task(id)?.content, "Müll")
        XCTAssertEqual(store.task(id)?.priority, 2)
    }

    func testACheckOffKeepsWhatWasTyped() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Tabletten jeden Tag"))
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.description = "mit Wasser"
        draft.comment = "Neue Packung kaufen"
        store.complete(id)
        draft.follow()
        XCTAssertEqual(draft.task?.dueDate, today.adding(days: 1), "the page shows the next day")
        XCTAssertEqual(draft.task?.description, "mit Wasser")
        XCTAssertEqual(draft.comment, "Neue Packung kaufen")

        draft.save()
        XCTAssertEqual(store.task(id)?.dueDate, today.adding(days: 1), "and saving does not bring the old one back")
        XCTAssertEqual(store.task(id)?.description, "mit Wasser")
        XCTAssertEqual(store.task(id)?.completions.count, 1)
        XCTAssertEqual(store.task(id)?.comments.map(\.text), ["Neue Packung kaufen"])
    }

    func testWhatAnotherDeviceChangesIsShownBesideTheOwnChanges() async throws {
        let id = matdo.addTask("Bericht")
        let store = server()
        await store.sync()
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.priority = 1
        matdo.rename(id, "Bericht für Oktober")
        await store.sync()
        draft.follow()
        XCTAssertEqual(draft.task?.content, "Bericht für Oktober")
        XCTAssertEqual(draft.task?.priority, 1)
        XCTAssertTrue(draft.hasChanges)

        draft.discard()
        XCTAssertEqual(draft.task?.content, "Bericht für Oktober")
        XCTAssertEqual(draft.task?.priority, 4)
        // nothing typed: the page just follows
        matdo.rename(id, "Bericht für November")
        await store.sync()
        draft.follow()
        XCTAssertEqual(draft.task?.content, "Bericht für November")
        XCTAssertFalse(draft.hasChanges)
    }

    /// The task, the project and the label were made offline: their ids change while the page is open.
    func testMatDosNumbersReachThePage() async throws {
        let store = server()
        await store.sync()
        matdo.offline = true
        let made = try XCTUnwrap(store.quickAdd("Blumen gießen"))
        let project = store.addProject(name: "Garten", color: "#299438")
        let label = store.addLabel(name: "draußen", color: "#808080")
        let draft = TaskDraft(store: store, taskID: made)
        draft.task?.projectId = project
        draft.task?.labels = [label]
        matdo.offline = false
        await store.sync()
        draft.follow()

        let number = try XCTUnwrap(matdo.tasks(called: "Blumen gießen").first?.id)
        let garden = try XCTUnwrap(matdo.projects(called: "Garten").first?.id)
        XCTAssertEqual(draft.currentID, number)
        XCTAssertEqual(draft.task?.projectId, garden)
        XCTAssertTrue(TaskDraft.open(number, after: draft, in: store) === draft, "it is the same task")
        draft.save()
        await store.sync()
        XCTAssertEqual(matdo.task(number)?.projectId, garden)
        XCTAssertEqual(matdo.task(number)?.labels.count, 1)
        XCTAssertNil(store.message)
    }

    /// A section is one of its project: the place goes as a whole.
    func testAnotherProjectTakesTheSectionOff() async throws {
        let store = server()
        await store.sync()
        let id = matdo.addTask("Bericht", project: "2")
        matdo.put(id, into: "20")
        await store.sync()
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.projectId = "1"
        draft.task?.sectionId = nil
        draft.save()
        await store.sync()
        XCTAssertEqual(matdo.task(id)?.projectId, "1")
        XCTAssertNil(matdo.task(id)?.sectionId)
        XCTAssertNil(store.message)
    }

    func testATaskThatIsDeletedMeanwhile() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Müll"))
        let read = TaskDraft(store: store, taskID: id)
        let typed = TaskDraft(store: store, taskID: id)
        typed.comment = "Die gelbe Tonne"
        store.delete(id)
        read.follow()
        XCTAssertNil(read.task, "the page says so")
        typed.follow()
        XCTAssertNotNil(typed.task, "what was typed can still be copied")
        typed.leave()
        XCTAssertNil(store.task(id), "and does not bring the task back")
    }

    /// The page goes with an animation, and the list may change under it.
    func testAPageThatIsGoingStaysAsItIs() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Müll"))
        let draft = TaskDraft(store: store, taskID: id)
        draft.leave()
        store.delete(id)
        draft.follow()
        XCTAssertNotNil(draft.task)
    }
}
