import MatKit
import SwiftUI

/// The first start: where the tasks live – on this iPhone (one tap, no account), in MatCloud or on a server of one's own.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var target: SignInTarget?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MatWelcomeHeader(logo: Image("Logo"), name: "MatDo", text: String(localized: "Your tasks – on this iPhone, in MatCloud or on your own server."))
                }
                .listRowBackground(Color.clear)

                Section {
                    Button {
                        model.startLocal(name: model.suggestedLocalName)
                    } label: {
                        Label("Start on this iPhone", systemImage: ThisDevice.symbol)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .listRowBackground(MatTheme.doRed)
                    .accessibilityIdentifier("startLocal")
                } footer: {
                    Text("No account: your tasks stay on this iPhone. You can connect MatCloud later.")
                }

                Section {
                    Button {
                        target = .cloud(listID: nil)
                    } label: {
                        Label("Connect MatCloud", systemImage: "cloud")
                    }
                    .accessibilityIdentifier("chooseCloud")
                } footer: {
                    Text("A list on this iPhone, synced with MatCloud: the same tasks as in MatDo on your computers.")
                }

                Section {
                    Button {
                        target = .matdo(listID: nil)
                    } label: {
                        Label("Connect server", systemImage: "server.rack")
                    }
                    .accessibilityIdentifier("chooseMatDo")
                } footer: {
                    Text("Your own server – with teams and shared projects.")
                }
            }
            .matReadableWidth()
            .sheet(item: $target) { target in
                SignInView(target: target, server: nil) { self.target = nil }
            }
        }
    }
}

/// What a sign-in is for: the sync of a list on this iPhone with MatCloud, or a MatDo server. `listID`: a list that is there already (its sync is switched on, or
/// it is signed in again); nil: a new one.
enum SignInTarget: Hashable, Identifiable {
    case cloud(listID: String?)
    case matdo(listID: String?)

    var id: String {
        switch self {
        case .cloud(let listID): return "cloud." + (listID ?? "new")
        case .matdo(let listID): return "matdo." + (listID ?? "new")
        }
    }

    var listID: String? {
        switch self {
        case .cloud(let listID), .matdo(let listID): return listID
        }
    }
}

/// Signing in, as in every app of the family (MatKit README › Connecting): the address, then the code the person confirms in the browser – signed in there as always,
/// also through MatIdentity. The app never sees a password. MatCloud: its sign-in for the app `do`; a MatDo server: `device/start` and `device/poll`.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    let target: SignInTarget
    let onDone: () -> Void

    /// What the person confirms in the browser, and where.
    private struct Waiting {
        let server: URL
        let code: String
        /// Nil: the server named no address a browser can open.
        let page: URL?
    }

    /// What the browser gave: the token of this device and whose it is.
    private struct Pass {
        let server: URL
        let token: String
        let account: String
        let accountID: String?
    }

    /// The browser was signed in with another account than the list's: the person decides, in the place of the code.
    private struct Question {
        let list: String
        let was: String
        let now: String
        let pass: Pass
    }

    /// Why it did not work, and the same server without encryption if that is worth offering.
    struct Problem: Equatable {
        var text: String
        var plain: URL?
    }

    @State private var address: String
    @State private var waiting: Waiting?
    @State private var showPage = false
    /// The app asks the server right now, and there is no code yet.
    @State private var busy = false
    @State private var problem: Problem?
    @State private var work: Task<Void, Never>?
    @State private var question: Question?

    /// - Parameter server: the address the list has (signing in again); nil: MatCloud's main one, or an empty field.
    init(target: SignInTarget, server: URL?, onDone: @escaping () -> Void) {
        self.target = target
        self.onDone = onDone
        var isCloud: Bool { if case .cloud = target { true } else { false } }
        var first = server ?? (isCloud ? MatCloudAddress.main : nil)
        #if DEBUG
        if server == nil, let demo = ProcessInfo.processInfo.environment["MATDO_SIGN_IN_AT"].flatMap(MatServer.normalize) { first = demo }
        #endif
        _address = State(initialValue: first.map(MatServer.display) ?? "")
    }

    private var isCloud: Bool {
        if case .cloud = target { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                if let question { choice(question) } else if let waiting { code(waiting) } else { field }

                if let problem {
                    Section {
                        Label(problem.text, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(MatTheme.errorText)
                            .accessibilityIdentifier("signInError")
                        if let plain = problem.plain {
                            Button("Connect without encryption") { connect(to: plain) }
                                .accessibilityIdentifier("connectPlain")
                        }
                    }
                }
            }
            .matReadableWidth()
            .navigationTitle(isCloud ? Text(verbatim: "MatCloud") : Text("Server"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        work?.cancel()
                        onDone()
                    }
                }
            }
        }
        // never pulled down by accident while the person is in the browser, or before the question is answered
        .interactiveDismissDisabled(waiting != nil || question != nil)
        .matSignInPage(isPresented: $showPage, url: waiting?.page, code: waiting?.code ?? "", title: String(localized: "Your code"), tint: MatTheme.doRedText)
        .onDisappear {
            work?.cancel()
            // closed without an answer
            drop(question)
        }
    }

    @ViewBuilder
    private var field: some View {
        Section {
            // another address: what was said about the one before does not count any more
            TextField(isCloud ? "matcloud.info" : "do.example.com", text: Binding(get: { address }, set: { new in
                if new != address { problem = nil }
                address = new
            }))
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(connect)
            .accessibilityIdentifier("server")
            if !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, MatServer.normalize(address) == nil {
                Label("That is not a valid address. Example: do.example.com", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MatTheme.errorText)
                    .accessibilityIdentifier("addressProblem")
            }
        } header: {
            Text(isCloud ? String(localized: "Address of MatCloud") : String(localized: "Address of the server"))
        }
        .listSectionSpacing(.compact)

        // a button with a shape of its own: as a grey row under the empty field it looked like a second field (TestFlight, 29.12.2026)
        Section {
            Button(action: connect) {
                Text("Connect")
                    .fontWeight(.semibold)
                    .opacity(busy ? 0 : 1)
                    .frame(maxWidth: .infinity)
                    .overlay { if busy { ProgressView() } }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(MatTheme.doRed)
            .disabled(busy || MatServer.normalize(address) == nil)
            .accessibilityIdentifier("connect")
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text("You sign in in the browser and allow this iPhone there. The app never sees your password.")
        }
    }

    private func code(_ waiting: Waiting) -> some View {
        Section {
            MatSignInWaiting(title: String(localized: "Your code"), code: waiting.code,
                             text: String(localized: "Sign in in the browser, check that it shows this code and allow the iPhone. The app goes on by itself."),
                             openTitle: String(localized: "Open the browser"), open: waiting.page == nil ? nil : { showPage = true },
                             changeTitle: String(localized: "Change address")) {
                work?.cancel()
                reset()
            }
        } header: {
            Text(address: MatServer.display(waiting.server))
                .textCase(nil)
        }
    }

    private func choice(_ question: Question) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(isCloud ? String(localized: "Connect “\(question.list)” with “\(question.now)”?")
                             : String(localized: "Add the tasks of “\(question.now)”?"))
                    .font(.headline)
                Text(isCloud ? String(localized: "The list belongs to “\(question.was)”. Its tasks go into the account “\(question.now)”, and the tasks there come into the list.")
                             : String(localized: "The list belongs to “\(question.was)” and stays as it is."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            Button {
                self.question = nil
                busy = true
                work = Task {
                    await finish(question.pass, confirmed: true)
                    busy = false
                }
            } label: {
                Text(isCloud ? String(localized: "Connect") : String(localized: "Add as a new list"))
            }
            .accessibilityIdentifier("otherAccount")

            Button("Cancel", role: .cancel) { drop(question) }
        } header: {
            Text(address: MatServer.display(question.pass.server))
                .textCase(nil)
        }
    }

    private func connect() {
        if let typed = MatServer.normalize(address) { connect(to: typed) }
    }

    private func connect(to typed: URL) {
        guard !busy else { return }
        reset()
        busy = true
        work?.cancel()
        work = Task {
            do {
                let pass = isCloud ? try await cloudPass(at: typed) : try await serverPass(at: typed)
                try Task.checkCancellation()
                await finish(pass)
            } catch {
                // stopped by the person: the page shows the address again already, or is gone
                guard !Task.isCancelled else { return }
                let server = waiting?.server ?? typed
                reset()
                problem = Self.problem(of: error, at: server, isCloud: isCloud)
            }
        }
    }

    /// The code of a server at the address as typed, else at its root, then the token once the person allowed this device. The servers keep one key per account and
    /// name of a device, so the name carries the mark of this one.
    private func serverPass(at typed: URL) async throws -> Pass {
        let name = String(localized: "MatDo on \(MatDevice.label(Connections.deviceName))")
        let (server, start) = try await MatServer.reach(typed) { try await DeviceSignIn.start(Self.client(at: $0), app: Connection.matdoClient, deviceName: name) }
        show(Waiting(server: server, code: start.userCode, page: start.page))
        let answer = try await DeviceSignIn.waitForToken(Self.client(at: server), start: start)
        // whose it is: the name can be changed, the id cannot
        let me = try await MatDoAPI(server: server, token: answer.token, session: Self.session(server)).account()
        return Pass(server: server, token: answer.token, account: answer.accountName ?? me.name ?? "", accountID: me.id)
    }

    /// The same with MatCloud, which puts the name of the app before the one of the device itself.
    private func cloudPass(at typed: URL) async throws -> Pass {
        let name = MatDevice.label(Connections.deviceName)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let (server, start) = try await MatServer.reach(typed) { try await Self.cloud(at: $0).startLink(app: Connection.cloudApp, deviceName: name, appVersion: version) }
        show(Waiting(server: server, code: start.code, page: start.page))
        let login = try await Self.cloud(at: server).waitForLink(start)
        return Pass(server: server, token: login.token, account: login.account.displayName.isEmpty ? login.account.userName : login.account.displayName,
                    accountID: login.account.userId.map(String.init))
    }

    private nonisolated static func client(at server: URL) -> MatClient {
        MatClient(baseURL: MatDoAPI.apiBase(server), token: nil, session: session(server))
    }

    private static func cloud(at server: URL, token: String? = nil) -> MatCloudClient {
        MatCloudClient(server: server, token: token, userAgent: ListStore.userAgent, session: session(server))
    }

    private nonisolated static func session(_ server: URL) -> URLSession {
        #if DEBUG
        if server.host() == DemoCloud.server.host() {
            return DemoCloud.shared.session
        }
        #endif
        return .shared
    }

    /// Why connecting to `server` failed, nil when there is nothing to say. A cloud that does not know MatDo is told by the status, too: one where MatDo is switched
    /// off names the same field and says itself whom to ask.
    nonisolated static func problem(of error: Error, at server: URL, isCloud: Bool) -> Problem? {
        if isCloud, let failure = error as? MatAPIError, failure.status == 400, failure.field == "app" {
            return Problem(text: String(localized: "This MatCloud does not know MatDo yet. It needs an update."))
        }

        guard let text = isCloud ? ErrorText.connecting(error, to: server, service: "MatCloud") : ErrorText.connecting(error, to: server) else { return nil }
        return Problem(text: text, plain: MatProblem(error) == .noEncryption ? MatServer.withoutEncryption(server) : nil)
    }

    private func show(_ new: Waiting) {
        address = MatServer.display(new.server)
        waiting = new
        busy = false
        if new.page == nil {
            problem = Problem(text: String(localized: "The server named no valid page for the sign-in. Its public address must start with https://."))
        }
        #if DEBUG
        if new.server.host() == DemoCloud.server.host(), ProcessInfo.processInfo.environment["MATDO_SIGN_IN_PAGE"] == nil { return }
        #endif
        showPage = new.page != nil
    }

    /// - Parameter confirmed: the person knows that it is another account than the list's.
    private func finish(_ pass: Pass, confirmed: Bool = false) async {
        showPage = false
        // before this sign-in: a list that had no account yet may be given one, one that had is only signed in again
        let isAgain = model.connections.contains { $0.id == target.listID && $0.serverURL != nil }
        do {
            switch target {
            case .matdo(let listID):
                // the other account gets a list of its own
                try model.connectedMatDo(server: pass.server, token: pass.token, accountName: pass.account, accountID: pass.accountID, listID: confirmed ? nil : listID)
            case .cloud(let listID):
                try await model.linkCloud(listID: listID, server: pass.server, token: pass.token, accountName: pass.account, accountID: pass.accountID, confirmed: confirmed)
            }

            onDone()
        } catch AppModel.LinkError.otherAccount(let list, let was, let now) {
            reset()
            question = Question(list: list, was: was, now: now, pass: pass)
        } catch AppModel.LinkError.accountTaken(let name) {
            reset()
            problem = Problem(text: isAgain ? String(localized: "This is the account of “\(name)”. Please sign in with the account of this list.")
                : String(localized: "“\(name)” already syncs with this account, and an account has one list in MatCloud. Disconnect MatCloud there first."))
        } catch {
            reset()
            problem = Self.problem(of: error, at: pass.server, isCloud: isCloud)
        }
    }

    /// This sign-in is not wanted after all: the cloud forgets it. MatDo has no call for that, there the device stays under Connected apps.
    private func drop(_ question: Question?) {
        self.question = nil
        guard isCloud, let pass = question?.pass else { return }
        Task { try? await Self.cloud(at: pass.server, token: pass.token).logout() }
    }

    /// Back to the address, with nothing said.
    private func reset() {
        showPage = false
        waiting = nil
        busy = false
        problem = nil
    }
}
