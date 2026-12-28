import MatKit
import XCTest
@testable import MatDo

/// A MatCloud list whose cloud gets MatDo's module (MatDesign docs/PRODUCT-MODULES.md sections 4 and 5): `FakeCloud` with `FakeMatDo` as its module at
/// `/api/v1/do` – the switch on 200 (none on 401 or 404 before the module), the move with the old ids, the replay of what was not pushed, a 401.
@MainActor
final class ModuleStoreTests: XCTestCase {
    var cloud: FakeCloud!
    var matdo: FakeMatDo!
    let host = "module.test"
    var folder: URL!

    override func setUp() async throws {
        cloud = FakeCloud()
        matdo = FakeMatDo(seeded: false)
        matdo.prefix = "/api/v1/do/"
        matdo.token = "tok"
        FakeServerProtocol.register(cloud, host: host)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Module-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
        try? FileManager.default.removeItem(at: folder)
    }

    private func store(token: String = "tok", keep: Bool = false) -> ListStore {
        let connection = Connection(id: "module-list", kind: .local, name: "Privat", server: "https://\(host)", accountName: "Anna")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: keep ? folder : nil, token: { token })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    /// The cloud switches: MatDo's module answers, and MatCloud moves the account's items at the first request to it.
    private func switchOn() {
        let cloud = self.cloud!
        let matdo = self.matdo!
        cloud.module = matdo
        cloud.moveItems = { cloud.legacyIDs = matdo.adopt(cloud) }
    }

    private func one(_ content: String, file: StaticString = #filePath, line: UInt = #line) throws -> DoTask {
        let found = matdo.tasks.filter { $0.content == content }
        XCTAssertEqual(found.count, 1, "\(content) once on MatDo", file: file, line: line)
        return try XCTUnwrap(found.first, file: file, line: line)
    }

    func testA404OfAnOlderCloudKeepsTheGeneralSync() async throws {
        cloud.moduleUnknown = 404
        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertFalse(store.cloudModule)
    }

    func testA401KeepsTheGeneralSyncAndAsksAgainOnlyAfterTheInterval() async throws {
        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(cloud.calledModule, ["GET do/me"])
        XCTAssertFalse(store.cloudModule)
        XCTAssertFalse(store.isMatDo)
        XCTAssertTrue(store.keepsRecords)

        let id = try XCTUnwrap(store.quickAdd("Milch kaufen"))
        await store.sync()
        XCTAssertEqual(cloud.record("tasks", id)?["content"], "Milch kaufen")
        XCTAssertEqual(cloud.calledModule, ["GET do/me"], "once per start while it has no module")

        store.moduleInterval = 0
        await store.sync()
        XCTAssertEqual(cloud.calledModule, ["GET do/me", "GET do/me"])
        XCTAssertFalse(store.cloudModule)
        XCTAssertEqual(store.state, .ok)
    }

    func testThePushTheSwitchedCloudRefusesMovesTheListAndReplaysWhatWasNotPushed() async throws {
        let store = store()
        await store.sync()
        let garden = store.addProject(name: "Garten", color: "#299438")
        store.addSection(garden, name: "Beete")
        let beds = try XCTUnwrap(store.data.projects[garden]?.sections.first?.id)
        let urgent = store.addLabel(name: "wichtig", color: "#d03d33")
        let a = try XCTUnwrap(store.quickAdd("Rosen schneiden", defaults: QuickDefaults(projectId: garden, sectionId: beds, labelIds: [urgent])))
        let c = try XCTUnwrap(store.quickAdd("Schere schleifen", defaults: QuickDefaults(projectId: garden, parentId: a)))
        let b = try XCTUnwrap(store.quickAdd("Milch kaufen"))
        let d = try XCTUnwrap(store.quickAdd("Weg damit"))
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        _ = c

        // offline: changed, checked off, deleted, commented, made – not pushed
        cloud.offline = true
        store.update(a, ["content": "Rosen schneiden und düngen"])
        store.complete(b)
        store.delete(d)
        store.addComment(a, text: "Dünger im Keller")
        let f = try XCTUnwrap(store.quickAdd("Beet umgraben", defaults: QuickDefaults(projectId: garden)))
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        XCTAssertEqual(store.pending, 4)

        // meanwhile the cloud got MatDo's module: the general sync refuses the push (403), the list asks `me` at once and moves
        cloud.offline = false
        switchOn()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertTrue(store.cloudModule)
        XCTAssertTrue(store.isMatDo)
        XCTAssertFalse(store.keepsRecords)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(cloud.calledModule.filter { $0 == "GET do/me" }.count, 2)
        XCTAssertEqual(cloud.calledModule.filter { $0 == "GET do/legacy-ids" }.count, 1)

        // nothing twice, every change on MatDo
        let projects = matdo.data.projects.values.filter { $0.name == "Garten" }
        XCTAssertEqual(projects.count, 1)
        let gardenM = try XCTUnwrap(projects.first)
        XCTAssertEqual(matdo.data.labels.values.filter { $0.name == "wichtig" }.count, 1)
        let urgentM = try XCTUnwrap(matdo.data.labels.values.first { $0.name == "wichtig" })
        let newA = try one("Rosen schneiden und düngen")
        XCTAssertEqual(newA.projectId, gardenM.id)
        XCTAssertEqual(newA.sectionId, gardenM.sections.first?.id)
        XCTAssertEqual(newA.labels, [urgentM.id])
        XCTAssertEqual(newA.comments.map(\.text), ["Dünger im Keller"])
        XCTAssertEqual(matdo.sent.first { $0.call == "PATCH tasks/\(newA.id)" }?.body.object?.keys.sorted(), ["content"], "only the field changed")
        XCTAssertEqual(try one("Schere schleifen").parentId, newA.id)
        let newB = try one("Milch kaufen")
        XCTAssertTrue(newB.isCompleted)
        XCTAssertEqual(newB.projectId, "1", "the inbox is MatDo's")
        XCTAssertTrue(matdo.tasks.filter { $0.content == "Weg damit" }.isEmpty)
        XCTAssertTrue(matdo.calls.contains { $0.hasPrefix("DELETE tasks/") })
        let newF = try one("Beet umgraben")
        XCTAssertEqual(newF.projectId, gardenM.id)
        XCTAssertEqual(matdo.clientIDs[f], newF.id, "made here: POST tasks with a clientId")

        // the list shows MatDo's records under MatDo's ids; the old ids still find them (widgets, reminders, shortcuts)
        XCTAssertEqual(store.data.inbox?.id, "1")
        XCTAssertNil(store.data.tasks[a])
        XCTAssertEqual(store.data.tasks[newA.id]?.content, "Rosen schneiden und düngen")
        XCTAssertEqual(store.currentID(a), newA.id)
        XCTAssertEqual(store.currentID(f), newF.id)
        XCTAssertEqual(store.currentID(garden), gardenM.id)
        XCTAssertTrue(store.data.tasks[newB.id]?.isCompleted == true)
        XCTAssertNil(store.data.tasks.values.first { $0.content == "Weg damit" })

        // from now on MatDo's calls, the general sync takes nothing more
        let pushes = cloud.pushes.count
        let g = try XCTUnwrap(store.quickAdd("Gießkanne kaufen"))
        XCTAssertTrue(PendingOp.isLocal(g))
        await store.sync()
        XCTAssertEqual(cloud.pushes.count, pushes)
        XCTAssertTrue(matdo.calls.contains("POST tasks/quick"))
        let newG = try one("Gießkanne kaufen")
        XCTAssertEqual(store.currentID(g), newG.id)
        XCTAssertEqual(store.pending, 0)
    }

    func testANewStartOnAMovedCloudMovesAtTheFirstSyncOnce() async throws {
        let first = store(keep: true)
        await first.sync()
        let a = try XCTUnwrap(first.quickAdd("Angebot schreiben p2"))
        await first.sync()
        cloud.offline = true
        first.update(a, ["priority": 1])
        await first.sync()
        await first.flush()
        XCTAssertEqual(first.pending, 1)

        cloud.offline = false
        switchOn()
        let second = store(keep: true)
        XCTAssertFalse(second.cloudModule)
        XCTAssertEqual(second.pending, 1)
        await second.sync()
        XCTAssertEqual(second.state, .ok)
        XCTAssertTrue(second.cloudModule)
        let newA = try one("Angebot schreiben")
        XCTAssertEqual(newA.priority, 1)
        XCTAssertEqual(matdo.sent.first { $0.call == "PATCH tasks/\(newA.id)" }?.body.object?.keys.sorted(), ["priority"])
        XCTAssertEqual(second.data.tasks[newA.id]?.priority, 1)
        await second.flush()

        // the next start is a MatDo list on MatCloud at once: no second move
        let third = store(keep: true)
        XCTAssertTrue(third.cloudModule)
        XCTAssertTrue(third.isMatDo)
        await third.sync()
        XCTAssertEqual(third.state, .ok)
        XCTAssertEqual(matdo.calls.filter { $0 == "GET legacy-ids" }.count, 0, "the cloud answers legacy-ids itself")
        XCTAssertEqual(cloud.calledModule.filter { $0 == "GET do/legacy-ids" }.count, 1)
        XCTAssertEqual(third.data.tasks[newA.id]?.priority, 1)
        XCTAssertEqual(third.currentID(a), newA.id)
        XCTAssertEqual(matdo.tasks.filter { $0.content == "Angebot schreiben" }.count, 1)
    }

    func testAReplayedCreateOfATaskTheCloudHadAnswersThatTask() async throws {
        let store = store()
        await store.sync()
        let a = try XCTUnwrap(store.quickAdd("Fenster putzen"))
        await store.sync()
        cloud.offline = true
        store.update(a, ["priority": 2])
        await store.sync()

        // the cloud switched more than 90 days ago: legacy-ids is empty, but the import kept the old key as the task's clientId
        cloud.offline = false
        let cloud = self.cloud!
        let matdo = self.matdo!
        cloud.module = matdo
        cloud.moveItems = { _ = matdo.adopt(cloud) }
        store.moduleInterval = 0
        await store.sync()
        XCTAssertTrue(store.cloudModule)
        XCTAssertEqual(store.state, .ok)
        let moved = try one("Fenster putzen")
        XCTAssertEqual(moved.priority, 2, "the change went to the task MatDo has")
        XCTAssertEqual(matdo.sent.first { $0.call == "POST tasks" }?.body["clientId"]?.string, a)
        XCTAssertEqual(store.currentID(a), moved.id)
        XCTAssertEqual(store.data.tasks.values.filter { $0.content == "Fenster putzen" }.count, 1)
    }

    func testWhatSomebodyChangedInMatDoLaterStaysWhenThisIPhoneComesBackWithAnOldState() async throws {
        let store = store()
        await store.sync()
        let title = try XCTUnwrap(store.quickAdd("Angebot"))
        let kept = try XCTUnwrap(store.quickAdd("Rechnung"))
        let gone = try XCTUnwrap(store.quickAdd("Notiz"))
        let done = try XCTUnwrap(store.quickAdd("Blumen heute"))
        let full = store.addProject(name: "Umzug", color: "#299438")
        await store.sync()

        // offline: a new title and a priority, three deletes, a check-off
        cloud.offline = true
        store.update(title, ["content": "Angebot (alt)", "priority": 1])
        store.delete(kept)
        store.delete(gone)
        store.complete(done)
        store.deleteProject(full)
        await store.sync()

        // the cloud moves the account, and somebody goes on working in MatDo
        let legacy = matdo.adopt(cloud)
        cloud.legacyIDs = legacy
        cloud.module = matdo
        func id(_ old: String) -> String { legacy.first { $0["old"]?.string == old }?["id"]?.text ?? "" }
        try await Task.sleep(nanoseconds: 20_000_000)
        matdo.rename(id(title), "Angebot Becker")
        matdo.rename(id(kept), "Rechnung Becker")
        matdo.complete(id(done))
        matdo.addTask("Kartons", project: id(full))

        cloud.offline = false
        store.moduleInterval = 0
        await store.sync()
        XCTAssertTrue(store.cloudModule)
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.task(id(title))?.content, "Angebot Becker", "the later title stays")
        XCTAssertEqual(matdo.task(id(title))?.priority, 1, "what only this iPhone changed arrives")
        XCTAssertEqual(store.task(title)?.content, "Angebot Becker")
        XCTAssertEqual(store.task(title)?.priority, 1)
        XCTAssertEqual(store.data.tasks[id(kept)]?.content, "Rechnung Becker")
        XCTAssertNotNil(matdo.task(id(kept)))
        XCTAssertNil(matdo.task(id(gone)))
        XCTAssertEqual(matdo.task(id(done))?.completions.count, 1)
        XCTAssertEqual(matdo.count("/complete"), 0)
        XCTAssertEqual(matdo.projects(called: "Umzug").count, 1, "a task was put into it after it was deleted here")
        XCTAssertEqual(matdo.tasks(called: "Kartons").count, 1)
    }

    func testWhatAnotherDevicePushedBeforeTheSwitchIsReadFirst() async throws {
        let store = store()
        await store.sync()
        let a = try XCTUnwrap(store.quickAdd("Angebot"))
        await store.sync()
        cloud.offline = true
        store.update(a, ["priority": 1])
        await store.sync()

        cloud.offline = false
        var theirs = try XCTUnwrap(cloud.record("tasks", a)?.object)
        theirs["content"] = "Angebot Becker"
        theirs["updatedAt"] = .string(ISODate.format(Date()))
        cloud.put("tasks", a, .object(theirs))
        switchOn()
        store.moduleInterval = 0
        await store.sync()
        XCTAssertTrue(store.cloudModule)
        let moved = try one("Angebot Becker")
        XCTAssertEqual(moved.priority, 1)
        XCTAssertEqual(matdo.sent.first { $0.call == "PATCH tasks/\(moved.id)" }?.body.object?.keys.sorted(), ["priority"])
    }

    func testFilesOfThisIPhoneGoToMatDoWithTheMove() async throws {
        let store = store(keep: true)
        await store.sync()
        let a = try XCTUnwrap(store.quickAdd("Steuer"))
        await store.sync()
        // attached before the list was synced
        let files = AttachmentFiles(list: "module-list", lists: folder)
        try files.attach(StagedFile.write(Data("Beleg".utf8), named: "Beleg.pdf"), named: "Beleg.pdf", to: a, at: Date())
        XCTAssertEqual(store.attachments(of: a).map(\.name), ["Beleg.pdf"])

        switchOn()
        store.moduleInterval = 0
        await store.sync()
        await store.finish()
        let moved = try one("Steuer")
        XCTAssertEqual(moved.attachments.map(\.name), ["Beleg.pdf"])
        XCTAssertEqual(store.attachments(of: a).map(\.name), ["Beleg.pdf"])
        XCTAssertEqual(store.pending, 0)
    }

    func testA401SignsTheMovedListOut() async throws {
        switchOn()
        let store = store()
        await store.sync()
        XCTAssertTrue(store.cloudModule)
        XCTAssertEqual(store.state, .ok)

        cloud.tokens.remove("tok")
        store.quickAdd("Noch eins")
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
    }

    func testA401OfMeSignsOutAndMovesNothing() async throws {
        switchOn()
        let store = store(token: "revoked")
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertFalse(store.cloudModule)
    }

    func testTheModuleNeedsTheProtocolHeader() async throws {
        switchOn()
        let server = URL(string: "https://\(host)")!
        let plain = MatDoAPI(base: MatDoAPI.cloudBase(server), token: "tok", session: FakeServerProtocol.session())
        do {
            _ = try await plain.call("GET", "me")
            XCTFail("MatCloud refuses a request without X-MatCloud-Protocol")
        } catch let error as MatAPIError {
            XCTAssertEqual(error.status, 400)
        }

        let api = MatDoAPI.cloud(server: server, token: "tok", userAgent: "MatDo/test (ios)", session: FakeServerProtocol.session())
        let me = try await api.me()
        XCTAssertEqual(me.name, "Admin")
        XCTAssertEqual(api.client.baseURL.absoluteString, "https://\(host)/api/v1/do")
    }

    func testTheMoveMapsByOldIDsNamesAndTheInboxAndSendsOnlyWhatIsNeeded() throws {
        let inbox = DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "iPhone")
        var work = DoProject.new(name: "Arbeit", sortOrder: 1, by: "iPhone")
        work.fields["id"] = .string(Format.newID())
        let phone = DoLabel.new(name: "Telefon", sortOrder: 0, by: "iPhone")
        var parent = DoTask.new(content: "Angebot", projectId: inbox.id, by: "iPhone")
        var child = DoTask.new(content: "Preise", projectId: inbox.id, by: "iPhone")
        child.parentId = parent.id
        let gone = DoTask.new(content: "Weg", projectId: inbox.id, by: "iPhone")
        var made = DoTask.new(content: "Anrufen", projectId: inbox.id, by: "iPhone")
        made.labels = [phone.id]

        var old = ListSnapshot()
        old.data.projects = [inbox.id: inbox, work.id: work]
        old.data.labels = [phone.id: phone]
        old.bases = [ListSnapshot.key("tasks", parent.id): parent.json, ListSnapshot.key("tasks", child.id): child.json,
                     ListSnapshot.key("tasks", gone.id): gone.json, ListSnapshot.key("projects", work.id): work.json]
        // here: parent and child moved to "Arbeit", one deleted, one made with a label made here too (MatDo has "telefon")
        parent.projectId = work.id
        child.projectId = work.id
        old.data.tasks = [parent.id: parent, child.id: child, made.id: made]
        let now = Date()
        for key in ["tasks/\(parent.id)", "tasks/\(child.id)", "tasks/\(gone.id)", "tasks/\(made.id)", "labels/\(phone.id)", "settings/settings"] {
            old.dirty[key] = now
        }

        let legacy = [LegacyID(kind: "project", old: work.id, id: "2"), LegacyID(kind: "task", old: parent.id, id: "101"),
                      LegacyID(kind: "task", old: child.id, id: "102"), LegacyID(kind: "task", old: gone.id, id: "104")]
        func task(_ id: String, _ content: String, parent: String? = nil) -> JSONValue {
            ["id": .string(id), "revision": 900, "content": .string(content), "projectId": "1", "sectionId": .null, "parentId": .optional(parent),
             "priority": 4, "labels": [], "isCompleted": false, "comments": [], "completions": []]
        }
        let feed = MatDoChanges(json: [
            "full": true, "cursor": "c1",
            "projects": [["id": "1", "revision": 900, "name": "Eingang", "isInbox": true, "sections": []],
                         ["id": "2", "revision": 900, "name": "Arbeit", "isInbox": false, "sections": []]],
            "labels": [["id": "30", "revision": 900, "name": "telefon"]],
            "tasks": [task("101", "Angebot"), task("102", "Preise", parent: "101"), task("104", "Weg")],
            "settings": ["id": "settings", "keywords": ["project": ["Projekt"]]],
        ])
        let me = MatDoMe(json: ["id": "1", "name": "Anna", "features": ["quick"]])

        let result = ModuleMove.plan(old, legacy: legacy, feed: feed, me: me)
        let calls = result.queue.map { "\($0.method) \($0.path)" }
        XCTAssertEqual(calls, ["PATCH tasks/101", "POST tasks", "DELETE tasks/104"], "no label made twice, the sub-task moves with its parent, the keywords stay MatDo's")
        let move = try XCTUnwrap(result.queue.first?.body)
        XCTAssertEqual(move["projectId"], "2")
        XCTAssertEqual(move["parentId"], .null)
        let create = try XCTUnwrap(result.queue[1].body)
        XCTAssertEqual(create["labels"], ["30"])
        XCTAssertEqual(create["projectId"], "1")
        XCTAssertEqual(create["clientId"]?.string, made.id)
        XCTAssertEqual(result.queue[1].localID, PendingOp.localPrefix + made.id)
        XCTAssertNil(create["isCompleted"])

        XCTAssertTrue(result.cloudModule)
        XCTAssertTrue(result.dirty.isEmpty)
        XCTAssertTrue(result.bases.isEmpty)
        XCTAssertEqual(result.cursor, "c1")
        XCTAssertEqual(result.idMap[parent.id], "101")
        XCTAssertEqual(result.idMap[inbox.id], "1")
        XCTAssertEqual(result.idMap[phone.id], "30")
        XCTAssertEqual(result.idMap[made.id], PendingOp.localPrefix + made.id)
        XCTAssertEqual(result.data.tasks["101"]?.projectId, "2", "shown moved until MatDo answers")
        XCTAssertNil(result.data.tasks["104"])
        XCTAssertEqual(result.data.tasks[PendingOp.localPrefix + made.id]?.labels, ["30"])
        XCTAssertEqual(result.data.settings?.keywords[.project], ["Projekt"])
    }
}
