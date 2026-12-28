import MatKit
import XCTest
@testable import MatDo

/// The cloud is not as this list left it: its data was deleted there, an older backup is back, or both went on without each other. Nothing is lost then, and nothing
/// old writes over what is newer.
@MainActor
final class CloudAgainTests: XCTestCase {
    var cloud: FakeCloud!
    var folder: URL!
    let host = "again.cloud.test"
    private var clock = LocalDate(2026, 10, 19)!.date(time: LocalTime(9, 0))
    private var token = "tok"

    override func setUp() async throws {
        cloud = FakeCloud()
        FakeServerProtocol.register(cloud, host: host)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloudAgainTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
        try? FileManager.default.removeItem(at: folder)
    }

    private var synced: Connection {
        Connection(id: "again", kind: .local, name: "Privat", server: "https://\(host)", accountName: "Anna", accountID: "7")
    }

    private var alone: Connection { Connection(id: "again", kind: .local, name: "Privat", server: "", accountName: nil) }

    private func store(_ connection: Connection? = nil) -> ListStore {
        let store = ListStore(connection: connection ?? synced, session: FakeServerProtocol.session(), folder: folder, token: { self.token })
        store.today = { LocalDate(2026, 10, 19)! }
        store.now = { self.clock }
        return store
    }

    /// Another device changes a record of the cloud.
    private func elsewhere(_ collection: String, _ id: String, _ fields: [String: JSONValue]) throws {
        clock += 60
        var record = try XCTUnwrap(cloud.record(collection, id)?.object)
        record.merge(fields) { _, new in new }
        record["updatedAt"] = .string(ISODate.format(clock))
        record["updatedBy"] = "ANNA-PC"
        cloud.put(collection, id, .object(record), updatedAt: clock)
        clock += 60
    }

    // MARK: deleted there, an older backup

    func testAListWhoseCloudWasEmptiedGoesUpAgain() async throws {
        let store = store()
        let garden = store.addProject(name: "Garten", color: "#2e7d32")
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden @draußen", defaults: QuickDefaults(projectId: garden)))
        await store.sync()
        let gone = try XCTUnwrap(store.quickAdd("Milch kaufen"))
        await store.sync()
        store.delete(gone)
        await store.sync()
        XCTAssertEqual(store.pending, 0)

        cloud.wipe()
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
        cloud.tokens = ["tok2"]
        token = "tok2"
        // as `AppModel.linkCloud` does it for the account of the list
        store.readAgain()
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(cloud.record("tasks", hedge)?["content"], "Hecke schneiden")
        XCTAssertEqual(cloud.record("projects", garden)?["name"], "Garten")
        XCTAssertEqual(cloud.all("projects").count, 2, "the inbox, too")
        XCTAssertEqual(cloud.all("labels").count, 1)
        XCTAssertEqual(cloud.all("settings").count, 1)
        XCTAssertEqual(cloud.all("tasks").count, 1)
        XCTAssertNotNil(store.task(hedge))

        let pushes = cloud.pushes.count
        store.readAgain()
        await store.sync()
        XCTAssertEqual(cloud.pushes.count, pushes, "a cloud that has everything gets nothing")
    }

    func testAnOlderBackupOfTheCloudIsBroughtUpToDate() async throws {
        let store = store()
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        let theirs = try XCTUnwrap(store.quickAdd("Müll rausbringen"))
        await store.sync()
        let backup = cloud.backup
        clock += 600
        store.update(hedge, ["content": "Hecke schneiden und düngen"])
        let later = try XCTUnwrap(store.quickAdd("Blumen gießen"))
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        // it has read its own changes, too, as it does while it is in front
        await store.sync()

        cloud.restore(backup)
        store.startLive()
        for _ in 0 ..< 300 where cloud.record("tasks", later) == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(cloud.record("tasks", hedge)?["content"], "Hecke schneiden und düngen", "the newer one goes up")
        XCTAssertEqual(store.task(hedge)?.content, "Hecke schneiden und düngen")
        XCTAssertNotNil(cloud.record("tasks", later))
        // what others write under a revision this list had read before arrives again
        try elsewhere("tasks", theirs, ["priority": 1])
        for _ in 0 ..< 300 where store.task(theirs)?.priority != 1 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(store.task(theirs)?.priority, 1)
        store.stopLive()
    }

    /// The cloud answers at once when it is behind the list: that must not become one request after the other.
    func testAListAheadOfItsCloudDoesNotAskWithoutAPause() async throws {
        let store = store()
        store.quickAdd("Hecke schneiden")
        await store.sync()
        let backup = cloud.backup
        store.quickAdd("Blumen gießen")
        await store.sync()
        await store.sync()
        XCTAssertGreaterThan(store.snapshotForTests.latest, 0)
        cloud.pushRefusal = .error(507, "Dein Speicher ist voll.")
        cloud.restore(backup)
        store.startLive()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        store.stopLive()
        XCTAssertLessThanOrEqual(cloud.waits, 2)
        XCTAssertGreaterThan(cloud.waits, 0)
    }

    // MARK: switched off and on again

    /// The sync off and later on again with the same account; `pause` is what happens in between.
    private func again(_ store: ListStore, _ pause: () throws -> Void) async throws {
        await store.unlink(alone)
        XCTAssertFalse(store.isCloud)
        try pause()
        clock += 60
        await store.prepareCloudLink(for: synced)
        store.link(synced)
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
    }

    func testWhatOthersDidWhileTheSyncWasOffStays() async throws {
        let store = store()
        let bins = try XCTUnwrap(store.quickAdd("Müll rausbringen"))
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        let old = try XCTUnwrap(store.quickAdd("Altes Ding"))
        await store.sync()
        try await again(store) {
            try elsewhere("tasks", bins, ["content": "Müll und Papier rausbringen", "isCompleted": true])
            try elsewhere("tasks", hedge, ["content": "Hecke schneiden und düngen"])
            store.update(hedge, ["priority": 1])
            cloud.put("tasks", old, nil, updatedAt: clock)
        }

        for task in [store.task(bins)?.json, cloud.record("tasks", bins)] {
            XCTAssertEqual(task?["content"], "Müll und Papier rausbringen")
            XCTAssertEqual(task?["isCompleted"], true)
        }

        // changed on both sides: both are there
        for task in [store.task(hedge)?.json, cloud.record("tasks", hedge)] {
            XCTAssertEqual(task?["content"], "Hecke schneiden und düngen")
            XCTAssertEqual(task?["priority"], 1)
        }

        XCTAssertNil(store.task(old), "deleted there, and not touched here")
        XCTAssertNil(store.snapshotForTests.basesOf)
    }

    /// Another account has none of it: the list goes there as a whole.
    func testAnotherAccountGetsTheWholeList() async throws {
        let store = store()
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        await store.sync()
        await store.unlink(alone)
        let other = FakeCloud()
        FakeServerProtocol.register(other, host: "ben.cloud.test")
        defer { FakeServerProtocol.unregister(host: "ben.cloud.test") }
        let ben = Connection(id: "again", kind: .local, name: "Privat", server: "https://ben.cloud.test", accountName: "Ben", accountID: "8")
        await store.prepareCloudLink(for: ben)
        XCTAssertTrue(store.snapshotForTests.bases.isEmpty)
        store.link(ben)
        await store.sync()
        XCTAssertNotNil(other.record("tasks", hedge))
    }

    /// Nobody knows what was changed on which side (the first time, or a list switched off by a version of before): the later one counts as a whole, and what both
    /// sides collect is united.
    func testWithoutAKnownStateTheLaterOneWins() async throws {
        let store = store()
        let bins = try XCTUnwrap(store.quickAdd("Müll rausbringen"))
        let hedge = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        await store.sync()
        await store.unlink(alone)
        store.addComment(bins, text: "vom iPhone")
        try elsewhere("tasks", bins, ["content": "Müll und Papier", "comments": [["id": "c1", "author": "Anna", "text": "vom PC", "createdAt": "2026-10-19T08:00:00Z"]]])
        try elsewhere("tasks", hedge, ["priority": 2])
        store.update(hedge, ["priority": 1])
        await store.flush()
        let file = try XCTUnwrap(store.fileURL)
        var kept = try XCTUnwrap(try JSONValue.parse(try Data(contentsOf: file)).object)
        kept["bases"] = [:]
        kept.removeValue(forKey: "basesOf")
        try JSONValue.object(kept).encoded().write(to: file)

        let old = self.store(alone)
        clock += 60
        await old.prepareCloudLink(for: synced)
        old.link(synced)
        await old.sync()
        XCTAssertEqual(old.pending, 0)
        for task in [old.task(bins)?.json, cloud.record("tasks", bins)] {
            XCTAssertEqual(task?["content"], "Müll und Papier", "changed there later than here")
            XCTAssertEqual(Set(task?["comments"]?.array?.compactMap { $0["text"]?.string } ?? []), ["vom iPhone", "vom PC"])
        }
        XCTAssertEqual(cloud.record("tasks", hedge)?["priority"], 1, "changed here later than there")
    }

    func testTheSectionsOfBothInboxesAreThere() async throws {
        var inbox = DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "ANNA-PC", now: clock)
        inbox.sections = [DoSection(id: "s1", name: "Später", sortOrder: 0)]
        cloud.put("projects", DoProject.inboxID, inbox.json, updatedAt: clock)
        var theirs = DoTask.new(content: "Vom PC", projectId: DoProject.inboxID, by: "ANNA-PC", now: clock)
        theirs.sectionId = "s1"
        cloud.put("tasks", theirs.id, theirs.json, updatedAt: clock)

        clock += 60
        let store = store(alone)
        store.addSection(DoProject.inboxID, name: "Heute noch")
        await store.prepareCloudLink(for: synced)
        store.link(synced)
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(Set(store.data.inbox?.sections.map(\.name) ?? []), ["Später", "Heute noch"])
        XCTAssertEqual(cloud.record("projects", DoProject.inboxID)?["sections"]?.array?.count, 2)
        XCTAssertEqual(store.task(theirs.id)?.sectionId, "s1")
    }

    // MARK: what the cloud did not take

    /// The page of the keywords is open while the sync brings a word of another device: the next change here leaves it.
    func testAKeywordOfAnotherDeviceStays() async throws {
        let store = store()
        await store.sync()
        XCTAssertTrue(store.addKeyword(" Kunde ", .project))
        XCTAssertFalse(store.addKeyword("kunde", .project), "there already")
        await store.sync()
        var words = try XCTUnwrap(cloud.record("settings", "settings")?["keywords"]?.object)
        words["project"] = .array((words["project"]?.array ?? []) + ["Baustelle"])
        try elsewhere("settings", "settings", ["keywords": .object(words)])
        await store.sync()
        clock += 60
        store.addKeyword("eilig", .label)
        store.removeKeyword("Kunde", .project)
        await store.sync()
        for kept in [store.data.settings, cloud.record("settings", "settings")?.object.map(DoSettings.init(fields:))] {
            XCTAssertEqual(kept?.keywords[.project]?.contains("Baustelle"), true)
            XCTAssertEqual(kept?.keywords[.project]?.contains("Kunde"), false)
            XCTAssertEqual(kept?.keywords[.label]?.contains("eilig"), true)
        }
    }

    /// Before the account was read nobody knows its keywords: a first word would replace them all.
    func testNoKeywordIsWrittenBeforeTheAccountWasRead() async throws {
        cloud.offline = true
        let store = store()
        await store.sync()
        XCTAssertFalse(store.canChangeKeywords)
        XCTAssertFalse(store.addKeyword("Kunde", .project))
        XCTAssertNil(store.data.settings)
        cloud.offline = false
        await store.sync()
        XCTAssertTrue(store.canChangeKeywords)
        XCTAssertTrue(self.store(alone).canChangeKeywords)
    }

    func testATooLongTaskIsStillSaidAfterAStart() async throws {
        let store = store()
        let long = try XCTUnwrap(store.quickAdd("Protokoll"))
        store.update(long, ["description": .string(String(repeating: "a", count: MatCloudClient.maxDataLength + 1))])
        await store.sync()
        await store.finish()
        let next = self.store()
        XCTAssertEqual(next.message?.contains("Protokoll"), true)
        next.toldOfMessage()
        await next.flush()
        XCTAssertNil(self.store().message)
    }
}
