import MatKit
import UserNotifications
import XCTest
@testable import MatDo

/// The lists of the app (`AppModel`): a list has one store as long as it is on this iPhone – through a new name, a new sign-in and the switch of its sync –, and it
/// belongs to one account. The answers to a notification, the check in a widget, and the day.
@MainActor
final class AppModelTests: XCTestCase {
    var matdo: FakeMatDo!
    var cloud: FakeCloud!
    var folder: URL!
    private var models: [AppModel] = []
    private var currentBefore: String?
    let matdoHost = "model.matdo.test"
    let cloudHost = "model.cloud.test"
    let firm = Connection(id: "model-\(UUID().uuidString)", kind: .matdo, name: "Firma", server: "https://model.matdo.test", accountName: "Admin")

    override func setUp() async throws {
        currentBefore = Connections.currentID
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppModelTests-\(UUID().uuidString)", isDirectory: true)
        WidgetFeed.folderOverride = folder
        matdo = FakeMatDo()
        cloud = FakeCloud()
        FakeServerProtocol.register(matdo, host: matdoHost)
        FakeServerProtocol.register(cloud, host: cloudHost)
        // the lists of the app ask through `URLSession.shared`
        URLProtocol.registerClass(FakeServerProtocol.self)
        Connections.keepInMemory([firm])
        Connections.setToken(matdo.token, for: firm.id)
    }

    override func tearDown() async throws {
        matdo.letGo()
        for store in models.flatMap(\.stores.values) {
            store.forget()
            await store.flush()
        }

        Connections.keepInMemory(nil)
        Connections.currentID = currentBefore
        URLProtocol.unregisterClass(FakeServerProtocol.self)
        FakeServerProtocol.unregister(host: matdoHost)
        FakeServerProtocol.unregister(host: cloudHost)
        WidgetFeed.folderOverride = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// The app starts.
    private func start() -> AppModel {
        let model = AppModel()
        models.append(model)
        return model
    }

    private func until(_ what: String, _ condition: () -> Bool) async {
        for _ in 0 ..< 1000 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(condition(), what)
    }

    /// Every sync that a sign-in started has its answer: none asks after the servers in memory are gone.
    private func settle(_ model: AppModel) async {
        for store in model.stores.values { await store.sync() }
    }

    private func titles(_ store: ListStore) -> [String] {
        store.data.tasks.values.map(\.content).sorted()
    }

    func testANewNameWhileASyncRunsLosesNothing() async throws {
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        await store.sync()
        XCTAssertEqual(store.state, .ok)

        // the first task is on its way when the list gets another name and a second task
        matdo.holdAnswer(to: "POST tasks/quick")
        store.quickAdd("Erste")
        await until("the first task is on its way") { matdo.isHolding }
        model.rename(firm, to: "Büro")
        XCTAssertTrue(model.stores[firm.id] === store, "a second store would write over what this one still brings")
        XCTAssertEqual(store.connection.name, "Büro")
        store.quickAdd("Zweite")
        matdo.letGo()
        await store.sync()
        await store.flush()
        XCTAssertEqual(store.pending, 0)

        // the next start
        let again = try XCTUnwrap(start().stores[firm.id])
        XCTAssertFalse(again === store)
        XCTAssertEqual(titles(again), ["Erste", "Zweite"])
        XCTAssertEqual(again.pending, 0)
        await again.sync()
        XCTAssertEqual(matdo.tasks.map(\.content).sorted(), ["Erste", "Zweite"])
        XCTAssertEqual(matdo.count("POST tasks/quick"), 2, "each was sent once")
    }

    func testSigningInAgainSendsWhatWaits() async throws {
        matdo.token = "mdo_new"
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.quickAdd("Angebot schreiben")
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(store.pending, 1)

        let renewed = try model.connectedMatDo(server: URL(string: firm.server)!, token: "mdo_new", accountName: "Admin")
        XCTAssertEqual(renewed.id, firm.id)
        XCTAssertTrue(model.stores[firm.id] === store)
        await until("it is sent") { store.state == .ok && store.pending == 0 }
        XCTAssertEqual(matdo.tasks(called: "Angebot schreiben").count, 1)
    }

    func testTheSyncIsSwitchedOnAndOffInTheSameStore() async throws {
        let model = start()
        let list = model.startLocal(name: "Mein iPhone")
        let store = try XCTUnwrap(model.stores[list.id])
        let mine = try XCTUnwrap(store.quickAdd("Hecke schneiden"))

        let server = URL(string: "https://\(cloudHost)")!
        let linked = try await model.linkCloud(listID: list.id, server: server, token: "tok", accountName: "Anna")
        XCTAssertTrue(model.stores[list.id] === store)
        XCTAssertTrue(store.isCloud)
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(cloud.record("tasks", mine)?["content"], "Hecke schneiden")

        // off: the list stays as it is, a change is only here
        await model.unlinkCloud(linked)
        XCTAssertTrue(model.stores[list.id] === store)
        XCTAssertFalse(store.isCloud)
        XCTAssertFalse(cloud.tokens.contains("tok"), "the cloud forgets this device")
        XCTAssertEqual(store.snapshotForTests.basesOf?.accountName, "Anna")
        store.update(mine, ["content": "Hecke schneiden und düngen"])
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(cloud.record("tasks", mine)?["content"], "Hecke schneiden")

        // on again: what was changed meanwhile goes up
        cloud.tokens.insert("tok2")
        _ = try await model.linkCloud(listID: list.id, server: server, token: "tok2", accountName: "Anna")
        await store.sync()
        XCTAssertEqual(cloud.record("tasks", mine)?["content"], "Hecke schneiden und düngen")
        XCTAssertEqual(cloud.all("tasks").count, 1)
        await store.flush()
        XCTAssertEqual(titles(try XCTUnwrap(start().stores[list.id])), ["Hecke schneiden und düngen"])
    }

    /// Off, somebody else goes on at the computer, on again: the state the iPhone had before is not put over theirs.
    func testTheSyncSwitchedOnAgainKeepsWhatOthersDid() async throws {
        let model = start()
        let list = model.startLocal(name: "Mein iPhone")
        let store = try XCTUnwrap(model.stores[list.id])
        let mine = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        let server = URL(string: "https://\(cloudHost)")!
        let linked = try await model.linkCloud(listID: list.id, server: server, token: "tok", accountName: "Anna")
        await store.sync()
        await model.unlinkCloud(linked)

        var theirs = try XCTUnwrap(cloud.record("tasks", mine)?.object)
        theirs["content"] = "Hecke schneiden und düngen"
        theirs["isCompleted"] = true
        theirs["updatedAt"] = .string(ISODate.format(Date().addingTimeInterval(1)))
        cloud.put("tasks", mine, .object(theirs), updatedAt: Date().addingTimeInterval(1))
        cloud.tokens.insert("tok2")
        _ = try await model.linkCloud(listID: list.id, server: server, token: "tok2", accountName: "Anna")
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        for task in [store.task(mine)?.json, cloud.record("tasks", mine)] {
            XCTAssertEqual(task?["content"], "Hecke schneiden und düngen")
            XCTAssertEqual(task?["isCompleted"], true)
        }
    }

    /// "Daten in der Cloud löschen" signs the devices out and promises that the data on them stays: signed in again, the list is in the cloud again.
    func testAListGoesUpAgainWhenItsCloudWasEmptied() async throws {
        let home = cloudList("Privat", id: "7")
        cloud.person = ("Anna", 7)
        Connections.keepInMemory([home])
        Connections.setToken("tok", for: home.id)
        let model = start()
        let store = try XCTUnwrap(model.stores[home.id])
        let mine = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        await store.sync()
        XCTAssertEqual(store.pending, 0)
        cloud.wipe()
        await store.sync()
        XCTAssertEqual(store.state, .signedOut)

        cloud.tokens = ["tok2"]
        _ = try await model.linkCloud(listID: home.id, server: cloudServer, token: "tok2", accountName: "Anna", accountID: "7")
        await store.sync()
        XCTAssertEqual(store.state, .ok)
        XCTAssertNotNil(cloud.record("tasks", mine))
        XCTAssertNotNil(cloud.record("projects", DoProject.inboxID))
    }

    /// What the servers did not take: the list shown first, then the others in their order, with their name.
    func testAMessageOfAListNobodyLooksAtIsSaidToo() async throws {
        let home = cloudList("Privat")
        Connections.keepInMemory([firm, home])
        Connections.setToken(matdo.token, for: firm.id)
        Connections.setToken("tok", for: home.id)
        let model = start()
        model.show(home.id)
        let store = try XCTUnwrap(model.stores[firm.id])
        let report = matdo.addTask("Bericht")
        await store.sync()
        XCTAssertNil(model.untold)
        store.update(report, ["priority": 1])
        matdo.deleteTask(report)
        await store.sync()
        await until("the other list has something to say") { model.untold != nil }
        XCTAssertTrue(model.untold?.store === store)
        XCTAssertEqual(model.untold?.text.hasPrefix("Firma\n"), true)
        XCTAssertEqual(model.untold?.text.contains("Bericht"), true)
        model.show(firm.id)
        XCTAssertEqual(model.untold?.text, store.message)
        store.toldOfMessage()
        XCTAssertNil(model.untold)
        await settle(model)
    }

    func testAListWithANewNameStaysLive() async throws {
        let list = Connection(id: "model-\(UUID().uuidString)", kind: .local, name: "Privat", server: "https://\(cloudHost)", accountName: "Anna")
        Connections.keepInMemory([list])
        Connections.setToken("tok", for: list.id)
        let model = start()
        let store = try XCTUnwrap(model.stores[list.id])
        model.becameActive()
        await until("the first sync") { store.state == .ok }
        model.rename(list, to: "Zuhause")
        let theirs = DoTask.new(content: "Vom PC", projectId: DoProject.inboxID, by: "ANNA-PC")
        cloud.put("tasks", theirs.id, theirs.json)
        await until("a change of another device arrives by itself") { store.data.tasks[theirs.id] != nil }
        store.stopLive()
    }

    func testWhatIsOnItsWayIsFinishedWhenTheAppLeavesTheFront() async throws {
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        await store.sync()
        matdo.holdAnswer(to: "POST tasks/quick")
        store.quickAdd("Angebot schreiben")
        await until("it is on its way") { matdo.isHolding }
        let finished = Task { await model.finish() }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.pending, 1, "it waits for the answer")
        matdo.letGo()
        await finished.value
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(try XCTUnwrap(start().stores[firm.id]).pending, 0, "and the file knows")
    }

    /// iOS starts the app before the iPhone was unlocked: neither the connections nor the lists can be read. That is not an app without lists.
    func testACheckOffOfAWidgetWaitsUntilTheListsAreRead() async throws {
        let list = Connection.local(name: "Mein iPhone")
        let first = ListStore(connection: list, folder: ListStore.localFolder)
        let id = try XCTUnwrap(first.quickAdd("Blumen gießen"))
        await first.flush()
        WidgetFeed.add(WidgetAction(list: list.id, task: id, due: nil))

        Connections.keepInMemory([])
        let model = start()
        XCTAssertFalse(model.isLoaded)
        XCTAssertEqual(WidgetFeed.pending().count, 1, "it is not thrown away")

        Connections.keepInMemory([list])
        model.ensureLoaded()
        XCTAssertTrue(model.isLoaded)
        XCTAssertEqual(WidgetFeed.pending().count, 0)
        XCTAssertEqual(model.stores[list.id]?.task(id)?.isCompleted, true)
    }

    // MARK: accounts

    private var matdoServer: URL { URL(string: "https://\(matdoHost)")! }
    private var cloudServer: URL { URL(string: "https://\(cloudHost)")! }

    /// A list on this iPhone that syncs with the cloud.
    private func cloudList(_ name: String, account: String = "Anna", id: String? = nil, token: String = "tok") -> Connection {
        Connection(id: "model-\(UUID().uuidString)", kind: .local, name: name, server: cloudServer.absoluteString, accountName: account, accountID: id)
    }

    func testTheIdOfTheAccountIsLearnedWithTheNextSync() async throws {
        cloud.person = ("Anna", 7)
        let home = cloudList("Privat")
        Connections.keepInMemory([firm, home])
        Connections.setToken(matdo.token, for: firm.id)
        Connections.setToken("tok", for: home.id)
        let model = start()
        for store in model.stores.values { await store.sync() }
        XCTAssertEqual(model.connections.first { $0.id == firm.id }?.accountID, "1")
        XCTAssertEqual(model.connections.first { $0.id == home.id }?.accountID, "7")
        XCTAssertEqual(Connections.stored().map(\.accountID), ["1", "7"], "and kept")

        // a cloud of before does not say it: the list works by the name as it did
        cloud.person = ("Anna", nil)
        Connections.keepInMemory([home])
        Connections.setToken("tok", for: home.id)
        let old = start()
        await old.stores[home.id]?.sync()
        XCTAssertEqual(old.stores[home.id]?.state, .ok)
        XCTAssertNil(old.connections.first?.accountID)
    }

    /// The address was typed with capital letters then: it is the same server.
    func testAnAddressInCapitalLettersIsTheSameServer() async throws {
        let list = Connection(id: "model-\(UUID().uuidString)", kind: .matdo, name: "Firma", server: "https://Model.MatDo.test/", accountName: "Admin")
        Connections.keepInMemory([list])
        let model = start()
        let again = try model.connectedMatDo(server: matdoServer, token: matdo.token, accountName: "Admin", accountID: "1")
        XCTAssertEqual(again.id, list.id)
        XCTAssertEqual(model.connections.count, 1)
        XCTAssertThrowsError(try model.connectedMatDo(server: matdoServer, token: "mdo_ben", accountName: "Ben", accountID: "5", listID: list.id)) { error in
            XCTAssertEqual(error as? AppModel.LinkError, .otherAccount(list: "Firma", was: "Admin", now: "Ben"))
        }
        await settle(model)
    }

    func testAnAccountWithANewNameFindsItsList() async throws {
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        await store.sync()
        store.quickAdd("Angebot schreiben")
        matdo.token = "mdo_new"
        let again = try model.connectedMatDo(server: matdoServer, token: "mdo_new", accountName: "Administrator", accountID: "1", listID: firm.id)
        XCTAssertEqual(again.id, firm.id)
        XCTAssertEqual(model.connections.count, 1)
        XCTAssertEqual(model.connections.first?.accountName, "Administrator")
        XCTAssertEqual(model.connections.first?.name, "Firma", "the name of the list is the person's")
        await until("what waited is sent") { store.state == .ok && store.pending == 0 }

        // MatCloud: the list goes on where it was – nothing is sent up as if it were new
        cloud.person = ("Anna", 7)
        let home = cloudList("Privat")
        Connections.put(home)
        Connections.setToken("tok", for: home.id)
        model.reload()
        let cloudStore = try XCTUnwrap(model.stores[home.id])
        cloudStore.quickAdd("Blumen gießen")
        await cloudStore.sync()
        let pushes = cloud.pushes.count
        cloud.tokens = ["tok2"]
        let renewed = try await model.linkCloud(listID: home.id, server: cloudServer, token: "tok2", accountName: "Anna Muster", accountID: "7")
        XCTAssertEqual(renewed.id, home.id)
        XCTAssertEqual(renewed.accountName, "Anna Muster")
        await cloudStore.sync()
        XCTAssertEqual(cloudStore.state, .ok)
        XCTAssertEqual(cloud.pushes.count, pushes)
        XCTAssertEqual(model.connections.count, 2)
    }

    /// "Sign in again", but the browser was signed in with another account: neither the tasks nor what waits in the list may go there.
    func testAnotherAccountOfTheMatDoIsAListOfItsOwn() async throws {
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        await store.sync()
        let before = model.connections
        XCTAssertThrowsError(try model.connectedMatDo(server: matdoServer, token: "mdo_ben", accountName: "Ben", accountID: "5", listID: firm.id)) { error in
            XCTAssertEqual(error as? AppModel.LinkError, .otherAccount(list: "Firma", was: "Admin", now: "Ben"))
        }
        XCTAssertEqual(model.connections, before)
        XCTAssertEqual(Connections.token(for: firm.id), matdo.token)

        // the person wants it: a list of its own
        let ben = try model.connectedMatDo(server: matdoServer, token: "mdo_ben", accountName: "Ben", accountID: "5")
        XCTAssertNotEqual(ben.id, firm.id)
        XCTAssertEqual(model.currentID, ben.id)
        XCTAssertEqual(Connections.token(for: firm.id), matdo.token)

        // once more for the first list: the account has its own here, which takes the token
        model.show(firm.id)
        XCTAssertThrowsError(try model.connectedMatDo(server: matdoServer, token: "mdo_ben2", accountName: "Ben", accountID: "5", listID: firm.id)) { error in
            XCTAssertEqual(error as? AppModel.LinkError, .accountTaken(ben.name))
        }
        XCTAssertEqual(Connections.token(for: ben.id), "mdo_ben2")
        XCTAssertEqual(Connections.token(for: firm.id), matdo.token)
        XCTAssertEqual(model.currentID, firm.id, "the list shown stays")
        await settle(model)
    }

    func testTwoPeopleOfTheSameNameHaveTwoLists() async throws {
        let model = start()
        await model.stores[firm.id]?.sync()
        let other = try model.connectedMatDo(server: matdoServer, token: "mdo_2", accountName: "Admin", accountID: "9")
        XCTAssertNotEqual(other.id, firm.id)
        XCTAssertEqual(model.connections.count, 2)
        await settle(model)
    }

    func testAnotherAccountOfTheCloudTakesAListOnlyWhenThePersonSaysSo() async throws {
        cloud.person = ("Anna", 7)
        let home = cloudList("Privat", id: "7")
        Connections.keepInMemory([home])
        Connections.setToken("tok", for: home.id)
        let model = start()
        let store = try XCTUnwrap(model.stores[home.id])
        let id = try XCTUnwrap(store.quickAdd("Geschenk für Ben"))
        await store.sync()

        let bens = FakeCloud()
        bens.person = ("Ben", 8)
        FakeServerProtocol.register(bens, host: "ben.\(cloudHost)")
        defer { FakeServerProtocol.unregister(host: "ben.\(cloudHost)") }
        let server = URL(string: "https://ben.\(cloudHost)")!
        do {
            try await model.linkCloud(listID: home.id, server: server, token: "tok", accountName: "Ben", accountID: "8")
            XCTFail("the person is asked first")
        } catch AppModel.LinkError.otherAccount(let list, let was, let now) {
            XCTAssertEqual(list, "Privat")
            XCTAssertEqual(was, "Anna, \(cloudHost)", "another cloud: two may both have an Anna")
            XCTAssertEqual(now, "Ben, ben.\(cloudHost)")
        }
        await store.sync()
        XCTAssertEqual(model.connections, [home])
        XCTAssertTrue(bens.pushes.isEmpty, "nothing went there")

        let linked = try await model.linkCloud(listID: home.id, server: server, token: "tok", accountName: "Ben", accountID: "8", confirmed: true)
        XCTAssertEqual(linked.id, home.id)
        XCTAssertEqual(linked.accountID, "8")
        await store.sync()
        XCTAssertEqual(bens.record("tasks", id)?["content"], "Geschenk für Ben")
        await until("Anna's cloud forgets this iPhone") { cloud.signedOut == ["tok"] }
    }

    /// The cloud keeps one device of a name per account: a new sign-in of this iPhone ends the token the list of that account had.
    func testAnAccountThatHasAListHereLeavesItWorking() async throws {
        cloud.person = ("Anna", 7)
        let home = cloudList("Privat", id: "7")
        let other = Connection.local(name: "Garten")
        Connections.keepInMemory([home, other])
        Connections.setToken("tok", for: home.id)
        let model = start()
        let store = try XCTUnwrap(model.stores[home.id])
        await store.sync()
        model.show(other.id)

        cloud.tokens = ["tok2"]
        do {
            try await model.linkCloud(listID: other.id, server: cloudServer, token: "tok2", accountName: "Anna", accountID: "7")
            XCTFail("an account has one cloud list")
        } catch AppModel.LinkError.accountTaken(let name) {
            XCTAssertEqual(name, "Privat")
        }
        await store.sync()
        XCTAssertEqual(store.state, .ok, "it goes on with the new token")
        XCTAssertTrue(cloud.signedOut.isEmpty)
        XCTAssertEqual(model.currentID, other.id)
        XCTAssertEqual(model.connections.first { $0.id == other.id }?.syncsWithCloud, false)
    }

    func testTwoAccountsAreTwoNames() async throws {
        Connections.keepInMemory([])
        let model = start()
        // the names are those of MatCloud itself, the requests go to the one in memory
        let main = MatCloudAddress.main
        FakeServerProtocol.register(cloud, host: "matcloud.info")
        defer { FakeServerProtocol.unregister(host: "matcloud.info") }
        cloud.tokens = ["t1", "t2", "t3"]
        func sign(_ account: String, _ id: String) async throws -> String {
            try await model.linkCloud(listID: nil, server: main, token: "t\(id)", accountName: account, accountID: id).name
        }

        let anna = try await sign("Anna", "1")
        let ben = try await sign("Ben", "2")
        let otherBen = try await sign("Ben", "3")
        XCTAssertEqual([anna, ben, otherBen], ["MatCloud", "MatCloud (Ben)", "MatCloud (Ben) 2"])
        let again = try await sign("Ben", "2")
        XCTAssertEqual(again, "MatCloud (Ben)", "signing in again keeps the name")
        XCTAssertEqual(model.connections.count, 3)
        await settle(model)
    }

    func testAListThatIsDeletedSignsOutOfTheCloud() async throws {
        let home = cloudList("Privat")
        let other = Connection.local(name: "Garten")
        Connections.keepInMemory([home, other, firm])
        Connections.setToken("tok", for: home.id)
        Connections.setToken(matdo.token, for: firm.id)
        let model = start()
        await model.stores[home.id]?.sync()
        model.remove(home)
        await until("the cloud forgets this iPhone") { !cloud.signedOut.isEmpty }
        model.remove(other)
        model.remove(firm)
        XCTAssertTrue(model.connections.isEmpty)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(cloud.signedOut, ["tok"], "once, with the token of the list")
        XCTAssertNil(Connections.token(for: home.id))
    }

    // MARK: notifications

    /// At the lock screen iOS starts the app in the background for it and stops it once `handleNotification` returns.
    func testDoneOnANotificationIsSavedAndSentWhenItReturns() async throws {
        let monday = matdo.today
        let pills = matdo.addTask("Tabletten nehmen", due: monday, time: LocalTime(18, 0), repeats: "d:1")
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.today = { monday }
        await store.sync()
        let subject = ReminderSubject(list: firm.id, task: pills, due: monday, time: LocalTime(18, 0)!)

        await model.handleNotification(subject, action: Reminders.doneAction)
        XCTAssertEqual(matdo.task(pills)?.dueDate, monday.adding(days: 1), "MatDo has it")
        XCTAssertEqual(store.pending, 0)
        let kept = try XCTUnwrap(start().stores[firm.id])
        XCTAssertEqual(kept.task(pills)?.dueDate, monday.adding(days: 1), "and the file")

        // the notification still lies there, or the task was checked off somewhere else: tomorrow's is not done and stays where it is
        await model.handleNotification(subject, action: Reminders.doneAction)
        await model.handleNotification(subject, action: Reminders.tomorrowAction)
        XCTAssertEqual(matdo.task(pills)?.dueDate, monday.adding(days: 1))
        XCTAssertEqual(matdo.task(pills)?.completions.count, 1)
        XCTAssertEqual(matdo.count("/complete"), 1)
    }

    func testTomorrowOnANotificationMovesOnlyThatDay() async throws {
        let monday = matdo.today
        let call = matdo.addTask("Anna anrufen", due: monday, time: LocalTime(18, 0))
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.today = { monday }
        await store.sync()
        let subject = ReminderSubject(list: firm.id, task: call, due: monday, time: LocalTime(18, 0)!)
        await model.handleNotification(subject, action: Reminders.tomorrowAction)
        XCTAssertEqual(matdo.task(call)?.dueDate, monday.adding(days: 1))
        XCTAssertEqual(matdo.task(call)?.dueTime, LocalTime(18, 0))

        // a tap opens it, whatever day it is on by now
        await model.handleNotification(subject, action: UNNotificationDefaultActionIdentifier)
        XCTAssertEqual(model.route, .task(call))
        XCTAssertEqual(model.currentID, firm.id)
    }

    /// Ben has done it, and this iPhone does not know yet: it reminds all the same, and the widget still shows it.
    func testAReminderOfWhatSomebodyElseDidTakesNoOtherDay() async throws {
        let monday = matdo.today
        let bath = matdo.addTask("Bad putzen", due: monday, time: LocalTime(18, 0), repeats: "w:1:1")
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.today = { monday }
        await store.sync()
        await store.flush()
        matdo.complete(bath, by: "Ben")
        let subject = ReminderSubject(list: firm.id, task: bath, due: monday, time: LocalTime(18, 0)!)
        await model.handleNotification(subject, action: Reminders.tomorrowAction)
        XCTAssertEqual(matdo.task(bath)?.dueDate, monday.adding(days: 7), "next week's stays where it is")

        let pills = matdo.addTask("Tabletten nehmen", due: monday, time: LocalTime(18, 0), repeats: "d:1")
        for way in ["reminder", "widget"] {
            await store.sync()
            let due = try XCTUnwrap(store.task(pills)?.dueDate)
            let count = try XCTUnwrap(store.task(pills)?.completions.count)
            matdo.today = due
            store.today = { due }
            matdo.complete(pills, by: "Ben")
            if way == "reminder" {
                await model.handleNotification(ReminderSubject(list: firm.id, task: pills, due: due, time: LocalTime(18, 0)!), action: Reminders.doneAction)
            } else {
                WidgetFeed.add(WidgetAction(list: firm.id, task: pills, due: due, at: Date()))
                await model.checkedOffInWidget()
                await until("it is sent") { store.pending == 0 }
            }

            XCTAssertEqual(matdo.count("/complete"), 0, way)
            XCTAssertEqual(matdo.task(pills)?.dueDate, due.adding(days: 1), way)
            XCTAssertEqual(store.task(pills)?.completions.count, count + 1, way)
        }

        await store.sync()
        await store.flush()
    }

    /// The way of a widget and of Siri, which closes the sheet that is open first.
    func testATapOnANotificationShowsItsListAndTheTask() async throws {
        let garden = Connection.local(name: "Garten")
        Connections.keepInMemory([garden, firm])
        Connections.setToken(matdo.token, for: firm.id)
        matdo.offline = true
        let monday = matdo.today
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.today = { monday }
        let made = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        let subject = ReminderSubject(list: firm.id, task: made, due: monday, time: LocalTime(18, 0)!)
        matdo.offline = false
        await store.sync()
        model.show(garden.id)

        await model.handleNotification(subject, action: UNNotificationDefaultActionIdentifier)
        XCTAssertEqual(model.currentID, firm.id)
        let number = try XCTUnwrap(matdo.tasks(called: "Anna anrufen").first?.id)
        XCTAssertEqual(model.route, .task(number), "the notification still names the task by the id it had before MatDo's answer")

        // a list that is not on this iPhone any more
        model.route = nil
        await model.handleNotification(ReminderSubject(list: "gone", task: "1", due: monday, time: LocalTime(18, 0)!), action: UNNotificationDefaultActionIdentifier)
        XCTAssertNil(model.route)
    }

    // MARK: the check in a widget

    /// The app was closed: iOS starts it in the background for the button of a widget and draws the widget again once `checkedOffInWidget` returns.
    func testACheckOffInAWidgetIsSavedAtOnceAndSentAfterIt() async throws {
        let monday = matdo.today
        let pills = matdo.addTask("Tabletten nehmen", due: monday, repeats: "d:1")
        let model = start()
        let store = try XCTUnwrap(model.stores[firm.id])
        store.today = { monday }
        await store.sync()

        matdo.holdAnswer(to: "/complete")
        WidgetFeed.add(WidgetAction(list: firm.id, task: pills, due: monday, at: monday.date(time: LocalTime(9, 0))))
        await model.checkedOffInWidget()
        XCTAssertTrue(WidgetFeed.pending().isEmpty)
        XCTAssertEqual(store.pending, 1, "the widget does not wait for the server")
        let kept = try XCTUnwrap(start().stores[firm.id])
        XCTAssertEqual(kept.task(pills)?.dueDate, monday.adding(days: 1), "should iOS stop the app now, it is in the file")
        XCTAssertEqual(kept.pending, 1)

        await until("it is sent all the same") { matdo.isHolding }
        matdo.letGo()
        await until("and MatDo's answer is kept") { store.pending == 0 }
        XCTAssertEqual(matdo.task(pills)?.dueDate, monday.adding(days: 1))
        XCTAssertEqual(matdo.count("/complete"), 1)
        await store.flush()
    }

    // MARK: the day

    func testANewDayIsTheDayOfEveryPage() async throws {
        let list = Connection.local(name: "Mein iPhone")
        Connections.keepInMemory([list])
        let model = start()
        let store = try XCTUnwrap(model.stores[list.id])
        let monday = LocalDate(2026, 10, 19)!
        store.today = { monday }
        model.today = { monday }
        model.checkDay()
        let id = try XCTUnwrap(store.quickAdd("Reifen wechseln morgen"))
        XCTAssertTrue(store.due(by: model.day).isEmpty)
        XCTAssertEqual(DoPage.today.quickDefaults(today: model.day).dueDate, monday)

        // the app was open in the evening and comes to the front in the morning
        model.today = { monday.adding(days: 1) }
        model.becameActive()
        XCTAssertEqual(store.due(by: model.day).map(\.id), [id])
        XCTAssertEqual(DoPage.today.quickDefaults(today: model.day).dueDate, monday.adding(days: 1), "“+” on Heute")

        // it stays in front over midnight
        model.today = { monday.adding(days: 2) }
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        await until("midnight") { model.day == monday.adding(days: 2) }

        // the "+" of a widget comes before iOS says that the app is in front
        model.today = { monday.adding(days: 3) }
        model.open(try XCTUnwrap(URL(string: "matdo://add")))
        XCTAssertEqual(model.day, monday.adding(days: 3))
        XCTAssertEqual(model.route, .add)
        model.enteredBackground()
    }
}
