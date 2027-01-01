import MatKit
import XCTest
@testable import MatDo

/// Drag and drop of tasks (`App/Views/TaskDrag.swift`, MatDo Desktop's rules): what a group of a list does with a task dropped on it (`ListDrop.plan`: within its
/// group the order, another section, another day – a drop that changes nothing is refused, so its target is not lit) and what the sidebar takes
/// (`SidebarDrop.accepts`: not its own project, not Heute for a task due today, not a label it has).
@MainActor
final class TaskDropTests: XCTestCase {
    var folder: URL!
    let today = LocalDate(2026, 10, 19)!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TaskDropTests-\(UUID().uuidString)", isDirectory: true)
        WidgetFeed.folderOverride = folder.appendingPathComponent("Widgets", isDirectory: true)
    }

    override func tearDown() async throws {
        WidgetFeed.folderOverride = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func local() -> ListStore {
        let connection = Connection(id: "drop-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder.appendingPathComponent("Lists"), token: { nil })
        store.today = { self.today }
        return store
    }

    private func task(_ id: String, project: String = "p", section: String? = nil, parent: String? = nil, due: LocalDate? = nil) -> DoTask {
        var task = DoTask.new(content: "T\(id)", projectId: project, by: "t")
        task.fields["id"] = .string(id)
        task.sectionId = section
        task.parentId = parent
        task.dueDate = due
        return task
    }

    func testAColumnOfAllTasksTakesATaskOfAnotherProject() {
        let group = DropGroup(kind: .project("q"), members: ["x"])
        XCTAssertEqual(ListDrop.plan(task("a", section: "s"), into: group, before: "x"), .intoProject("q"))
        XCTAssertNil(ListDrop.plan(task("a", section: "s"), into: DropGroup(kind: .project("p"), members: ["a"]), before: nil), "its own project")
    }

    func testWithinItsGroupADropIsTheOrderAndOnlyWithTheManualOrder() {
        let group = DropGroup(kind: .section(project: "p", section: "s"), members: ["a", "b", "c"], manual: true)
        XCTAssertEqual(ListDrop.plan(task("c", section: "s"), into: group, before: "a"), .reorder(["c", "a", "b"]))
        XCTAssertEqual(ListDrop.plan(task("a", section: "s"), into: group, before: nil), .reorder(["b", "c", "a"]), "onto the end")
        XCTAssertNil(ListDrop.plan(task("a", section: "s"), into: group, before: "b"), "before the next one: it stays where it is")
        XCTAssertNil(ListDrop.plan(task("b", section: "s"), into: group, before: "b"), "onto itself")
        XCTAssertNil(ListDrop.plan(task("c", section: "s"), into: group, before: nil), "the last one onto the end")

        var sorted = group
        sorted.manual = false
        XCTAssertNil(ListDrop.plan(task("c", section: "s"), into: sorted, before: "a"), "sorted by date: the order is not one's own")
    }

    func testIntoAnotherSectionAndASubTaskOutOfItsParent() {
        let group = DropGroup(kind: .section(project: "p", section: "s2"), members: ["x", "y"], manual: true)
        XCTAssertEqual(ListDrop.plan(task("a", section: "s1"), into: group, before: "y"), .intoSection("s2", order: ["x", "a", "y"]))
        XCTAssertEqual(ListDrop.plan(task("a", section: nil), into: group, before: nil), .intoSection("s2", order: ["x", "y", "a"]))

        var sorted = group
        sorted.manual = false
        XCTAssertEqual(ListDrop.plan(task("a", section: "s1"), into: sorted, before: "y"), .intoSection("s2", order: nil))

        // a sub-task in the section of its parent is not one of the group's top level: it becomes a task of its own there
        XCTAssertEqual(ListDrop.plan(task("k", section: "s2", parent: "x"), into: group, before: nil), .intoSection("s2", order: ["x", "y", "k"]))
        XCTAssertNil(ListDrop.plan(task("a", project: "q", section: "s1"), into: group, before: nil), "another project's task")

        var done = task("a", section: "s1")
        done.isCompleted = true
        XCTAssertNil(ListDrop.plan(done, into: group, before: nil), "a completed task")
    }

    func testOntoAnotherDay() {
        let tomorrow = today.adding(days: 1)
        let group = DropGroup(kind: .day(tomorrow))
        XCTAssertEqual(ListDrop.plan(task("a", due: today), into: group, before: nil), .onDay(tomorrow))
        XCTAssertEqual(ListDrop.plan(task("a"), into: group, before: nil), .onDay(tomorrow), "a task without a date")
        XCTAssertNil(ListDrop.plan(task("a", due: tomorrow), into: group, before: nil), "its own day")
    }

    func testTheStoreMovesASectionWithTheSubTasksAndADayKeepsTimeAndRepetition() throws {
        let store = local()
        let project = store.addProject(name: "Haus", color: "#299438")
        store.addSection(project, name: "Planung")
        store.addSection(project, name: "Draußen")
        let sections = try XCTUnwrap(store.data.projects[project]?.sections)
        let beet = try XCTUnwrap(store.quickAdd("Hochbeet", defaults: QuickDefaults(projectId: project, sectionId: sections[0].id)))
        let holz = try XCTUnwrap(store.quickAdd("Holz", defaults: QuickDefaults(parentId: beet)))
        let hecke = try XCTUnwrap(store.quickAdd("Hecke", defaults: QuickDefaults(projectId: project, sectionId: sections[1].id)))

        let draussen = DropGroup(kind: .section(project: project, section: sections[1].id), members: [hecke], manual: true)
        XCTAssertTrue(ListDrop.accepts(beet, into: draussen, before: hecke, in: store))
        XCTAssertTrue(ListDrop.take(beet, into: draussen, before: hecke, in: store))
        XCTAssertEqual(store.data.tasks[beet]?.sectionId, sections[1].id)
        XCTAssertEqual(store.data.tasks[holz]?.sectionId, sections[1].id, "the sub-task goes along")
        XCTAssertLessThan(store.data.tasks[beet]!.sortOrder, store.data.tasks[hecke]!.sortOrder, "dropped onto Hecke: before it")
        let now = DropGroup(kind: .section(project: project, section: sections[1].id), members: [beet, hecke], manual: true)
        XCTAssertFalse(ListDrop.accepts(beet, into: now, before: hecke, in: store), "where it is now: nothing to do")
        XCTAssertFalse(ListDrop.take(beet, into: now, before: hecke, in: store))
        XCTAssertFalse(ListDrop.take("gibt-es-nicht", into: now, before: nil, in: store))

        // a day: the time and the repetition stay (only this date moves)
        let walk = try XCTUnwrap(store.quickAdd("Spazieren jeden Tag um 18 Uhr", defaults: QuickDefaults(projectId: project)))
        let before = try XCTUnwrap(store.data.tasks[walk])
        XCTAssertNotNil(before.recurrence)
        XCTAssertNotNil(before.dueTime)
        let day = today.adding(days: 3)
        XCTAssertTrue(ListDrop.take(walk, into: DropGroup(kind: .day(day)), before: nil, in: store))
        let after = try XCTUnwrap(store.data.tasks[walk])
        XCTAssertEqual(after.dueDate, day)
        XCTAssertEqual(after.dueTime, before.dueTime)
        XCTAssertEqual(after.recurrence, before.recurrence)
    }

    func testTheSidebarTakesOnlyWhatChangesSomething() throws {
        let store = local()
        let inbox = try XCTUnwrap(store.data.inbox?.id)
        let work = store.addProject(name: "Arbeit", color: "#246fe0")
        let label = store.addLabel(name: "wichtig", color: "#d03d33")
        let milk = try XCTUnwrap(store.quickAdd("Milch kaufen", defaults: QuickDefaults(projectId: inbox)))
        let report = try XCTUnwrap(store.quickAdd("Bericht", defaults: QuickDefaults(projectId: work, dueDate: today)))
        let task = { (id: String) in store.data.tasks[id]! }

        XCTAssertFalse(SidebarDrop.accepts(task(milk), onto: .inbox, in: store), "its own project")
        XCTAssertTrue(SidebarDrop.accepts(task(milk), onto: .project(work), in: store))
        XCTAssertFalse(SidebarDrop.accepts(task(report), onto: .project(work), in: store))
        XCTAssertFalse(SidebarDrop.accepts(task(report), onto: .today, in: store), "already due today")
        XCTAssertTrue(SidebarDrop.accepts(task(milk), onto: .today, in: store))
        XCTAssertTrue(SidebarDrop.accepts(task(milk), onto: .label(label), in: store))
        XCTAssertFalse(SidebarDrop.accepts(task(milk), onto: .upcoming, in: store), "Demnächst takes nothing")

        XCTAssertTrue(SidebarDrop.take([milk], onto: .today, in: store))
        XCTAssertEqual(task(milk).dueDate, today)
        XCTAssertTrue(SidebarDrop.take([milk], onto: .label(label), in: store))
        XCTAssertFalse(SidebarDrop.accepts(task(milk), onto: .label(label), in: store), "the label it has")
        XCTAssertFalse(SidebarDrop.take([milk], onto: .label(label), in: store))
        XCTAssertTrue(SidebarDrop.take([milk], onto: .project(work), in: store))
        XCTAssertEqual(task(milk).projectId, work)
        XCTAssertFalse(SidebarDrop.take([report], onto: .today, in: store))
    }
}
