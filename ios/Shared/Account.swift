import Foundation
import MatKit
import UIKit
import os

/// What the app keeps in its app group (settings, the connections) and its keychain group (tokens).
enum AppGroup {
    static let identifier = "group.info.schmoldt.matdo"
    static let keychainService = "info.schmoldt.matdo"

    static var defaults: UserDefaults { UserDefaults(suiteName: identifier) ?? .standard }

    static var keychain: KeychainStore { KeychainStore(service: keychainService, accessGroup: identifier) }

    /// The app group's folder (shared with the widgets); nil when the build has no app group, then the app's own folders stand in.
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// Application Support in the app group (`Library/Application Support`), else the app's own.
    static var applicationSupport: URL {
        container.map { $0.appendingPathComponent("Library/Application Support", isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
}

/// A list of tasks: **on this iPhone** (`local`: the records of FORMAT.md on the device – no account needed) and, if the person switches it on, synced
/// with **MatCloud** (its general sync, app id `do`: the account's one cloud list, the same as MatDo's on the desktop – like a folder there that
/// MatCloud mirrors) – or a **MatDo** server (`matdo`: the server is the truth, the app keeps a copy and a queue).
/// The token of a sign-in is in the keychain, never in this record (nor in anything that syncs).
struct Connection: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// On this iPhone, optionally synced with MatCloud (`server` = the cloud, empty = not synced).
        case local
        /// A MatDo server.
        case matdo
    }

    let id: String
    var kind: Kind
    /// What the person calls it ("Mein iPhone", "Firma").
    var name: String
    /// The MatDo (`https://do.example.com`) – or the cloud a list on this iPhone syncs with (`https://matcloud.info`, for one signed in before 11.12.2026 still
    /// another address of the same cloud: `MatCloudAddress`); empty: not synced.
    var server: String
    /// Who allowed the device (the account's name as the server said it): to show. It can be changed, and two people can have the same.
    var accountName: String?
    /// The account for good, as its server numbers it (MatDo `me.id`, MatCloud `userId`). Nil: the connection is of an older version of the app and the server was not
    /// asked since (`AppModel.learned`), or it is an older cloud that does not say it.
    var accountID: String?
    /// Read from a connection of kind `matcloud` (before MatCloud became the sync of a list on this iPhone): its snapshot moves (`Connections`).
    private(set) var wasCloudList = false

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, server, accountName, accountID
    }

    init(id: String, kind: Kind, name: String, server: String, accountName: String?, accountID: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.server = server
        self.accountName = accountName
        self.accountID = accountID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = Connection.currentName(try c.decode(String.self, forKey: .name))
        server = try c.decodeIfPresent(String.self, forKey: .server) ?? ""
        accountName = try c.decodeIfPresent(String.self, forKey: .accountName)
        accountID = try c.decodeIfPresent(String.self, forKey: .accountID)
        let raw = try c.decode(String.self, forKey: .kind)
        if raw == "matcloud" {
            // a MatCloud list of 0.1: a list on this iPhone with the sync on (its token stays `token.<id>`)
            kind = .local
            wasCloudList = true
        } else if let known = Kind(rawValue: raw) {
            kind = known
        } else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "a kind this version does not know")
        }
    }

    /// The name a build before 12.12.2026 gave a cloud list by itself, in the cloud's name of today ("ThixCloud" was MatCloud's old name).
    private static func currentName(_ stored: String) -> String {
        let old = "ThixCloud"
        guard stored == old || stored.hasPrefix(old + " (") else { return stored }
        return "MatCloud" + stored.dropFirst(old.count)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(name, forKey: .name)
        try c.encode(server, forKey: .server)
        try c.encodeIfPresent(accountName, forKey: .accountName)
        try c.encodeIfPresent(accountID, forKey: .accountID)
    }

    static func == (a: Connection, b: Connection) -> Bool {
        a.id == b.id && a.kind == b.kind && a.name == b.name && a.server == b.server && a.accountName == b.accountName && a.accountID == b.accountID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var serverURL: URL? { server.isEmpty ? nil : URL(string: server) }

    var isLocal: Bool { kind == .local }
    /// A list on this iPhone that syncs with MatCloud.
    var syncsWithCloud: Bool { kind == .local && !server.isEmpty }
    /// Its cloud is MatCloud, under any of its addresses (else a cloud of one's own: its address is shown).
    var usesMatCloud: Bool { syncsWithCloud && serverURL.map(MatCloudAddress.isMatCloud) == true }

    /// The address a new sign-in of this list begins with; nil: MatCloud's main one, whichever of its addresses the list was signed in with before.
    var signInServer: URL? { usesMatCloud ? nil : serverURL }

    /// The symbol of the list (the list switcher, the settings).
    @MainActor
    var symbol: String {
        kind == .matdo ? "server.rack" : syncsWithCloud ? "cloud" : ThisDevice.symbol
    }

    /// Where it is: "On this iPhone", "MatCloud · Anna", the address of the MatDo.
    var detail: String {
        if kind == .local {
            guard syncsWithCloud else { return String(localized: "On this iPhone") }
            let cloud = usesMatCloud ? "MatCloud" : "MatCloud (\(serverURL.map(MatServer.display) ?? server))"
            guard let accountName, !accountName.isEmpty else { return cloud }
            return "\(cloud) · \(accountName)"
        }

        return serverURL.map(MatServer.display) ?? server
    }

    /// A new list on this iPhone (not synced).
    static func local(name: String) -> Connection {
        Connection(id: Format.newID(), kind: .local, name: name, server: "", accountName: nil)
    }

    /// The list belongs to that account of that server – MatCloud also under another of its addresses. By the id of the account when both sides have one; a list
    /// that was connected before the app kept it, or an older cloud, has only the name.
    func isAccount(_ name: String, id: String?, of server: URL) -> Bool {
        guard let own = serverURL, MatServer.same(own, server) || isLocal && MatCloudAddress.same(own, server) else { return false }
        if let accountID, let id {
            return accountID == id
        }

        return (accountName ?? "") == name
    }

    /// MatCloud's app id of the task family (MatDo on every device): the cloud data of the lists.
    static let cloudApp = "do"
    /// The client MatDo shows under *Verbundene Apps*.
    static let matdoClient = "matdo-ios"
}

/// The connections as they are kept. An entry this version cannot read – damaged, or of a kind that a newer version brought – does not take the others with
/// it, and it stays in the list as it is.
struct KeptConnections {
    var list: [Connection] = []
    private(set) var others: [JSONValue] = []

    init() {}

    /// nil: this is not a list of connections at all.
    init?(_ data: Data) {
        guard let entries = try? JSONDecoder().decode([JSONValue].self, from: data) else {
            return nil
        }

        for entry in entries {
            if let connection = try? JSONDecoder().decode(Connection.self, from: entry.encoded()) {
                list.append(connection)
            } else {
                others.append(entry)
            }
        }
    }

    var data: Data? {
        guard let known = try? JSONEncoder().encode(list), let entries = try? JSONDecoder().decode([JSONValue].self, from: known) else {
            return nil
        }

        return JSONValue.array(entries + others).encoded()
    }
}

/// The connections, in the app group's defaults; the tokens in the keychain (`token.<id>`).
enum Connections {
    private static let key = "connections"
    private static let currentKey = "connections.current"
    /// What could not be read as a list and had to make room for a new one: every time as it was.
    private static let asideKey = "connections.unreadable"

    static func all() -> [Connection] {
        #if DEBUG
        if let memory {
            return memory
        }

        return withTestConnections(stored())
        #else
        return stored()
        #endif
    }

    /// - Parameter defaults: where they are kept (the tests have a place of their own).
    static func stored(in defaults: UserDefaults = AppGroup.defaults) -> [Connection] {
        #if DEBUG
        if let memory { return memory }
        #endif
        guard let list = defaults.data(forKey: key).flatMap(KeptConnections.init)?.list else {
            return []
        }

        if list.contains(where: \.wasCloudList) {
            // 0.1 had MatCloud lists of their own: now lists on this iPhone with the sync on – their snapshot (records, revision, bases, changes
            // waiting) moves into the folder of the lists on this iPhone, so nothing is read twice
            for connection in list where connection.wasCloudList {
                ListStore.moveSnapshot(of: connection.id, from: ListStore.defaultFolder, to: ListStore.localFolder)
            }

            save(list, in: defaults)
        }

        return list
    }

    static func save(_ list: [Connection], in defaults: UserDefaults = AppGroup.defaults) {
        #if DEBUG
        if memory != nil {
            memory = list
            return
        }
        #endif
        var kept = KeptConnections()
        if let before = defaults.data(forKey: key) {
            if let readable = KeptConnections(before) {
                kept = readable
            } else {
                defaults.set((defaults.array(forKey: asideKey) as? [Data] ?? []) + [before], forKey: asideKey)
            }
        }

        kept.list = list
        if let data = kept.data {
            defaults.set(data, forKey: key)
        }
    }

    static func put(_ connection: Connection) {
        var list = stored()
        if let index = list.firstIndex(where: { $0.id == connection.id }) {
            list[index] = connection
        } else {
            list.append(connection)
        }

        save(list)
    }

    static func remove(_ id: String) {
        save(stored().filter { $0.id != id })
        signOut(id)
        if currentID == id {
            currentID = nil
        }
    }

    /// The list shown.
    static var currentID: String? {
        get { AppGroup.defaults.string(forKey: currentKey) }
        set { AppGroup.defaults.set(newValue, forKey: currentKey) }
    }

    private static func tokenKey(_ id: String) -> String { "token.\(id)" }

    static func setToken(_ token: String, for id: String) {
        #if DEBUG
        if memory != nil {
            testTokens[id] = token
            return
        }
        #endif
        AppGroup.keychain.write(token, account: tokenKey(id))
    }

    static func token(for id: String) -> String? {
        guard case .value(let token) = keptToken(for: id) else { return nil }
        return token
    }

    /// The token as the keychain has it: `nothing` = signed out; `unreadable` = the iPhone was not unlocked since it started, nobody knows yet.
    static func keptToken(for id: String) -> KeychainStore.Kept {
        #if DEBUG
        if let test = testTokens[id] { return .value(test) }
        if memory != nil { return .nothing }
        #endif
        return AppGroup.keychain.kept(tokenKey(id))
    }

    /// The token goes (the server said 401, or the list does): the connection stays, signed out, until the person signs in again.
    static func signOut(_ id: String) {
        AppGroup.keychain.delete(tokenKey(id))
        #if DEBUG
        testTokens[id] = nil
        #endif
    }

    /// A name for a new connection: the host of the server (`do.example.com`), "MatCloud" for the cloud.
    static func suggestedName(cloud: Bool, server: URL) -> String {
        if cloud && MatCloudAddress.isMatCloud(server) {
            return "MatCloud"
        }

        return server.host() ?? MatServer.display(server)
    }

    /// The session of a connection: the network – or, in DEBUG builds, the demo cloud in memory.
    static func session(for connection: Connection) -> URLSession {
        #if DEBUG
        if connection.id == demoID || connection.serverURL?.host() == DemoCloud.server.host() {
            return DemoCloud.shared.session
        }
        #endif
        return URLSession.shared
    }

    /// This device as the lists name it (`updatedBy`) and as it signs in (`MatDevice.label`): as the person called it, else "iPhone" or "iPad".
    @MainActor
    static var deviceName: String {
        guard let name = AppGroup.defaults.string(forKey: "device.name"), !name.isEmpty else { return UIDevice.current.model }
        return name
    }

    /// Without a name the device is called what it is.
    static func setDeviceName(_ name: String) {
        AppGroup.defaults.set(name.trimmingCharacters(in: .whitespaces), forKey: "device.name")
    }

    // MARK: - tests

    #if DEBUG
    static let testMatDoID = "test-matdo"
    static let testCloudID = "test-cloud"
    static let demoID = "demo-cloud"

    private static let testTokens = TestSecrets()
    private static let demoFresh = OSAllocatedUnfairLock(initialState: false)
    /// `MATDO_RESET=1`: the app starts as if nothing were connected and keeps what is added only in memory (the first start of the tour, every run).
    private static var memory: [Connection]? {
        get { inMemory.withLock { $0 } }
        set { inMemory.withLock { $0 = newValue } }
    }
    private static let inMemory = OSAllocatedUnfairLock<[Connection]?>(initialState: ProcessInfo.processInfo.environment["MATDO_RESET"] == "1" ? [] : nil)

    /// The unit tests of `AppModel`: the connections and their tokens only in memory; nil: as they are kept again.
    static func keepInMemory(_ list: [Connection]?) {
        memory = list
        testTokens.forgetAll()
    }

    /// Tests and screenshots start connected: `MATDO_SERVER` + `MATDO_TOKEN` (a test MatDo), `MATDO_CLOUD_SERVER` + `MATDO_CLOUD_TOKEN`
    /// (a test MatCloud), `MATDO_DEMO=1` a MatCloud list in memory with sample tasks (the cloud is the app's own `DemoCloud`). With `MATDO_KEEP=1`
    /// they are saved, so the app stays connected when started from the home screen. Tokens are never printed.
    private static func withTestConnections(_ stored: [Connection]) -> [Connection] {
        let environment = ProcessInfo.processInfo.environment
        let keep = environment["MATDO_KEEP"] == "1"
        var list = stored
        func add(_ connection: Connection, token: String) {
            list.removeAll { $0.id == connection.id }
            list.append(connection)
            testTokens[connection.id] = token
            if keep {
                setToken(token, for: connection.id)
                save(list)
            }
        }

        if environment["MATDO_DEMO"] == "1" {
            demoFresh.withLock { isFresh in
                guard !isFresh else { return }
                // the demo cloud is seeded anew (new ids) every start: the copy on this iPhone of an earlier start goes, else the tasks double and
                // what a test deleted or moved stays so for the next one
                isFresh = true
                try? FileManager.default.removeItem(at: ListStore.localFolder.appendingPathComponent(ListStore.fileName(demoID)))
                if !keep {
                    forgetViews()
                }
            }

            add(Connection(id: demoID, kind: .local, name: environment["MATDO_DEMO_NAME"] ?? "Privat", server: DemoCloud.server.absoluteString,
                           accountName: "Anna"), token: "demo")
        }

        if let text = environment["MATDO_SERVER"], let server = MatServer.normalize(text), let token = environment["MATDO_TOKEN"], !token.isEmpty {
            add(Connection(id: testMatDoID, kind: .matdo, name: environment["MATDO_NAME"] ?? "Firma", server: server.absoluteString,
                           accountName: "admin@example.com"), token: token)
        }

        if let text = environment["MATDO_CLOUD_SERVER"], let server = MatServer.normalize(text), let token = environment["MATDO_CLOUD_TOKEN"], !token.isEmpty {
            add(Connection(id: testCloudID, kind: .local, name: "MatCloud", server: server.absoluteString, accountName: nil), token: token)
        }

        if let shown = environment["MATDO_SHOW"], list.contains(where: { $0.id == shown }) {
            currentID = shown
        }

        return list
    }

    /// How the pages show their tasks ("Ansicht", the calendar, the search, the folded sidebar) is kept by the iPhone: a tour begins with what the app comes
    /// with, not with what the one before it left.
    private static func forgetViews() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where ["view.", "today.", "calendar.", "search.", "sidebar."].contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
    #endif
}

#if DEBUG
/// The secrets the tests hand over. Every thread that asks for the connections writes them (the views and the uploads at once): a bare dictionary ended the app.
final class TestSecrets: Sendable {
    private let secrets = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    subscript(account: String) -> String? {
        get { secrets.withLock { $0[account] } }
        set { secrets.withLock { $0[account] = newValue } }
    }

    func forgetAll() { secrets.withLock { $0 = [:] } }
}
#endif
