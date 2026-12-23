import MatKit
import XCTest
@testable import MatDo

/// The queue of a MatDo list (`MatDoQueue.swift`): nothing a person wrote is lost when MatDo refuses something, nothing is done twice when an answer is
/// lost, and everything stays on the day it was meant for.
@MainActor
final class MatDoQueueTests: XCTestCase {
    var matdo: FakeMatDo!
    var folder: URL!
    let host = "queue.matdo.test"
    let monday = LocalDate(2026, 10, 19)!
    var tuesday: LocalDate { monday.adding(days: 1) }
    /// The day and the time of the iPhone.
    var day = LocalDate(2026, 10, 19)!
    var time = LocalTime(10, 0)!

    /// The page of a proxy: a refusal that is not MatDo's.
    static let page = Data("<html><body>Blocked</body></html>".utf8)

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MatDoQueueTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The list as the app finds it when it starts.
    private func store() -> ListStore {
        let connection = Connection(id: "queue", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { "mdo_test" })
        store.today = { self.day }
        store.now = { self.day.date(time: self.time) }
        return store
    }

    /// A list that was read, now without network.
    private func offline() async -> ListStore {
        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        matdo.offline = true
        return store
    }

    private func online(_ store: ListStore) async {
        matdo.offline = false
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
    }

    // MARK: MatDo refuses something

    func testALabelThatIsGoneDoesNotTakeTheChangeWithIt() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        matdo.deleteLabel("30")
        store.update(id, ["dueDate": .string(tuesday.iso), "priority": 1, "labels": ["30"]])
        await online(store)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, tuesday)
        XCTAssertEqual(store.data.tasks[id]?.priority, 1)
        XCTAssertEqual(store.data.tasks[id]?.labels, [])
        XCTAssertEqual(store.message, String(localized: "“\("Bericht")” is saved, but not all of it: \("Ein Label gibt es nicht mehr.")"))
    }

    func testARefusedLabelDoesNotTakeTheOthersOffTheTask() async throws {
        let shop = matdo.addLabel("einkauf")
        let id = matdo.addTask("Bericht", labels: [shop])
        let store = await offline()
        // only a label that is gone, and nothing else in the call
        store.update(id, ["labels": ["30"]])
        matdo.deleteLabel("30")
        matdo.resetCalls()
        await online(store)
        XCTAssertEqual(matdo.task(id)?.labels, [shop])
        XCTAssertEqual(store.data.tasks[id]?.labels, [shop])
        XCTAssertEqual(matdo.count("PATCH"), 1, "nothing is left of the call")
        XCTAssertEqual(store.message, notSaved("Bericht", "Ein Label gibt es nicht mehr."))

        // and one MatDo refuses without saying which: the list knows of none that is gone
        matdo.offline = true
        store.update(id, ["labels": [.string(shop)], "priority": 1])
        matdo.answer("PATCH tasks", with: .error(422, "Ein Label gibt es nicht mehr.", field: "labels"))
        await online(store)
        XCTAssertEqual(matdo.task(id)?.labels, [shop])
        XCTAssertEqual(matdo.task(id)?.priority, 1)
    }

    func testANewTaskKeepsTheLabelsThatAreLeft() async throws {
        let shop = matdo.addLabel("einkauf")
        let store = await offline()
        // a part of the text is switched off: it goes as fields
        let id = try XCTUnwrap(store.quickAdd("Bis morgen Milch kaufen", defaults: QuickDefaults(labelIds: ["30", shop]), off: [.date]))
        matdo.deleteLabel("30")
        await online(store)
        let made = matdo.tasks(called: "Bis morgen Milch kaufen")
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made.first?.labels, [shop])
        XCTAssertEqual(store.task(id)?.labels, [shop])
        // it names the task: that may be days old
        XCTAssertEqual(store.message, String(localized: "“\("Bis morgen Milch kaufen")” is saved, but not all of it: \("Ein Label gibt es nicht mehr.")"))
    }

    func testAProjectThatIsGoneSendsItsNewTaskToTheInbox() async throws {
        let garden = matdo.addProject("Garten")
        let store = await offline()
        let id = try XCTUnwrap(store.quickAdd("Hecke schneiden morgen", defaults: QuickDefaults(projectId: garden)))
        matdo.deleteProject(garden)
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Hecke schneiden").map(\.projectId), ["1"])
        XCTAssertEqual(store.task(id)?.projectId, "1")
        XCTAssertEqual(store.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.message, String(localized: "“\("Hecke schneiden")” is in the inbox now. \("Das Projekt gibt es nicht.")"))
    }

    func testARefusedProjectDoesNotTakeItsTasksWithIt() async throws {
        let store = await offline()
        let project = store.addProject(name: "Geheim", color: "#eb8909")
        store.addSection(project, name: "Kisten")
        let section = try XCTUnwrap(store.data.projects[project]?.sections.first?.id)
        let quick = try XCTUnwrap(store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: project, sectionId: section)))
        let fields = try XCTUnwrap(store.quickAdd("Bis morgen packen", defaults: QuickDefaults(projectId: project), off: [.date]))
        let old = matdo.addTask("Schon da")
        matdo.answer("POST projects", with: .error(403, "Das darfst du hier nicht."))
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").map(\.projectId), ["1"])
        XCTAssertEqual(matdo.tasks(called: "Bis morgen packen").map(\.projectId), ["1"])
        XCTAssertEqual(store.task(quick)?.projectId, "1")
        XCTAssertEqual(store.task(fields)?.projectId, "1")
        XCTAssertNotNil(store.task(old))
        XCTAssertNil(store.project(project))
        XCTAssertTrue(store.message?.contains("Geheim") == true)
        XCTAssertTrue(store.message?.contains("Das darfst du hier nicht.") == true)
    }

    func testAProjectMatDoHasAlreadyIsThatProject() async throws {
        let store = await offline()
        let local = store.addProject(name: "umzug", color: "#eb8909")
        store.addSection(local, name: "Kisten")
        store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: local))
        // somebody made it in the web meanwhile
        let theirs = matdo.addProject("Umzug")
        await online(store)
        XCTAssertEqual(store.currentID(local), theirs)
        XCTAssertTrue(matdo.projects(called: "umzug").isEmpty)
        XCTAssertEqual(matdo.data.projects[theirs]?.sections.map(\.name), ["Kisten"])
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").map(\.projectId), [theirs])
        XCTAssertNil(store.message)
    }

    func testAProjectInTheArchiveOfMatDoComesBack() async throws {
        let theirs = matdo.addProject("Umzug", archived: true)
        let store = await offline()
        store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: store.addProject(name: "Umzug", color: "#eb8909")))
        await online(store)
        XCTAssertEqual(matdo.projects(called: "Umzug").map(\.id), [theirs])
        XCTAssertEqual(store.data.projects[theirs]?.isArchived, false)
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").map(\.projectId), [theirs])
        XCTAssertNil(store.message)
    }

    func testALabelMatDoHasAlreadyIsThatLabel() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.update(id, ["labels": [.string(store.addLabel(name: "Einkauf", color: "#7ecc49"))]])
        let theirs = matdo.addLabel("einkauf")
        await online(store)
        XCTAssertEqual(matdo.data.labels.count, 2)
        XCTAssertEqual(store.data.tasks[id]?.labels, [theirs])
        XCTAssertNil(store.message)
    }

    // MARK: made here and deleted again

    func testAProjectDeletedAgainIsNeverSent() async throws {
        let store = await offline()
        let local = store.addProject(name: "Umzug", color: "#eb8909")
        store.addSection(local, name: "Kisten")
        store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: local))
        let packing = try XCTUnwrap(store.quickAdd("Bis morgen packen", defaults: QuickDefaults(projectId: local), off: [.date]))
        store.addComment(packing, text: "ok")
        store.deleteProject(local)
        // somebody made one of that name in the web meanwhile and works with it
        let theirs = matdo.addProject("Umzug")
        let task = matdo.addTask("Nachsendeauftrag", project: theirs)
        matdo.resetCalls()
        await online(store)
        XCTAssertEqual(matdo.projects(called: "Umzug").map(\.id), [theirs], "the delete is about the one made here")
        XCTAssertNotNil(matdo.task(task))
        XCTAssertNotNil(store.task(task))
        XCTAssertEqual(matdo.count("POST"), 0)
        XCTAssertEqual(matdo.count("DELETE"), 0)
        XCTAssertNil(store.message)
    }

    func testTheDeleteOfAProjectNeverReachesTheOneSomebodyElseMade() async throws {
        let store = store()
        await store.sync()
        // the call got no answer of MatDo's: it may have arrived
        matdo.answer("POST projects", with: .answer(502, Self.page))
        let local = store.addProject(name: "Umzug", color: "#eb8909")
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: local))
        matdo.offline = true
        store.deleteProject(local)
        let theirs = matdo.addProject("Umzug")
        let task = matdo.addTask("Nachsendeauftrag", project: theirs)
        await online(store)
        XCTAssertEqual(matdo.projects(called: "Umzug").map(\.id), [theirs])
        XCTAssertNotNil(matdo.task(task))
        XCTAssertNotNil(store.task(task))
        XCTAssertTrue(matdo.tasks(called: "Kartons holen").isEmpty, "it was deleted with its project")
        XCTAssertNil(store.message)
    }

    func testAProjectThatGotThereAfterAllIsDeletedInMatDoToo() async throws {
        let store = store()
        await store.sync()
        matdo.loseAnswer(to: "POST projects")
        let local = store.addProject(name: "Umzug", color: "#eb8909")
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        XCTAssertEqual(matdo.projects(called: "Umzug").count, 1)
        matdo.offline = true
        store.deleteProject(local)
        await online(store)
        XCTAssertTrue(matdo.projects(called: "Umzug").isEmpty)
        XCTAssertEqual(matdo.count("POST projects"), 1)
        XCTAssertNil(store.message)
    }

    func testALabelAndASectionDeletedAgainLeaveTheirNamesakesAlone() async throws {
        let store = store()
        await store.sync()
        matdo.answer("POST labels", with: .answer(502, Self.page))
        let label = store.addLabel(name: "eilig", color: "#d03d33")
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        matdo.offline = true
        store.addSection("2", name: "Umsetzung")
        let section = try XCTUnwrap(store.data.projects["2"]?.sections.last?.id)
        store.deleteLabel(label)
        store.deleteSection("2", sectionID: section)

        let theirLabel = matdo.addLabel("eilig")
        let theirSection = matdo.addSection("Umsetzung", to: "2")
        let task = matdo.addTask("Bericht", project: "2", labels: [theirLabel])
        matdo.put(task, into: theirSection)
        await online(store)
        XCTAssertEqual(matdo.task(task)?.labels, [theirLabel])
        XCTAssertEqual(matdo.task(task)?.sectionId, theirSection)
        XCTAssertEqual(store.task(task)?.labels, [theirLabel])
        XCTAssertEqual(store.data.projects["2"]?.sections.map(\.name), ["Planung", "Umsetzung"])
        XCTAssertNil(store.message)
    }

    func testATaskOfMatDosGoesWithTheProjectItWasPutInto() async throws {
        let boxes = matdo.addTask("Kartons holen", due: monday, repeats: "d:1")
        let plan = matdo.addTask("Umzug planen")
        let store = await offline()
        let local = store.addProject(name: "Umzug", color: "#eb8909")
        store.update(boxes, ["projectId": .string(local)])
        store.update(boxes, ["priority": 1])
        store.complete(boxes)
        store.addComment(boxes, text: "zwanzig")
        // this one was taken out of it again in time
        store.update(plan, ["projectId": .string(local)])
        store.update(plan, ["projectId": "1"])
        // and this one was made in the inbox first
        let tape = try XCTUnwrap(store.quickAdd("Klebeband kaufen"))
        store.update(tape, ["projectId": .string(local)])
        store.deleteProject(local)
        XCTAssertNil(store.task(boxes))
        XCTAssertNil(store.task(tape))
        await online(store)
        XCTAssertNil(matdo.task(boxes), "deleted with the project, as here")
        XCTAssertTrue(matdo.tasks(called: "Klebeband kaufen").isEmpty)
        XCTAssertTrue(store.data.tasks.values.allSatisfy { $0.content == "Umzug planen" })
        XCTAssertEqual(matdo.task(plan)?.projectId, "1")
        XCTAssertEqual(store.task(plan)?.projectId, "1")
        XCTAssertNil(store.task(boxes))
        XCTAssertTrue(matdo.projects(called: "Umzug").isEmpty)
        XCTAssertNil(store.message, "nobody has to hear of changes to what was deleted")
    }

    func testASubTaskGoesWithATaskMatDoNeverGot() async throws {
        let shelf = matdo.addTask("Regal aufbauen")
        let store = await offline()
        let move = try XCTUnwrap(store.quickAdd("Umzug"))
        store.quickAdd("Kartons holen", defaults: QuickDefaults(parentId: move))
        store.update(shelf, ["parentId": .string(move)])
        store.delete(move)
        XCTAssertTrue(store.data.tasks.isEmpty)
        matdo.answer("POST tasks/quick", with: .error(422, "Das geht hier nicht.", field: "text"))
        await online(store)
        XCTAssertTrue(matdo.tasks.isEmpty, "neither comes back as a task of its own")
        XCTAssertTrue(store.data.tasks.isEmpty)
        XCTAssertNil(store.message)
    }

    func testATaskOfAProjectDeletedHereAndThereDoesNotComeBack() async throws {
        let garden = matdo.addProject("Garten")
        let store = await offline()
        store.quickAdd("Hecke schneiden", defaults: QuickDefaults(projectId: garden))
        store.quickAdd("Bis morgen Rasen mähen", defaults: QuickDefaults(projectId: garden), off: [.date])
        store.updateProject(garden, ["name": "Arbeit"])
        store.deleteProject(garden)
        matdo.deleteProject(garden)
        await online(store)
        XCTAssertTrue(matdo.tasks.isEmpty)
        XCTAssertTrue(store.data.tasks.isEmpty)
        XCTAssertNil(store.message)
    }

    func testAProjectRenamedBeforeItWasSentLeavesTheOneOfItsFirstNameAlone() async throws {
        let store = await offline()
        let local = store.addProject(name: "Umzug", color: "#eb8909")
        store.updateProject(local, ["name": "Umzug nach Bremen"])
        store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: local))
        let theirs = matdo.addProject("Umzug")
        await online(store)
        XCTAssertEqual(matdo.data.projects[theirs]?.name, "Umzug")
        let made = matdo.projects(called: "Umzug nach Bremen")
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").map(\.projectId), made.map(\.id))
        XCTAssertNil(store.message)
    }

    func testNobodyHearsOfATaskThatWasDeletedAgain() async throws {
        let garden = matdo.addProject("Garten")
        let store = await offline()
        let id = try XCTUnwrap(store.quickAdd("Hecke schneiden", defaults: QuickDefaults(projectId: garden)))
        store.delete(id)
        matdo.deleteProject(garden)
        await online(store)
        XCTAssertTrue(matdo.tasks(called: "Hecke schneiden").isEmpty)
        XCTAssertTrue(store.data.tasks.isEmpty)
        XCTAssertNil(store.message)
    }

    func testATextMayBeginLikeAnIDOfThisIPhone() async throws {
        let store = await offline()
        let id = try XCTUnwrap(store.quickAdd("local-first testen"))
        store.update(id, ["description": "local-only"])
        store.addComment(id, text: "local-abc")
        await online(store)
        let made = try XCTUnwrap(matdo.tasks(called: "local-first testen").first)
        XCTAssertEqual(made.description, "local-only")
        XCTAssertEqual(made.comments.map(\.text), ["local-abc"])
    }

    func testATextThatIsOnlyALabelBecomesATask() async throws {
        let store = await offline()
        // MatDo finds no title in it, this iPhone took the whole text as one
        store.quickAdd("@telefon")
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "@telefon").count, 1)
    }

    func testAnAnswerThatIsNotMatDosLeavesTheChangeWaiting() async throws {
        let store = store()
        await store.sync()
        let answers: [FakeReply] = [
            .answer(404, Self.page), .json(404, ["message": "no Route matched with those values"]), .answer(403, Self.page), .answer(400, Data()),
            .answer(413, Self.page), .error(429, "Zu viele Anfragen."), .answer(408, Data()), .answer(502, Self.page), .error(500, "Interner Fehler."),
            .answer(200, Self.page), .answer(200, Data()),
        ]
        for answer in answers {
            matdo.answer("POST tasks/quick", with: answer)
        }

        let id = try XCTUnwrap(store.quickAdd("Angebot schreiben"))
        for _ in answers where store.pending > 0 {
            await store.sync()
        }

        XCTAssertNil(store.message, "MatDo refused nothing")
        XCTAssertNotNil(store.task(id))
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Angebot schreiben").count, 1)
    }

    func testAChangeOfATaskThatIsGoneIsGivenUp() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.update(id, ["priority": 1])
        matdo.deleteTask(id)
        await online(store)
        XCTAssertNil(store.data.tasks[id])
        XCTAssertEqual(store.message, notSaved("Bericht", "Nicht gefunden."))

        // to delete what is gone already is no reason for a message
        let other = matdo.addTask("Zahlen")
        await store.sync()
        store.toldOfMessage()
        matdo.offline = true
        store.delete(other)
        matdo.deleteTask(other)
        await online(store)
        XCTAssertNil(store.message)
    }

    func testEveryChangeThatIsGivenUpIsNamed() async throws {
        let report = matdo.addTask("Bericht")
        let numbers = matdo.addTask("Zahlen")
        let store = await offline()
        store.update(report, ["priority": 1])
        store.addComment(numbers, text: "Fehlen noch")
        matdo.deleteTask(report)
        matdo.deleteTask(numbers)
        await online(store)
        XCTAssertEqual(store.message, notSaved("Bericht", "Nicht gefunden.") + "\n" + notSaved("Zahlen", "Nicht gefunden."))
    }

    /// A change may be sent while nobody looks at the app, and iOS may end it before anybody does.
    func testWhatWasNotTakenIsStillSaidAfterAStart() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.update(id, ["priority": 1])
        matdo.deleteTask(id)
        await online(store)
        await store.finish()

        let again = self.store()
        XCTAssertEqual(again.message, notSaved("Bericht", "Nicht gefunden."))
        again.toldOfMessage()
        XCTAssertNil(again.message)
        await again.flush()
        XCTAssertNil(self.store().message, "said once")
    }

    private func notSaved(_ title: String, _ reason: String) -> String {
        String(localized: "“\(title)” was not saved: \(reason)")
    }

    // MARK: MatDo stumbles over a call

    /// An error of MatDo that comes with the same call every time: everything behind it goes out, everything new comes in, and the call waits aside.
    func testACallMatDoStumblesOverDoesNotStopTheOthers() async throws {
        let store = store()
        await store.sync()
        matdo.stumbles = "POST tasks/quick"
        let broken = try XCTUnwrap(store.quickAdd("Angebot schreiben"))
        store.addComment(broken, text: "bis Freitag")
        let report = matdo.addTask("Bericht")
        store.addSection("2", name: "Umsetzung")
        for _ in 0 ..< 2 {
            await store.sync()
            XCTAssertNotEqual(store.state, .ok)
            XCTAssertEqual(store.pending, 3)
            XCTAssertNil(store.message)
        }

        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 2, "the task and its comment wait")
        XCTAssertEqual(matdo.data.projects["2"]?.sections.map(\.name), ["Planung", "Umsetzung"], "what comes after it was sent")
        XCTAssertEqual(store.task(report)?.content, "Bericht", "what somebody else did is here")
        XCTAssertEqual(store.task(broken)?.comments.map(\.text), ["bis Freitag"])
        let message = String(localized: "“\("Angebot schreiben")” could not be saved and stays only on this iPhone for now.")
        XCTAssertEqual(store.message, message)
        store.toldOfMessage()

        // a change of it waits, too, and the list read anew does not take it away
        store.update(broken, ["priority": 1])
        XCTAssertEqual(store.pending, 3)
        matdo.answer("PATCH tasks/\(report)", with: .error(404, "Nicht gefunden."))
        store.update(report, ["priority": 2])
        await store.sync()
        await store.sync()
        XCTAssertEqual(store.task(broken)?.priority, 1)
        XCTAssertEqual(store.task(report)?.priority, 4)
        store.toldOfMessage()
        await store.flush()

        // the next start: once more, and that is not said again
        matdo.resetCalls()
        let second = self.store()
        XCTAssertEqual(second.pending, 3)
        await second.sync()
        XCTAssertEqual(second.state, .ok)
        XCTAssertEqual(matdo.count("POST tasks/quick"), 1)
        XCTAssertEqual(second.task(broken)?.content, "Angebot schreiben")
        XCTAssertNil(second.message)
        await second.flush()

        // MatDo is repaired
        matdo.stumbles = nil
        let third = self.store()
        await online(third)
        let made = try XCTUnwrap(matdo.tasks(called: "Angebot schreiben").first)
        XCTAssertEqual(made.priority, 1)
        XCTAssertEqual(made.comments.map(\.text), ["bis Freitag"])
        XCTAssertEqual(third.task(broken)?.id, made.id)
        XCTAssertNil(third.message)
    }

    /// A MatDo that is in trouble altogether says nothing about the call.
    func testAMatDoInTroublePutsNothingAside() async throws {
        let store = store()
        await store.sync()
        store.quickAdd("Angebot schreiben")
        for _ in 0 ..< 5 {
            matdo.answer("POST tasks/quick", with: FakeMatDo.broken)
            matdo.answer("GET changes", with: FakeMatDo.broken)
            await store.sync()
        }

        XCTAssertNil(store.message)
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Angebot schreiben").count, 1)
    }

    /// Deleting what MatDo stumbles over is the way out: nothing of it is sent any more.
    func testWhatIsStuckCanBeDeleted() async throws {
        let report = matdo.addTask("Bericht")
        let store = store()
        await store.sync()
        matdo.stumbles = "tasks"
        let broken = try XCTUnwrap(store.quickAdd("Angebot schreiben"))
        store.update(report, ["description": "Zahlen"])
        for _ in 0 ..< 6 { await store.sync() }
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 2)
        XCTAssertEqual(store.task(report)?.description, "Zahlen")

        matdo.stumbles = nil
        matdo.resetCalls()
        store.delete(broken)
        await store.sync()
        XCTAssertNil(store.task(broken))
        XCTAssertEqual(matdo.count("DELETE"), 0, "MatDo never had it")
        XCTAssertEqual(matdo.count("POST"), 0)
        XCTAssertEqual(matdo.task(report)?.description, "Zahlen", "what else was stuck has another try")
        XCTAssertEqual(store.pending, 0)
    }

    // MARK: too long

    /// A list that was changed by the version before this one may still wait with a name that is too long.
    func testASectionIsFoundByTheNameMatDoKept() async throws {
        let store = await offline()
        let name = String(repeating: "Umsetzung ", count: 20)
        store.addSection("2", name: name)
        let section = try XCTUnwrap(store.project("2")?.sections.last?.id)
        let id = try XCTUnwrap(store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: "2", sectionId: section)))
        await online(store)
        let made = try XCTUnwrap(matdo.data.projects["2"]?.sections.last)
        XCTAssertEqual(made.name.utf16.count, 120)
        XCTAssertEqual(store.task(id)?.sectionId, made.id)
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").first?.sectionId, made.id)
    }

    /// U+0000 comes along with copied text; MatDo's database refuses it.
    func testTextsAreSavedWithoutNulls() async throws {
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Angebot\0 schreiben"))
        store.update(id, ["description": "Zahlen\0 fehlen"])
        store.addComment(id, text: "bis\0 Freitag")
        store.addSection("2", name: "Umsetzung\0")
        store.updateProject("2", ["name": "Arbeit\0en"])
        _ = store.addLabel(name: "eilig\0", color: "#d03d33")
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        let made = try XCTUnwrap(matdo.tasks(called: "Angebot schreiben").first)
        XCTAssertEqual(made.description, "Zahlen fehlen")
        XCTAssertEqual(made.comments.map(\.text), ["bis Freitag"])
        XCTAssertEqual(matdo.data.projects["2"]?.name, "Arbeiten")
        XCTAssertEqual(matdo.data.projects["2"]?.sections.last?.name, "Umsetzung")
        XCTAssertNotNil(matdo.data.label(named: "eilig"))
    }

    // MARK: somebody else checked it off

    /// The list is not of now – a reminder, a widget, the first moments after the start –, and Ben has done today's already: the next day is not checked off.
    func testACheckOffOnAnOldListIsNotTheNextOne() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = store()
        await store.sync()
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        store.complete(id)
        await online(store)
        XCTAssertEqual(matdo.count("/complete"), 0)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.task(id)?.completions.map(\.by), ["Ben"])
    }

    func testACheckOffWhileTheListIsReadIsNotTheNextOne() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = store()
        await store.sync()
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        matdo.holdAnswer(to: "GET changes")
        let reading = Task { await store.sync() }
        while !matdo.isHolding { try await Task.sleep(nanoseconds: 5_000_000) }
        store.complete(id)
        matdo.letGo()
        await reading.value
        await online(store)
        XCTAssertEqual(matdo.count("/complete"), 0)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.task(id)?.completions.map(\.by), ["Ben"])
    }

    /// Checked off by mistake without network and taken back; meanwhile Ben has really done it.
    func testTakingBackOnesOwnCheckOffLeavesTheirs() async throws {
        for repeats in ["d:1", nil] {
            let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: repeats)
            time = LocalTime(10, 0)!
            matdo.resetCalls()
            let store = await offline()
            store.complete(id)
            store.reopen(id)
            matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
            time = LocalTime(12, 0)!
            await online(store)
            XCTAssertEqual(matdo.count("/complete"), 0)
            XCTAssertEqual(matdo.count("/reopen"), 0)
            XCTAssertEqual(matdo.task(id)?.dueDate, repeats == nil ? monday : tuesday)
            XCTAssertEqual(matdo.task(id)?.isCompleted, repeats == nil)
            XCTAssertEqual(store.task(id)?.completions.map(\.by), ["Ben"])
            XCTAssertEqual(store.task(id)?.isCompleted, repeats == nil)
            store.forget()
            await store.flush()
        }
    }

    /// Monday's check-off is with MatDo already. Taken back without network, while Ben does Tuesday: MatDo would take back Ben's.
    func testTakingBackAnOlderCheckOffLeavesTheNewestAlone() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = store()
        await store.sync()
        store.complete(id)
        await online(store)
        matdo.offline = true
        store.reopen(id)
        matdo.today = tuesday
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        await online(store)
        XCTAssertEqual(matdo.count("/reopen"), 0)
        XCTAssertEqual(matdo.task(id)?.dueDate, monday.adding(days: 2))
        XCTAssertEqual(store.task(id)?.dueDate, monday.adding(days: 2))
        XCTAssertEqual(store.task(id)?.completions.count, 2)
    }

    /// The same within a moment, on a list that is a little old: MatDo passes over a check-off of a task that is done, and would take back Ben's next.
    func testTakingBackAtOnceLeavesTheirs() async throws {
        let id = matdo.addTask("Müll rausbringen", due: monday)
        let store = store()
        await store.sync()
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        store.complete(id)
        store.reopen(id)
        await online(store)
        XCTAssertEqual(matdo.count("/reopen"), 0)
        XCTAssertEqual(matdo.task(id)?.isCompleted, true)
        XCTAssertEqual(store.task(id)?.completions.map(\.by), ["Ben"])
    }

    // MARK: somebody put it on another day

    /// Checked off by mistake and taken back, while somebody put the task on Friday: MatDo writes the check-off for Friday, and it is taken back all the same.
    func testACheckOffIsTakenBackThoughTheDateWasMoved() async throws {
        let friday = monday.adding(days: 4)
        for repeats in ["w:1:1", nil] {
            let id = matdo.addTask("Müll rausbringen", due: monday, repeats: repeats)
            matdo.resetCalls()
            let store = await offline()
            store.complete(id)
            store.reopen(id)
            matdo.plan(id, on: friday)
            await online(store)
            XCTAssertEqual(matdo.count("/reopen"), 1)
            XCTAssertEqual(matdo.task(id)?.isCompleted, false)
            XCTAssertEqual(matdo.task(id)?.dueDate, friday)
            XCTAssertEqual(matdo.task(id)?.completions.count, 0)
            XCTAssertEqual(store.task(id)?.isCompleted, false)
            XCTAssertEqual(store.task(id)?.dueDate, friday)
            XCTAssertNil(store.message)
            store.forget()
            await store.flush()
        }
    }

    /// Ben put it on Friday and did it then. Monday's, as the old list here shows it, is that one: the next week is not checked off.
    func testACheckOffOfATaskThatWasMovedAndDoneIsNotTheNextOne() async throws {
        let id = matdo.addTask("Müll rausbringen", due: monday, repeats: "w:1:1")
        let store = store()
        await store.sync()
        matdo.plan(id, on: monday.adding(days: 4))
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        let next = matdo.task(id)?.dueDate
        store.complete(id)
        await online(store)
        XCTAssertEqual(matdo.count("/complete"), 0)
        XCTAssertEqual(matdo.task(id)?.dueDate, next)
        XCTAssertEqual(store.task(id)?.completions.map(\.by), ["Ben"])
    }

    func testACheckOffOfAMovedTaskIsMadeOnce() async throws {
        let id = matdo.addTask("Müll rausbringen", due: monday, repeats: "w:1:1")
        let store = try await losing("/complete") {
            $0.complete(id)
            self.matdo.plan(id, on: self.monday.adding(days: 4))
        }
        XCTAssertEqual(matdo.task(id)?.completions.count, 1)
        XCTAssertEqual(store.task(id)?.completions.map(\.id), matdo.task(id)?.completions.map(\.id))
    }

    /// Put on Tuesday here and done; Ben has done Monday's meanwhile. That is an earlier day: Tuesday's is still to be sent.
    func testACheckOffOfAnEarlierDayIsNotThisOne() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = await offline()
        store.update(id, ["dueDate": .string(tuesday.iso)])
        store.complete(id)
        matdo.complete(id, by: "Ben", at: matdo.noon(daysAgo: 0))
        await online(store)
        XCTAssertEqual(matdo.count("/complete"), 1)
        XCTAssertEqual(matdo.task(id)?.completions.map(\.dueDate), [tuesday, monday])
        XCTAssertEqual(store.task(id)?.dueDate, monday.adding(days: 2))
    }

    // MARK: an answer is lost

    /// Makes a change without network; then the network is back, but the answer to that call is lost; the app ends and starts again.
    private func losing(_ call: String, _ change: (ListStore) throws -> Void) async throws -> ListStore {
        let store = await offline()
        try change(store)
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        matdo.offline = false
        matdo.loseAnswer(to: call)
        await store.sync()
        XCTAssertEqual(store.state, .offline, "the answer was lost")
        XCTAssertGreaterThan(store.pending, 0)
        await store.flush()

        let again = self.store()
        XCTAssertEqual(again.pending, store.pending)
        await online(again)
        XCTAssertNil(again.message)
        XCTAssertEqual(matdo.count(call), 1, "sent once")
        return again
    }

    func testACheckOffIsMadeOnce() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = try await losing("/complete") { $0.complete(id) }
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(id)?.completions.count, 1)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, tuesday)
        XCTAssertEqual(store.data.tasks[id]?.completions.map(\.id), matdo.task(id)?.completions.map(\.id))
    }

    func testTakingACheckOffBackIsDoneOnce() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday.adding(days: -1), repeats: "d:1")
        matdo.complete(id)
        matdo.complete(id)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday.adding(days: 1))
        let store = try await losing("/reopen") { $0.reopen(id) }
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(id)?.completions.count, 1)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, tuesday)
    }

    func testACommentIsWrittenOnce() async throws {
        let id = matdo.addTask("Bericht")
        let first = store()
        await first.sync()
        first.addComment(id, text: "erledigt?")
        await first.sync()
        await first.flush()

        // the same words once more are a comment of their own
        let store = try await losing("POST tasks/\(id)/comments") { [matdo] store in
            matdo?.resetCalls()
            store.addComment(id, text: "erledigt?")
        }
        XCTAssertEqual(matdo.task(id)?.comments.map(\.text), ["erledigt?", "erledigt?"])
        XCTAssertEqual(store.data.tasks[id]?.comments.map(\.id), matdo.task(id)?.comments.map(\.id))
    }

    func testAProjectWithATaskInItIsMadeOnce() async throws {
        let store = try await losing("POST projects") { store in
            store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: store.addProject(name: "Umzug", color: "#eb8909")))
        }
        let made = matdo.projects(called: "Umzug")
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(matdo.tasks(called: "Kartons holen").map(\.projectId), made.map(\.id))
        XCTAssertEqual(store.data.projects.values.filter { $0.name == "Umzug" }.count, 1)
    }

    func testASectionIsMadeOnce() async throws {
        let store = try await losing("POST projects/2/sections") { $0.addSection("2", name: "Umsetzung") }
        XCTAssertEqual(matdo.data.projects["2"]?.sections.map(\.name), ["Planung", "Umsetzung"])
        XCTAssertEqual(store.data.projects["2"]?.sections.map(\.id), matdo.data.projects["2"]?.sections.map(\.id))
    }

    func testALabelIsMadeOnce() async throws {
        let id = matdo.addTask("Bericht")
        let store = try await losing("POST labels") { $0.update(id, ["labels": [.string($0.addLabel(name: "eilig", color: "#d03d33"))]]) }
        XCTAssertEqual(matdo.data.labels.count, 2)
        XCTAssertEqual(store.data.tasks[id]?.labels, matdo.task(id)?.labels)
        XCTAssertEqual(matdo.task(id)?.labels.count, 1)
    }

    /// The look before a call that waited finds the task because of another change: that is no sign that MatDo has done the call.
    func testWhatWaitsIsDoneThoughSomebodyChangedTheTaskMeanwhile() async throws {
        let pills = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let report = matdo.addTask("Bericht")
        let bins = matdo.addTask("Müll rausbringen", due: monday, repeats: "d:1")
        let old = matdo.addTask("Altpapier")
        matdo.complete(bins)
        matdo.complete(old)
        let store = await offline()
        store.complete(pills)
        store.complete(report)
        store.reopen(bins)
        store.reopen(old)
        store.addComment(report, text: "Zahlen fehlen")
        // tried without network: from now on the queue looks before it sends
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        for id in [pills, report, bins, old] {
            matdo.rename(id, "\(matdo.task(id)?.content ?? "") (neu)")
        }

        await online(store)
        XCTAssertEqual(matdo.task(pills)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(pills)?.completions.count, 1)
        XCTAssertEqual(matdo.task(report)?.isCompleted, true)
        XCTAssertEqual(matdo.task(report)?.comments.map(\.text), ["Zahlen fehlen"])
        XCTAssertEqual(matdo.task(bins)?.dueDate, monday)
        XCTAssertEqual(matdo.task(bins)?.completions.count, 0)
        XCTAssertEqual(matdo.task(old)?.isCompleted, false)
        XCTAssertEqual(store.task(pills)?.content, "Tabletten nehmen (neu)")
        XCTAssertEqual(store.task(pills)?.dueDate, tuesday)
        XCTAssertEqual(store.task(bins)?.dueDate, monday)
        XCTAssertNil(store.message)
    }

    func testACheckOffSomebodyMadeMeanwhileIsNotMadeAgain() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = await offline()
        store.complete(id)
        matdo.complete(id, by: "Ben")
        time = LocalTime(12, 0)!
        await online(store)
        XCTAssertEqual(matdo.count("/complete"), 0)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(store.data.tasks[id]?.completions.map(\.by), ["Ben"])
    }

    // MARK: sent on a later day

    func testATextIsReadWithTheDayItWasWrittenOn() async throws {
        let store = await offline()
        let id = try XCTUnwrap(store.quickAdd("Bericht abgeben morgen @neu"))
        XCTAssertEqual(store.task(id)?.dueDate, tuesday)
        day = tuesday
        matdo.today = tuesday
        await online(store)
        let made = matdo.tasks(called: "Bericht abgeben")
        XCTAssertEqual(made.map(\.dueDate), [tuesday], "Monday's tomorrow, not Tuesday's")
        XCTAssertEqual(made.first?.labels.compactMap { matdo.data.labels[$0]?.name }, ["neu"])
        XCTAssertEqual(store.task(id)?.dueDate, tuesday)
        XCTAssertEqual(matdo.count("POST tasks/quick"), 0)

        // a text without a day is MatDo's to read
        matdo.offline = true
        store.quickAdd("Zahlen holen")
        day = tuesday.adding(days: 1)
        await online(store)
        XCTAssertEqual(matdo.count("POST tasks/quick"), 1)
    }

    func testAnAccountInAnotherTimeZoneGetsTheDayOfTheIPhone() async throws {
        // half past eleven here is half past twelve there: MatDo is a day ahead
        time = LocalTime(23, 30)!
        let here = TimeZone.current.secondsFromGMT(for: day.date(time: time))
        matdo.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: here + 3600)).identifier
        matdo.today = tuesday
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Müll rausbringen heute"))
        XCTAssertEqual(store.task(id)?.dueDate, monday)
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Müll rausbringen").map(\.dueDate), [monday])
    }

    func testACheckOffCountsFromTheDayItWasMadeOn() async throws {
        let daily = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let ending = matdo.addTask("Kurs besuchen", due: monday, repeats: "w:1:1;u=2026-10-26")
        let store = await offline()
        store.complete(daily)
        store.complete(ending)
        XCTAssertEqual(store.data.tasks[daily]?.dueDate, tuesday)
        XCTAssertEqual(store.data.tasks[ending]?.dueDate, LocalDate(2026, 10, 26))

        // MatDo gets them eight days later: it would move the first to Wednesday week and end the second
        day = LocalDate(2026, 10, 27)!
        matdo.today = day
        await online(store)
        XCTAssertEqual(matdo.task(daily)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(daily)?.completions.count, 1)
        XCTAssertEqual(store.data.tasks[daily]?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(ending)?.isCompleted, false)
        XCTAssertEqual(matdo.task(ending)?.dueDate, LocalDate(2026, 10, 26))
        XCTAssertEqual(store.data.tasks[ending]?.dueDate, LocalDate(2026, 10, 26))
        XCTAssertNil(store.message)
    }

    func testTheCheckOffsOfTwoDaysKeepTheirDates() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = await offline()
        store.complete(id)
        day = tuesday
        store.complete(id)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, tuesday.adding(days: 1))

        day = tuesday.adding(days: 1)
        matdo.today = day
        await online(store)
        XCTAssertEqual(matdo.task(id)?.dueDate, day, "Wednesday's are still to be taken")
        XCTAssertEqual(matdo.task(id)?.completions.map(\.dueDate), [tuesday, monday])
        XCTAssertEqual(store.data.tasks[id]?.dueDate, day)
        XCTAssertNil(store.message)
    }

    func testTheDeadlineComesBackWithTheDate() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = store()
        await store.sync()
        store.update(id, ["deadlineDate": .string(monday.adding(days: 2).iso)])
        await store.sync()
        matdo.offline = true
        store.complete(id)
        XCTAssertEqual(store.data.tasks[id]?.deadlineDate, monday.adding(days: 3))
        day = monday.adding(days: 5)
        matdo.today = day
        await online(store)
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(id)?.deadlineDate, monday.adding(days: 3))
    }

    func testACheckOffMadeAndTakenBackWithoutNetworkLeavesTheTaskAsItWas() async throws {
        let id = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let store = await offline()
        store.complete(id)
        store.reopen(id)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, monday)
        day = monday.adding(days: 3)
        matdo.today = day
        await online(store)
        XCTAssertEqual(matdo.task(id)?.dueDate, monday)
        XCTAssertEqual(matdo.task(id)?.completions.count, 0)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, monday)
        XCTAssertNil(store.message)
    }

    // MARK: the ids made here

    func testAnOldIDStillReachesTheTask() async throws {
        let store = store()
        await store.sync()
        let local = try XCTUnwrap(store.quickAdd("Bericht"))
        await store.sync()
        XCTAssertNil(store.data.tasks[local], "it has MatDo's number now")

        // a page, a sheet or a notification that was opened before still has the old one
        store.update(local, ["priority": 1])
        store.setDue(local, tuesday)
        store.addComment(local, text: "ok")
        store.complete(local)
        await online(store)
        let made = try XCTUnwrap(matdo.tasks(called: "Bericht").first)
        XCTAssertEqual(made.priority, 1)
        XCTAssertEqual(made.dueDate, tuesday)
        XCTAssertEqual(made.comments.map(\.text), ["ok"])
        XCTAssertTrue(made.isCompleted)
        store.reopen(local)
        XCTAssertEqual(store.task(local)?.isCompleted, false)
        store.delete(local)
        await online(store)
        XCTAssertTrue(matdo.tasks(called: "Bericht").isEmpty)
    }

    func testTheDraftOfAPageFollowsTheNumbers() async throws {
        let store = store()
        await store.sync()
        let project = store.addProject(name: "Umzug", color: "#eb8909")
        let local = try XCTUnwrap(store.quickAdd("Kartons holen @neu", defaults: QuickDefaults(projectId: project, labelIds: ["30"])))
        let draft = try XCTUnwrap(store.data.tasks[local])
        await online(store)
        let now = store.renumbered(draft)
        XCTAssertEqual(now.id, store.currentID(local))
        XCTAssertEqual(now.projectId, matdo.projects(called: "Umzug").first?.id)
        XCTAssertEqual(now.labels, store.task(local)?.labels)
        XCTAssertFalse(now.labels.contains(where: PendingOp.isLocal))
    }

    func testTheIDsOfCheckOffsAndCommentsAreOnlyKeptUntilTheNextStart() async throws {
        let store = store()
        await store.sync()
        let local = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        store.complete(local)
        store.addComment(local, text: "mit Wasser")
        await store.sync()
        await store.flush()
        XCTAssertEqual(store.snapshotForTests.entryIDs.count, 2)
        let next = self.store()
        XCTAssertEqual(next.snapshotForTests.entryIDs, [:])
        XCTAssertEqual(next.task(local)?.content, "Tabletten nehmen", "the id of the task is kept for good: a shortcut may have it")
    }

    func testACommentTakenBackBeforeItWasSentIsNeverSent() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.addComment(id, text: "vertippt")
        store.addComment(id, text: "bleibt")
        let comment = try XCTUnwrap(store.data.tasks[id]?.comments.first)
        store.deleteComment(id, commentID: comment.id)
        XCTAssertEqual(store.pending, 1)
        await online(store)
        XCTAssertEqual(matdo.count("POST tasks/\(id)/comments"), 1)
        XCTAssertEqual(matdo.task(id)?.comments.map(\.text), ["bleibt"])
        XCTAssertNil(store.message)
    }

    func testADeletedCommentIsDeletedInMatDoWhenItGotThereAfterAll() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.addComment(id, text: "vertippt")
        await store.sync()
        matdo.offline = false
        matdo.loseAnswer(to: "/comments")
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        matdo.offline = true
        store.deleteComment(id, commentID: try XCTUnwrap(store.data.tasks[id]?.comments.first).id)
        await online(store)
        XCTAssertEqual(matdo.task(id)?.comments, [])
        XCTAssertEqual(store.data.tasks[id]?.comments, [])
        XCTAssertNil(store.message)
    }

    // MARK: one change is one call

    func testANewPlaceDateAndTitleAreOneCallAndShownAtOnce() async throws {
        let id = matdo.addTask("Bericht")
        let store = await offline()
        store.update(id, ["projectId": "2", "sectionId": "20", "dueDate": .string(tuesday.iso), "content": "Bericht schreiben"])
        let shown = store.data.tasks[id]
        XCTAssertEqual(shown?.projectId, "2")
        XCTAssertEqual(shown?.sectionId, "20")
        XCTAssertEqual(shown?.dueDate, tuesday)
        XCTAssertEqual(shown?.content, "Bericht schreiben")
        XCTAssertEqual(store.pending, 1)
        await online(store)
        XCTAssertEqual(matdo.count("PATCH tasks/"), 1)
        XCTAssertEqual(matdo.task(id)?.projectId, "2")
        XCTAssertEqual(matdo.task(id)?.sectionId, "20")
        XCTAssertEqual(matdo.task(id)?.dueDate, tuesday)
        XCTAssertEqual(matdo.task(id)?.content, "Bericht schreiben")
    }

    func testTheLabelOfThePageAndANewOneOfTheText() async throws {
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Milch kaufen @neu", defaults: QuickDefaults(labelIds: ["30"])))
        XCTAssertEqual(store.task(id)?.labels.count, 2, "at once")
        await online(store)
        let made = try XCTUnwrap(matdo.tasks(called: "Milch kaufen").first)
        XCTAssertEqual(Set(made.labels.compactMap { matdo.data.labels[$0]?.name }), ["telefon", "neu"])
        XCTAssertEqual(store.task(id)?.labels.count, 2)
    }

    // MARK: the state of the sync

    func testWhatPassesIsOfflineAndWhatMatDoSaysIsShown() async throws {
        let store = store()
        await store.sync()
        for status in [408, 429, 502, 503, 504] {
            matdo.answer("GET changes", with: .answer(status, Self.page))
            await store.sync()
            XCTAssertEqual(store.state, .offline, "\(status)")
        }

        matdo.answer("GET changes", with: .error(500, "Die Datenbank antwortet nicht."))
        await store.sync()
        XCTAssertEqual(store.state, .failed("Die Datenbank antwortet nicht."))
        await online(store)
    }

    func testASyncThatBringsNothingTouchesNothing() async throws {
        matdo.addTask("Bericht")
        let store = store()
        await store.sync()
        await store.flush()
        var changes = 0
        store.onChange = { changes += 1 }
        let file = try XCTUnwrap(store.fileURL)
        try FileManager.default.removeItem(at: file)
        await store.sync()
        await store.flush()
        XCTAssertEqual(changes, 0, "no widget, no reminder is made again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nor the file")

        matdo.addTask("Zahlen")
        await store.sync()
        await store.flush()
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testALockedKeychainIsNoSignOut() async throws {
        let connection = Connection(id: "queue", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        var kept = KeychainStore.Kept.unreadable
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, kept: { kept })
        let id = try XCTUnwrap(store.quickAdd("Bericht"))
        await store.sync()
        XCTAssertNotEqual(store.state, .signedOut)
        XCTAssertEqual(store.pending, 1)
        XCTAssertEqual(matdo.calls, [])
        kept = .value("mdo_test")
        await online(store)
        XCTAssertNotNil(store.task(id))
        kept = .nothing
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
    }

    // MARK: the version before

    /// A file exactly as the version before this one wrote it (none of the fields of a call that came later).
    func testTheQueueOfTheVersionBeforeIsSent() async throws {
        let report = matdo.addTask("Bericht", due: monday)
        let water = matdo.addTask("Blumen gießen", due: monday, repeats: "d:1")
        let first = store()
        await first.sync()
        await first.flush()
        let file = try XCTUnwrap(first.fileURL)
        var stored = try XCTUnwrap(try JSONValue.parse(try Data(contentsOf: file)).object)
        for key in ["entryIDs", "tooLong", "putAside", "untold", "stuck", "basesOf"] { stored.removeValue(forKey: key) }
        let client = "0b7e3f0a-5d2f-4c1e-9d7a-2f6f1f1c0a11"
        stored["queue"] = [
            ["id": "a", "method": "POST", "path": "tasks/quick", "body": ["text": "Milch kaufen", "clientId": .string(client)], "kind": "task",
             "localID": .string("local-" + client), "attempts": 0],
            ["id": "b", "method": "PATCH", "path": .string("tasks/local-" + client), "body": ["priority": 1], "kind": "task", "attempts": 0],
            ["id": "c", "method": "POST", "path": .string("tasks/\(report)/comments"), "body": ["text": "ok"], "kind": "task", "attempts": 0],
            ["id": "d", "method": "POST", "path": .string("tasks/\(water)/complete"), "kind": "task", "attempts": 0],
        ]
        try JSONValue.object(stored).encoded().write(to: file)

        let store = store()
        XCTAssertEqual(store.pending, 4)
        XCTAssertFalse(store.isPutAside)
        await online(store)
        XCTAssertEqual(matdo.tasks(called: "Milch kaufen").map(\.priority), [1])
        XCTAssertEqual(matdo.task(report)?.comments.map(\.text), ["ok"])
        XCTAssertEqual(matdo.task(water)?.dueDate, tuesday)
        XCTAssertNil(store.message)
    }
}
