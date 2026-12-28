import MatKit
import XCTest
@testable import MatDo

/// What MatDo takes and what it does not: the app knows it before it sends – how long a text may be, who may change a project, what of an editor was changed, where
/// a sub-task goes, what a refused sign-in means.
@MainActor
final class ContractTests: XCTestCase {
    var matdo: FakeMatDo!
    let host = "contract.matdo.test"
    private let today = LocalDate(2026, 10, 19)!

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func remote() async -> ListStore {
        let connection = Connection(id: "contract", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        await store.sync()
        return store
    }

    private func local() -> ListStore {
        let store = ListStore(connection: Connection.local(name: "Mein iPhone"), session: FakeServerProtocol.session(), folder: nil, token: { nil })
        store.today = { self.today }
        return store
    }

    private func text(_ length: Int) -> String { String(repeating: "x", count: length) }

    // MARK: how long a text may be

    func testTheLengthIsCountedAsTheServersCount() {
        XCTAssertEqual(Limits.excess(text(500), Limits.title), 0)
        XCTAssertEqual(Limits.excess(text(501), Limits.title), 1)
        XCTAssertEqual(Limits.excess("  " + text(500) + "\n", Limits.title), 0, "the spaces around it do not count")
        XCTAssertEqual(Limits.excess(text(499) + "😀", Limits.title), 1, "an emoji counts two")
        XCTAssertEqual(Limits.excess(text(600), Limits.title, changedFrom: text(600)), 0, "it was too long before and is not touched")
        XCTAssertEqual(Limits.excess(text(599), Limits.title, changedFrom: text(600)), 99)
        XCTAssertNil(Limits.hint(0))
        XCTAssertEqual(Limits.hint(3), String(localized: "Too long by \(3) characters."))
        XCTAssertEqual((text(119) + "😀").cut(to: 120), text(119), "no half character")
        XCTAssertEqual((text(118) + "😀!").cut(to: 120), text(118) + "😀")
    }

    func testAQuickAddThatIsTooLongIsNotTaken() async throws {
        for store in [local(), await remote()] {
            XCTAssertNil(store.quickAdd(text(700)), "nobody would hear of the 200 that are cut off")
            XCTAssertEqual(store.excess(ofQuickAdd: text(700)), 200)
            XCTAssertNil(store.quickAdd(text(2_001)))
            XCTAssertTrue(store.data.tasks.isEmpty)
            XCTAssertNotNil(store.quickAdd(text(500) + " morgen p1"), "what the parser takes out of it does not count")
        }
    }

    func testAShortcutSaysThatATextIsTooLong() async throws {
        let store = local()
        IntentLists.override = IntentLists(stores: [store], currentID: store.connection.id)
        defer { IntentLists.override = nil }
        let intent = AddTaskIntent()
        intent.text = text(501)
        do {
            _ = try await intent.run()
            XCTFail("it was added")
        } catch ShortcutError.tooLong(let excess) {
            XCTAssertEqual(excess, 1)
        }

        XCTAssertTrue(store.data.tasks.isEmpty)
    }

    func testThePageOfATaskKeepsWhatIsTooLong() async throws {
        let store = local()
        let id = try XCTUnwrap(store.quickAdd("Protokoll"))
        let other = try XCTUnwrap(store.quickAdd("Hecke schneiden"))
        let draft = TaskDraft(store: store, taskID: id)
        draft.task?.description = text(10_000)
        XCTAssertTrue(draft.canSave)
        draft.task?.description = text(10_001)
        XCTAssertEqual(draft.descriptionExcess, 1)
        XCTAssertFalse(draft.canSave)
        draft.save()
        XCTAssertNil(store.task(id)?.description)
        // going on to another task would have to cut it or to lose it
        XCTAssertTrue(TaskDraft.open(other, after: draft, in: store) === draft)
        draft.discard()
        XCTAssertEqual(TaskDraft.open(other, after: draft, in: store)?.taskID, other)

        let comment = TaskDraft(store: store, taskID: id)
        comment.comment = text(5_001)
        XCTAssertFalse(comment.canSave)

        // a title that was too long already stops no other change
        store.update(id, ["content": .string(text(600))])
        let old = TaskDraft(store: store, taskID: id)
        old.task?.priority = 1
        XCTAssertTrue(old.canSave)
        old.save()
        XCTAssertEqual(store.task(id)?.priority, 1)
        old.task?.content = text(599)
        XCTAssertFalse(old.canSave)
    }

    // MARK: the projects of a team

    func testAMemberIsOfferedNothingMatDoRefuses() {
        var project = DoProject.new(name: "Haushalt", sortOrder: 1, by: "web")
        XCTAssertEqual(project.offers, Set(DoProject.Offer.allCases), "a MatDo that does not say it, and a list on this iPhone")
        project.fields["canManage"] = false
        XCTAssertEqual(project.offers, [])
        project.fields["canManage"] = true
        XCTAssertEqual(project.offers, Set(DoProject.Offer.allCases))
        XCTAssertEqual(DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "web").offers, [])
    }

    func testTheOnlyOwnerOfATeam() throws {
        func member(_ id: String, _ role: String) throws -> MatDoTeamMember {
            try XCTUnwrap(MatDoTeamMember(json: ["id": .string(id), "userId": .string(id), "role": .string(role)]))
        }

        let anna = try member("1", "owner")
        let ben = try member("2", "member")
        XCTAssertTrue(anna.isOnlyOwner(in: [anna, ben]))
        XCTAssertFalse(ben.isOnlyOwner(in: [anna, ben]))
        XCTAssertFalse(anna.isOnlyOwner(in: [anna, try member("3", "owner")]))
    }

    // MARK: an editor sends what was changed

    func testAnEditorLeavesTheRestAsItIs() async throws {
        let store = await remote()
        let project = try XCTUnwrap(store.project("2"))
        let label = try XCTUnwrap(store.label("30"))
        // while the editors are open, or the change waits without network
        matdo.change(project: "2", ["name": "Büro", "isArchived": true])
        store.updateProject("2", project.changes(name: project.name, color: "#eb8909", favorite: project.isFavorite, archived: project.isArchived,
                                                 parentID: project.parentId, team: nil))
        store.updateLabel("30", label.changes(name: label.name, color: "#d03d33", favorite: false))
        await store.sync()
        XCTAssertEqual(matdo.bodies["PATCH projects/2"], ["color": "#eb8909"])
        XCTAssertEqual(matdo.bodies["PATCH labels/30"], ["color": "#d03d33"])
        XCTAssertEqual(store.project("2")?.name, "Büro")
        XCTAssertEqual(store.project("2")?.isArchived, true)
        XCTAssertEqual(store.project("2")?.color, "#eb8909")

        // nothing changed, nothing sent
        store.updateLabel("30", label.changes(name: label.name, color: label.color, favorite: label.isFavorite))
        XCTAssertEqual(store.pending, 0)
        XCTAssertEqual(project.changes(name: "Arbeit", color: project.color, favorite: false, archived: false, parentID: "9", team: (id: "7", name: "WG")),
                       ["parentId": "9", "teamId": "7", "teamName": "WG"])
    }

    func testATeamKeepsWhatWasNotChanged() async throws {
        let api = MatDoAPI(server: URL(string: "https://\(host)")!, token: "mdo_test", session: FakeServerProtocol.session())
        var teams = try await api.teams()
        var team = try XCTUnwrap(teams.first)
        _ = try await api.updateTeam(team.id, team.changes(name: team.name, description: "Küche und Bad", color: team.color))
        XCTAssertEqual(matdo.bodies["PATCH teams/7"], ["description": "Küche und Bad"])
        teams = try await api.teams()
        team = try XCTUnwrap(teams.first)
        XCTAssertEqual(team.name, "WG")
        XCTAssertEqual(team.changes(name: "WG", description: "", color: team.color), ["description": .null], "cleared")
        XCTAssertEqual(team.changes(name: "WG", description: "Küche und Bad", color: team.color), [:])
    }

    /// The page of an error says nothing to the person: neither its status nor the name iOS has for it.
    func testAnErrorOfTheServerIsSaidInASentence() async throws {
        let api = MatDoAPI(server: URL(string: "https://\(host)")!, token: "mdo_test", session: FakeServerProtocol.session())
        XCTAssertEqual(Limits.excess(text(1_001), Limits.teamDescription), 1)
        XCTAssertEqual(Limits.excess(text(1_000), Limits.teamDescription), 0)
        do {
            _ = try await api.updateTeam("7", ["description": .string(text(1_001))])
            XCTFail("MatDo has no room for it")
        } catch {
            XCTAssertEqual(ErrorText.of(error), String(localized: "The server has a problem right now. Please try again later."))
        }
    }

    // MARK: a sub-task is where its task is

    func testASubtaskStaysWithItsTaskWhateverTheTextSays() async throws {
        matdo.addProject("Haushalt")
        let remote = await remote()
        let local = local()
        local.addProject(name: "Haushalt", color: "#299438")
        local.addSection(local.addProject(name: "Arbeit", color: "#246fe0"), name: "Planung")
        for store in [local, remote] {
            let work = try XCTUnwrap(store.data.project(named: "Arbeit"))
            let section = try XCTUnwrap(work.sections.first)
            let parent = try XCTUnwrap(store.quickAdd("Umzug", defaults: QuickDefaults(projectId: work.id)))
            for (words, title) in [("Müll #Haushalt", "Müll"), ("Kisten #Arbeit /Planung", "Kisten")] {
                for off in [Set<TokenKind>(), [.priority]] {
                    let id = try XCTUnwrap(store.quickAdd(words, defaults: QuickDefaults(parentId: parent), off: off))
                    func check(_ when: String) {
                        let task = store.task(id)
                        XCTAssertEqual(task?.content, title, when)
                        XCTAssertEqual(task?.parentId, store.currentID(parent), "\(words) \(when)")
                        XCTAssertEqual(task?.projectId, work.id, "\(words) \(when)")
                        XCTAssertNil(task?.sectionId, "\(words) \(when)")
                    }

                    check("at once")
                    await store.sync()
                    check("after the sync")
                }
            }

            // the task above it is in a section
            store.update(parent, ["projectId": .string(work.id), "sectionId": .string(section.id)])
            let child = try XCTUnwrap(store.quickAdd("Kartons", defaults: QuickDefaults(projectId: work.id, parentId: parent)))
            XCTAssertEqual(store.task(child)?.sectionId, section.id)
            await store.sync()
            XCTAssertEqual(store.task(child)?.sectionId, section.id)
            XCTAssertNil(store.message)
        }
    }

    /// A place picked by hand makes it a task of its own, also one in the same project.
    func testAPlacePickedByHandMakesATaskOfItsOwn() {
        let page = QuickDefaults(projectId: "2", sectionId: "20", parentId: "7")
        XCTAssertEqual(QuickChoices().defaults(page), page)
        XCTAssertEqual(QuickChoices(projectId: "2", sectionId: "20").defaults(page), page)
        XCTAssertEqual(QuickChoices(projectId: "2", sectionId: "21").defaults(page), QuickDefaults(projectId: "2", sectionId: "21"))
        XCTAssertEqual(QuickChoices(projectId: "2").defaults(page), QuickDefaults(projectId: "2"))
        XCTAssertEqual(QuickChoices(projectId: "3").defaults(page), QuickDefaults(projectId: "3"))
    }

    // MARK: signing in

    func testTheSignInKnowsWhoseItIsOrFails() async throws {
        let api = MatDoAPI(server: URL(string: "https://\(host)")!, token: "mdo_test", session: FakeServerProtocol.session())
        matdo.answer("GET me", with: .answer(502, Data()))
        let me = try await api.account(pause: 0)
        XCTAssertEqual(me.id, "1")

        for _ in 0 ..< 3 { matdo.answer("GET me", with: .answer(502, Data())) }
        matdo.resetCalls()
        do {
            _ = try await api.account(pause: 0)
            XCTFail("nobody knows whose token it is")
        } catch {
            XCTAssertEqual((error as? MatAPIError)?.status, 502)
        }

        XCTAssertEqual(matdo.count("GET me"), 3)
        // what is not passing is not asked again
        matdo.answer("GET me", with: .error(403, "Gesperrt."))
        matdo.resetCalls()
        _ = try? await api.account(pause: 0)
        XCTAssertEqual(matdo.count("GET me"), 1)
    }

    func testACloudThatSwitchedMatDoOffSaysSoItself() {
        let off = "MatDo ist in dieser MatCloud ausgeschaltet. Bitte an die Administration wenden."
        XCTAssertEqual(problem(MatAPIError(status: 403, message: off, field: "app"))?.text, off)
        XCTAssertEqual(problem(MatAPIError(status: 400, message: "Unbekannte App.", field: "app"))?.text,
                       String(localized: "This MatCloud does not know MatDo yet. It needs an update."))
        XCTAssertEqual(problem(CloudSignInError.denied)?.text, String(localized: "The sign-in was refused in the browser."))
    }

    private func problem(_ error: Error, at address: String = "https://matcloud.info", isCloud: Bool = true) -> SignInView.Problem? {
        SignInView.problem(of: error, at: URL(string: address)!, isCloud: isCloud)
    }

    /// What stands under the address when connecting did not work: never a text of the system or of a status, and nothing when the person stopped it.
    func testAFailedSignInSaysWhatToDo() {
        XCTAssertNil(problem(CancellationError()))
        XCTAssertNil(problem(URLError(.cancelled)), "the request of the moment was cut off by going back")
        XCTAssertEqual(problem(MatProblem.otherService)?.text, String(localized: "There is no \("MatCloud") at this address, or the server needs an update."))
        XCTAssertEqual(problem(MatProblem.otherService, at: "https://do.example.com", isCloud: false)?.text,
                       String(localized: "There is no \("MatDo") at this address, or the server needs an update."))
        XCTAssertEqual(problem(DeviceSignInError.expired, at: "https://do.example.com", isCloud: false)?.text, String(localized: "The code expired. Please connect again."))
        XCTAssertEqual(problem(URLError(.cannotFindHost), at: "https://do.example.com", isCloud: false),
                       .init(text: String(localized: "The server cannot be reached. Check the address and the network.")))
        // a server of one's own without a certificate: offered, never done without asking
        XCTAssertEqual(problem(URLError(.secureConnectionFailed), at: "https://192.168.1.20:4820", isCloud: false)?.plain, URL(string: "http://192.168.1.20:4820"))
        XCTAssertNil(problem(URLError(.secureConnectionFailed), at: "https://do.example.com", isCloud: false)?.plain)
    }

    /// The question before a list goes from this iPhone says how many changes would go with it.
    func testDisconnectingSaysWhatWouldBeLost() async throws {
        let store = await remote()
        XCTAssertTrue(PartingText.server(waiting: store.pending).hasPrefix(String(localized: "The list stays on the server; this iPhone forgets it.")))
        matdo.offline = true
        store.quickAdd("Müll rausbringen")
        store.quickAdd("Milch kaufen")
        XCTAssertEqual(store.pending, 2)
        XCTAssertTrue(PartingText.server(waiting: store.pending).hasPrefix(String(localized: "\(2) changes have not reached the server and would be lost.")))
        XCTAssertEqual(PartingText.cloud(waiting: 0), String(localized: "In MatCloud the list stays."))
        XCTAssertTrue(PartingText.cloud(waiting: 1).hasPrefix(String(localized: "\(1) changes have not reached MatCloud and would be lost.")))
    }
}
