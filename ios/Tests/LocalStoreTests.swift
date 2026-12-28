import MatKit
import XCTest
@testable import MatDo

/// A list on this iPhone: the records of a MatCloud list in a file of their own, no account, no network.
@MainActor
final class LocalStoreTests: XCTestCase {
    var folder: URL!
    let connection = Connection(id: "local-test", kind: .local, name: "Mein iPhone", server: "", accountName: nil)

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LocalStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func store() -> ListStore {
        // no session of its own: a local list must never ask the network (the fake has no host for it, a request would fail the sync)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { nil })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    func testANewLocalListHasItsInboxAndKeywordsAtOnce() async throws {
        let store = store()
        XCTAssertTrue(store.isLocal)
        XCTAssertTrue(store.keepsRecords)
        XCTAssertEqual(store.data.inbox?.id, DoProject.inboxID)
        XCTAssertEqual(store.data.projects.count, 1)
        XCTAssertNotNil(store.data.settings)
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertTrue(store.snapshotForTests.dirty.isEmpty, "nothing waits to be pushed")
        XCTAssertTrue(store.snapshotForTests.queue.isEmpty)
    }

    func testQuickAddReadsTheTextAndMakesTheLabel() async throws {
        let store = store()
        let id = try XCTUnwrap(store.quickAdd("Mama anrufen morgen um 15 Uhr @telefon p1"))
        let task = try XCTUnwrap(store.data.tasks[id])
        XCTAssertFalse(PendingOp.isLocal(id), "a GUID as in the cloud, no id of a queue")
        XCTAssertEqual(task.content, "Mama anrufen")
        XCTAssertEqual(task.projectId, DoProject.inboxID)
        XCTAssertEqual(task.dueDate, LocalDate(2026, 10, 20))
        XCTAssertEqual(task.dueTime?.minutes, 15 * 60)
        XCTAssertEqual(task.priority, 1)
        let label = try XCTUnwrap(store.data.label(named: "telefon"))
        XCTAssertEqual(task.labels, [label.id])
        XCTAssertEqual(store.pending, 0)
    }

    /// A name is one label, however it is written (the label picker, the text, a shortcut).
    func testANameIsALabelOnce() throws {
        let store = store()
        let shop = store.addLabel(name: "Einkauf", color: "#7ecc49")
        XCTAssertEqual(store.addLabel(name: " @einkauf", color: "#d03d33"), shop)
        XCTAssertEqual(store.addLabel(name: "zu Hause", color: "#d03d33"), store.addLabel(name: "Zu-Hause", color: "#d03d33"))
        let task = try XCTUnwrap(store.quickAdd("Milch kaufen @EINKAUF", defaults: QuickDefaults(labelIds: [shop])))
        XCTAssertEqual(store.data.tasks[task]?.labels, [shop])
        XCTAssertEqual(store.data.labels.values.map(\.name).sorted(), ["Einkauf", "zu-Hause"])
    }

    func testARepeatingTaskMovesOnAndReopenTakesItBack() async throws {
        let store = store()
        let id = try XCTUnwrap(store.quickAdd("Müll rausbringen jeden Montag"))
        XCTAssertEqual(store.data.tasks[id]?.dueDate, LocalDate(2026, 10, 19))
        store.complete(id)
        let moved = try XCTUnwrap(store.data.tasks[id])
        XCTAssertFalse(moved.isCompleted)
        XCTAssertEqual(moved.dueDate, LocalDate(2026, 10, 26))
        XCTAssertEqual(moved.completions.count, 1)
        store.reopen(id)
        XCTAssertEqual(store.data.tasks[id]?.dueDate, LocalDate(2026, 10, 19))
        XCTAssertTrue(store.data.tasks[id]?.completions.isEmpty == true)
    }

    func testTheListSurvivesARestart() async throws {
        let first = store()
        let project = first.addProject(name: "Garten", color: "#2e7d32")
        let id = try XCTUnwrap(first.quickAdd("Hecke schneiden", defaults: QuickDefaults(projectId: project)))
        first.complete(try XCTUnwrap(first.quickAdd("Rasen mähen")))
        await first.flush()
        let file = try XCTUnwrap(first.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // the app starts again: the same list from the disk
        let second = store()
        XCTAssertEqual(second.data.tasks[id]?.content, "Hecke schneiden")
        XCTAssertEqual(second.data.tasks[id]?.projectId, project)
        XCTAssertEqual(second.data.tasks.count, 2)
        XCTAssertEqual(second.data.tasks.values.filter(\.isCompleted).count, 1)
        XCTAssertEqual(second.data.projects.count, 2)
        XCTAssertEqual(second.data.inbox?.id, DoProject.inboxID)
        // the file is the records of FORMAT.md, as the cloud has them
        let json = try JSONValue.parse(String(decoding: try Data(contentsOf: file), as: UTF8.self))
        XCTAssertEqual(json["data"]?["tasks"]?[id]?["content"], "Hecke schneiden")
    }

    func testDeletingTheListRemovesItsData() async throws {
        let store = store()
        store.quickAdd("Weg damit")
        await store.flush()
        let file = try XCTUnwrap(store.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        store.forget()
        store.quickAdd("nach dem Löschen")
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(self.store().data.tasks.isEmpty)
    }

    func testSwitchingTheSyncOnPushesTheListAndBringsTheCloudListDown() async throws {
        let cloud = FakeCloud()
        let host = "cloud.local-link.test"
        FakeServerProtocol.register(cloud, host: host)
        defer { FakeServerProtocol.unregister(host: host) }
        // the account's cloud list: its inbox, a task of MatDo Desktop on the PC, keywords of its own
        cloud.put("projects", DoProject.inboxID, DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "ANNA-PC").json)
        let pc = DoTask.new(content: "Vom PC", projectId: DoProject.inboxID, by: "ANNA-PC")
        cloud.put("tasks", pc.id, pc.json)
        var settings = DoSettings.defaults(by: "ANNA-PC")
        settings.fields["marker"] = "the account's"
        cloud.put("settings", "settings", .object(settings.fields))

        let local = store()
        let mine = try XCTUnwrap(local.quickAdd("Hecke schneiden @garten"))
        let garden = local.addProject(name: "Garten", color: "#2e7d32")

        // the same list with the sync on (AppModel.linkCloud makes it so)
        var linked = connection
        linked.server = "https://\(host)"
        linked.accountName = "Anna"
        await local.prepareCloudLink(for: linked)
        XCTAssertTrue(linked.syncsWithCloud)
        let synced = ListStore(connection: linked, session: FakeServerProtocol.session(), folder: folder, token: { "tok" })
        synced.today = { LocalDate(2026, 10, 19)! }
        XCTAssertTrue(synced.isCloud)
        await synced.sync()
        XCTAssertEqual(synced.state, .ok)
        XCTAssertEqual(synced.pending, 0)
        XCTAssertEqual(cloud.record("tasks", mine)?["content"], "Hecke schneiden")
        XCTAssertEqual(cloud.record("tasks", mine)?["projectId"], "inbox")
        XCTAssertNotNil(cloud.record("projects", garden))
        XCTAssertEqual(cloud.all("labels").count, 1)
        XCTAssertEqual(synced.data.tasks[pc.id]?.content, "Vom PC", "the cloud list comes down")
        XCTAssertEqual(cloud.record("settings", "settings")?["marker"], "the account's", "the keywords of the account stay")
        XCTAssertEqual(synced.data.settings?.fields["marker"], "the account's")
        XCTAssertEqual(cloud.all("projects").filter { $0["isInbox"] == true }.count, 1)

        // switched off again: the list stays here, of the cloud only what it had and whose it is, no network
        await synced.dropCloudState(of: linked)
        let off = store()
        XCTAssertFalse(off.isCloud)
        XCTAssertEqual(off.data.tasks.count, 2)
        XCTAssertEqual(off.snapshotForTests.bases["tasks/\(mine)"]?["content"], "Hecke schneiden")
        XCTAssertEqual(off.snapshotForTests.basesOf, linked)
        XCTAssertTrue(off.snapshotForTests.dirty.isEmpty)
        XCTAssertEqual(off.snapshotForTests.latest, 0)
        FakeServerProtocol.unregister(host: host)
        await off.sync()
        XCTAssertEqual(off.state, .ok)
    }

    func testANewListWithTheSyncOnWaitsForTheCloudsInboxAndKeywords() async throws {
        let cloud = FakeCloud()
        let host = "cloud.local-new.test"
        FakeServerProtocol.register(cloud, host: host)
        defer { FakeServerProtocol.unregister(host: host) }
        var settings = DoSettings.defaults(by: "ANNA-PC")
        settings.fields["marker"] = "the account's"
        cloud.put("settings", "settings", .object(settings.fields))
        let linked = Connection(id: "local-new", kind: .local, name: "MatCloud", server: "https://\(host)", accountName: "Anna")
        let store = ListStore(connection: linked, session: FakeServerProtocol.session(), folder: folder, token: { "tok" })
        XCTAssertNil(store.data.settings, "nothing made before the cloud was read")
        await store.sync()
        XCTAssertEqual(store.data.settings?.fields["marker"], "the account's")
        XCTAssertEqual(store.data.inbox?.id, "inbox")
        XCTAssertEqual(cloud.all("projects").count, 1)
    }

    func testAMatCloudListOfVersion01BecomesAListOnThisIPhoneWithTheSyncOn() throws {
        let json = #"[{"id":"c-1","kind":"matcloud","name":"ThixCloud","server":"https://cloud.thixapps.de","accountName":"Anna"},"#
            + #"{"id":"m-1","kind":"matdo","name":"Firma","server":"https://do.example.com"}]"#
        let list = try JSONDecoder().decode([Connection].self, from: Data(json.utf8))
        XCTAssertEqual(list[0].kind, .local)
        XCTAssertTrue(list[0].syncsWithCloud)
        XCTAssertTrue(list[0].wasCloudList)
        XCTAssertEqual(list[0].name, "MatCloud", "the old name of the cloud is not shown any more")
        XCTAssertEqual(list[0].server, "https://cloud.thixapps.de", "the address of its sign-in: its token belongs to it")
        XCTAssertEqual(list[0].accountName, "Anna")
        XCTAssertEqual(list[1].kind, .matdo)
        XCTAssertFalse(list[1].wasCloudList)
        let again = try JSONDecoder().decode([Connection].self, from: JSONEncoder().encode(list))
        XCTAssertEqual(again[0].kind, .local)
        XCTAssertFalse(again[0].wasCloudList, "saved as a list on this iPhone")

        // its snapshot moves into the folder of the lists on this iPhone (no second download)
        let old = folder.appendingPathComponent("old", isDirectory: true)
        let new = folder.appendingPathComponent("new", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: old.appendingPathComponent(ListStore.fileName("c-1")))
        ListStore.moveSnapshot(of: "c-1", from: old, to: new)
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.appendingPathComponent("c-1.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("c-1.json").path))
    }

    /// A list a build before 12.12.2026 named after the cloud says MatCloud; a name the person gave stays.
    func testTheOldNameOfTheCloudIsNotShown() throws {
        func name(_ stored: String) throws -> String {
            let json = #"{"id":"a","kind":"local","name":"\#(stored)","server":"https://cloud.thixapps.de","accountName":"Anna"}"#
            return try JSONDecoder().decode(Connection.self, from: Data(json.utf8)).name
        }

        XCTAssertEqual(try name("ThixCloud"), "MatCloud")
        XCTAssertEqual(try name("ThixCloud (Anna)"), "MatCloud (Anna)")
        XCTAssertEqual(try name("Privat"), "Privat")
        XCTAssertEqual(try name("ThixCloud Notizen"), "ThixCloud Notizen")
    }

    /// MatCloud is one cloud under several addresses: a list signed in at the old one is the same cloud, the same account.
    func testMatCloudIsOneCloudUnderEveryAddress() {
        let main = MatCloudAddress.main
        XCTAssertEqual(main.absoluteString, "https://matcloud.info")
        for address in ["https://matcloud.info", "https://cloud.thixapps.de", "https://cloud.bymat.net", "https://Cloud.ThixApps.de"] {
            let list = Connection(id: "a", kind: .local, name: "Privat", server: address, accountName: "Anna")
            XCTAssertTrue(list.usesMatCloud, address)
            XCTAssertEqual(list.detail, "MatCloud · Anna", address)
            XCTAssertTrue(list.isAccount("Anna", id: nil, of: main), address)
            XCTAssertFalse(list.isAccount("Ben", id: nil, of: main), address)
            XCTAssertNil(list.signInServer, "a new sign-in goes to the main address: \(address)")
            XCTAssertEqual(Connections.suggestedName(cloud: true, server: URL(string: address)!), "MatCloud", address)
        }

        // a cloud of one's own is another one and says where it is
        for address in ["https://cloud.example.com", "http://matcloud.info", "https://matcloud.info:8443"] {
            let own = Connection(id: "b", kind: .local, name: "Firma", server: address, accountName: "Anna")
            XCTAssertFalse(own.usesMatCloud, address)
            XCTAssertFalse(own.isAccount("Anna", id: nil, of: main), address)
            XCTAssertTrue(own.isAccount("Anna", id: nil, of: URL(string: address)!), address)
            XCTAssertEqual(own.signInServer, URL(string: address), address)
        }

        let own = Connection(id: "b", kind: .local, name: "Firma", server: "https://cloud.example.com", accountName: "")
        XCTAssertEqual(own.detail, "MatCloud (cloud.example.com)")
        XCTAssertFalse(connection.usesMatCloud)
    }

    func testOneCloudListPerAccount() {
        let cloud = MatCloudAddress.main
        let synced = Connection(id: "a", kind: .local, name: "Privat", server: cloud.absoluteString, accountName: "Anna")
        XCTAssertTrue(synced.isAccount("Anna", id: nil, of: cloud))
        XCTAssertFalse(synced.isAccount("Ben", id: nil, of: cloud))
        XCTAssertFalse(connection.isAccount("", id: nil, of: cloud))
        // never one of the symbols of iCloud, which belong to Apple's
        XCTAssertEqual(synced.symbol, "cloud")
        XCTAssertEqual(connection.symbol, UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
    }

    /// A name can be changed, and two people can have the same one: the id of the account decides, as soon as both sides know it.
    func testAnAccountIsItsIdNotItsName() throws {
        let cloud = MatCloudAddress.main
        let anna = Connection(id: "a", kind: .local, name: "Privat", server: cloud.absoluteString, accountName: "Anna", accountID: "7")
        XCTAssertTrue(anna.isAccount("Anna Muster", id: "7", of: cloud), "renamed")
        XCTAssertFalse(anna.isAccount("Anna", id: "8", of: cloud), "another Anna")
        XCTAssertTrue(anna.isAccount("Anna", id: nil, of: cloud), "a cloud that does not say the id")
        XCTAssertFalse(anna.isAccount("Anna", id: "7", of: URL(string: "https://cloud.example.com")!), "the ids of another cloud are other people")

        // it is kept, and a connection of the version before has none
        XCTAssertEqual(try JSONDecoder().decode(Connection.self, from: JSONEncoder().encode(anna)), anna)
        let before = #"{"id":"a","kind":"matdo","name":"Firma","server":"https://do.example.com","accountName":"Anna"}"#
        XCTAssertNil(try JSONDecoder().decode(Connection.self, from: Data(before.utf8)).accountID)
    }

    /// The other devices show who changed a task, and both servers want a name for the sign-in: a field left empty in the settings is no name.
    func testThisDeviceAlwaysHasAName() {
        let before = AppGroup.defaults.string(forKey: "device.name")
        defer { AppGroup.defaults.set(before, forKey: "device.name") }
        Connections.setDeviceName("")
        XCTAssertEqual(Connections.deviceName, UIDevice.current.model)
        Connections.setDeviceName("iPhone von Anna")
        XCTAssertEqual(Connections.deviceName, "iPhone von Anna")
        // only spaces are no name either, and the field stores every step on the way to an empty one
        Connections.setDeviceName("  ")
        XCTAssertEqual(Connections.deviceName, UIDevice.current.model)
        for typed in ["iPhone", "iPho", "i", ""] { Connections.setDeviceName(typed) }
        XCTAssertEqual(Connections.deviceName, UIDevice.current.model)
        Connections.setDeviceName(" Küche ")
        XCTAssertEqual(Connections.deviceName, "Küche")
    }
}
