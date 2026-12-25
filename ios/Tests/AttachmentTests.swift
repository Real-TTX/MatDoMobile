import MatKit
import XCTest
@testable import MatDo

/// The rules of an attachment (`AttachmentRules`, a port of MatDo.Domain's and of the server's name).
final class AttachmentRulesTests: XCTestCase {
    func testProgramsAreNeverAttached() {
        for name in ["setup.exe", "Setup.EXE", "setup.exe.", "setup.exe . ", "run.command", "a.b.sh", "app.apk"] { XCTAssertTrue(AttachmentRules.isProgram(name), name) }
        for name in ["Angebot.pdf", "exe", "Bild.jpg", "setup.exe.zip", "Notiz", ""] { XCTAssertFalse(AttachmentRules.isProgram(name), name) }
    }

    func testTheFirstRuleThatIsBrokenIsSaid() {
        XCTAssertNil(AttachmentRules.check("Angebot.pdf", size: AttachmentRules.maxBytes, attached: 49))
        XCTAssertEqual(AttachmentRules.check("  ", size: 1, attached: 0), .noName)
        XCTAssertEqual(AttachmentRules.check("setup.exe", size: .max, attached: 99), .program)
        XCTAssertEqual(AttachmentRules.check("Film.mp4", size: AttachmentRules.maxBytes + 1, attached: 50), .tooLarge)
        XCTAssertEqual(AttachmentRules.check("Bild.jpg", size: 1, attached: 50), .tooMany)
        XCTAssertEqual(AttachmentRules.check("Leer.txt", size: 0, attached: 0), .empty)
    }

    func testANameIsCleanedAsMatDoDoesIt() {
        XCTAssertEqual(AttachmentRules.cleanName("C:\\Users\\Anna\\Angebot.pdf"), "Angebot.pdf")
        XCTAssertEqual(AttachmentRules.cleanName("../../etc/passwd"), "passwd")
        XCTAssertEqual(AttachmentRules.cleanName("  Was: ist <das>?\u{0}\n.pdf "), "Was ist das .pdf")
        XCTAssertEqual(AttachmentRules.cleanName(".gitignore"), "gitignore")
        XCTAssertEqual(AttachmentRules.cleanName("..."), "")
        // the Files app writes an umlaut as two characters
        XCTAssertEqual(AttachmentRules.cleanName("Bo\u{308}den.pdf").unicodeScalars.count, "Böden.pdf".unicodeScalars.count)
        let long = AttachmentRules.cleanName(String(repeating: "x", count: 400) + ".pdf")
        XCTAssertEqual(long.utf16.count, 255)
        XCTAssertTrue(long.hasSuffix("x.pdf"))
    }

    func testANameFitsOnTheDisk() {
        XCTAssertEqual(AttachmentRules.diskName("Angebot.pdf"), "Angebot.pdf")
        XCTAssertEqual(AttachmentRules.diskName("Angebot.pdf", number: 2), "Angebot (2).pdf")
        XCTAssertEqual(AttachmentRules.diskName("Notiz", number: 3), "Notiz (3)")
        XCTAssertEqual(AttachmentRules.diskName("..."), "-")
        let umlauts = AttachmentRules.diskName(String(repeating: "ä", count: 250) + ".pdf", number: 2)
        XCTAssertLessThanOrEqual(umlauts.utf8.count, 255)
        XCTAssertTrue(umlauts.hasSuffix("ä (2).pdf"))
    }

    func testASizeIsWrittenAsMatDoWritesIt() {
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual([0, 820, 1024, 188_416, 1_363_149, 10_800_000, AttachmentRules.maxBytes].map { AttachmentText.size($0, locale: german) },
                       ["0 B", "820 B", "1 KB", "184 KB", "1,3 MB", "10 MB", "25 MB"])
        XCTAssertEqual(AttachmentText.size(1_363_149, locale: Locale(identifier: "en_US")), "1.3 MB")
    }

    func testAttachmentsAreMergedByTheirIDsAndNeverCountAsAChange() {
        let a: JSONValue = ["id": "1", "name": "a", "createdAt": "2026-12-01T10:00:00Z"]
        let b: JSONValue = ["id": "2", "name": "b", "createdAt": "2026-12-02T10:00:00Z"]
        let c: JSONValue = ["id": "3", "name": "c", "createdAt": "2026-12-03T10:00:00Z"]
        let merged = Merge.merge(base: ["id": "t", "attachments": [a]], mine: ["id": "t", "attachments": [c]], theirs: ["id": "t", "attachments": [a, b]])
        XCTAssertEqual(merged["attachments"]?.array?.compactMap { $0["id"]?.string }, ["2", "3"])
    }
}

/// The attachments of a list: files beside a list on this iPhone, on their way to a MatDo server and back.
@MainActor
final class AttachmentStoreTests: XCTestCase {
    private var matdo: FakeMatDo!
    private var folder: URL!
    private let host = "files.matdo.test"
    private let day = LocalDate(2026, 10, 19)!

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
        try? FileManager.default.removeItem(at: folder)
        AttachmentFiles(list: "files", lists: folder).removeAll()
    }

    private func server() -> ListStore {
        let store = ListStore(connection: Connection(id: "files", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin"),
                              session: FakeServerProtocol.session(), folder: folder, token: { "mdo_test" })
        store.today = { self.day }
        return store
    }

    private func local() -> ListStore {
        let store = ListStore(connection: Connection(id: "files-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil), folder: folder, token: { nil })
        store.today = { self.day }
        return store
    }

    private func copy(_ name: String = "Angebot.pdf", _ text: String = "Inhalt") throws -> URL { try StagedFile.write(Data(text.utf8), named: name) }

    private func text(_ file: URL?) -> String? { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0 ..< 500 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), "in time")
    }

    /// Synced and sent, as when the app leaves the front.
    private func settle(_ store: ListStore) async {
        await store.sync()
        await store.finish()
    }

    // MARK: a MatDo list

    func testAFileGoesToMatDoAndIsNotDownloadedAgain() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        XCTAssertTrue(store.takesFiles)
        let source = try copy("Angebot & Plan + 1.pdf")
        try store.attach(source, named: "Angebot & Plan + 1.pdf", to: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "the copy is used up")
        XCTAssertEqual(store.pending, 1)
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Angebot & Plan + 1.pdf"], "it is there at once")
        await settle(store)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.task(id)?.attachments.map(\.name), ["Angebot & Plan + 1.pdf"])
        XCTAssertEqual(matdo.files.values.map { String(decoding: $0, as: UTF8.self) }, ["Inhalt"])
        let attached = try XCTUnwrap(store.attachments(of: id).first)
        XCTAssertEqual(store.attachments(of: id).count, 1)
        XCTAssertTrue(attached.isMine)
        XCTAssertEqual(attached.by, "Admin")
        let file = try await store.file(of: attached)
        XCTAssertEqual(text(file), "Inhalt")
        XCTAssertEqual(file.lastPathComponent, "Angebot & Plan + 1.pdf")
        XCTAssertEqual(matdo.count("GET attachments"), 0)
        XCTAssertTrue(((try? FileManager.default.contentsOfDirectory(atPath: store.files.root.appendingPathComponent("waiting").path)) ?? []).isEmpty)
    }

    func testAnAttachmentOfSomebodyElseIsDownloadedOnceAndStays() async throws {
        let id = matdo.addTask("Zaun")
        matdo.addFile("Skizze.txt", to: id, bytes: Data("von Ben".utf8))
        let store = server()
        await store.sync()
        let attached = try XCTUnwrap(store.attachments(of: id).first)
        XCTAssertFalse(attached.isMine)
        XCTAssertNil(attached.file)
        let first = try await store.file(of: attached)
        XCTAssertEqual(text(first), "von Ben")
        let again = try XCTUnwrap(store.attachments(of: id).first)
        XCTAssertEqual(again.file, first)
        _ = try await store.file(of: again)
        XCTAssertEqual(matdo.count("GET attachments"), 1)
    }

    /// Without a network a file waits as every other change – also over a start of the app, and for a task MatDo does not know yet.
    func testAFileWaitsForTheNetworkAndForItsTask() async throws {
        var store = server()
        await store.sync()
        matdo.offline = true
        let made = try XCTUnwrap(store.quickAdd("Zaun streichen"))
        try store.attach(copy(), named: "Angebot.pdf", to: made)
        await settle(store)
        XCTAssertEqual(store.pending, 2)
        XCTAssertEqual(text(store.attachments(of: made).first?.file), "Inhalt", "it can be looked at")

        store = server()
        XCTAssertEqual(store.attachments(of: made).map(\.name), ["Angebot.pdf"])
        matdo.offline = false
        await settle(store)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.tasks(called: "Zaun streichen").first?.attachments.count, 1)
        XCTAssertEqual(store.attachments(of: made).map(\.name), ["Angebot.pdf"], "the page still has the id of before")
        XCTAssertNil(store.message)
    }

    func testALostAnswerDoesNotAttachItTwice() async throws {
        let id = matdo.addTask("Zaun")
        matdo.addFile("Angebot.pdf", to: id, by: matdo.me)
        let store = server()
        await store.sync()
        matdo.loseAnswer(to: "/attachments")
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 2)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 2, "one that was there before is not taken for it, and it is not sent again")
        XCTAssertEqual(store.attachments(of: id).count, 2)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.count("POST tasks/\(id)/attachments"), 1)
    }

    /// A sync that began before the file was at MatDo does not know of it: its end is no reason to send the file again.
    func testAFeedOfBeforeTheLostAnswerDoesNotCount() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        matdo.holdCall(to: "/attachments")
        matdo.loseAnswer(to: "/attachments")
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        try await until { self.matdo.holds == 1 }
        // read while the file is still on its way
        matdo.holdAnswer(to: "changes")
        let early = Task { await store.sync() }
        try await until { self.matdo.holds == 2 }
        matdo.letFirstGo()
        try await until { store.sendingFile == nil }
        XCTAssertEqual(matdo.task(id)?.attachments.count, 1)
        matdo.letFirstGo()
        await early.value
        await settle(store)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 1)
        XCTAssertEqual(matdo.count("POST tasks/\(id)/attachments"), 1)
        XCTAssertEqual(store.attachments(of: id).count, 1)
        XCTAssertEqual(store.pending, 0)
    }

    /// The answer to the first try is lost, the second does not get out at all: the first one still counts.
    func testATryThatNeverArrivedDoesNotForgetTheOneBefore() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        // the first one never reaches MatDo's list of attachments: a proxy ends the connection
        matdo.answer("/attachments", with: .fail(.networkConnectionLost))
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        await settle(store)
        XCTAssertEqual(store.waitingFiles.first?.attempts, 1)
        matdo.answer("/attachments", with: .fail(.notConnectedToInternet))
        await settle(store)
        XCTAssertEqual(store.waitingFiles.first?.attempts, 1)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 1)
        XCTAssertEqual(store.pending, 0)
    }

    func testWhatMatDoRefusesIsSaidAndTheNextOneGoesOn() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        let full = "Deine Anhänge belegen 1 GB – für diese Datei ist kein Platz mehr."
        matdo.answer("/attachments", with: .json(507, ["error": "quota", "message": .string(full)]))
        try store.attach(copy("Film.mp4"), named: "Film.mp4", to: id)
        try store.attach(copy("Notiz.txt"), named: "Notiz.txt", to: id)
        await settle(store)
        XCTAssertEqual(store.message, String(localized: "“\("Film.mp4")” was not attached. \(full)"))
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Notiz.txt"])
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(store.state, .ok)

        // a proxy that takes less than MatDo
        store.toldOfMessage()
        matdo.answer("/attachments", with: .answer(413, Data("<html></html>".utf8)))
        try store.attach(copy("Bild.jpg"), named: "Bild.jpg", to: id)
        await settle(store)
        XCTAssertEqual(store.message, String(localized: "“\("Bild.jpg")” was not attached. \(String(localized: "This is too large for the server or a proxy in front of it."))"))
        XCTAssertEqual(store.pending, 0)
    }

    /// A block page of a proxy and a MatDo that restarts are no refusal; one that stumbles over a file every time does not keep it for ever.
    func testAServerInTroubleKeepsTheFileWaiting() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        for _ in 0 ..< 5 { matdo.answer("/attachments", with: .answer(403, Data("<html>Blocked</html>".utf8))) }
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        await settle(store)
        XCTAssertEqual(store.pending, 1)
        XCTAssertEqual(store.state, .ok, "the list itself is in order")
        XCTAssertNil(store.message)
        matdo.answerItself()
        await settle(store)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 1)

        matdo.stumbles = "/attachments"
        try store.attach(copy("Kaputt.pdf"), named: "Kaputt.pdf", to: id)
        for _ in 0 ..< 4 { await settle(store) }
        XCTAssertEqual(store.pending, 0)
        XCTAssertTrue(store.message?.contains("Kaputt.pdf") == true)
        XCTAssertEqual(store.attachments(of: id).count, 1)
    }

    func testACheckOffDoesNotWaitForAFile() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        matdo.holdAnswer(to: "/attachments")
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        try await until { self.matdo.isHolding }
        XCTAssertNotNil(store.sendingFile)
        store.complete(id)
        await store.sync()
        XCTAssertEqual(matdo.task(id)?.isCompleted, true)
        XCTAssertEqual(store.attachments(of: id).count, 1, "the feed has it already: it does not stand there twice")
        matdo.letGo()
        await settle(store)
        XCTAssertEqual(store.pending, 0)
        XCTAssertNil(store.sendingFile)
        XCTAssertEqual(store.attachments(of: id).count, 1)
        XCTAssertEqual(store.task(id)?.isCompleted, true)
    }

    func testRemovingOne() async throws {
        let id = matdo.addTask("Zaun")
        matdo.addFile("Ben.txt", to: id)
        matdo.addFile("Meins.txt", to: id, by: matdo.me)
        let store = server()
        await store.sync()
        matdo.offline = true
        store.detach(try XCTUnwrap(store.attachments(of: id).last), from: id)
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Ben.txt"])
        // its answer will be lost: the second time MatDo does not know it any more
        matdo.loseAnswer(to: "DELETE attachments/")
        // never sent: MatDo does not hear of it
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        await store.finish()
        store.detach(try XCTUnwrap(store.attachments(of: id).last), from: id)
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Ben.txt"])
        matdo.offline = false
        await settle(store)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.map(\.name), ["Ben.txt"])
        XCTAssertEqual(matdo.count("POST tasks/\(id)/attachments"), 0)
        XCTAssertEqual(store.pending, 0)
        XCTAssertNil(store.message)

        // removed by its owner meanwhile
        let bens = try XCTUnwrap(store.attachments(of: id).first)
        matdo.change(files: id, to: [])
        do {
            _ = try await store.file(of: bens)
            XCTFail("it is gone")
        } catch {
            XCTAssertEqual(error as? AttachmentProblem, .gone)
        }
    }

    /// Removed while it is on its way: MatDo has it a moment later, and it goes there, too.
    func testRemovingOneThatIsBeingSent() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        matdo.holdAnswer(to: "/attachments")
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        try await until { self.matdo.isHolding }
        store.detach(try XCTUnwrap(store.attachments(of: id).last), from: id)
        matdo.letGo()
        await settle(store)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 0)
        XCTAssertEqual(store.attachments(of: id).count, 0)
        XCTAssertEqual(store.pending, 0)
    }

    /// The question "Remove …?" was asked while the file still waited, and answered when MatDo had it.
    func testRemovingOneThatHasArrivedMeanwhile() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        let waiting = try XCTUnwrap(store.attachments(of: id).first)
        guard case .waiting = waiting.place else { return XCTFail("it waits") }
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 1)
        store.detach(waiting, from: id)
        XCTAssertEqual(store.attachments(of: id).count, 0)
        await settle(store)
        XCTAssertEqual(matdo.task(id)?.attachments.count, 0)
    }

    func testATaskThatGoesTakesItsFilesAlong() async throws {
        let mine = matdo.addTask("Hier gelöscht"), theirs = matdo.addTask("Dort gelöscht")
        let store = server()
        await store.sync()
        matdo.offline = true
        try store.attach(copy(), named: "A.pdf", to: mine)
        try store.attach(copy(), named: "B.pdf", to: theirs)
        store.delete(mine)
        await store.finish()
        XCTAssertEqual(store.waitingFiles.map(\.name), ["B.pdf"])
        matdo.offline = false
        matdo.deleteTask(theirs)
        await settle(store)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(store.message, String(localized: "“\("B.pdf")” was not attached. \(String(localized: "The task is gone."))"))
        XCTAssertEqual(matdo.count("/attachments"), 0)
    }

    func testAnOlderMatDoTakesNone() async throws {
        matdo.keepsFiles = false
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        XCTAssertFalse(store.takesFiles)
        XCTAssertThrowsError(try store.attach(copy(), named: "Angebot.pdf", to: id))
        XCTAssertEqual(store.pending, 0)
    }

    /// Attachments never count as a change of the page: a save sends none of them, and what another device attached is not lost by it.
    func testThePageOfATaskSendsNoAttachments() async throws {
        let id = matdo.addTask("Zaun")
        let store = server()
        await store.sync()
        let draft = TaskDraft(store: store, taskID: id)
        matdo.addFile("Ben.txt", to: id)
        await store.sync()
        draft.follow()
        XCTAssertFalse(draft.hasChanges)
        draft.task?.content = "Zaun streichen"
        draft.save()
        await settle(store)
        XCTAssertEqual(matdo.bodies["PATCH tasks/\(id)"], ["content": "Zaun streichen"])
        XCTAssertEqual(store.attachments(of: id).count, 1)
    }

    func testCopiesGoWithTheAttachmentAndWithTheList() async throws {
        let id = matdo.addTask("Zaun")
        matdo.addFile("Ben.txt", to: id)
        var store = server()
        await store.sync()
        let file = try await store.file(of: XCTUnwrap(store.attachments(of: id).first))
        matdo.change(files: id, to: [])
        store = server()
        await settle(store)
        try await until { !FileManager.default.fileExists(atPath: file.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "MatDo has it no more")

        matdo.offline = true
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        store.forget()
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.files.root.path))
    }

    // MARK: a list on this iPhone

    func testFilesOfAListOnThisIPhone() async throws {
        var store = local()
        let id = try XCTUnwrap(store.quickAdd("Zaun streichen")), other = try XCTUnwrap(store.quickAdd("Milch"))
        XCTAssertTrue(store.takesFiles)
        store.now = { Date(timeIntervalSince1970: 1_000_000) }
        try store.attach(copy("Angebot.pdf", "eins"), named: "Angebot.pdf", to: id)
        store.now = { Date(timeIntervalSince1970: 2_000_000) }
        try store.attach(copy("Angebot.pdf", "zwei"), named: "Angebot.pdf", to: id)
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Angebot.pdf", "Angebot (2).pdf"])
        XCTAssertEqual(store.attachments(of: id).map(\.at), [1_000_000, 2_000_000].map(Date.init(timeIntervalSince1970:)))
        XCTAssertEqual(store.attachments(of: other).count, 0)
        XCTAssertNil(store.task(id)?.fields["attachments"], "nothing of them in the record (FORMAT.md)")
        XCTAssertThrowsError(try store.attach(copy("setup.exe"), named: "setup.exe", to: id)) { XCTAssertEqual($0 as? AttachmentProblem, .program) }
        XCTAssertThrowsError(try store.attach(copy("Leer.txt", ""), named: "Leer.txt", to: id)) { XCTAssertEqual($0 as? AttachmentProblem, .empty) }

        await store.flush()
        store = local()
        XCTAssertEqual(text(store.attachments(of: id).last?.file), "zwei")
        store.detach(try XCTUnwrap(store.attachments(of: id).first), from: id)
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Angebot (2).pdf"])
    }

    func testDeletingTakesTheFilesAlong() async throws {
        let store = local()
        let project = store.addProject(name: "Haus", color: "#299438")
        let parent = try XCTUnwrap(store.quickAdd("Zaun")), child = try XCTUnwrap(store.quickAdd("Farbe", defaults: QuickDefaults(parentId: parent)))
        let housed = try XCTUnwrap(store.quickAdd("Dach", defaults: QuickDefaults(projectId: project))), kept = try XCTUnwrap(store.quickAdd("Milch"))
        for id in [parent, child, housed, kept] { try store.attach(copy(), named: "Angebot.pdf", to: id) }
        store.delete(parent)
        store.deleteProject(project)
        try await until { store.attachments(of: housed).isEmpty && store.attachments(of: child).isEmpty }
        XCTAssertEqual([parent, child, housed, kept].map { store.attachments(of: $0).count }, [0, 0, 0, 1])
        XCTAssertTrue(store.files.hasFiles)
        store.forget()
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.files.root.path))
    }

    func testAListInMatCloudTakesNoneAndKeepsWhatItHad() throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Zaun"))
        try store.attach(copy(), named: "Angebot.pdf", to: id)
        var synced = store.connection
        synced.server = "https://\(host)"
        synced.accountName = "Anna"
        store.take(synced)
        XCTAssertTrue(store.isCloud)
        XCTAssertFalse(store.takesFiles)
        XCTAssertThrowsError(try store.attach(copy(), named: "Zweites.pdf", to: id))
        XCTAssertEqual(store.attachments(of: id).map(\.name), ["Angebot.pdf"])
        XCTAssertTrue(PartingText.cloud(waiting: 0, hasFiles: store.files.hasFiles).contains(String(localized: "The attachments would be lost.")))
    }

    func testAFolderAndAFileTooLargeAreNotCopied() throws {
        let place = folder.appendingPathComponent("Ordner", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        XCTAssertThrowsError(try StagedFile.copy(place)) { XCTAssertEqual($0 as? AttachmentProblem, .folder) }
        let film = folder.appendingPathComponent("Film.mp4")
        FileManager.default.createFile(atPath: film.path, contents: nil)
        let handle = try FileHandle(forWritingTo: film)
        try handle.truncate(atOffset: UInt64(AttachmentRules.maxBytes) + 1)
        try handle.close()
        XCTAssertThrowsError(try StagedFile.copy(film)) { XCTAssertEqual($0 as? AttachmentProblem, .tooLarge) }
        XCTAssertThrowsError(try StagedFile.copy(folder.appendingPathComponent("weg.pdf"))) { XCTAssertEqual($0 as? AttachmentProblem, .unreadable) }
    }
}
