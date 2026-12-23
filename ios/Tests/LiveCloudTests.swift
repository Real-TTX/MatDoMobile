import MatKit
import XCTest
@testable import MatDo

/// A list in MatCloud, against a real test MatCloud: `MATDO_CLOUD_SERVER`, `MATDO_CLOUD_TOKEN` and `MATDO_CLOUD_TOKEN2` (two devices of one account; skipped
/// without them). Everything made is deleted again.
@MainActor
final class LiveCloudTests: XCTestCase {
    private let marker = "Cloud \(UUID().uuidString.prefix(8))"
    private var labelName: String { DoLabel.cleanName(marker + " Label") }

    private func device(_ token: String) async throws -> ListStore {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["MATDO_CLOUD_SERVER"].flatMap({ $0.isEmpty ? nil : MatServer.normalize($0) }) else { throw XCTSkip("no test MatCloud") }
        let value = environment[token] ?? ""
        try XCTSkipIf(value.isEmpty, "no \(token)")
        let store = ListStore(connection: Connection(id: "live-" + token, kind: .local, name: "MatCloud", server: server.absoluteString, accountName: nil),
                              session: .shared, folder: nil, token: { value })
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        return store
    }

    private func assertAllSent(_ store: ListStore, line: UInt = #line) {
        XCTAssertEqual(store.pending, 0, line: line)
        XCTAssertEqual(store.state, .ok, line: line)
        XCTAssertNil(store.message, line: line)
    }

    func testTwoDevicesOfOneAccount() async throws {
        let one = try await device("MATDO_CLOUD_TOKEN"), two = try await device("MATDO_CLOUD_TOKEN2")
        let label = one.addLabel(name: labelName, color: "#2e7d32")
        let project = one.addProject(name: marker, color: "#1565c0")
        one.addSection(project, name: "Planung")
        let section = try XCTUnwrap(one.project(project)?.sections.first?.id)
        let cake = try XCTUnwrap(one.quickAdd("🎂 Kuchen backen morgen um 9 Uhr p1", defaults: QuickDefaults(projectId: project, sectionId: section, labelIds: [label])))
        one.addComment(cake, text: "Mit Äpfeln 🍎")
        XCTAssertGreaterThan(one.pending, 0)
        await one.sync()
        assertAllSent(one)

        await two.sync()
        assertAllSent(two)
        XCTAssertEqual(two.data.projects[project]?.sections.map(\.name), ["Planung"])
        let seen = try XCTUnwrap(two.data.tasks[cake])
        XCTAssertEqual([seen.content, seen.projectId, seen.sectionId], ["🎂 Kuchen backen", project, section])
        XCTAssertEqual(seen.dueDate, LocalDate.today().adding(days: 1))
        XCTAssertEqual(seen.dueTime, LocalTime(9, 0))
        XCTAssertEqual(seen.priority, 1)
        XCTAssertEqual(seen.labels, [label])
        XCTAssertEqual(seen.comments.map(\.text), ["Mit Äpfeln 🍎"])

        // both comment on the same task before they hear of each other: neither comment is lost. One after the other, because a change is sent at once: two that
        // reach MatCloud in the same moment are not merged there, the later one takes the place of the other (its push does not say what it is based on)
        one.addComment(cake, text: "Vom ersten Gerät")
        await one.sync()
        XCTAssertEqual(two.data.tasks[cake]?.comments.count, 1)
        two.addComment(cake, text: "Vom zweiten Gerät")
        await two.sync()
        await one.sync()
        assertAllSent(one)
        assertAllSent(two)
        let expected: Set<String> = ["Mit Äpfeln 🍎", "Vom ersten Gerät", "Vom zweiten Gerät"]
        XCTAssertEqual(Set(one.data.tasks[cake]?.comments.map(\.text) ?? []), expected)
        XCTAssertEqual(Set(two.data.tasks[cake]?.comments.map(\.text) ?? []), expected)

        two.complete(cake)
        await two.sync()
        await one.sync()
        XCTAssertEqual(one.data.tasks[cake]?.isCompleted, true)

        one.deleteProject(project)
        one.deleteLabel(label)
        await one.sync()
        await two.sync()
        assertAllSent(one)
        assertAllSent(two)
        XCTAssertNil(two.data.projects[project])
        XCTAssertNil(two.data.labels[label])
        XCTAssertNil(two.data.tasks[cake])
    }
}
