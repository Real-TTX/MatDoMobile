import MatKit
import XCTest
@testable import MatDo

/// What the app learned from MatDo's web (docs/MATDO-PARITY.md): the order of tasks and sections, team projects, the rotation, the teams and their plan,
/// the filter "Assigned to me", archived projects, labels changed, the keywords of a list on this iPhone.
@MainActor
final class ParityMatDoTests: XCTestCase {
    var matdo: FakeMatDo!
    let host = "parity.matdo.test"

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func store() -> ListStore {
        let connection = Connection(id: "p1", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    func testTheOrderOfAListGoesToMatDoAsOneCall() async throws {
        let a = matdo.addTask("A", project: "2")
        let b = matdo.addTask("B", project: "2")
        let c = matdo.addTask("C", project: "2")
        let store = store()
        await store.sync()
        store.reorder([c, a, b])
        XCTAssertEqual(store.index.byProject["2"]?.map(\.id), [c, a, b], "the new order at once")
        XCTAssertEqual(store.pending, 1)
        await store.sync()
        XCTAssertTrue(matdo.calls.contains("POST tasks/reorder"))
        XCTAssertEqual(matdo.task(c)?.sortOrder, 1)
        XCTAssertEqual(matdo.task(b)?.sortOrder, 3)
        XCTAssertEqual(store.index.byProject["2"]?.map(\.id), [c, a, b])
        XCTAssertEqual(store.pending, 0)
        store.reorder([c, a, b])
        XCTAssertEqual(store.pending, 0, "the same order again sends nothing")
    }

    func testSectionsInANewOrderSendTheirSortOrder() async throws {
        let store = store()
        await store.sync()
        store.addSection("2", name: "Umsetzung")
        await store.sync()
        let ids = try XCTUnwrap(store.data.projects["2"]?.sections.map(\.id))
        XCTAssertEqual(ids.count, 2)
        store.reorderSections("2", ids.reversed())
        XCTAssertEqual(store.data.projects["2"]?.sections.map(\.id), ids.reversed())
        await store.sync()
        XCTAssertTrue(matdo.calls.contains { $0.hasPrefix("PATCH sections/") })
        XCTAssertEqual(matdo.data.projects["2"]?.sections.map(\.name), ["Umsetzung", "Planung"])
    }

    func testATeamProjectTheRotationAndAnArchivedProjectGoToMatDo() async throws {
        let store = store()
        await store.sync()
        XCTAssertTrue(store.managesTeams)
        XCTAssertTrue(store.rotates)
        let local = store.addProject(name: "Haushalt", color: "#299438", team: (id: "7", name: "WG"))
        XCTAssertEqual(store.data.projects[local]?.teamName, "WG")
        await store.sync()
        let made = try XCTUnwrap(matdo.data.projects.values.first { $0.name == "Haushalt" })
        XCTAssertEqual(made.teamId, "7")
        XCTAssertTrue(store.hasTeamProjects)
        XCTAssertEqual(store.teamsOfProjects.map(\.name), ["WG"])

        let task = matdo.addTask("Bad putzen", project: made.id)
        await store.sync()
        store.update(task, ["recurrence": "w:1", "dueDate": "2026-10-21", "rotation": ["1", "5"], "assigneeId": "1"])
        await store.sync()
        XCTAssertEqual(matdo.task(task)?.rotation, ["1", "5"])
        XCTAssertEqual(store.data.tasks[task]?.rotation, ["1", "5"])

        store.updateProject(made.id, ["isArchived": true])
        XCTAssertTrue(store.index.archived.contains { $0.id == made.id })
        XCTAssertFalse(store.index.projects.contains { $0.id == made.id })
        await store.sync()
        XCTAssertEqual(matdo.data.projects[made.id]?.isArchived, true)
    }

    /// The board of all tasks: a column per project with a task, the inbox always; a sub-task is no card of its own; a card moved goes to that project.
    func testTheBoardOfAllTasksHasAColumnPerProject() async throws {
        let parent = matdo.addTask("Angebot", project: "2")
        let child = matdo.addTask("Preise", project: "2")
        let store = store()
        await store.sync()
        store.update(child, ["parentId": .string(parent)])
        let today = LocalDate(2026, 10, 19)!
        let options = ViewOptions(sort: .name)
        let all = try XCTUnwrap(TaskFilter.presets.first)
        XCTAssertEqual(all.id, "all")
        let inbox = try XCTUnwrap(store.data.inbox?.id)
        let columns = ProjectBoardView.columns(of: all, in: store, options: options, today: today)
        XCTAssertEqual(columns.first?.projectID, inbox, "the inbox is there without a task, too")
        let work = try XCTUnwrap(columns.first { $0.projectID == "2" })
        XCTAssertTrue(work.tasks.contains { $0.id == parent })
        XCTAssertFalse(work.tasks.contains { $0.id == child }, "a sub-task is no card of its own")
        XCTAssertTrue(columns.dropFirst().allSatisfy { !$0.tasks.isEmpty }, "no empty project")

        // with a filter every task that matches, only its projects
        let found = ProjectBoardView.columns(of: TaskFilter(id: "x", title: "", icon: "", text: "Preise"), in: store, options: options, today: today)
        XCTAssertEqual(found.map(\.projectID), ["2"])
        XCTAssertEqual(found.first?.tasks.map(\.id), [child])

        XCTAssertTrue(ListDrop.take(parent, into: DropGroup(kind: .project(inbox)), before: nil, in: store))
        XCTAssertEqual(store.task(parent)?.projectId, inbox)
        // sent before the test ends: what still waits would reach the server of the next test
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.task(parent)?.projectId, inbox)
        XCTAssertEqual(matdo.task(child)?.projectId, inbox, "its sub-task goes along")
    }

    func testAssignedToMeFindsTheTasksOfThePerson() async throws {
        let mine = matdo.addTask("Meins", project: "2")
        let bens = matdo.addTask("Bens", project: "2")
        let store = store()
        await store.sync()
        store.update(mine, ["assigneeId": "1", "assigneeName": "Admin"])
        store.update(bens, ["assigneeId": "5", "assigneeName": "Ben"])
        store.updateProject("2", ["teamId": "7", "teamName": "WG"])
        await store.sync()
        XCTAssertEqual(TaskFilter.presets(for: store).prefix(2).map(\.id), ["all", "mine"])
        let today = LocalDate(2026, 10, 19)!
        let me = TaskFilter(id: "x", title: "", icon: "", assigned: .me)
        let others = TaskFilter(id: "y", title: "", icon: "", assigned: .others)
        XCTAssertEqual(store.index.open.filter { me.matches($0, store: store, today: today) }.map(\.id), [mine])
        XCTAssertEqual(store.index.open.filter { others.matches($0, store: store, today: today) }.map(\.id), [bens])
    }

    /// Heute, Demnächst, the numbers, the reminders: what is given to nobody or to oneself, as in MatDo's web and its notifications.
    func testATaskOfSomebodyElseIsNotOnThePersonsDay() async throws {
        let monday = LocalDate(2026, 10, 19)!
        let six = LocalTime(18, 0)
        matdo.makeTeamProject("2")
        let bens = matdo.addTask("Bad putzen", project: "2", due: monday, time: six, assignee: "5")
        let mine = matdo.addTask("Müll rausbringen", project: "2", due: monday, time: six, assignee: "1")
        let nobodys = matdo.addTask("Fenster putzen", project: "2", due: monday.adding(days: -1), time: six)
        let old = matdo.addProject("Umzug", archived: true)
        let archived = matdo.addTask("Kartons zurückbringen", project: old, due: monday, time: six)
        let store = store()
        await store.sync()

        XCTAssertEqual(Set(store.due(by: monday).map(\.id)), [mine, nobodys, archived])
        XCTAssertEqual(Set(store.reminders.tasks.map(\.id)), [mine, nobodys], "MatDo reminds of nothing in an archived project")
        XCTAssertEqual(store.reminders.projects["1"], String(localized: "Inbox"))
        XCTAssertEqual(Set(store.index.byProject["2"]?.map(\.id) ?? []), [bens, mine, nobodys], "the project shows everybody's")
        // given to somebody else, it leaves the day
        store.update(mine, ["assigneeId": "5", "assigneeName": "Ben"])
        XCTAssertEqual(Set(store.due(by: monday).map(\.id)), [nobodys, archived])
    }

    func testTheTeamsTheirMembersAndThePlanAreRead() async throws {
        let store = store()
        await store.sync()
        let api = try XCTUnwrap(store.api)
        let teams = try await api.teams()
        XCTAssertEqual(teams.first?.name, "WG")
        XCTAssertEqual(teams.first?.isOwner, true)
        let members = try await api.teamMembers("7")
        XCTAssertEqual(members.map(\.name), ["Admin", "Ben"])
        XCTAssertEqual(members.first?.isMe, true)
        let plan = try await api.plan(team: "7", from: LocalDate(2026, 10, 21))
        XCTAssertTrue(plan.anyPlan)
        XCTAssertEqual(plan.weekStart, LocalDate(2026, 10, 19))
        XCTAssertEqual(plan.entries(of: members[1]).first?.isNext, true)
        XCTAssertEqual(plan.entries(of: members[0]).first?.doneBy, "Admin")
        XCTAssertTrue(plan.unassigned.isEmpty)
        XCTAssertEqual(LocalDate(2026, 10, 25)!.monday, LocalDate(2026, 10, 19))
    }

    func testLabelsAreChanged() async throws {
        let store = store()
        await store.sync()
        store.updateLabel("30", ["name": "anrufen", "color": "#eb8909", "isFavorite": true])
        XCTAssertEqual(store.index.labelsByID["30"]?.isFavorite, true)
        await store.sync()
        XCTAssertTrue(matdo.calls.contains("PATCH labels/30"))
    }
}

/// The keywords of a list on this iPhone are its settings (with the sync: the account's, as MatDo Desktop reads them); the quick add reads them at once.
@MainActor
final class ParityLocalTests: XCTestCase {
    func testTheKeywordsOfAListOnThisIPhoneAreKeptAndRead() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Parity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let connection = Connection(id: "parity-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { nil })
        store.today = { LocalDate(2026, 10, 19)! }
        let project = store.addProject(name: "EIMER", color: "#246fe0")
        var words = store.data.settings?.keywords ?? [:]
        words[.project] = ["Kunde"]
        store.setKeywords(words)
        let id = try XCTUnwrap(store.quickAdd("Kunde EIMER Angebot schreiben"))
        XCTAssertEqual(store.data.tasks[id]?.projectId, project)
        XCTAssertEqual(store.data.tasks[id]?.content, "Angebot schreiben")
        await store.flush()

        let again = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { nil })
        XCTAssertEqual(again.data.settings?.keywords[.project], ["Kunde"])
    }

    /// The examples of the page of the keywords are read by the words a new list has – in the language they are shown in, and in English as the keys say them.
    func testTheExamplesOfTheKeywordsAreRead() {
        let connection = Connection(id: "parity-words", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { nil })
        // with the keyword only a project that exists is taken
        let garden = store.addProject(name: "GARDEN", color: "#246fe0")
        store.addProject(name: "EIMER", color: "#246fe0")
        store.addSection(garden, name: "planning")
        XCTAssertEqual(store.localParse("Project GARDEN mow").project, "GARDEN")
        XCTAssertEqual(store.localParse("Projekt EIMER leeren").project, "EIMER")
        XCTAssertEqual(store.localParse("Milk Label shopping").labels, ["shopping"])
        XCTAssertEqual(store.localParse("Milk Priority 1").priority, 1)
        XCTAssertEqual(store.localParse("Milk Priority high").priority, 1)
        XCTAssertEqual(store.localParse("Sketch #GARDEN Abschnitt planning").section, "planning")
        XCTAssertNotNil(store.localParse("Taxes Deadline Friday").deadline)
        XCTAssertEqual(store.localParse("Milk Beschreibung the big one").description, "the big one")
        XCTAssertNotNil(store.localParse("Rent every 1st").recurrence, "the example of the shortcut")
    }

    func testReorderChangesTheRecordsOfALocalList() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Parity-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let connection = Connection(id: "parity-order", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { nil })
        let a = try XCTUnwrap(store.quickAdd("A"))
        let b = try XCTUnwrap(store.quickAdd("B"))
        store.reorder([b, a])
        XCTAssertEqual(store.index.byProject[DoProject.inboxID]?.map(\.id), [b, a])
        XCTAssertTrue(store.snapshotForTests.queue.isEmpty)
    }
}
