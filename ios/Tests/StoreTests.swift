import MatKit
import XCTest
@testable import MatDo

/// The merge per field and the rules of a check-off.
final class MergeTests: XCTestCase {
    func testWhatThisSaveChangedWinsTheRestComesFromTheNewerVersion() {
        let base: [String: JSONValue] = ["id": "1", "content": "Angebot", "priority": 4, "dueDate": "2026-12-10", "x": "kept"]
        let mine: [String: JSONValue] = ["id": "1", "content": "Angebot schreiben", "priority": 4, "dueDate": "2026-12-10", "x": "kept"]
        let theirs: [String: JSONValue] = ["id": "1", "content": "Angebot", "priority": 1, "dueDate": "2026-12-11", "x": "kept", "newField": true]
        let merged = Merge.merge(base: base, mine: mine, theirs: theirs)
        XCTAssertEqual(merged["content"], "Angebot schreiben")
        XCTAssertEqual(merged["priority"], 1)
        XCTAssertEqual(merged["dueDate"], "2026-12-11")
        XCTAssertEqual(merged["newField"], true)
    }

    func testBothChangedTheSameFieldThisLaterSaveWins() {
        let merged = Merge.merge(base: ["id": "1", "content": "a"], mine: ["id": "1", "content": "b"], theirs: ["id": "1", "content": "c"])
        XCTAssertEqual(merged["content"], "b")
    }

    func testCommentsAndCheckOffsAreMergedByTheirIDs() {
        let c1: JSONValue = ["id": "c1", "text": "alt", "createdAt": "2026-12-01T10:00:00Z"]
        let c2: JSONValue = ["id": "c2", "text": "von mir", "createdAt": "2026-12-03T10:00:00Z"]
        let c3: JSONValue = ["id": "c3", "text": "vom PC", "createdAt": "2026-12-02T10:00:00Z"]
        let c0: JSONValue = ["id": "c0", "text": "hier gelöscht", "createdAt": "2026-11-30T10:00:00Z"]
        let merged = Merge.merge(base: ["id": "1", "comments": [c0, c1]], mine: ["id": "1", "comments": [c1, c2]], theirs: ["id": "1", "comments": [c0, c1, c3]])
        XCTAssertEqual(merged["comments"]?.array?.compactMap { $0["id"]?.string }, ["c1", "c3", "c2"])
    }
}

final class ListDataTests: XCTestCase {
    let today = LocalDate(2026, 10, 19)!

    private func list() -> (ListData, DoTask, DoTask) {
        var data = ListData()
        var parent = DoTask.new(content: "Putzen", projectId: "p", by: "t")
        var child = DoTask.new(content: "Bad", projectId: "p", by: "t")
        child.parentId = parent.id
        parent.dueDate = today
        data.tasks[parent.id] = parent
        data.tasks[child.id] = child
        parent = data.tasks[parent.id]!
        return (data, parent, child)
    }

    func testCheckingOffCompletesTheSubTasksAndReopenTakesItBack() {
        var (data, parent, child) = list()
        let changed = data.complete(parent.id, today: today, by: "Anna", device: "iPhone")
        XCTAssertEqual(Set(changed), [parent.id, child.id])
        XCTAssertTrue(data.tasks[parent.id]!.isCompleted)
        XCTAssertTrue(data.tasks[child.id]!.isCompleted)
        XCTAssertEqual(data.tasks[parent.id]!.completions.count, 1)
        XCTAssertEqual(data.tasks[parent.id]!.revision, 2)

        data.reopen(parent.id, device: "iPhone")
        XCTAssertFalse(data.tasks[parent.id]!.isCompleted)
        XCTAssertTrue(data.tasks[parent.id]!.completions.isEmpty)
    }

    func testARepeatingTaskMovesOnWithItsDeadlineAndOpensItsSubTasks() {
        var (data, parent, child) = list()
        data.tasks[child.id]!.isCompleted = true
        parent.recurrence = "w:1:1"
        parent.deadlineDate = today.adding(days: 2)
        data.tasks[parent.id] = parent
        data.complete(parent.id, today: today, by: "Anna", device: "iPhone")
        let moved = data.tasks[parent.id]!
        XCTAssertFalse(moved.isCompleted)
        XCTAssertEqual(moved.dueDate, LocalDate(2026, 10, 26))
        XCTAssertEqual(moved.deadlineDate, LocalDate(2026, 10, 28))
        XCTAssertEqual(moved.completions.first?.nextDue, LocalDate(2026, 10, 26))
        XCTAssertFalse(data.tasks[child.id]!.isCompleted)

        data.reopen(parent.id, device: "iPhone")
        XCTAssertEqual(data.tasks[parent.id]!.dueDate, today)
        XCTAssertEqual(data.tasks[parent.id]!.deadlineDate, today.adding(days: 2))
    }

    func testPastItsEndARepeatingTaskIsCompleted() {
        var (data, parent, _) = list()
        parent.recurrence = "w:1:1;u=2026-10-25"
        data.tasks[parent.id] = parent
        data.complete(parent.id, today: today, by: "Anna", device: "iPhone")
        XCTAssertTrue(data.tasks[parent.id]!.isCompleted)
    }

    func testDeletingAndMovingTakeTheSubTasksAlong() {
        var (data, parent, child) = list()
        data.move(parent.id, projectId: "q", sectionId: nil, parentId: nil, device: "iPhone")
        XCTAssertEqual(data.tasks[child.id]!.projectId, "q")
        XCTAssertEqual(Set(data.deleteTask(parent.id)), [parent.id, child.id])
        XCTAssertTrue(data.tasks.isEmpty)
    }

    // MARK: names

    private func project(_ id: String, _ name: String, archived: Bool = false, team: String? = nil) -> DoProject {
        var project = DoProject.new(name: name, sortOrder: 1, by: "t")
        project.fields["id"] = .string(id)
        project.fields["isArchived"] = .bool(archived)
        project.fields["teamId"] = .optional(team)
        return project
    }

    private func named(_ projects: DoProject...) -> ListData {
        var data = ListData()
        var inbox = project("1", "Eingang")
        inbox.fields["isInbox"] = true
        for project in [inbox] + projects { data.projects[project.id] = project }
        return data
    }

    func testAProjectInATextIsNeverOneOfTheArchive() {
        let data = named(project("8", "Urlaub", archived: true), project("12", "Urlaub"), project("9", "Garten", archived: true))
        for _ in 0 ..< 5 { XCTAssertEqual(data.project(named: "urlaub")?.id, "12") }
        XCTAssertNil(data.project(named: "Garten"))
    }

    func testOnesOwnProjectComesBeforeOneOfATeam() {
        let data = named(project("3", "Haushalt", team: "7"), project("20", "Haushalt"), project("4", "Putzen", team: "8"), project("15", "Putzen", team: "7"))
        XCTAssertEqual(data.project(named: "Haushalt")?.id, "20")
        XCTAssertEqual(data.project(named: "Putzen")?.id, "4", "then the smaller id: the same text always means the same project")
    }

    func testBothWordsForTheInboxAreTheInbox() {
        let data = named(project("5", "Inbox"))
        for word in ["Inbox", "Eingang", "inbox"] {
            XCTAssertEqual(data.project(named: word)?.id, "1", word)
            let read = QuickAddParser.parse("Anrufen #\(word)", data.parseContext(today: today, now: LocalTime(10, 0)!))
            XCTAssertEqual(read.title, "Anrufen", word)
            XCTAssertEqual(read.project.flatMap { data.project(named: $0)?.id }, "1", word)
        }
    }

    /// MatDo keeps the names of one's own projects apart, and those of each team; the archive counts, and the words for the inbox are taken.
    func testWhichNamesAreTaken() {
        var data = named(project("8", "Urlaub", archived: true), project("3", "Haushalt", team: "7"))
        data.projects["8"]?.sections = [DoSection(id: "80", name: "Packen", sortOrder: 0)]
        XCTAssertEqual(data.project(taking: " urlaub ", team: nil)?.id, "8")
        XCTAssertNil(data.project(taking: "Urlaub", team: nil, except: "8"))
        XCTAssertNil(data.project(taking: "Haushalt", team: nil))
        XCTAssertEqual(data.project(taking: "Haushalt", team: "7")?.id, "3")
        XCTAssertEqual(data.project(taking: "Inbox", team: "7")?.id, "1")
        XCTAssertEqual(data.section(taking: "packen", in: "8")?.id, "80")
        XCTAssertNil(data.section(taking: "Packen", in: "3"))
    }

    /// Two of one name may be there from before (one in the archive): each of them can still be edited.
    func testANameIsOnlyInTheWayWhenItIsNew() {
        let data = named(project("8", "Urlaub", archived: true), project("9", "Urlaub"), project("3", "Haushalt"), project("4", "Urlaub", team: "7"))
        let holiday = data.projects["9"]
        XCTAssertNil(data.namesake(of: holiday, named: "Urlaub", team: nil))
        XCTAssertNil(data.namesake(of: holiday, named: "URLAUB ", team: nil))
        XCTAssertEqual(data.namesake(of: holiday, named: "Haushalt", team: nil)?.id, "3")
        XCTAssertEqual(data.namesake(of: holiday, named: "Urlaub", team: "7")?.id, "4")
        XCTAssertNotNil(data.namesake(of: nil, named: "Urlaub", team: nil))
    }

    func testUnknownFieldsOfANewerClientSurvive() throws {
        let json = try JSONValue.parse(#"{"id":"7","revision":3,"content":"A","priority":2,"future":{"x":1}}"#)
        var task = try XCTUnwrap(DoTask(json: json))
        task.content = "B"
        XCTAssertEqual(task.fields["future"], ["x": 1])
        XCTAssertEqual(task.priority, 2)
    }
}

/// A list on this iPhone synced with MatCloud, against a MatCloud in memory (`FakeCloud`).
@MainActor
final class CloudStoreTests: XCTestCase {
    var cloud: FakeCloud!
    let host = "cloud.test"

    override func setUp() async throws {
        cloud = FakeCloud()
        FakeServerProtocol.register(cloud, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func store(_ id: String = "c1", token: String = "tok") -> ListStore {
        let connection = Connection(id: id, kind: .local, name: "MatCloud", server: "https://\(host)", accountName: "Anna")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { token })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    func testANewListGetsItsInboxAndKeywordsOnce() async throws {
        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.data.projects.values.filter(\.isInbox).map(\.id), ["inbox"])
        XCTAssertEqual(store.data.inbox?.id, "inbox")
        XCTAssertEqual(store.data.inbox?.name, "Eingang")
        XCTAssertNotNil(store.data.settings)
        XCTAssertEqual(cloud.all("projects").count, 1)
        XCTAssertEqual(cloud.record("projects", "inbox")?["isInbox"], true)
        XCTAssertNotNil(cloud.record("settings", "settings"))

        // a second device sees them and makes none
        let other = self.store("c2")
        await other.sync()
        XCTAssertEqual(other.data.projects.count, 1)
        XCTAssertEqual(cloud.all("projects").count, 1)
    }

    func testTwoDevicesStartingTheListAtOnceWriteTheSameInbox() async throws {
        let store = store()
        // the other device read the empty cloud too and pushes its inbox right before this one
        let cloud = self.cloud!
        let theirs = DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "ANNA-PC", now: Date().addingTimeInterval(-1)).json
        cloud.beforePush = { cloud.put("projects", DoProject.inboxID, theirs, updatedAt: Date().addingTimeInterval(-1)) }
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(cloud.all("projects").count, 1)
        XCTAssertEqual(store.data.projects.count, 1)
        XCTAssertEqual(store.data.inbox?.id, "inbox")
        let id = try XCTUnwrap(store.quickAdd("Milch kaufen"))
        await store.sync()
        XCTAssertEqual(cloud.record("tasks", id)?["projectId"], "inbox")
    }

    func testAnotherInboxGivesItsTasksToTheInboxAndGoes() async throws {
        // an older client wrote an inbox of its own, with a task (in a section of it)
        var legacy = DoProject.new(name: "Eingang", sortOrder: 0, by: "OLD-PC")
        legacy.fields["isInbox"] = true
        legacy.sections = [DoSection(id: "s1", name: "Später", sortOrder: 0)]
        var task = DoTask.new(content: "Altes Ding", projectId: legacy.id, by: "OLD-PC")
        task.sectionId = "s1"
        cloud.put("projects", legacy.id, legacy.json)
        cloud.put("tasks", task.id, task.json)

        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.data.projects.keys.sorted(), ["inbox"])
        XCTAssertEqual(store.data.tasks[task.id]?.projectId, "inbox")
        XCTAssertNil(store.data.tasks[task.id]?.sectionId)
        XCTAssertEqual(cloud.record("tasks", task.id)?["projectId"], "inbox")
        XCTAssertTrue(cloud.item("projects", legacy.id)?.isDeleted == true)
        XCTAssertEqual(cloud.all("projects").count, 1)
        XCTAssertEqual(store.pending, 0)
    }

    func testAMatDoInboxKeepsMatDosNumber() {
        var data = ListData()
        var inbox = DoProject.new(name: "Inbox", isInbox: true, sortOrder: 0, by: "server")
        inbox.fields["id"] = "2"
        data.projects["2"] = inbox
        XCTAssertEqual(data.inbox?.id, "2")
        XCTAssertTrue(data.adoptStrayInboxes(device: "iPhone").projects.isEmpty)
        XCTAssertNotNil(data.projects["2"])
    }

    func testQuickAddGoesUpWithItsLabelAndCheckOffsComeDown() async throws {
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Mama anrufen morgen um 15 Uhr @telefon p1"))
        await store.sync()
        let pushed = try XCTUnwrap(cloud.record("tasks", id))
        XCTAssertEqual(pushed["content"], "Mama anrufen")
        XCTAssertEqual(pushed["dueDate"], "2026-10-20")
        XCTAssertEqual(pushed["dueTime"], "15:00")
        XCTAssertEqual(pushed["priority"], 1)
        XCTAssertEqual(pushed["source"], "Mobile")
        let label = try XCTUnwrap(cloud.all("labels").first)
        XCTAssertEqual(label["name"], "telefon")
        XCTAssertEqual(pushed["labels"]?.array?.first, label["id"])
        XCTAssertEqual(store.pending, 0)

        // another device checks it off
        var task = try XCTUnwrap(DoTask(json: pushed))
        task.isCompleted = true
        task.stamp(by: "ANNA-PC", at: Date().addingTimeInterval(1))
        cloud.put("tasks", id, task.json, updatedAt: Date().addingTimeInterval(1))
        await store.sync()
        XCTAssertTrue(store.data.tasks[id]?.isCompleted == true)
    }

    func testAPushThatLostIsMergedPerFieldAndPushedAgain() async throws {
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Angebot schreiben"))
        await store.sync()

        // the PC changes the priority at a later moment, right between the pull and the push of this device, which changes the title
        var theirs = try XCTUnwrap(DoTask(json: cloud.record("tasks", id)))
        theirs.priority = 1
        theirs.stamp(by: "ANNA-PC", at: Date().addingTimeInterval(3600))
        let cloud = self.cloud!
        let later = theirs.json
        cloud.beforePush = { cloud.put("tasks", id, later, updatedAt: Date().addingTimeInterval(3600)) }

        store.update(id, ["content": "Angebot für Müller schreiben"])
        await store.sync()
        XCTAssertGreaterThanOrEqual(cloud.pushes.count, 3, "the push that lost is pushed again")
        let final = try XCTUnwrap(cloud.record("tasks", id))
        XCTAssertEqual(final["content"], "Angebot für Müller schreiben")
        XCTAssertEqual(final["priority"], 1)
        XCTAssertEqual(store.data.tasks[id]?.priority, 1)
        XCTAssertEqual(store.pending, 0)
    }

    func testOfflineChangesWaitAndGoUpLater() async throws {
        let store = store()
        await store.sync()
        cloud.offline = true
        let id = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        store.complete(id)
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        XCTAssertEqual(store.pending, 1)
        XCTAssertTrue(store.data.tasks[id]?.isCompleted == true)

        cloud.offline = false
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(cloud.record("tasks", id)?["isCompleted"], true)
    }

    func testADeleteIsATombstone() async throws {
        let store = store()
        await store.sync()
        let id = try XCTUnwrap(store.quickAdd("Weg damit"))
        await store.sync()
        store.delete(id)
        await store.sync()
        XCTAssertTrue(cloud.item("tasks", id)?.isDeleted == true)
    }

    /// The clock of the other device is three minutes ahead: the delete is later than what it deletes, whatever this iPhone's clock says.
    func testADeleteWinsAgainstAClockThatIsAhead() async throws {
        let store = store()
        await store.sync()
        let ahead = Date().addingTimeInterval(180)
        let theirs = DoTask.new(content: "Vom PC", projectId: DoProject.inboxID, by: "ANNA-PC", now: ahead)
        cloud.put("tasks", theirs.id, theirs.json, updatedAt: ahead)
        await store.sync()
        XCTAssertNotNil(store.data.tasks[theirs.id])
        store.delete(theirs.id)
        await store.sync()
        XCTAssertEqual(cloud.item("tasks", theirs.id)?.isDeleted, true)
        XCTAssertNil(store.data.tasks[theirs.id])
        XCTAssertEqual(store.pending, 0)
    }

    func testAFullAccountIsSaidInTheWordsOfTheCloud() async throws {
        let store = store()
        await store.sync()
        let text = "Dein Speicher ist voll: 1 GB von 1 GB belegt."
        cloud.pushRefusal = .error(507, text)
        let id = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        await store.sync()
        XCTAssertEqual(store.state, .failed(text), "there is a network: it must not say offline")
        XCTAssertEqual(store.pending, 1)

        // a cloud that is busy or restarts has nothing to say: the change waits as without a network
        for status in [408, 429, 502, 503, 504] {
            cloud.pushRefusal = .answer(status, Data("<html></html>".utf8))
            await store.sync()
            XCTAssertEqual(store.state, .offline, "\(status)")
        }

        cloud.pushRefusal = nil
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertNotNil(cloud.record("tasks", id))
    }

    func testATaskTooLongForTheCloudStaysHereAndIsSaidOnce() async throws {
        let store = store()
        await store.sync()
        let long = try XCTUnwrap(store.quickAdd("Protokoll"))
        store.update(long, ["description": .string(String(repeating: "a", count: MatCloudClient.maxDataLength + 1))])
        let other = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertNotNil(cloud.record("tasks", other), "the others go up")
        XCTAssertNil(cloud.record("tasks", long))
        XCTAssertEqual(store.pending, 1, "the list does not count as synced")
        XCTAssertEqual(store.message?.contains("Protokoll"), true)

        store.toldOfMessage()
        await store.sync()
        XCTAssertNil(store.message, "said once")
        XCTAssertEqual(store.pending, 1)

        store.update(long, ["description": "kurz"])
        await store.sync()
        XCTAssertEqual(cloud.record("tasks", long)?["description"], "kurz")
        XCTAssertEqual(store.pending, 0)
    }

    func testASyncThatBringsNothingTouchesNothing() async throws {
        let store = store()
        await store.sync()
        var changes = 0
        store.onChange = { changes += 1 }
        await store.sync()
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(cloud.pushes.count, 1, "only the inbox and the keywords of the start")
    }

    func testARemovedDeviceIsSignedOut() async throws {
        let store = store(token: "revoked")
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
    }
}

/// A MatDo list against MatDo's app API in memory (`FakeMatDo`).
@MainActor
final class MatDoStoreTests: XCTestCase {
    var matdo: FakeMatDo!
    let host = "matdo.test"

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func store(token: String = "mdo_test") -> ListStore {
        let connection = Connection(id: "m1", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { token })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    func testTheFeedFullThenChanges() async throws {
        let first = matdo.addTask("Bericht", due: LocalDate(2026, 10, 19))
        let store = store()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.data.tasks[first]?.content, "Bericht")
        XCTAssertEqual(store.data.projects.count, 2)
        XCTAssertNotNil(store.data.settings?.keywords[.project])

        matdo.rename(first, "Bericht schreiben")
        let second = matdo.addTask("Neu im Web")
        await store.sync()
        XCTAssertEqual(store.data.tasks[first]?.content, "Bericht schreiben")
        XCTAssertNotNil(store.data.tasks[second])
        XCTAssertTrue(matdo.calls.contains { $0.hasPrefix("GET changes") })
    }

    func testQuickAddIsMatDosAndTheLocalTaskIsReplaced() async throws {
        let store = store()
        await store.sync()
        let local = try XCTUnwrap(store.quickAdd("Mama anrufen morgen @telefon #Arbeit"))
        XCTAssertTrue(PendingOp.isLocal(local))
        XCTAssertEqual(store.data.tasks[local]?.dueDate, LocalDate(2026, 10, 20))
        await store.sync()
        XCTAssertNil(store.data.tasks[local])
        let server = try XCTUnwrap(matdo.tasks.first { $0.content == "Mama anrufen" })
        XCTAssertEqual(server.projectId, "2")
        XCTAssertEqual(server.labels, ["30"])
        XCTAssertEqual(store.data.tasks[server.id]?.content, "Mama anrufen")
        XCTAssertEqual(store.pending, 0)
    }

    func testTheOfflineQueueIsReplayedInOrderAndAClientIdMakesATaskOnce() async throws {
        let store = store()
        await store.sync()
        matdo.offline = true
        let local = try XCTUnwrap(store.quickAdd("Angebot schreiben"))
        store.update(local, ["priority": 1])
        store.complete(local)
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        XCTAssertEqual(store.pending, 3)
        XCTAssertTrue(store.data.tasks[local]?.isCompleted == true)

        // back online, but the answer of the first call is lost: it is sent again with the same clientId
        matdo.offline = false
        matdo.loseNextAnswer = true
        await store.sync()
        XCTAssertEqual(store.state, .offline)
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        let made = matdo.tasks.filter { $0.content == "Angebot schreiben" }
        XCTAssertEqual(made.count, 1)
        let task = try XCTUnwrap(made.first)
        XCTAssertEqual(task.priority, 1)
        XCTAssertTrue(task.isCompleted)
        XCTAssertEqual(store.pending, 0)
        XCTAssertTrue(store.data.tasks[task.id]?.isCompleted == true)
        XCTAssertNil(store.data.tasks[local])
    }

    func testARefusedChangeIsDroppedWithMatDosMessage() async throws {
        let id = matdo.addTask("Bericht")
        let store = store()
        await store.sync()
        store.update(id, ["content": ""])
        await store.sync()
        XCTAssertEqual(store.message, "Der Titel fehlt.")
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(store.data.tasks[id]?.content, "Bericht")
    }

    func testA401SignsTheListOut() async throws {
        let store = store(token: "mdo_revoked")
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
    }

    func testNewProjectsAndSectionsGetMatDosNumbers() async throws {
        let store = store()
        await store.sync()
        let project = store.addProject(name: "Umzug", color: "#eb8909")
        store.addSection(project, name: "Kisten")
        let section = try XCTUnwrap(store.data.projects[project]?.sections.first?.id)
        let task = try XCTUnwrap(store.quickAdd("Kartons holen", defaults: QuickDefaults(projectId: project, sectionId: section)))
        _ = task
        await store.sync()
        let server = try XCTUnwrap(matdo.data.projects.values.first { $0.name == "Umzug" })
        XCTAssertEqual(server.sections.first?.name, "Kisten")
        let made = try XCTUnwrap(matdo.tasks.first { $0.content == "Kartons holen" })
        XCTAssertEqual(made.projectId, server.id)
        XCTAssertEqual(store.pending, 0)
    }
}
