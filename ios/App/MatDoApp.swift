import MatKit
import SwiftUI
import UserNotifications

@main
struct MatDoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onAppear { model.ensureLoaded() }
                .onOpenURL { model.open($0) }
                .tint(MatTheme.doRedText)
                .preferredColorScheme(Self.appearance)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: model.becameActive()
            case .background: model.enteredBackground()
            default: break
            }
        }
    }

    /// Screenshots (DEBUG): `MATDO_APPEARANCE=dark` (or `light`) shows the app so, whatever the simulator is set to.
    private static var appearance: ColorScheme? {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MATDO_APPEARANCE"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

/// The answers to the notifications (Erledigt, Morgen, a tap) come through UIKit.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Reminders.registerCategories()
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // midnight, only the number on the icon: nothing to show
        notification.request.identifier.hasPrefix(ReminderPlan.badgePrefix) ? [.badge] : [.banner, .sound, .list]
    }

    /// iOS starts the app in the background for an answer and stops it again once this returns.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard let subject = ReminderSubject(identifier: request.identifier, userInfo: request.content.userInfo) else {
            return
        }

        await AppModel.shared.handleNotification(subject, action: response.actionIdentifier)
    }
}

/// The state of the app: the connections, a store per list, the list shown.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var connections: [Connection] = []
    private(set) var stores: [String: ListStore] = [:]
    private(set) var currentID: String?
    /// There were connections since the app started. An empty list at the start may only mean that iOS started the app before the iPhone was unlocked
    /// (`ensureLoaded`): no reason to clear the reminders or the widgets.
    private var hadConnections = false
    /// Where a widget, a control, Siri or a tap on a notification wants the app (MainView goes there and clears it).
    var route: Route?
    /// Goes up with every route: the sheets of a page close for it (`closedByRoute`).
    private(set) var routes = 0
    /// The day of every page (`\.today`), of "+" on Heute, the reminders and the widgets: it goes on at midnight and when the app comes back the next morning
    /// (`checkDay`).
    private(set) var day = LocalDate.today()
    /// The clock (the tests have their own).
    @ObservationIgnored var today: () -> LocalDate = { .today() }
    private var active = false

    enum Route: Equatable {
        case tab(String)
        case add
        case task(String)
        /// A project or a label, on the tab Projekte (a shortcut, the widget of a project).
        case project(String)
        case label(String)
    }

    init() {
        reload()
        WidgetSync.shared.observe()
        applyWidgetActions()
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureLoaded() }
        }
        // midnight, another time zone
        NotificationCenter.default.addObserver(forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkDay() }
        }
    }

    /// Is it another day than the one shown? Nothing in the lists changes with midnight, so nothing else would draw the pages again.
    func checkDay() {
        let now = today()
        guard now != day else { return }
        day = now
        Reminders.shared.scheduleSoon()
        WidgetSync.shared.updateSoon(always: true)
    }

    /// The lists are here and read. Only then a task that is missing is a task that is gone.
    var isLoaded: Bool {
        hadConnections && !stores.values.contains(where: \.isLocked)
    }

    /// Reads what could not be read at the start: iOS may start the app before the iPhone is unlocked for the first time, and neither the connections nor the
    /// lists can be opened then.
    func ensureLoaded() {
        guard !isLoaded else { return }
        if connections.isEmpty {
            AppGroup.defaults.synchronize()
            reload()
        }

        let unlocked = UIApplication.shared.isProtectedDataAvailable
        for store in stores.values where store.isLocked {
            store.openAgain(unlocked: unlocked)
        }

        applyWidgetActions()
    }

    /// The links of the widgets: `matdo://today|upcoming|inbox|add`, `matdo://task/<id>`, `matdo://project/<id>`, `matdo://label/<id>`, `?list=<id>`.
    func open(_ url: URL) {
        guard url.scheme == WidgetLink.scheme, let host = url.host() else { return }
        let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "list" }?.value
        // an id of the widgets' snapshot: the record may have another id now (`ListStore.currentID`)
        let store = list.flatMap { stores[$0] } ?? current
        let id = url.pathComponents.dropFirst().first.map { store?.currentID($0) ?? $0 }
        switch host {
        case "add": route(.add, list: list)
        case "task": if let id { route(.task(id), list: list) }
        case "today", "upcoming", "inbox": route(.tab(host), list: list)
        case "project": route(id.map { .project($0) } ?? .tab("projects"), list: list)
        case "label": route(id.map { .label($0) } ?? .tab("projects"), list: list)
        default: break
        }
    }

    func route(_ route: Route, list: String?) {
        // the link may come before the app is told that it is in front
        checkDay()
        if let list, stores[list] != nil, list != currentID {
            show(list)
        }

        self.route = route
        routes += 1
    }

    /// The check-offs made in a widget: through the stores (their rules, their sync), then the widgets again.
    func applyWidgetActions() {
        guard isLoaded else { return }
        let actions = WidgetFeed.take()
        if !actions.isEmpty {
            WidgetSync.apply(actions, stores: stores)
        }

        // the widgets show a task again whose check-off came too late
        WidgetSync.shared.updateSoon(always: !actions.isEmpty)
    }

    /// The check in a widget, run in the app: iOS starts it in the background for it. Returns once the lists are saved and the widgets and the reminders are right;
    /// the servers hear of it right after, so the widget does not wait for them.
    func checkedOffInWidget() async {
        ensureLoaded()
        applyWidgetActions()
        for store in stores.values { await store.flush() }
        await IntentLists.changed()
        finishInBackground("Widget")
    }

    var current: ListStore? {
        currentID.flatMap { stores[$0] }
    }

    /// The connections as they are kept. A store stays as long as its list is on this iPhone (`ListStore.take`): a second one for the same file would write
    /// over what the first one still brings.
    func reload() {
        let kept = Connections.all()
        if kept != connections {
            connections = kept
            MatDoShortcuts.updateAppShortcutParameters()
        }

        if !connections.isEmpty { hadConnections = true }
        for connection in connections {
            if let store = stores[connection.id] {
                store.take(connection)
            } else {
                let store = ListStore(connection: connection, folder: ListStore.folder(for: connection.kind))
                store.onChange = {
                    Reminders.shared.scheduleSoon()
                    WidgetSync.shared.updateSoon()
                }
                store.onAccount = { [weak self, id = connection.id] in self?.learned($0, of: id) }
                stores[connection.id] = store
            }
        }

        for id in stores.keys where !connections.contains(where: { $0.id == id }) {
            stores[id]?.stopLive()
            stores.removeValue(forKey: id)
        }

        let wanted = Connections.currentID.flatMap { id in connections.first { $0.id == id } } ?? connections.first
        if currentID != wanted?.id { currentID = wanted?.id }
        Reminders.shared.scheduleSoon()
        WidgetSync.shared.updateSoon()
    }

    func show(_ id: String) {
        guard stores[id] != nil else { return }
        current?.stopLive()
        currentID = id
        Connections.currentID = id
        WidgetSync.shared.updateSoon()
        if active {
            current?.startLive()
        }
    }

    /// What the person has to know of changes a server did not take: of the list shown – else of the first other one, with its name, for nobody looks at that list.
    var untold: (store: ListStore, text: String)? {
        if let current, let text = current.message {
            return (current, text)
        }

        for connection in connections {
            if let store = stores[connection.id], let text = store.message {
                return (store, connection.name + "\n" + text)
            }
        }

        return nil
    }

    // MARK: accounts

    /// What stops a sign-in: the browser was signed in with another account than the one meant.
    enum LinkError: Error, Equatable {
        /// That account has another list on this iPhone (its name), which goes on with the new token; the one meant stays as it was.
        case accountTaken(String)
        /// The list belongs to one account, the sign-in was with another. Nothing was changed: the person decides.
        case otherAccount(list: String, was: String, now: String)
    }

    /// The list of an account on this iPhone (an account has one: FORMAT.md) – one known by the id of the account before one that has only its name.
    func list(_ kind: Connection.Kind, of account: String, id: String?, at server: URL) -> Connection? {
        let lists = connections.filter { $0.kind == kind }.map(withAccount).filter { $0.isAccount(account, id: id, of: server) }
        return lists.first { id != nil && $0.accountID == id } ?? lists.first
    }

    /// The connection with all the app knows of its account: one of before the app kept the id has it in MatDo's answer, in the file of the list.
    private func withAccount(_ connection: Connection) -> Connection {
        guard let me = stores[connection.id]?.me else { return connection }
        var known = connection
        known.accountID = known.accountID ?? me.id
        if known.accountName?.isEmpty != false { known.accountName = me.name }
        return known
    }

    /// A MatDo allowed this device: a new list – or the one of that account again, with the new token.
    /// - Parameter listID: the list that was to be signed in again. With another account neither its tasks nor what waits in it may go on: nothing happens then
    ///   (`LinkError.otherAccount`), or the list that account has here takes the token (`.accountTaken`).
    @discardableResult
    func connectedMatDo(server: URL, token: String, accountName: String, accountID: String? = nil, listID: String? = nil) throws -> Connection {
        let existing = list(.matdo, of: accountName, id: accountID, at: server)
        if let wanted = connections.first(where: { $0.id == listID }).map(withAccount), wanted.serverURL.map({ MatServer.same($0, server) }) == true,
           existing?.id != wanted.id {
            guard let existing else {
                throw LinkError.otherAccount(list: wanted.name, was: wanted.accountName ?? "", now: accountName)
            }

            signedIn(existing, as: accountName, accountID, token: token, shows: false)
            throw LinkError.accountTaken(existing.name)
        }

        let connection = existing ?? Connection(id: Format.newID(), kind: .matdo, name: freeName(Connections.suggestedName(cloud: false, server: server), accountName),
                                                server: server.absoluteString, accountName: accountName)
        return signedIn(connection, as: accountName, accountID, token: token)
    }

    /// The list goes on with the new token – and the name the account has now – and is shown: what waits in it is sent now.
    @discardableResult
    private func signedIn(_ connection: Connection, as account: String, _ accountID: String?, token: String, shows: Bool = true) -> Connection {
        var connection = connection
        connection.accountName = account
        connection.accountID = accountID ?? connection.accountID
        Connections.setToken(token, for: connection.id)
        Connections.put(connection)
        stores[connection.id]?.stopLive()
        reload()
        if shows {
            show(connection.id)
        } else if active && currentID == connection.id {
            current?.startLive()
        }

        Task { await stores[connection.id]?.sync() }
        return connection
    }

    /// A server said whose list it is, one that was connected before the app kept that (`Connection.accountID`).
    private func learned(_ account: String, of listID: String) {
        guard var connection = Connections.stored().first(where: { $0.id == listID }), connection.accountID == nil else { return }
        connection.accountID = account
        Connections.put(connection)
        reload()
    }

    /// MatCloud allowed this device for a list on this iPhone: `listID` switches the sync on for that list (nil: a new list, synced from the start). The
    /// same list again (signing in again) only takes the new token. Another list of the same account: `LinkError.accountTaken` – nothing changes but that list's
    /// token. The records of the list go up, the account's cloud list comes down (merged per field), then the list is shown.
    /// - Parameter confirmed: a list that syncs with one account may go on with another: its tasks go there, those of that account come into it.
    @discardableResult
    func linkCloud(listID: String?, server: URL, token: String, accountName: String, accountID: String? = nil, confirmed: Bool = false) async throws -> Connection {
        if var existing = list(.local, of: accountName, id: accountID, at: server) {
            // signing in again (or "sign in with MatCloud" for an account this iPhone already syncs): the same list, the new token – with the
            // address it was given at (an older list moves to MatCloud's main address with it)
            existing.server = server.absoluteString
            let isMeant = listID == nil || existing.id == listID
            // what signed it out may have been that the data was deleted in the cloud: the whole cloud is read, and what is missing there goes up again
            stores[existing.id]?.readAgain()
            let renewed = signedIn(existing, as: accountName, accountID, token: token, shows: isMeant)
            // the cloud knows this iPhone once per account, so the token that list had ended with this sign-in: signing out again would leave it without one
            guard isMeant else { throw LinkError.accountTaken(existing.name) }
            return renewed
        }

        let wanted = connections.first { $0.id == listID && $0.isLocal }
        if let wanted, let old = wanted.serverURL, !confirmed {
            // two clouds may both have an "Anna"
            let isOneCloud = MatServer.same(old, server) || MatCloudAddress.same(old, server)
            func whose(_ name: String, at cloud: URL) -> String { isOneCloud ? name : "\(name), \(MatServer.display(cloud))" }
            throw LinkError.otherAccount(list: wanted.name, was: whose(wanted.accountName ?? "", at: old), now: whose(accountName, at: server))
        }

        func linked(_ connection: Connection) -> Connection {
            var connection = connection
            connection.server = server.absoluteString
            connection.accountName = accountName
            connection.accountID = accountID
            return connection
        }

        if let wanted {
            leaveCloud(wanted)
            // on disk before the connection says that the list syncs: should the app end in between, the next start still sends every record
            await stores[wanted.id]?.prepareCloudLink(for: linked(wanted))
        }

        let connection = linked(connections.first { $0.id == wanted?.id }
            ?? Connection.local(name: freeName(Connections.suggestedName(cloud: true, server: server), accountName)))
        stores[connection.id]?.link(connection)
        return signedIn(connection, as: accountName, accountID, token: token)
    }

    /// Signs this iPhone out of the cloud a list syncs with, before its token goes: it would stay among the devices of the account, with a key that is still good.
    /// The list does not wait for it, and without a network nothing comes of it.
    @discardableResult
    private func leaveCloud(_ connection: Connection) -> Task<Void, Never>? {
        guard connection.syncsWithCloud, let server = connection.serverURL, let token = Connections.token(for: connection.id) else { return nil }
        let client = MatCloudClient(server: server, token: token, userAgent: ListStore.userAgent, session: Connections.session(for: connection))
        let time = BackgroundTime("Sign out")
        return Task {
            try? await client.logout()
            time.end()
        }
    }

    /// Switches the sync with MatCloud off: the list stays on this iPhone as it is; the link and the token go (the device is signed out of the cloud).
    func unlinkCloud(_ connection: Connection) async {
        guard var changed = connections.first(where: { $0.id == connection.id }), changed.syncsWithCloud else { return }
        let leaving = leaveCloud(changed)
        changed.server = ""
        changed.accountName = nil
        changed.accountID = nil
        Connections.signOut(changed.id)
        Connections.put(changed)
        await stores[changed.id]?.unlink(changed)
        reload()
        await leaving?.value
    }

    /// A new list on this iPhone (no account): made with its inbox and shown.
    @discardableResult
    func startLocal(name: String) -> Connection {
        let connection = Connection.local(name: name)
        Connections.put(connection)
        reload()
        show(connection.id)
        return connection
    }

    /// A name for a new list on this iPhone: "My iPhone", then "My iPhone 2" …
    var suggestedLocalName: String { freeName(String(localized: "My iPhone")) }

    /// A name for a new list that no other has – two of the same name are one in the list switcher, in the settings of a widget and for Siri: with the account
    /// ("MatCloud (Anna)"), else with a number.
    private func freeName(_ name: String, _ account: String = "") -> String {
        func isTaken(_ name: String) -> Bool { connections.contains { $0.name == name } }
        guard isTaken(name) else { return name }
        let base = account.isEmpty ? name : "\(name) (\(account))"
        guard isTaken(base) else { return base }
        var number = 2
        while isTaken("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    func rename(_ connection: Connection, to name: String) {
        guard var changed = connections.first(where: { $0.id == connection.id }) else { return }
        changed.name = name
        Connections.put(changed)
        reload()
    }

    /// Takes a list off this iPhone.
    func remove(_ connection: Connection) {
        leaveCloud(connection)
        stores[connection.id]?.forget()
        Connections.remove(connection.id)
        reload()
        if active {
            current?.startLive()
        }
    }

    func becameActive() {
        active = true
        checkDay()
        ensureLoaded()
        stores.values.forEach { $0.saveAgain() }
        applyWidgetActions()
        current?.startLive()
        for store in stores.values where store !== current {
            Task { await store.sync() }
        }
    }

    func enteredBackground() {
        active = false
        for store in stores.values {
            store.stopLive()
        }

        SpotlightTasks.update()
        finishInBackground("Lists")
    }

    /// `finish`, and iOS leaves the app the time for it.
    private func finishInBackground(_ name: String) {
        let time = BackgroundTime(name)
        Task {
            await finish()
            time.end()
        }
    }

    /// Everything that is under way comes to its end: a change is sent and its answer kept, the files are written, the widgets and the reminders are right (these at
    /// once, too: a server that does not answer may take the whole time).
    func finish() async {
        await WidgetSync.shared.update()
        await Reminders.shared.plan()
        await withTaskGroup(of: Void.self) { group in
            for store in stores.values {
                group.addTask { await store.finish() }
            }
        }

        await WidgetSync.shared.update()
        await Reminders.shared.plan()
    }

    /// The answer to a reminder. Returns when it is saved and sent (as far as the network lets it) and the next reminder is planned: the app may not run any longer.
    func handleNotification(_ subject: ReminderSubject, action: String) async {
        ensureLoaded()
        guard let store = stores[subject.list] else { return }
        guard action == Reminders.doneAction || action == Reminders.tomorrowAction else {
            route(.task(store.currentID(subject.task)), list: subject.list)
            return
        }

        if action == Reminders.tomorrowAction {
            // a check-off made elsewhere is looked for when it is sent, a day is not: what the list knows has to be of now
            await IntentLists.settle(store)
        }

        // the notification may be old: a task that was checked off since is on its next day, and that one is neither done nor to be moved
        if let task = store.task(subject.task), !task.isCompleted, task.dueDate == subject.due {
            if action == Reminders.doneAction {
                store.complete(task.id)
            } else {
                store.setDue(task.id, store.today().adding(days: 1))
            }
        }

        await IntentLists.settle(store)
    }
}

/// The time iOS gives an app that leaves the front to end what it has begun (about half a minute).
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        #if DEBUG
        if let page = ProcessInfo.processInfo.environment["MATDO_WIDGET_GALLERY"].flatMap(Int.init), !model.connections.isEmpty {
            WidgetGallery(page: page)
        } else if ProcessInfo.processInfo.environment["MATDO_NARROW"] == "1" {
            // the screenshots of a narrow window on the iPad (Slide Over, a third of the screen): XCUITest cannot make one
            content.environment(\.horizontalSizeClass, .compact)
        } else {
            content
        }
        #else
        content
        #endif
    }

    private var content: some View {
        Group {
            if model.connections.isEmpty {
                WelcomeView()
            } else {
                MainView()
            }
        }
        .environment(\.today, model.day)
    }
}
