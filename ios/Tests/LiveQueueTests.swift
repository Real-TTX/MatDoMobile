import MatKit
import XCTest
@testable import MatDo

/// What waited on the iPhone, against a real test MatDo (`MATDO_SERVER` + `MATDO_TOKEN`; skipped without them): made in one go without a network, a name
/// another device was faster with, a place that went while something waited for it. Everything made is deleted again.
@MainActor
final class LiveQueueTests: XCTestCase {
    /// A name of its own per test: all of them may run in the same second.
    private let marker = "Warteschlange \(UUID().uuidString.prefix(8))"
    /// A label is one word.
    private var labelName: String { DoLabel.cleanName(marker + " Label") }

    /// A device of its own: two of them see each other only through MatDo.
    private func device(_ id: String) async throws -> ListStore {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["MATDO_SERVER"].flatMap({ $0.isEmpty ? nil : MatServer.normalize($0) }) else { throw XCTSkip("no test MatDo") }
        let token = environment["MATDO_TOKEN"] ?? ""
        try XCTSkipIf(token.isEmpty, "no token of the test MatDo")
        let store = ListStore(connection: Connection(id: "live-" + id, kind: .matdo, name: id, server: server.absoluteString, accountName: nil),
                              session: .shared, folder: nil, token: { token })
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        return store
    }

    /// Nothing of this test stays on MatDo, however it ended.
    private func cleanUp(_ store: ListStore) async {
        await store.sync()
        for project in store.data.projects.values where project.name == marker { store.deleteProject(project.id) }
        for label in store.data.labels.values where label.name == labelName { store.deleteLabel(label.id) }
        for task in store.data.tasks.values where task.content.contains(marker) { store.delete(task.id) }
        await store.sync()
    }

    private func assertAllSent(_ store: ListStore, line: UInt = #line) {
        XCTAssertEqual(store.pending, 0, line: line)
        XCTAssertEqual(store.state, .ok, line: line)
    }

    func testMadeInOneGoWithoutANetwork() async throws {
        let one = try await device("one"), two = try await device("two")
        // nothing leaves before the next sync
        let label = one.addLabel(name: labelName, color: "#2e7d32")
        let project = one.addProject(name: marker, color: "#1565c0")
        one.addSection(project, name: "Planung")
        let section = try XCTUnwrap(one.project(project)?.sections.first?.id)
        let cake = try XCTUnwrap(one.quickAdd("Kuchen backen morgen um 9 Uhr p1", defaults: QuickDefaults(projectId: project, sectionId: section, labelIds: [label])))
        one.addComment(cake, text: "Mit Äpfeln")
        one.update(cake, ["description": "Für Sonntag"])
        let apples = try XCTUnwrap(one.quickAdd("Äpfel kaufen", defaults: QuickDefaults(projectId: project, parentId: cake)))
        one.complete(apples)
        XCTAssertGreaterThan(one.pending, 5)
        await one.sync()
        assertAllSent(one)
        XCTAssertNil(one.message)

        await two.sync()
        let made = try XCTUnwrap(two.data.projects.values.first { $0.name == marker })
        XCTAssertEqual(made.id, one.currentID(project), "the page open here follows MatDo's number")
        XCTAssertEqual(made.sections.map(\.name), ["Planung"])
        let seen = try XCTUnwrap(two.data.tasks[one.currentID(cake)])
        XCTAssertEqual([seen.content, seen.projectId, seen.sectionId, seen.description], ["Kuchen backen", made.id, made.sections.first?.id, "Für Sonntag"])
        XCTAssertEqual(seen.dueDate, LocalDate.today().adding(days: 1))
        XCTAssertEqual(seen.dueTime, LocalTime(9, 0))
        XCTAssertEqual(seen.priority, 1)
        XCTAssertEqual(seen.labels, [one.currentID(label)])
        XCTAssertEqual(seen.comments.map(\.text), ["Mit Äpfeln"])
        let child = try XCTUnwrap(two.data.tasks[one.currentID(apples)])
        XCTAssertEqual([child.parentId, child.projectId], [seen.id, made.id])
        XCTAssertTrue(child.isCompleted)

        one.deleteProject(project)
        one.deleteLabel(label)
        await one.sync()
        await two.sync()
        assertAllSent(one)
        XCTAssertNil(two.data.projects[made.id])
        XCTAssertNil(two.data.tasks[seen.id])
        XCTAssertNil(two.data.labels[one.currentID(label)])
    }

    func testAnotherDeviceWasFasterWithTheName() async throws {
        let one = try await device("one"), two = try await device("two")
        let theirs = two.addProject(name: marker, color: "#1565c0")
        let theirLabel = two.addLabel(name: labelName, color: "#1565c0")
        await two.sync()
        assertAllSent(two)
        // this one has not heard of it
        let mine = one.addProject(name: marker, color: "#2e7d32")
        let myLabel = one.addLabel(name: labelName, color: "#2e7d32")
        let task = try XCTUnwrap(one.quickAdd("Blumen gießen", defaults: QuickDefaults(projectId: mine, labelIds: [myLabel])))
        await one.sync()
        assertAllSent(one)
        await two.sync()
        let seen = try XCTUnwrap(two.data.tasks[one.currentID(task)])
        XCTAssertEqual(two.data.labels.values.filter { $0.name == labelName }.map(\.id), [two.currentID(theirLabel)])
        XCTAssertEqual(seen.labels, [two.currentID(theirLabel)])
        // a MatDo before 12.12.2026 takes a second project of the name: then both are there, and the task is in the one made with it
        let named = two.data.projects.values.filter { $0.name == marker }.map(\.id)
        XCTAssertTrue(named.contains(two.currentID(theirs)))
        XCTAssertEqual(seen.projectId, one.currentID(mine))
        XCTAssertEqual(named.count, one.currentID(mine) == two.currentID(theirs) ? 1 : 2)
        print("LIVE one project of a name: \(named.count == 1)")

        await cleanUp(two)
        assertAllSent(two)
        XCTAssertFalse(two.data.projects.values.contains { $0.name == marker })
    }

    func testThePlaceWentWhileATaskWaited() async throws {
        let one = try await device("one"), two = try await device("two")
        let theirs = two.addProject(name: marker, color: "#1565c0")
        await two.sync()
        await one.sync()
        let project = two.currentID(theirs)
        XCTAssertNotNil(one.data.projects[project])
        two.deleteProject(theirs)
        await two.sync()

        let title = marker + " Rasen mähen"
        let task = try XCTUnwrap(one.quickAdd(title, defaults: QuickDefaults(projectId: project)))
        await one.sync()
        assertAllSent(one)
        XCTAssertTrue(one.message?.contains(title) == true, "the person hears where the task is: \(one.message ?? "nothing")")
        await two.sync()
        let seen = try XCTUnwrap(two.data.tasks[one.currentID(task)], "no task is lost")
        XCTAssertEqual(seen.projectId, two.data.inbox?.id)

        one.delete(task)
        await one.sync()
        assertAllSent(one)
    }
}
