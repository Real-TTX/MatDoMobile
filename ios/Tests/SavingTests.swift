import MatKit
import XCTest
@testable import MatDo

/// The file of a list and the connections. For a list on this iPhone the file is the only copy: what cannot be read is never written over, and what cannot be
/// written is said and tried again.
@MainActor
final class SavingTests: XCTestCase {
    var folder: URL!
    private var suites: [String] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SavingTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
    }

    /// The list as the app finds it when it starts.
    private func store() -> ListStore {
        let connection = Connection(id: "saving", kind: .local, name: "Mein iPhone", server: "", accountName: nil)
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: folder, token: { nil })
        store.today = { LocalDate(2026, 10, 19)! }
        return store
    }

    /// A list with one task in its file.
    private func file() async throws -> URL {
        let store = store()
        store.quickAdd("Steuer abgeben")
        await store.flush()
        return try XCTUnwrap(store.fileURL)
    }

    private func titles(_ store: ListStore) -> [String] {
        store.data.tasks.values.map(\.content).sorted()
    }

    private func putAside() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.contains(ListSnapshot.asideMark) }.sorted().map(folder.appendingPathComponent)
    }

    // MARK: reading

    func testADamagedFileIsKeptAndThePersonIsTold() async throws {
        let file = try await file()
        let damaged = try Data(contentsOf: file).dropLast(20)
        try damaged.write(to: file)

        let store = store()
        XCTAssertTrue(store.isPutAside)
        XCTAssertNotNil(store.data.inbox, "the list starts anew")
        store.quickAdd("Neu notiert")
        await store.flush()
        let aside = try XCTUnwrap(putAside().first)
        XCTAssertEqual(try Data(contentsOf: aside), damaged, "as it was")

        // the app ended before the person saw it: the next start still says it, and takes the new list
        let next = self.store()
        XCTAssertTrue(next.isPutAside)
        XCTAssertEqual(titles(next), ["Neu notiert"])
        next.toldOfPutAside()
        XCTAssertFalse(next.isPutAside)
        await next.flush()
        XCTAssertFalse(self.store().isPutAside, "told once")
        XCTAssertEqual(putAside(), [aside], "and kept")

        // it goes with the list
        next.forget()
        await next.flush()
        XCTAssertEqual(putAside(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAFileOfANewerVersionIsKept() async throws {
        let file = try await file()
        var stored = try XCTUnwrap(try JSONValue.parse(try Data(contentsOf: file)).object)
        stored["schema"] = 2
        stored["later"] = "what only the newer version knows"
        let bytes = JSONValue.object(stored).encoded()
        try bytes.write(to: file)

        let store = store()
        XCTAssertTrue(store.isPutAside)
        await store.flush()
        XCTAssertEqual(try putAside().map { try Data(contentsOf: $0) }, [bytes])
    }

    func testAFileOfAnOlderSchemaIsRead() async throws {
        let file = try await file()
        var stored = try XCTUnwrap(try JSONValue.parse(try Data(contentsOf: file)).object)
        stored.removeValue(forKey: "schema")
        try JSONValue.object(stored).encoded().write(to: file)
        let store = store()
        XCTAssertFalse(store.isPutAside)
        XCTAssertEqual(titles(store), ["Steuer abgeben"])
    }

    /// iOS starts the app before the iPhone was unlocked for the first time: the file is there, but cannot be opened.
    func testAFileThatIsStillLockedIsReadLater() async throws {
        let file = try await file()
        let bytes = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = store()
        XCTAssertTrue(store.isLocked)
        XCTAssertFalse(store.isPutAside)
        await store.sync()
        await store.finish()
        store.openAgain(unlocked: false)
        XCTAssertTrue(store.isLocked)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(try Data(contentsOf: file), bytes, "nothing was written over it")
        store.openAgain(unlocked: false)
        XCTAssertFalse(store.isLocked)
        XCTAssertFalse(store.isPutAside)
        XCTAssertEqual(titles(store), ["Steuer abgeben"])
    }

    func testAFileThatNeverOpensIsPutAsideOnceTheIPhoneIsInUse() async throws {
        let file = try await file()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = store()
        store.openAgain(unlocked: true)
        XCTAssertFalse(store.isLocked)
        XCTAssertTrue(store.isPutAside)
        XCTAssertNotNil(store.data.inbox)
        await store.flush()
        XCTAssertEqual(putAside().count, 1)
        XCTAssertEqual(titles(self.store()), [])
    }

    /// The file of a list synced with MatCloud exactly as the version before this one wrote it.
    func testTheFileOfTheVersionBefore() throws {
        let text = """
        {"schema":1,"lastSync":787654321.5,"queue":[],"idMap":{},"latest":12,"linkBasics":false,"libraries":{"l1":{"id":"l1"}},
         "bases":{"tasks\\/a":{"id":"a","content":"Alt"}},"dirty":{"tasks\\/a":787654300.25,"tasks\\/gone":787654310},
         "data":{"projects":{"inbox":{"id":"inbox","name":"Eingang","isInbox":true}},"labels":{},"tasks":{"a":{"id":"a","content":"Neu","projectId":"inbox"}},
                 "settings":{"id":"settings"}}}
        """
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("before.json")
        try Data(text.utf8).write(to: file)
        guard case .loaded(let snapshot) = ListSnapshot.read(file) else { return XCTFail("not read") }
        XCTAssertEqual(snapshot.data.tasks["a"]?.content, "Neu")
        XCTAssertEqual(snapshot.data.inbox?.id, "inbox")
        XCTAssertEqual(snapshot.latest, 12)
        XCTAssertEqual(snapshot.dirty, ["tasks/a": Date(timeIntervalSinceReferenceDate: 787654300.25), "tasks/gone": Date(timeIntervalSinceReferenceDate: 787654310)])
        XCTAssertEqual(snapshot.bases["tasks/a"]?["content"], "Alt")
        XCTAssertEqual(snapshot.libraries["l1"], ["id": "l1"])
        XCTAssertEqual(snapshot.lastSync, Date(timeIntervalSinceReferenceDate: 787654321.5))
        XCTAssertNil(snapshot.putAside)
    }

    // MARK: writing

    func testAListThatCannotBeWrittenSaysSoAndIsWrittenLater() async throws {
        for retry in ["try again", "the next change", "the app leaves the front"] {
            // a file where the folder of the lists should be
            XCTAssertTrue(FileManager.default.createFile(atPath: folder.path, contents: nil))
            let store = store()
            store.quickAdd("Steuer abgeben")
            await store.flush()
            XCTAssertEqual(store.saveProblem, .other, retry)
            XCTAssertEqual(titles(store), ["Steuer abgeben"], retry)

            try FileManager.default.removeItem(at: folder)
            switch retry {
            case "try again": store.saveAgain()
            case "the next change": store.quickAdd("Zweite")
            default: await store.finish()
            }
            await store.flush()
            XCTAssertNil(store.saveProblem, retry)
            XCTAssertEqual(titles(self.store()), titles(store), retry)
            try FileManager.default.removeItem(at: folder)
        }
    }

    func testAFullIPhoneIsToldApart() {
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertEqual(SaveProblem(CocoaError(.fileWriteOutOfSpace)), .noSpace)
        XCTAssertEqual(SaveProblem(full), .noSpace)
        XCTAssertEqual(SaveProblem(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: full])), .noSpace)
        XCTAssertEqual(SaveProblem(CocoaError(.fileWriteNoPermission)), .other)
    }

    // MARK: the connections

    private func defaults() throws -> UserDefaults {
        let name = "SavingTests-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testAConnectionOfANewerVersionStaysInTheList() throws {
        let defaults = try defaults()
        let theirs: JSONValue = ["id": "k", "kind": "calendar", "name": "Kalender", "server": "https://example.com", "color": 7]
        let mine: JSONValue = ["id": "m", "kind": "local", "name": "Mein iPhone", "server": ""]
        defaults.set(JSONValue.array([theirs, mine]).encoded(), forKey: "connections")
        var list = Connections.stored(in: defaults)
        XCTAssertEqual(list.map(\.id), ["m"], "one it does not know does not take the others with it")

        list[0].name = "Zuhause"
        Connections.save(list + [.local(name: "Neu")], in: defaults)
        XCTAssertEqual(Connections.stored(in: defaults).map(\.name), ["Zuhause", "Neu"])
        let kept = try JSONValue.parse(XCTUnwrap(defaults.data(forKey: "connections"))).array
        XCTAssertEqual(kept?.contains(theirs), true, "as it was")
    }

    func testConnectionsThatCannotBeReadAreNotLost() throws {
        let defaults = try defaults()
        let damaged = Data(#"[{"id":"a","kind":"loc"#.utf8)
        defaults.set(damaged, forKey: "connections")
        XCTAssertEqual(Connections.stored(in: defaults), [])
        XCTAssertEqual(defaults.data(forKey: "connections"), damaged, "reading changes nothing")

        Connections.save([.local(name: "Neu")], in: defaults)
        XCTAssertEqual(Connections.stored(in: defaults).map(\.name), ["Neu"])
        XCTAssertEqual(defaults.array(forKey: "connections.unreadable") as? [Data], [damaged])
    }
}
