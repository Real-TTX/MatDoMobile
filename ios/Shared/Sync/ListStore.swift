import Foundation
import MatKit
import Observation

/// Where the sync of a list stands (the views say it in their language).
enum SyncState: Equatable, Sendable {
    case idle
    case ok
    /// No network: the changes wait on the device.
    case offline
    /// The server refused or failed (its message).
    case failed(String)
    /// The token is not accepted any more: the person signs in again.
    case signedOut
    /// The server has no API for apps (an older MatDo, a cloud without app `do`).
    case needsUpdate
}

/// What the quick add takes from the page it was opened on – defaults: what the text says wins.
struct QuickDefaults: Equatable, Sendable {
    var projectId: String?
    var sectionId: String?
    var parentId: String?
    var dueDate: LocalDate?
    /// The time on that day (a free time of the timeline): only while the text names no day of its own.
    var dueTime: LocalTime?
    var labelIds: [String] = []
}

/// The tasks of a list as the views need them, built once per change.
struct ListIndex: Sendable {
    /// Open tasks under their parent, in order.
    var children: [String: [DoTask]] = [:]
    /// Open top-level tasks of each project (and their sub-tasks under `children`).
    var byProject: [String: [DoTask]] = [:]
    var open: [DoTask] = []
    var projects: [DoProject] = []
    var labels: [DoLabel] = []
    var labelsByID: [String: DoLabel] = [:]
    var projectsByID: [String: DoProject] = [:]
    /// Archived projects (not in the lists; MatDo's archive).
    var archived: [DoProject] = []

    init() {}

    init(_ data: ListData) {
        open = ListIndex.inOrder(data.tasks.values.filter { !$0.isCompleted })
        for task in open {
            if let parent = task.parentId, data.tasks[parent].map({ !$0.isCompleted }) == true {
                children[parent, default: []].append(task)
            } else {
                byProject[task.projectId ?? "", default: []].append(task)
            }
        }

        projects = data.projects.values.filter { !$0.isArchived }.sorted { a, b in
            if a.isInbox != b.isInbox { return a.isInbox }
            if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        archived = data.projects.values.filter(\.isArchived).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        labels = data.labels.values.sorted { ($0.sortOrder, $0.name.lowercased()) < ($1.sortOrder, $1.name.lowercased()) }
        labelsByID = data.labels
        projectsByID = data.projects
    }

    /// The order within a list: the order of the project, then when it was made.
    static func order(_ a: DoTask, _ b: DoTask) -> Bool {
        OrderKey(a) < OrderKey(b)
    }

    /// The order of a list of days: date, time (none last), priority.
    static func byDue(_ a: DoTask, _ b: DoTask) -> Bool {
        DueKey(a) < DueKey(b)
    }

    /// Many tasks in the order of a list. What they are sorted by is read once per task and not at every comparison: a record keeps its moments and days as text.
    static func inOrder(_ tasks: [DoTask]) -> [DoTask] {
        tasks.map { (key: OrderKey($0), task: $0) }.sorted { $0.key < $1.key }.map(\.task)
    }

    /// Many tasks in the order of their days.
    static func inDueOrder(_ tasks: [DoTask]) -> [DoTask] {
        inDueOrder(tasks) { $0 }
    }

    static func inDueOrder<Item>(_ items: [Item], _ task: (Item) -> DoTask) -> [Item] {
        items.map { (key: DueKey(task($0)), item: $0) }.sorted { $0.key < $1.key }.map(\.item)
    }

    private struct OrderKey: Comparable {
        let place: Double
        let made: Date
        let id: String

        init(_ task: DoTask) {
            place = task.sortOrder
            made = task.createdAt ?? .distantPast
            id = task.id
        }

        static func < (a: OrderKey, b: OrderKey) -> Bool {
            (a.place, a.made, a.id) < (b.place, b.made, b.id)
        }
    }

    private struct DueKey: Comparable {
        let day: Int
        let minutes: Int
        let priority: Int
        let order: OrderKey

        init(_ task: DoTask) {
            day = task.dueDate?.dayNumber ?? .max
            minutes = task.time?.minutes ?? .max
            priority = task.priority
            order = OrderKey(task)
        }

        static func < (a: DueKey, b: DueKey) -> Bool {
            (a.day, a.minutes, a.priority, a.order) < (b.day, b.minutes, b.priority, b.order)
        }
    }
}

/// One list of tasks – a MatCloud list, a MatDo or a list on this iPhone – kept on the device and in sync: every change is made here at once (it works
/// offline) and goes to the server by the sync. **MatDo**: the change feed (`changes?since=`, a full one replaces everything), the offline queue of calls
/// replayed in order (its rules: `MatDoQueue.swift`), `events` while the app is in front. **MatCloud**: the items of app `do` (changes, the long poll while
/// in front, push); a push that lost is merged per field against its base and pushed again; check-offs follow MatDo's rules (`ListData`). A 401 signs the
/// list out with a message. **MatCloud with MatDo's module** (MatDesign `docs/PRODUCT-MODULES.md` section 4): as soon as `GET <cloud>/api/v1/do/me` answers, the
/// list is moved once (`ModuleMove`) and is a MatDo list on MatCloud from then on (`cloudModule`: MatDo's calls at `/api/v1/do` with the cloud's token); 404 =
/// an older MatCloud, the general sync stays. **This iPhone** (`local`): a MatCloud list without the sync – the same records, changed by the same code (`keepsRecords`),
/// nothing to push. A list has ONE store as long as it is on this iPhone: two of them would write the same file.
@MainActor
@Observable
final class ListStore {
    /// Changes in place (`take`): a new name, signed in again, the sync with MatCloud switched on or off.
    private(set) var connection: Connection
    private(set) var data = ListData()
    private(set) var index = ListIndex()
    private(set) var state: SyncState = .idle
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    /// The first sync runs: there is nothing to show yet.
    private(set) var isLoading = false
    /// Changes not on the server yet.
    private(set) var pending = 0
    private(set) var me: MatDoMe?
    /// A MatCloud list whose cloud has MatDo's module: it speaks MatDo's API there (`ListSnapshot.cloudModule`).
    private(set) var cloudModule = false
    /// What a server did not take of a change, until the person was told of it (`toldOfMessage`).
    private(set) var message: String?
    /// The files that are not at MatDo yet.
    private(set) var waitingFiles: [WaitingFile] = []
    /// The one that is being sent.
    private(set) var sendingFile: String?
    /// Counts what was attached to and removed from the tasks of a list on this iPhone: that is not in its records.
    private(set) var fileChanges = 0
    /// The file of the list could not be written: what was changed since is only in memory (tried again with the next change, in front and every minute).
    private(set) var saveProblem: SaveProblem?
    /// The file of the list could not be read: it lies beside the new one, and the person has not been told yet (`toldOfPutAside`).
    private(set) var isPutAside = false

    /// The day and the moment (tests set them).
    @ObservationIgnored var today: () -> LocalDate = { LocalDate.today() }
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored let session: URLSession
    @ObservationIgnored private var snapshot = ListSnapshot()
    @ObservationIgnored private let file: URL?
    /// Where the attachments are.
    @ObservationIgnored let files: AttachmentFiles
    @ObservationIgnored private var filesTask: Task<Void, Never>?
    /// The syncs since the start, and the last one that went through: whether a file of a lost answer is at MatDo only says a feed asked for after the try.
    @ObservationIgnored private var syncsBegun = 0
    @ObservationIgnored private var lastGoodSync = 0
    /// The syncs that had begun when the last try of a file ended.
    @ObservationIgnored private var tries: [String: Int] = [:]
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    /// `me` was read since the start.
    @ObservationIgnored private var meRead = false
    /// When the cloud of a MatCloud list was last asked whether it has MatDo's module (`GET /api/v1/do/me`): once per start, then every
    /// `moduleInterval` while it answers 404, and at once when the general sync refuses a push (403: the cloud switched meanwhile).
    @ObservationIgnored private var moduleAsked: Date?
    /// How long a 404 of `/api/v1/do/me` holds (tests set it).
    @ObservationIgnored var moduleInterval: TimeInterval = 600
    /// The writer of the file while it runs; `flush` waits for it.
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var writeLater: Task<Void, Never>?
    /// The list changed since the writer took it.
    @ObservationIgnored private var isUnsaved = false
    /// The list as its file has it.
    @ObservationIgnored private var written: ListSnapshot?
    /// The file is there, but could not be opened (the iPhone was not unlocked since it started): nothing is written over it, `openAgain` reads it.
    @ObservationIgnored private(set) var isLocked = false
    /// The list was removed: nothing is written any more.
    @ObservationIgnored private var isForgotten = false
    @ObservationIgnored private var hasDroppedCopies = false
    /// What became of the files sent since the start: a row or a question on the screen may still name the one that waited.
    @ObservationIgnored private var sentFiles: [String: DoAttachment] = [:]
    /// The last check-off made here: the second tap of a double tap is not one more (`complete`).
    @ObservationIgnored private var lastCheck: (id: String, day: LocalDate, at: Date)?
    /// Called after every change of the data (the widgets, the notifications, the badge).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Called with the id of the account when the server said it and the connection does not know it yet (`AppModel.learned`).
    @ObservationIgnored var onAccount: ((String) -> Void)?
    /// The cloud was asked for the account since the start.
    @ObservationIgnored private var hasAskedForAccount = false
    /// The token of the sign-in, as the keychain has it. `unreadable` (the iPhone was not unlocked since it started) does not mean that the list is signed out.
    @ObservationIgnored private let keptToken: () -> KeychainStore.Kept

    /// A list on this iPhone that syncs with MatCloud.
    var isCloud: Bool { connection.syncsWithCloud }
    /// The list speaks MatDo's API: a MatDo server, or a MatCloud list whose cloud has MatDo's module (teams, comments, MatDo's quick add …).
    var isMatDo: Bool { connection.kind == .matdo || (isCloud && cloudModule) }
    /// A list on this iPhone (synced with MatCloud or not).
    var isLocal: Bool { connection.kind == .local }
    /// On this iPhone only: nothing to sync.
    var isUnsynced: Bool { isLocal && !isCloud }
    /// The records themselves are what changes (a list on this iPhone: FORMAT.md); a MatDo list – also one on MatCloud's module – sends calls instead.
    var keepsRecords: Bool { isLocal && !cloudModule }
    private var token: String? {
        guard case .value(let token) = keptToken() else { return nil }
        return token
    }

    var device: String { Connections.deviceName }
    var person: String { me?.name ?? connection.accountName ?? device }

    static let userAgent = "MatDo/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (ios)"

    /// - Parameters:
    ///   - folder: where the snapshot is kept (nil: only in memory, the tests).
    ///   - token, kept: in place of the keychain (the tests).
    init(connection: Connection, session: URLSession? = nil, folder: URL? = ListStore.defaultFolder, token: (() -> String?)? = nil,
         kept: (() -> KeychainStore.Kept)? = nil) {
        self.connection = connection
        self.session = session ?? Connections.session(for: connection)
        if let kept {
            keptToken = kept
        } else if let token {
            keptToken = { token().map(KeychainStore.Kept.value) ?? .nothing }
        } else {
            let id = connection.id
            keptToken = { Connections.keptToken(for: id) }
        }

        file = folder?.appendingPathComponent(Self.fileName(connection.id))
        files = AttachmentFiles(list: connection.id, lists: folder)
        open()
    }

    nonisolated static func fileName(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }) + ".json"
    }

    /// Moves the snapshot of a list into another folder (a MatCloud list of 0.1 became a list on this iPhone); one already there stays.
    nonisolated static func moveSnapshot(of id: String, from: URL, to: URL) {
        let source = from.appendingPathComponent(fileName(id))
        let target = to.appendingPathComponent(fileName(id))
        guard source != target, FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: target.path) else { return }
        try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: source, to: target)
    }

    /// Where the snapshots of the MatDo lists are kept (the app's Application Support).
    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Lists")
    }

    /// Where the lists on this iPhone are kept: Application Support in the app group (their one copy; shared with the widgets).
    nonisolated static var localFolder: URL {
        AppGroup.applicationSupport.appendingPathComponent("Lists", isDirectory: true)
    }

    nonisolated static func folder(for kind: Connection.Kind) -> URL {
        kind == .local ? localFolder : defaultFolder
    }

    /// The file of the list (nil: only in memory).
    var fileURL: URL? { file }

    // MARK: - the file

    /// Reads the file of the list. Only a file that is not there means a new list. One that cannot be read – damaged, or of a newer version of the app – is
    /// put aside and never written over, the list starts anew and says so. One that iOS does not hand out yet stays as it is.
    /// - Parameter unlocked: the iPhone is in use – what cannot be opened now never will be.
    private func open(unlocked: Bool = false) {
        isLocked = false
        if let file {
            switch ListSnapshot.read(file) {
            case .missing:
                break
            case .loaded(let stored):
                snapshot = stored
                written = stored
                // MatDo may have been repaired since: what it stumbled over has another try
                snapshot.tryStuckAgain()
                if snapshot.queue.isEmpty { snapshot.entryIDs = [:] }
            case .locked where !unlocked:
                isLocked = true
                return
            case .locked, .unreadable:
                let aside = ListSnapshot.asideName(of: file, at: now())
                do {
                    try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(aside))
                } catch {
                    // not even that: nothing is written before it works
                    isLocked = true
                    saveProblem = SaveProblem(error)
                    return
                }

                snapshot.putAside = aside
                save()
            }
        }

        if isUnsynced && (snapshot.data.projects[DoProject.inboxID] == nil || snapshot.data.settings == nil) {
            // a new list on this iPhone: its inbox `inbox` and MatDo's keywords at once (with the sync on they wait for the cloud: it may have them)
            ensureBasics()
            save()
        }

        publish()
    }

    /// Reads a file that could not be opened at the start.
    func openAgain(unlocked: Bool) {
        guard isLocked, !isForgotten else { return }
        saveProblem = nil
        open(unlocked: unlocked)
    }

    /// The person was told that the file of the list was put aside.
    func toldOfPutAside() {
        snapshot.putAside = nil
        save()
        publish()
    }

    /// The person was told what a server did not take.
    func toldOfMessage() {
        guard snapshot.untold != nil else { return }
        snapshot.untold = nil
        save()
        publish()
    }

    /// Forgets what is kept of the list (the connection was removed; a list on this iPhone is deleted with it).
    func forget() {
        stopLive()
        syncTask?.cancel()
        writeLater?.cancel()
        filesTask?.cancel()
        isForgotten = true
        let previous = writing
        writing = Task { [file, files] in
            await previous?.value
            if let file { await SnapshotWriter.shared.remove(file) }
            await Task.detached { files.removeAll() }.value
        }
    }

    /// Keeps the list as it is now on this iPhone.
    private func save() {
        guard file != nil, !isForgotten, !isLocked else { return }
        isUnsaved = true
        write()
    }

    /// One writer at a time, and each time it takes the list as it is then: ten changes in a row do not write ten files, and an older state never comes last.
    private func write() {
        guard let file, isUnsaved, writing == nil, !isForgotten else { return }
        writing = Task {
            while isUnsaved && !isForgotten {
                isUnsaved = false
                let copy = snapshot
                do {
                    try await SnapshotWriter.shared.write(copy, to: file)
                    written = copy
                    if saveProblem != nil { saveProblem = nil }
                } catch {
                    isUnsaved = true
                    let problem = SaveProblem(error)
                    if saveProblem != problem { saveProblem = problem }
                    writeAgainLater()
                    break
                }
            }

            if !isForgotten { writing = nil }
        }
    }

    private func writeAgainLater() {
        guard writeLater == nil else { return }
        writeLater = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            self?.writeLater = nil
            self?.write()
        }
    }

    /// Tries again to write what could not be written (the app came to the front, "Try again").
    func saveAgain() {
        if isLocked {
            openAgain(unlocked: true)
        } else {
            write()
        }
    }

    /// Waits until what was changed is on disk, or could not be written (`saveProblem`).
    func flush() async {
        write()
        await writing?.value
    }

    /// Shows the list as it is. Only what differs is set: a sync that brought nothing makes no view, no widget and no reminder work.
    private func publish() {
        let changed = data != snapshot.data
        if changed {
            data = snapshot.data
            index = ListIndex(snapshot.data)
        }

        // before what depends on it
        if cloudModule != snapshot.cloudModule { cloudModule = snapshot.cloudModule }
        let waiting = isMatDo ? snapshot.queue.count + snapshot.stuck.count + snapshot.files.count : isCloud ? snapshot.dirty.count : 0
        if pending != waiting { pending = waiting }
        if waitingFiles != snapshot.files { waitingFiles = snapshot.files }
        if lastSync != snapshot.lastSync { lastSync = snapshot.lastSync }
        if me != snapshot.me { me = snapshot.me }
        if isPutAside != (snapshot.putAside != nil) { isPutAside = snapshot.putAside != nil }
        if message != snapshot.untold { message = snapshot.untold }
        if changed { onChange?() }
    }

    private func show(_ new: SyncState) {
        if state != new { state = new }
    }

    /// What the person has to know of a change that a server did not take as it was made; several at once stand one below the other. It is on disk with the list
    /// the change is gone from: a change may be sent while nobody looks at the app, and iOS may end it before anybody does.
    private func tell(_ text: String?) {
        guard let text, snapshot.untold?.components(separatedBy: "\n").contains(text) != true else { return }
        snapshot.untold = snapshot.untold.map { $0 + "\n" + text } ?? text
    }

    /// Saved and shown after a change of this device, then sent.
    private func changed() {
        save()
        publish()
        Task { await sync() }
    }

    // MARK: - the connection

    /// The connection changed: the list goes on with it, whatever runs meanwhile.
    func take(_ new: Connection) {
        guard new.id == connection.id, new != connection else { return }
        connection = new
        publish()
    }

    /// The sync with MatCloud is switched on (`prepareCloudLink` has written the marks): from now on changes are marked by themselves; what was changed
    /// since the marks were made is marked with the rest.
    func link(_ new: Connection) {
        // what a sync of before still brings belongs to the account of before
        syncTask?.cancel()
        hasAskedForAccount = false
        markForCloud(for: new)
        snapshot.basesOf = nil
        take(new)
        save()
        publish()
    }

    /// The sync with MatCloud is switched off: the list stays on this iPhone as it is, what the cloud sync kept goes. A sync still under way is over first –
    /// it would bring its state back.
    func unlink(_ new: Connection) async {
        stopLive()
        while let running = syncTask {
            running.cancel()
            await running.value
        }

        guard !isForgotten else { return }
        let old = connection
        take(new)
        show(.ok)
        await dropCloudState(of: old)
    }

    // MARK: - sync

    /// Brings the list up to date both ways. A second call while one runs waits for it and runs once more.
    func sync() async {
        while let running = syncTask {
            syncAgain = true
            await running.value
            // it was stopped (the connection changed): what this call is for did not happen
            if !running.isCancelled { return }
        }

        // the running sync lets go of syncTask in the same step that ends its loop: a call that comes after that step starts a new sync, one that came
        // before it set syncAgain in time (when the caller that started it cleared syncTask after its await, a call in between waited for a sync that
        // had already ended and missed the change it asked for – testAMatDoListThroughItsQueue once on CI)
        let task = Task {
            await self.runSyncs()
            self.syncTask = nil
        }
        syncTask = task
        await task.value
    }

    private func runSyncs() async {
        repeat {
            syncAgain = false
            await syncOnce()
        } while syncAgain && state != .signedOut && !Task.isCancelled
    }

    private func syncOnce() async {
        if isUnsynced {
            // nothing to sync: the list is only here
            show(.ok)
            return
        }

        guard !isLocked, !isForgotten else {
            return
        }

        let kept = keptToken()
        if kept == .unreadable {
            return
        }

        guard case .value(let token) = kept, let server = connection.serverURL else {
            show(.signedOut)
            return
        }

        syncsBegun += 1
        let number = syncsBegun
        isSyncing = true
        if snapshot.lastSync == nil { isLoading = true }
        do {
            if isCloud && !snapshot.cloudModule {
                try await syncCloudOrMove(server: server, token: token)
            } else {
                try await syncMatDo(matDoAPI(server: server, token: token))
            }

            snapshot.lastSync = now()
            lastGoodSync = number
            show(.ok)
        } catch {
            handle(error, token: token)
        }

        isSyncing = false
        if isLoading { isLoading = false }
        if snapshot.matters(besides: written ?? ListSnapshot()) {
            save()
        }

        publish()
        if isMatDo, state == .ok { sendFiles() }
    }

    /// The app leaves the front: a sync under way comes to its end (its answers say what the server did), changes still waiting get a try, and the file learns how
    /// far the server was read.
    func finish() async {
        if let syncTask {
            await syncTask.value
        } else if pending > 0 && state != .signedOut {
            await sync()
        }

        while let running = filesTask { await running.value }
        if snapshot != written {
            save()
        }

        await flush()
    }

    /// - Parameter token: the one the call was made with.
    private func handle(_ error: Error, token: String) {
        if error.isMatCancelled {
            return
        }

        let answer = error as? MatAPIError
        if answer?.needsSignIn == true {
            guard self.token == token else {
                // signed in again meanwhile: the old token does not matter any more
                syncAgain = true
                return
            }

            show(.signedOut)
            Connections.signOut(connection.id)
            stopLive()
        } else if let answer, answer.status >= 500, answer.hasOwnMessage {
            // the server says itself what is wrong (507: the cloud account is full)
            show(.failed(answer.message))
        } else if answer?.status == 404 {
            show(.needsUpdate)
        } else if answer.map({ $0.status == 0 || $0.isPassing }) ?? (MatProblem(error) == .unreachable) {
            show(.offline)
        } else {
            show(ErrorText.of(error).map(SyncState.failed) ?? .offline)
        }
    }

    // MARK: MatDo

    /// MatDo's API of this list: the server's `/api/apps/v1`, or MatDo's module of the cloud (`/api/v1/do`, the protocol header).
    private func matDoAPI(server: URL, token: String) -> MatDoAPI {
        isCloud ? MatDoAPI.cloud(server: server, token: token, userAgent: Self.userAgent, session: session) : MatDoAPI(server: server, token: token, session: session)
    }

    private func syncMatDo(_ api: MatDoAPI) async throws {
        if snapshot.me == nil && !snapshot.queue.isEmpty {
            // whose comments these are, in which time zone MatDo reads a text
            try await readMe(api)
        }

        try await replayQueue(api)
        if snapshot.me == nil || snapshot.cursor == nil || !meRead {
            // once per start too: an updated MatDo brings new features (teams, the rotation)
            try await readMe(api)
        }

        let changes = try await api.changes(since: snapshot.cursor)
        // a change made meanwhile is applied first: what the feed says of it is older than what MatDo answers to the change
        guard snapshot.queue.isEmpty else {
            syncAgain = true
            return
        }

        apply(changes)
    }

    private func readMe(_ api: MatDoAPI) async throws {
        snapshot.me = try await api.me()
        meRead = true
        if connection.accountID == nil, let id = snapshot.me?.id {
            onAccount?(id)
        }
    }

    /// Sends the queue in order; when this returns it is empty. No network or a server in trouble stops it (sent again later), and so does a refusal that is not
    /// MatDo's own: a proxy that blocks, a route that is gone while the server is updated. Only what MatDo itself refuses is changed or given up.
    private func replayQueue(_ api: MatDoAPI) async throws {
        var look: MatDoLook?
        // after a sync without network a call that must not come twice waits for a sign of MatDo: a look that fails leaves the queue as it is
        var isReached = state != .offline
        while let op = snapshot.queue.first {
            if snapshot.isMoot(op) {
                snapshot.drop(op)
                continue
            }

            if snapshot.deleteWithItsPlace(op) || sendAsRead(op) {
                continue
            }

            guard let call = snapshot.resolve(op) else {
                snapshot.drop(op)
                continue
            }

            if op.deed != nil && !isReached || mayBeDone(op) {
                if look == nil {
                    look = MatDoLook(try await api.changes(since: snapshot.cursor))
                    isReached = true
                    // from the start: the list may have changed meanwhile
                    continue
                }

                if let record = look.flatMap({ snapshot.done(op, in: $0) }) {
                    snapshot.settle(op, record, seen: true)
                    save()
                    publish()
                    continue
                }

                if op.deed == .reopen, let taken = op.taken, let task = op.subject.flatMap({ snapshot.known($0) }).flatMap({ look?.tasks[$0] }),
                   task.completions.first?.id != snapshot.known(taken) {
                    // MatDo takes back the newest check-off, and that is not the one meant any more: somebody has checked the task off since, and theirs stays
                    snapshot.drop(op)
                    snapshot.cursor = nil
                    save()
                    publish()
                    continue
                }

                if op.deed == .comment, let local = op.localID, snapshot.queue.contains(where: { $0.method == "DELETE" && $0.path.hasSuffix("/\(local)") }) {
                    // written and deleted again, and MatDo never had it
                    snapshot.drop(op)
                    continue
                }
            }

            let isFirstTry = op.deed != nil && op.attempts == 0
            if isFirstTry {
                // on disk before it is sent: should the app end before the answer is here, the next start knows that MatDo may have it
                snapshot.queue[0].attempts = 1
                save()
                await flush()
            }

            do {
                let answer = try await api.call(call.method, call.path, body: call.body)
                guard op.kind == .none || answer?["id"]?.text != nil else {
                    // MatDo answers a change with the record: a success without it is somebody else's in front of MatDo, who may not have got the call
                    throw MatAPIError(status: 0, message: "Empty answer.")
                }

                isReached = true
                look?.take(answer, op.kind)
                snapshot.settle(op, answer)
            } catch let error as MatAPIError where error.isRefusal {
                if look == nil, error.field == "name" || error.field == "labels" {
                    look = MatDoLook(try await api.changes(since: snapshot.cursor))
                }

                tell(snapshot.refuse(op, error, look: look))
            } catch {
                if isFirstTry, error.neverArrived, let index = snapshot.queue.firstIndex(where: { $0.id == op.id }) {
                    snapshot.queue[index].attempts = 0
                }

                guard await setAside(op, error, api) else { throw error }
            }

            save()
            publish()
        }
    }

    /// Whether MatDo may have done this already: an earlier try arrived and its answer was lost – or somebody else did it, and this iPhone does not know yet. A
    /// repeating task is on its next day then, and MatDo would check that one off, too; however short a check-off waited here, the list it was made in may be
    /// hours old (a reminder, a widget). The same with one taken back: MatDo takes back the newest. And with a check-off that was taken back before it was sent:
    /// MatDo passes over a task that is done already, and what is taken back next would be somebody else's.
    private func mayBeDone(_ op: PendingOp) -> Bool {
        guard let deed = op.deed else { return false }
        if op.attempts > 0 || deed == .reopen { return true }
        guard deed == .complete else { return false }
        if snapshot.queue.contains(where: { $0.deed == .reopen && $0.taken != nil && $0.taken == op.localID }) { return true }
        let task = op.subject.flatMap { snapshot.data.tasks[currentID($0)] }
        return task?.isRepeating != false || op.madeAt.map { now().timeIntervalSince($0) > 60 } ?? false
    }

    /// MatDo stumbled over a call (500) and is in order otherwise. A few times that is its trouble; then it is the call's, and it must not stop everything behind
    /// it: it waits aside, and the person hears of it once (`StuckCalls.swift`). True when the queue goes on without it.
    private func setAside(_ op: PendingOp, _ error: Error, _ api: MatDoAPI) async -> Bool {
        guard (error as? MatAPIError)?.status == 500, (try? await api.changes(since: snapshot.cursor)) != nil,
              let index = snapshot.queue.firstIndex(where: { $0.id == op.id }) else {
            return false
        }

        let failures = (snapshot.queue[index].failures ?? 0) + 1
        snapshot.queue[index].failures = failures
        guard failures >= PendingOp.maxFailures else {
            save()
            return false
        }

        let title = snapshot.title(of: op)
        snapshot.setAside(op)
        if failures == PendingOp.maxFailures, snapshot.stuck.contains(where: { $0.id == op.id }) {
            tell(title.isEmpty ? String(localized: "A change could not be saved and stays only on this iPhone for now.")
                               : String(localized: "“\(title)” could not be saved and stays only on this iPhone for now."))
        }

        return true
    }

    /// MatDo reads the text of a quick add with the day and the time it gets it. When that gives another date than the text had here – it is sent on a later day,
    /// or the account is in another time zone –, MatDo gets the task as this iPhone read it (`POST tasks`, the same `clientId`). True when the queue changed.
    private func sendAsRead(_ op: PendingOp) -> Bool {
        guard op.path == "tasks/quick", let text = op.body?["text"]?.string, var fields = op.fields?.object,
              let index = snapshot.queue.firstIndex(where: { $0.id == op.id }) else {
            return false
        }

        let clock = matDosClock
        let read = QuickAddParser.parse(text, snapshot.data.parseContext(today: clock.day, now: clock.time))
        let due = read.dueDate?.iso ?? op.body?["dueDate"]?.string
        let time = read.dueTime?.text ?? (read.dueDate == nil ? op.body?["dueTime"]?.string : nil)
        if due == fields["dueDate"]?.string && time == fields["dueTime"]?.string && read.recurrence == fields["recurrence"]?.string
            && read.deadline?.iso == fields["deadlineDate"]?.string {
            return false
        }

        // the labels of the text MatDo would have made with it
        var labels = (fields["labels"]?.array ?? []).compactMap(\.text)
        let front = snapshot.queue.count
        for name in read.labels {
            let id = makeLabel(name)
            if !labels.contains(id) { labels.append(id) }
        }

        fields["labels"] = .array(labels.map(JSONValue.string))
        snapshot.queue[index].path = "tasks"
        snapshot.queue[index].body = .object(fields)
        let made = Array(snapshot.queue[front...])
        snapshot.queue.removeSubrange(front...)
        snapshot.queue.insert(contentsOf: made, at: index)
        return true
    }

    /// The day and the time MatDo reads a text with: in the time zone of the account.
    private var matDosClock: (day: LocalDate, time: LocalTime) {
        let moment = now()
        let here = LocalTime.now(moment)
        guard let zone = snapshot.me?.timeZone.flatMap(TimeZone.init(identifier:)) else {
            return (today(), here)
        }

        let minutes = here.minutes + (zone.secondsFromGMT(for: moment) - TimeZone.current.secondsFromGMT(for: moment)) / 60
        let days = Int((Double(minutes) / 1440).rounded(.down))
        let time = minutes - days * 1440
        return (today().adding(days: days), LocalTime(time / 60, time % 60) ?? here)
    }

    private func apply(_ changes: MatDoChanges) {
        let before = snapshot.data
        defer { snapshot.keepStuck(from: before) }
        if changes.full {
            var fresh = ListData()
            changes.projects.forEach { fresh.projects[$0.id] = $0 }
            changes.labels.forEach { fresh.labels[$0.id] = $0 }
            changes.tasks.forEach { fresh.tasks[$0.id] = $0 }
            fresh.settings = changes.settings ?? snapshot.data.settings
            snapshot.data = fresh
        } else {
            // a record may come twice: the newer revision stays
            for p in changes.projects where (snapshot.data.projects[p.id]?.revision ?? .min) <= p.revision { snapshot.data.projects[p.id] = p }
            for l in changes.labels where (snapshot.data.labels[l.id]?.revision ?? .min) <= l.revision { snapshot.data.labels[l.id] = l }
            for t in changes.tasks where (snapshot.data.tasks[t.id]?.revision ?? .min) <= t.revision { snapshot.data.tasks[t.id] = t }
            if let settings = changes.settings {
                snapshot.data.settings = settings
            }

            for entry in changes.deleted {
                switch entry.kind {
                case "task": snapshot.data.tasks.removeValue(forKey: entry.id)
                case "project": snapshot.data.projects.removeValue(forKey: entry.id)
                case "label": snapshot.data.labels.removeValue(forKey: entry.id)
                default: break
                }
            }
        }

        if snapshot.data.settings == nil, let keywords = snapshot.me?.keywords {
            snapshot.data.settings = DoSettings(fields: ["id": "settings", "keywords": keywords])
        }

        if let cursor = changes.cursor {
            snapshot.cursor = cursor
        }
    }

    private func enqueue(_ op: PendingOp) {
        snapshot.enqueue(op)
    }

    // MARK: MatCloud, and MatDo's module on it

    private static let collections: Set<String> = ["projects", "labels", "tasks", "settings"]

    /// The cloud is asked again whether it has MatDo's module.
    private var moduleDue: Bool {
        moduleAsked.map { now().timeIntervalSince($0) >= moduleInterval } ?? true
    }

    /// A MatCloud list: when the cloud has MatDo's module (`GET /api/v1/do/me`), the list moves onto it and syncs as a MatDo list; otherwise the general sync
    /// of app `do` (pull, push). A push the general sync refuses with 403 (`projects`, `tasks` … after the switch) asks for the module at once.
    private func syncCloudOrMove(server: URL, token: String) async throws {
        let api = MatDoAPI.cloud(server: server, token: token, userAgent: Self.userAgent, session: session)
        let client = MatCloudClient(server: server, token: token, userAgent: Self.userAgent, session: session)
        if moduleDue, let me = try await askModule(api) {
            try await moveToModule(api, client, me: me, changed: [:])
            return
        }

        // a merge gives a record the time of the merge: the move wants to know when it was really changed here
        let changed = changeTimes
        do {
            try await syncCloud(client)
        } catch let error as MatAPIError where error.status == 403 {
            moduleAsked = nil
            guard let me = try await askModule(api) else {
                throw error
            }

            try await moveToModule(api, client, me: me, changed: changed)
        }
    }

    /// When each record that is not pushed yet was changed here.
    private var changeTimes: [String: Date] {
        var times = snapshot.dirty
        for key in snapshot.dirty.keys {
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2, let moment = record(parts[0], parts[1])?["updatedAt"]?.string.flatMap(ISODate.parse) { times[key] = moment }
        }

        return times
    }

    /// MatDo's `me` when the cloud has MatDo's module; nil for an older MatCloud (404, 401, or an answer that is not MatDo's `me`: the general sync stays, asked
    /// again after `moduleInterval`). A MatCloud before the module answers every address of `/api` it does not know with 401, whatever the token (measured
    /// 28.12.2026 with 0.1.237): whether this iPhone is still signed in says the general sync, which comes next. 403 (the app is switched off) is thrown as from any call, a network failure too (the
    /// general sync would fail alike); a 5xx keeps the general sync and asks again at the next sync.
    private func askModule(_ api: MatDoAPI) async throws -> MatDoMe? {
        do {
            let answer = try await api.call("GET", "me")
            moduleAsked = now()
            guard let answer, answer.object != nil, answer["features"]?.array != nil || answer["id"]?.text != nil else {
                return nil
            }

            return MatDoMe(json: answer)
        } catch let error as MatAPIError {
            switch error.status {
            case 403, 0, 408, 429:
                throw error
            case 500...:
                moduleAsked = nil
                return nil
            default:
                moduleAsked = now()
                return nil
            }
        } catch let error as URLError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // an answer that is no JSON: not MatDo's module
            moduleAsked = now()
            return nil
        }
    }

    /// The move onto MatDo's module of the cloud, once: `legacy-ids` and MatDo's full feed, then `ModuleMove` turns the snapshot into a MatDo list's – this
    /// device's changes not pushed yet as the queue, the old ids in `idMap` – saved before anything is sent; then the queue and the feed as for any MatDo list.
    /// First what the other devices had pushed before the switch is read from the general sync (it stays readable): it was moved, too, and is no change made
    /// in MatDo later. An old state of this iPhone never goes over one of those (`ModuleMove`).
    /// - Parameter changed: when the records were changed here, where the snapshot does not say it any more.
    private func moveToModule(_ api: MatDoAPI, _ client: MatCloudClient, me: MatDoMe, changed: [String: Date]) async throws {
        // MatCloud moves the account's items at its first request to /api/v1/do (`me` was it); then it knows their old keys
        let legacy: [LegacyID]
        let feed: MatDoChanges
        let items: [SyncItem]
        let since = snapshot.latest
        do {
            items = try await client.allChanges(since: since).items
            legacy = try await api.legacyIDs()
            feed = try await api.changes(since: nil)
        } catch {
            // nothing moved here yet: the next sync asks again
            moduleAsked = nil
            throw error
        }

        try Task.checkCancellation()
        guard isCloud, !snapshot.cloudModule, !isForgotten else { return }
        let times = changeTimes.merging(changed) { min($0, $1) }
        for item in items {
            applyRemote(item, isWhole: since == 0)
        }

        let tasks = Array(snapshot.data.tasks.keys)
        snapshot = ModuleMove.plan(snapshot, legacy: legacy, feed: feed, me: me, changed: times)
        meRead = true
        if me.has("attachments") { sendFilesOfThisDevice(tasks) }
        save()
        publish()
        try await syncMatDo(api)
    }

    /// Files attached before the list was synced lay only on this iPhone, the general sync has no room for them: MatDo gets them now. One that cannot be moved
    /// stays where it is.
    private func sendFilesOfThisDevice(_ tasks: [String]) {
        for task in tasks {
            for attached in files.attached(to: task) {
                guard let url = attached.file, snapshot.data.tasks[snapshot.current(task)] != nil else { continue }
                let file = WaitingFile(task: task, name: attached.name, size: attached.size, madeAt: attached.at ?? now())
                if (try? files.keep(url, as: file)) != nil { snapshot.files.append(file) }
            }
        }
    }

    private func syncCloud(_ client: MatCloudClient) async throws {
        let since = snapshot.latest
        let (items, latest) = try await client.allChanges(since: since)
        try Task.checkCancellation()
        for item in items {
            applyRemote(item, isWhole: since == 0)
        }

        if since == 0 {
            sendWhatIsMissing(in: items)
        }

        if snapshot.latest == since {
            // else it is to be read from the start, asked for meanwhile
            snapshot.latest = max(since, latest)
        }

        if snapshot.linkBasics {
            // the sync was just switched on: the settings and the inbox of this list go up only when the cloud has none (no base after the pull)
            if snapshot.bases[ListSnapshot.key("settings", "settings")] == nil, snapshot.data.settings != nil {
                dirty("settings", ["settings"])
            }

            if snapshot.bases[ListSnapshot.key("projects", DoProject.inboxID)] == nil, snapshot.data.projects[DoProject.inboxID] != nil {
                dirty("projects", [DoProject.inboxID])
            }

            snapshot.linkBasics = false
        }

        ensureBasics()
        publish()
        try await push(client)
        await askForAccount(client)
    }

    /// The cloud is read from the start with the next sync: its data was deleted there, or an older backup is back, or nobody knows (signed in again). `bases`
    /// stay – they tell what this list had there (`sendWhatIsMissing`).
    func readAgain() {
        guard isCloud, !snapshot.cloudModule else { return }
        snapshot.latest = 0
        save()
    }

    /// The whole cloud was read. What it had of this list once and has no more, not even as deleted, goes up again: the cloud keeps what was deleted for a year,
    /// so the data of the app was deleted there, or a backup is back that is older than the record.
    private func sendWhatIsMissing(in items: [SyncItem]) {
        let there = Set(items.map { ListSnapshot.key($0.collection, $0.key) })
        for (key, base) in snapshot.bases where !base.isNull && !there.contains(key) {
            snapshot.bases.removeValue(forKey: key)
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2, record(parts[0], parts[1]) != nil, snapshot.dirty[key] == nil {
                dirty(parts[0], [parts[1]])
            }
        }
    }

    /// A connection of an older version of the app knows only the name of its account. An older cloud does not say the id: once per start is enough to ask.
    private func askForAccount(_ client: MatCloudClient) async {
        guard connection.accountID == nil, !hasAskedForAccount else { return }
        let account = try? await client.account()
        // stopped: the list belongs to another account by now
        guard !Task.isCancelled else { return }
        hasAskedForAccount = true
        if let id = account?.userId {
            onAccount?(String(id))
        }
    }

    /// A MatCloud list has its inbox `inbox` (FORMAT.md) and the keywords of a new MatDo account – made once the cloud was read without them (two devices
    /// that do it at once write the same record); another project with `isInbox` gives its tasks to `inbox` and goes.
    private func ensureBasics() {
        if snapshot.data.projects[DoProject.inboxID] == nil {
            let inbox = DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: device, now: now())
            snapshot.data.projects[inbox.id] = inbox
            dirty("projects", [inbox.id])
        }

        let adopted = snapshot.data.adoptStrayInboxes(now: now(), device: device)
        dirty("tasks", adopted.tasks)
        for project in adopted.projects {
            dirty("projects", [project])
        }

        if snapshot.data.settings == nil {
            snapshot.data.settings = DoSettings.defaults(by: device, now: now())
            dirty("settings", ["settings"])
        }
    }

    private func record(_ collection: String, _ id: String) -> [String: JSONValue]? {
        switch collection {
        case "projects": return snapshot.data.projects[id]?.fields
        case "labels": return snapshot.data.labels[id]?.fields
        case "tasks": return snapshot.data.tasks[id]?.fields
        case "settings": return snapshot.data.settings?.fields
        default: return nil
        }
    }

    private func setRecord(_ collection: String, _ id: String, _ fields: [String: JSONValue]?) {
        switch collection {
        case "projects": snapshot.data.projects[id] = fields.map(DoProject.init(fields:))
        case "labels": snapshot.data.labels[id] = fields.map(DoLabel.init(fields:))
        case "tasks": snapshot.data.tasks[id] = fields.map(DoTask.init(fields:))
        case "settings": snapshot.data.settings = fields.map(DoSettings.init(fields:))
        default: break
        }
    }

    /// - Parameter isWhole: the cloud is read from the start.
    private func applyRemote(_ item: SyncItem, isWhole: Bool) {
        let key = ListSnapshot.key(item.collection, item.key)
        let remote = item.isDeleted ? nil : item.data.flatMap { try? JSONValue.parse($0) }?.object
        if !item.isDeleted && remote == nil {
            return
        }

        if item.collection == "libraries" {
            snapshot.libraries[item.key] = remote.map(JSONValue.object)
            return
        }

        guard Self.collections.contains(item.collection) else {
            return
        }

        if snapshot.dirty[key] != nil {
            let local = record(item.collection, item.key)
            if let remote, let local {
                bring(local, together: remote, base: snapshot.bases[key]?.object, item)
            } else if remote == nil && local == nil {
                snapshot.dirty.removeValue(forKey: key)
            }
            // otherwise a delete meets a change: the push decides (the later one wins)
        } else if isWhole, let remote, let local = record(item.collection, item.key), isLater(local, than: remote, item), !Merge.sameContent(local, remote) {
            // an older backup of the cloud is back: what this list has is newer
            snapshot.dirty[key] = now()
        } else {
            setRecord(item.collection, item.key, remote)
            if item.collection == "tasks", remote == nil { files.removeTasks([item.key]) }
        }

        snapshot.bases[key] = remote.map(JSONValue.object) ?? .null
    }

    /// Whether a record of this list was changed after the version in the cloud (their clocks count to the millisecond).
    private func isLater(_ local: [String: JSONValue], than remote: [String: JSONValue], _ item: SyncItem) -> Bool {
        func moment(_ fields: [String: JSONValue]) -> Date { fields["updatedAt"]?.string.flatMap(ISODate.parse) ?? .distantPast }
        return moment(local).timeIntervalSince(max(moment(remote), item.updatedAt)) > 0.0015
    }

    /// A record changed here meets another version of the cloud. With a base (what both sides had last) it is merged field by field. Without one nobody knows
    /// which field was changed – the list was not synced with this account before, or not while both went on –: the later version counts as a whole, and what
    /// both sides collect is united (the comments and check-offs of a task, the sections of a project). What comes out is pushed, unless it is the cloud's.
    private func bring(_ local: [String: JSONValue], together remote: [String: JSONValue], base: [String: JSONValue]?, _ item: SyncItem) {
        let key = ListSnapshot.key(item.collection, item.key)
        var merged: [String: JSONValue]
        if let base {
            merged = Merge.merge(base: base, mine: local, theirs: remote)
        } else {
            let isMine = isLater(local, than: remote, item)
            merged = isMine ? local : remote
            let other = isMine ? remote : local
            for list in Merge.byID where item.collection == "tasks" {
                guard merged[list] != nil || other[list] != nil else { continue }
                merged[list] = .array(Merge.mergeList(base: nil, mine: merged[list]?.array ?? [], theirs: other[list]?.array ?? [], key: list))
            }

            if item.collection == "projects" {
                let sections = merged["sections"]?.array ?? []
                let ids = Set(sections.compactMap { $0["id"]?.text })
                merged["sections"] = .array(sections + (other["sections"]?.array ?? []).filter { $0["id"]?.text.map { !ids.contains($0) } ?? false })
            }
        }

        guard !Merge.sameContent(merged, remote) else {
            setRecord(item.collection, item.key, remote)
            snapshot.dirty.removeValue(forKey: key)
            return
        }

        let moment = max(now(), item.updatedAt.addingTimeInterval(0.001))
        merged["revision"] = .int(max(remote["revision"]?.int ?? 0, local["revision"]?.int ?? 0) + 1)
        merged["updatedAt"] = .string(ISODate.format(moment))
        merged["updatedBy"] = .string(device)
        setRecord(item.collection, item.key, merged)
        snapshot.dirty[key] = moment
    }

    private func push(_ client: MatCloudClient) async throws {
        for _ in 0 ..< 4 {
            var items: [SyncItem] = []
            for (key, moment) in snapshot.dirty where snapshot.tooLong[key] != moment {
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                if let fields = record(parts[0], parts[1]) {
                    let text = JSONValue.object(fields).jsonText
                    if text.utf8.count > MatCloudClient.maxDataLength && text.utf16.count > MatCloudClient.maxDataLength {
                        // longer than the cloud takes (it counts as C# does): it waits here, and is looked at again when it changes
                        snapshot.tooLong[key] = moment
                        let title = (fields["content"] ?? fields["name"])?.string ?? ""
                        tell(String(localized: "“\(title)” is too long for MatCloud and stays only on this iPhone. Shorten the description or the comments."))
                        continue
                    }

                    let updated = fields["updatedAt"]?.string.flatMap(ISODate.parse) ?? moment
                    items.append(SyncItem(collection: parts[0], key: parts[1], data: text, updatedAt: updated))
                } else {
                    items.append(SyncItem(collection: parts[0], key: parts[1], data: nil, updatedAt: moment, isDeleted: true))
                }

                snapshot.tooLong.removeValue(forKey: key)
            }

            guard !items.isEmpty else { return }
            let pushed = try await client.push(items)
            try Task.checkCancellation()
            for result in pushed.results {
                let key = ListSnapshot.key(result.collection, result.key)
                guard let sent = items.first(where: { $0.collection == result.collection && $0.key == result.key }) else { continue }
                if result.applied {
                    let current = record(result.collection, result.key).map { JSONValue.object($0).jsonText }
                    // changed again while it was on the way: it stays to be pushed
                    if current == sent.data {
                        snapshot.dirty.removeValue(forKey: key)
                    }

                    snapshot.bases[key] = sent.data.flatMap { try? JSONValue.parse($0) } ?? .null
                } else if let current = result.current {
                    lost(key, collection: result.collection, id: result.key, current: current)
                }
            }

            publish()
        }
    }

    /// A push that lost: the winner comes in; what this device changed against its base is merged into it and pushed again.
    private func lost(_ key: String, collection: String, id: String, current: SyncItem) {
        let remote = current.isDeleted ? nil : current.data.flatMap { try? JSONValue.parse($0) }?.object
        let base = snapshot.bases[key]?.object
        snapshot.bases[key] = remote.map(JSONValue.object) ?? .null
        guard let remote else {
            setRecord(collection, id, nil)
            snapshot.dirty.removeValue(forKey: key)
            return
        }

        guard let local = record(collection, id) else {
            setRecord(collection, id, remote)
            snapshot.dirty.removeValue(forKey: key)
            return
        }

        bring(local, together: remote, base: base, current)
    }

    // MARK: switching the sync with MatCloud

    /// Before the sync with MatCloud is switched on: every record the account does not have as it is here is to be pushed (what the cloud has of the same record
    /// is brought together with it on the pull); the settings and an inbox without sections only if the cloud has none (`linkBasics`), so the keywords of the
    /// account stay. Saved, before the connection says that the list syncs (`link`).
    func prepareCloudLink(for new: Connection) async {
        markForCloud(for: new)
        save()
        await flush()
    }

    private func markForCloud(for new: Connection) {
        let moment = now()
        let before = isCloud ? connection : snapshot.basesOf
        if new.serverURL.map({ before?.isAccount(new.accountName ?? "", id: new.accountID, of: $0) == true }) != true {
            // another account has none of it
            snapshot.bases = [:]
        }

        snapshot.latest = 0
        snapshot.dirty = [:]
        snapshot.tooLong = [:]
        snapshot.libraries = [:]
        snapshot.lastSync = nil
        leaveModule()
        /// A record that was synced with this account before and is as it was then: another device may have changed it since, and that must win.
        func isAsItWas(_ collection: String, _ id: String) -> Bool {
            guard let base = snapshot.bases[ListSnapshot.key(collection, id)]?.object, let mine = record(collection, id) else { return false }
            return Merge.sameContent(mine, base)
        }

        let isKnownInbox = snapshot.bases[ListSnapshot.key("projects", DoProject.inboxID)]?.object != nil
        let projects = snapshot.data.projects.values.filter { $0.id != DoProject.inboxID || isKnownInbox || !$0.sections.isEmpty }.map(\.id)
        let settings = snapshot.bases[ListSnapshot.key("settings", "settings")]?.object != nil ? ["settings"] : []
        for (collection, ids) in [("projects", projects), ("labels", Array(snapshot.data.labels.keys)), ("tasks", Array(snapshot.data.tasks.keys)), ("settings", settings)] {
            for id in ids where record(collection, id) != nil && !isAsItWas(collection, id) {
                snapshot.dirty[ListSnapshot.key(collection, id)] = moment
            }
        }

        snapshot.linkBasics = true
    }

    /// The sync is switched off: the list stays on this iPhone as it is, what the cloud sync kept goes – but what the cloud had of it, and whose cloud that was:
    /// switched on again, the list would not know otherwise what was changed here and what there. Saved.
    /// - Parameter account: the connection until now.
    func dropCloudState(of account: Connection) async {
        stopLive()
        snapshot.latest = 0
        snapshot.basesOf = account
        snapshot.dirty = [:]
        snapshot.tooLong = [:]
        snapshot.libraries = [:]
        snapshot.linkBasics = false
        snapshot.lastSync = nil
        leaveModule()
        save()
        publish()
        await flush()
    }

    /// A list that was on MatDo's module keeps its records (MatDo's ids); what MatDo's sync kept goes. A file that still waited stays with its task.
    private func leaveModule() {
        guard snapshot.cloudModule else { return }
        for file in snapshot.files where !file.isRemoved {
            try? files.attach(files.waiting(file), named: file.name, to: snapshot.current(file.task), at: file.madeAt)
        }

        snapshot.files.forEach(files.drop)
        snapshot.files = []
        snapshot.cloudModule = false
        snapshot.queue = []
        snapshot.stuck = []
        snapshot.cursor = nil
        snapshot.me = nil
        moduleAsked = nil
        meRead = false
        fileChanges += 1
    }

    /// Marks items to be pushed (a list on this iPhone pushes nothing).
    private func dirty(_ collection: String, _ ids: [String]) {
        guard isCloud && !snapshot.cloudModule else { return }
        for id in ids {
            let key = ListSnapshot.key(collection, id)
            var moment = now()
            if record(collection, id) == nil, let before = snapshot.bases[key]?["updatedAt"]?.string.flatMap(ISODate.parse) {
                // a delete is later than what it deletes, also when that was written by a device whose clock is ahead: else it loses and the record comes back
                moment = max(moment, before.addingTimeInterval(0.001))
            }

            snapshot.dirty[key] = moment
        }
    }

    // MARK: - live while the app is in front

    /// MatDo: `events` (and every 30 s); MatCloud: the long poll. Stopped when the app goes to the background. A list on this iPhone has nothing to wait for.
    func startLive() {
        if state == .signedOut && token != nil {
            // signed in again
            show(.idle)
        }

        guard liveTask == nil, state != .signedOut, !isUnsynced, !isLocked, !isForgotten else {
            return
        }

        liveTask = Task { [weak self] in
            await self?.liveLoop()
            // it ended by itself (signed out): the next start is a new one
            if !Task.isCancelled { self?.liveTask = nil }
        }
    }

    func stopLive() {
        liveTask?.cancel()
        liveTask = nil
    }

    private func liveLoop() async {
        while !Task.isCancelled {
            await sync()
            if state == .signedOut || Task.isCancelled {
                break
            }

            guard let token, let server = connection.serverURL else {
                break
            }

            if isCloud && !snapshot.cloudModule {
                let client = MatCloudClient(server: server, token: token, userAgent: Self.userAgent, session: session)
                var isBehind = false
                while !Task.isCancelled && !snapshot.cloudModule {
                    do {
                        let since = snapshot.latest
                        let latest = try await client.wait(since: since, timeout: 25)
                        if latest < since {
                            // the cloud answers that at once, every time: reading from the start brings the two together – if not, not again and again without a pause
                            if isBehind {
                                try? await Task.sleep(nanoseconds: 15_000_000_000)
                                break
                            }

                            isBehind = true
                            readAgain()
                            await sync()
                            continue
                        }

                        isBehind = false
                        if latest > snapshot.latest || moduleDue || snapshot.dirty.contains(where: { snapshot.tooLong[$0.key] != $0.value }) {
                            await sync()
                        }
                    } catch {
                        // a token that is not accepted any more: the sync finds out, too
                        if (error as? MatAPIError)?.needsSignIn == true { break }
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                        break
                    }

                    if state != .ok {
                        // the poll says at once that there is something new, and the sync cannot get it: not again and again without a pause
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                        break
                    }
                }
            } else {
                let api = matDoAPI(server: server, token: token)
                if me?.has("events") == true {
                    try? await api.events { [weak self] in await self?.sync() }
                }

                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    // MARK: - changes of this device

    /// Whether a task may be changed here (a record of a newer format is only shown).
    func canEdit(_ id: String) -> Bool {
        task(id).map { !$0.isReadOnly } ?? false
    }

    /// The id a record has now: one made here (`local-…`) has MatDo's number once MatDo answered. A page, a sheet, a notification or a widget that was
    /// opened before keeps the old id – every way into the store takes either.
    func currentID(_ id: String) -> String {
        snapshot.current(id)
    }

    func task(_ id: String) -> DoTask? { data.tasks[currentID(id)] }
    func project(_ id: String) -> DoProject? { data.projects[currentID(id)] }
    func label(_ id: String) -> DoLabel? { data.labels[currentID(id)] }

    /// A task of the person's own: theirs or nobody's, not one that a team gave somebody else. What a day brings – Heute, Demnächst, the numbers, the reminders,
    /// the widgets – is only that, as MatDo does it; a project, a label and the search show everybody's.
    func isMine(_ task: DoTask) -> Bool {
        guard let assignee = task.assigneeId, let me = me?.id else { return true }
        return assignee == me
    }

    /// What is to be done by a day: the person's open tasks due until then, the overdue ones too.
    func due(by day: LocalDate) -> [DoTask] {
        index.open.filter { task in (task.dueDate.map { $0 <= day } ?? false) && isMine(task) }
    }

    /// The ids in the fields of a task or a project, as they are now.
    private func renumbered(_ fields: [String: JSONValue]) -> [String: JSONValue] {
        var fields = fields
        for key in ["projectId", "sectionId", "parentId"] {
            if let id = fields[key]?.text { fields[key] = .string(currentID(id)) }
        }

        if let labels = fields["labels"]?.array {
            fields["labels"] = .array(labels.compactMap(\.text).map { .string(currentID($0)) })
        }

        return fields
    }

    /// A draft of a task with the ids as they are now.
    func renumbered(_ draft: DoTask) -> DoTask {
        var task = draft
        task.fields = renumbered(draft.fields)
        task.fields["id"] = .string(currentID(draft.id))
        return task
    }

    func renumbered(_ defaults: QuickDefaults) -> QuickDefaults {
        QuickDefaults(projectId: defaults.projectId.map(currentID), sectionId: defaults.sectionId.map(currentID), parentId: defaults.parentId.map(currentID),
                      dueDate: defaults.dueDate, dueTime: defaults.dueTime, labelIds: defaults.labelIds.map(currentID))
    }

    /// The defaults without what the list no longer has – a page or a widget may be older than the last sync: a task in a project that is gone would be on no page.
    /// It goes to the inbox. A sub-task goes where its parent is now.
    private func known(_ defaults: QuickDefaults) -> QuickDefaults {
        var known = renumbered(defaults)
        if let id = known.parentId {
            if let parent = snapshot.data.tasks[id] {
                known.projectId = parent.projectId
                known.sectionId = parent.sectionId
            } else {
                known.parentId = nil
            }
        }

        if let id = known.projectId, snapshot.data.projects[id] == nil {
            known.projectId = nil
        }

        let project = snapshot.data.projects[known.projectId ?? snapshot.data.inbox?.id ?? ""]
        if let id = known.sectionId, project?.sections.contains(where: { $0.id == id }) != true {
            known.sectionId = nil
        }

        known.labelIds = known.labelIds.filter { snapshot.data.labels[$0] != nil }
        return known
    }

    /// The quick add: the text read by the parser (MatDo: by MatDo – the task shown at once is the local parser's, MatDo's answer replaces it), with the
    /// defaults of the page. Answers the id of the new task. `off` = kinds the text is not read for (the x of a chip, a choice made by hand): MatDo's
    /// `tasks/quick` cannot be told so, so such a task goes to MatDo as fields (`POST tasks`) as this parser read it – with MatDo's keywords, which the
    /// list has. A text that is too long makes no task (`excess(ofQuickAdd:off:)`), and a sub-task is where the task above it is, whatever the text says.
    @discardableResult
    func quickAdd(_ text: String, defaults: QuickDefaults = QuickDefaults(), off: Set<TokenKind> = []) -> String? {
        let trimmed = text.withoutNulls.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, excess(ofQuickAdd: trimmed, off: off) == 0 else {
            return nil
        }

        let defaults = known(defaults)
        let result = localParse(trimmed, off: off)
        var task = DoTask.new(content: result.title.isEmpty ? trimmed : result.title, projectId: nil, by: device, now: now())
        let isSubtask = defaults.parentId != nil
        let project = isSubtask ? nil : result.project.flatMap { snapshot.data.project(named: $0) }
        task.projectId = project?.id ?? defaults.projectId ?? snapshot.data.inbox?.id
        if !isSubtask, let name = result.section,
           let section = snapshot.data.projects[task.projectId ?? ""]?.sections.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            task.sectionId = section.id
        } else if project == nil || project?.id == defaults.projectId {
            task.sectionId = defaults.sectionId
            task.parentId = defaults.parentId
        }

        task.priority = result.priority ?? 4
        task.dueDate = result.dueDate ?? defaults.dueDate
        task.dueTime = result.dueTime ?? (result.dueDate == nil && defaults.dueDate != nil ? defaults.dueTime : nil)
        task.durationMinutes = result.durationMinutes
        task.recurrence = result.recurrence
        task.recurrenceText = result.recurrenceText
        task.deadlineDate = result.deadline
        task.description = result.description
        task.sortOrder = snapshot.data.nextSortOrder(projectId: task.projectId)
        var labelIDs = defaults.labelIds
        for name in result.labels {
            let known = snapshot.data.label(named: name)?.id
            // MatDo makes a new label of the text itself (`tasks/quick`, when the person lets it) – but a task sent as fields, or a list of labels that
            // follows (the labels of the page), needs it made first: MatDo takes off what such a list does not name
            guard let id = known ?? (keepsRecords || !off.isEmpty || !defaults.labelIds.isEmpty ? makeLabel(name) : nil) else { continue }
            if !labelIDs.contains(id) { labelIDs.append(id) }
        }

        task.labels = labelIDs
        if keepsRecords {
            snapshot.data.tasks[task.id] = task
            dirty("tasks", [task.id])
        } else {
            let clientID = Format.newID()
            task.fields["id"] = .string(PendingOp.localPrefix + clientID)
            snapshot.data.tasks[task.id] = task
            let fields = Self.body(of: task, clientID: clientID)
            if off.isEmpty {
                var body: [String: JSONValue] = ["text": .string(trimmed), "clientId": .string(clientID)]
                if let projectId = defaults.projectId { body["projectId"] = .string(projectId) }
                if let sectionId = defaults.sectionId { body["sectionId"] = .string(sectionId) }
                if let parentId = defaults.parentId { body["parentId"] = .string(parentId) }
                if let due = defaults.dueDate { body["dueDate"] = .string(due.iso) }
                if let time = defaults.dueTime { body["dueTime"] = .string(time.text) }
                enqueue(PendingOp(method: "POST", path: "tasks/quick", body: .object(body), kind: .task, localID: task.id, fields: fields))
                if !defaults.labelIds.isEmpty {
                    enqueue(PendingOp(method: "PATCH", path: "tasks/\(task.id)", body: ["labels": .array(task.labels.map(JSONValue.string))], kind: .task))
                }
            } else {
                enqueue(PendingOp(method: "POST", path: "tasks", body: fields, kind: .task, localID: task.id))
            }
        }

        changed()
        return task.id
    }

    /// How many characters too long the text of a quick add is: the line, the title read in it or its description.
    func excess(ofQuickAdd text: String, off: Set<TokenKind> = []) -> Int {
        let line = Limits.excess(text, Limits.quickText)
        guard line == 0, text.utf16.count > Limits.title else { return line }
        let read = localParse(text, off: off)
        return max(Limits.excess(read.title.isEmpty ? text : read.title, Limits.title), Limits.excess(read.description, Limits.description))
    }

    /// The body of `POST tasks` for a task made here.
    private static func body(of task: DoTask, clientID: String) -> JSONValue {
        var body = task.fields
        for key in ["id", "revision", "updatedAt", "updatedBy", "createdAt", "comments", "completions", "attachments", "formatVersion"] {
            body.removeValue(forKey: key)
        }

        body["clientId"] = .string(clientID)
        return .object(body)
    }

    /// A task from fields (MatDo: `POST tasks` with a clientId).
    @discardableResult
    func addTask(_ draft: DoTask) -> String {
        var task = draft
        task.fields = renumbered(draft.fields).mapValues(\.withoutNulls)
        task.stamp(by: device, at: now())
        if task.projectId == nil {
            task.projectId = snapshot.data.inbox?.id
        }

        if keepsRecords {
            snapshot.data.tasks[task.id] = task
            dirty("tasks", [task.id])
        } else {
            let clientID = Format.newID()
            task.fields["id"] = .string(PendingOp.localPrefix + clientID)
            snapshot.data.tasks[task.id] = task
            enqueue(PendingOp(method: "POST", path: "tasks", body: Self.body(of: task, clientID: clientID), kind: .task, localID: task.id))
        }

        changed()
        return task.id
    }

    /// Changes fields of a task (`null` clears; `labels` = the full list of ids).
    func update(_ id: String, _ changes: [String: JSONValue]) {
        let id = currentID(id)
        guard let task = snapshot.data.tasks[id], !task.isReadOnly, !changes.isEmpty else {
            return
        }

        let changes = renumbered(changes).mapValues(\.withoutNulls)
        let rest = changes.filter { !["projectId", "sectionId", "parentId"].contains($0.key) }
        // one call for all of it, shown here at once as a whole
        var body = rest
        if rest.count < changes.count {
            let projectId = changes["projectId"].map(\.text) ?? task.projectId
            let sectionId = changes["sectionId"].map(\.text) ?? (changes["projectId"] != nil ? nil : task.sectionId)
            let parentId = changes["parentId"].map(\.text) ?? (changes["projectId"] != nil ? nil : task.parentId)
            dirty("tasks", snapshot.data.move(id, projectId: projectId, sectionId: sectionId, parentId: parentId, now: now(), device: device))
            body["projectId"] = .optional(projectId)
            body["sectionId"] = .optional(sectionId)
            body["parentId"] = .optional(parentId)
        }

        if !rest.isEmpty, var edited = snapshot.data.tasks[id] {
            for (key, value) in rest {
                edited.fields[key] = value
            }

            edited.stamp(by: device, at: now())
            snapshot.data.tasks[id] = edited
            dirty("tasks", [id])
        }

        if !keepsRecords {
            enqueue(PendingOp(method: "PATCH", path: "tasks/\(id)", body: .object(body), kind: .task))
        }

        changed()
    }

    /// Checks a task off.
    /// - Parameter moment: when it was done, if that was not just now (in a widget, while the app was closed): a repeating task goes on from the day of that
    ///   moment, and the history says it.
    func complete(_ id: String, at moment: Date? = nil) {
        let id = currentID(id)
        let now = self.now()
        let today = self.today()
        if moment == nil, let last = lastCheck, currentID(last.id) == id, last.day == today, abs(now.timeIntervalSince(last.at)) < 1 {
            // a repeating task is open again at once, on its next day: a double tap would take that one away, too
            return
        }

        guard let before = snapshot.data.tasks[id] else { return }
        let done = moment.map { min($0, now) } ?? now
        let day = moment == nil ? today : min(LocalDate(done), today)
        let ids = snapshot.data.complete(id, today: day, now: now, at: done, by: person, device: device)
        guard !ids.isEmpty else { return }
        lastCheck = (id, today, now)
        if keepsRecords {
            dirty("tasks", ids)
        } else {
            // MatDo counts from the day it gets the call, and once more for each time it gets it: the call says what it was for
            var op = PendingOp(method: "POST", path: "tasks/\(id)/complete", kind: .task, localID: PendingOp.newLocalID())
            op.day = day
            op.madeAt = done
            op.due = before.dueDate
            op.known = before.completions.map(\.id)
            if var task = snapshot.data.tasks[id], var made = task.completions.first {
                made.fields["id"] = .optional(op.localID)
                task.completions = [made] + task.completions.dropFirst()
                snapshot.data.tasks[id] = task
            }

            enqueue(op)
        }

        changed()
    }

    func reopen(_ id: String) {
        let id = currentID(id)
        guard let before = snapshot.data.tasks[id] else { return }
        let ids = snapshot.data.reopen(id, now: now(), device: device)
        guard !ids.isEmpty else { return }
        lastCheck = nil
        if keepsRecords {
            dirty("tasks", ids)
        } else {
            let last = before.completions.first.flatMap { before.isCompleted && $0.nextDue != nil ? nil : $0 }
            enqueue(PendingOp(method: "POST", path: "tasks/\(id)/reopen", kind: .task, madeAt: now(), due: last?.dueDate ?? before.dueDate, taken: last?.id))
        }

        changed()
    }

    func delete(_ id: String) {
        let id = currentID(id)
        let ids = snapshot.data.deleteTask(id)
        guard !ids.isEmpty else { return }
        if keepsRecords {
            dirty("tasks", ids)
        } else {
            enqueue(PendingOp(method: "DELETE", path: "tasks/\(id)", kind: .none))
        }

        dropFiles(of: ids)
        changed()
    }

    /// The choice of the schedule sheet (`Schedule.resolve` made it): only the fields that change – a local list changes the record, MatDo gets a
    /// `PATCH` of `dueDate`/`dueTime`/`recurrence`/`recurrenceText` (queued offline as every change).
    func schedule(_ id: String, _ value: DueValue) {
        guard let task = snapshot.data.tasks[currentID(id)] else { return }
        update(id, Schedule.changes(task, to: value))
    }

    /// How a task was moved in the timeline of the day.
    struct Planned: Equatable {
        /// A repeating task: only this occurrence.
        var once = false
        /// A task of a team nobody had: it is the person's now.
        var taken = false
    }

    /// A task dragged to a time of the day (nil: out of the timeline, no time) – `DoTask.planned`; one of a team that nobody has becomes the task of the person who
    /// plans it, as MatDo does it (`TaskService.PlanAsync`). Nil: it changed nothing.
    @discardableResult
    func plan(_ id: String, on day: LocalDate, at time: LocalTime?) -> Planned? {
        guard let task = task(id), canEdit(id), !task.isCompleted else { return nil }
        var changes = Schedule.plan(task, on: day, at: time)
        guard !changes.isEmpty else { return nil }
        var planned = Planned(once: task.planned(on: day, at: time).isPlannedOnce)
        if time != nil, task.assigneeId == nil, data.projects[task.projectId ?? ""]?.teamId != nil, let me, let person = me.id {
            changes["assigneeId"] = .string(person)
            changes["assigneeName"] = .optional(me.name)
            planned.taken = true
        }

        update(id, changes)
        return planned
    }

    /// Tasks take a while (`durationMinutes`), and one time of a repeating task can be moved (`plannedAt`): every list on this iPhone; a MatDo that says so.
    var plansDays: Bool { keepsRecords || me?.has("duration") == true }

    /// The day chosen for several tasks at once (the overdue ones): each keeps its time and repetition. One that is done by now, or on another day – somebody
    /// checked it off while the sheet was open –, stays: its next date would be pulled to that day.
    /// - Parameter shown: the tasks as they were when the sheet opened.
    func reschedule(_ shown: [DoTask], to day: LocalDate?) {
        for seen in shown {
            guard let task = self.task(seen.id), !task.isCompleted, task.dueDate == seen.dueDate else { continue }
            schedule(task.id, Schedule.moved(task, to: day))
        }
    }

    /// A new date from a menu (today, tomorrow …); none removes the time and the repetition too.
    func setDue(_ id: String, _ date: LocalDate?) {
        let id = currentID(id)
        guard snapshot.data.tasks[id] != nil else { return }
        snapshot.data.setDue(id, date, now: now(), device: device)
        if keepsRecords {
            dirty("tasks", [id])
        } else {
            var body: [String: JSONValue] = ["dueDate": .optional(date?.iso)]
            if date == nil {
                body["dueTime"] = .null
                body["recurrence"] = .null
                body["recurrenceText"] = .null
            }

            enqueue(PendingOp(method: "PATCH", path: "tasks/\(id)", body: .object(body), kind: .task))
        }

        changed()
    }

    func addComment(_ taskID: String, text: String) {
        let taskID = currentID(taskID)
        let text = text.withoutNulls.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var task = snapshot.data.tasks[taskID], !text.isEmpty else { return }
        let same = task.comments.filter { $0.text == text }.map(\.id)
        var comment = DoComment(author: person, text: text, at: now())
        if !keepsRecords { comment.fields["id"] = .string(PendingOp.newLocalID()) }
        task.comments = task.comments + [comment]
        task.stamp(by: device, at: now())
        snapshot.data.tasks[taskID] = task
        if keepsRecords {
            dirty("tasks", [taskID])
        } else {
            enqueue(PendingOp(method: "POST", path: "tasks/\(taskID)/comments", body: ["text": .string(text)], kind: .task, localID: comment.id,
                              madeAt: now(), known: same))
        }

        changed()
    }

    func deleteComment(_ taskID: String, commentID: String) {
        let taskID = currentID(taskID)
        let commentID = currentID(commentID)
        guard var task = snapshot.data.tasks[taskID], let comment = task.comments.first(where: { $0.id == commentID }) else { return }
        task.comments = task.comments.filter { $0.id != commentID }
        task.stamp(by: device, at: now())
        snapshot.data.tasks[taskID] = task
        if keepsRecords {
            dirty("tasks", [taskID])
        } else if let waiting = snapshot.queue.first(where: { op in
            op.deed == .comment && op.attempts == 0 && op.subject.map(currentID) == taskID
                && (op.localID == commentID || op.localID == nil && op.body?["text"]?.string == comment.text)
        }) {
            // MatDo never had it: there is nothing to delete there
            snapshot.queue.removeAll { $0.id == waiting.id }
        } else {
            enqueue(PendingOp(method: "DELETE", path: "tasks/\(taskID)/comments/\(commentID)", kind: .task))
        }

        changed()
    }

    // MARK: attachments

    /// Files can be attached: in a list only on this iPhone, and on a MatDo that says so. A list in MatCloud takes none (MatDoDesktop `docs/ATTACHMENTS.md`); what
    /// it had before the sync stays on this iPhone.
    var takesFiles: Bool { isMatDo ? me?.has("attachments") == true : isUnsynced }

    /// The attachments of a task, the oldest first; those that wait for MatDo last.
    func attachments(of id: String) -> [AttachedFile] {
        let id = currentID(id)
        guard isMatDo else {
            _ = fileChanges
            return files.attached(to: id)
        }

        let there = data.tasks[id]?.attachments ?? []
        let sent = there.map {
            AttachedFile(id: $0.id, name: $0.name, size: $0.size, at: $0.createdAt, by: $0.createdBy, place: .server($0), isMine: isMine($0), file: files.cached($0))
        }
        // the feed may bring a file before the answer to its call
        let waiting = waitingFiles.filter { currentID($0.task) == id && !$0.isRemoved && made(by: $0, among: there) == nil }.map {
            AttachedFile(id: $0.id, name: $0.name, size: $0.size, at: $0.madeAt, by: nil, place: .waiting($0.id), isMine: true, file: files.waiting($0))
        }
        return sent + waiting
    }

    private func isMine(_ attachment: DoAttachment) -> Bool {
        attachment.createdById == nil || me?.id == nil || attachment.createdById == me?.id
    }

    /// Attaches a file that was copied for it (`StagedFile`); the copy is used up either way. A list on this iPhone has it at once, MatDo gets it with the next sync.
    func attach(_ copy: URL, named name: String, to id: String) throws {
        defer { StagedFile.discard(copy) }
        let id = currentID(id)
        guard takesFiles, canEdit(id) else { throw AttachmentProblem.noTask }
        let name = AttachmentRules.cleanName(name)
        guard let size = try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) else { throw AttachmentProblem.unreadable }
        if let problem = AttachmentRules.check(name, size: size, attached: attachments(of: id).count) { throw problem }
        guard isMatDo else {
            try files.attach(copy, named: name, to: id, at: now())
            fileChanges += 1
            return
        }

        let file = WaitingFile(task: id, name: name, size: size, madeAt: now())
        try files.keep(copy, as: file)
        snapshot.files.append(file)
        changed()
    }

    func detach(_ attached: AttachedFile, from id: String) {
        let id = currentID(id)
        switch attached.place {
        case .here:
            if let file = attached.file { try? files.remove(file) }
            fileChanges += 1
        case .waiting(let waiting):
            guard let index = snapshot.files.firstIndex(where: { $0.id == waiting }) else {
                // it arrived while the question was open
                if let made = sentFiles[waiting] {
                    removeAtMatDo(made, from: id)
                    files.dropCopy(of: made)
                    changed()
                }
                return
            }

            if snapshot.files[index].attempts > 0 {
                // MatDo may have it: that turns out with the answer, or with the next sync
                snapshot.files[index].isRemoved = true
            } else {
                files.drop(snapshot.files.remove(at: index))
            }

            changed()
        case .server(let attachment):
            removeAtMatDo(attachment, from: id)
            files.dropCopy(of: attachment)
            changed()
        }
    }

    private func removeAtMatDo(_ attachment: DoAttachment, from id: String) {
        if var task = snapshot.data.tasks[id] {
            task.attachments = task.attachments.filter { $0.id != attachment.id }
            task.stamp(by: device, at: now())
            snapshot.data.tasks[id] = task
        }

        enqueue(PendingOp(method: "DELETE", path: "attachments/\(attachment.id)", kind: .task))
    }

    /// The file of an attachment: downloaded once, then the copy on this iPhone.
    func file(of attached: AttachedFile) async throws -> URL {
        if let file = attached.file { return file }
        guard case .server(let attachment) = attached.place else { throw AttachmentProblem.gone }
        guard let api else { throw MatAPIError(status: 401, message: "") }
        do {
            let bytes = try await api.attachment(attachment.id)
            return try await Task.detached { [files] in try files.cache(bytes, of: attachment) }.value
        } catch let error as MatAPIError where error.status == 404 {
            Task { await sync() }
            throw AttachmentProblem.gone
        }
    }

    /// A file that was not attached is said as every change that was not saved: also when nobody looks at its task any more.
    func tellNotAttached(_ name: String, _ reason: String) {
        tell(String(localized: "“\(name.shortened(60))” was not attached. \(reason)"))
        save()
        publish()
    }

    /// The tasks were deleted here: their files go, too – those of a list on this iPhone, which are the only copy, once the list is written without the tasks.
    private func dropFiles(of ids: [String]) {
        let gone = snapshot.files.filter { ids.contains(currentID($0.task)) }
        gone.forEach(files.drop)
        snapshot.files.removeAll(where: gone.contains)
        guard isLocal else { return }
        Task {
            await flush()
            if saveProblem == nil { files.removeTasks(ids) }
        }
    }

    /// Sends what waits, one file after the other. It runs beside the syncs: a check-off does not wait for a film. Called when a sync went through, so the list is
    /// as MatDo has it.
    private func sendFiles() {
        guard filesTask == nil, !isForgotten, let api else { return }
        guard takesFiles, !snapshot.files.isEmpty else { return dropOldCopies() }
        filesTask = Task {
            let isDone = await self.sendFiles(with: api)
            self.filesTask = nil
            // the feed brings the tasks with their new revision; what was removed meanwhile is removed at MatDo
            if isDone { await self.sync() }
        }
    }

    /// True when MatDo has got something.
    private func sendFiles(with api: MatDoAPI) async -> Bool {
        var isDone = false
        var tried: Set<String> = []
        while !isForgotten, !Task.isCancelled, let file = snapshot.files.first(where: { !tried.contains($0.id) }) {
            tried.insert(file.id)
            let id = currentID(file.task)
            guard let task = snapshot.data.tasks[id] else {
                giveUp(file, AttachmentProblem.noTask)
                continue
            }

            // MatDo does not have the task: its call is stuck
            if PendingOp.isLocal(id) { continue }
            if file.attempts > 0 {
                // the answer to the last try was lost
                guard lastGoodSync > tries[file.id] ?? 0 else { continue }
                if let made = made(by: file, among: task.attachments) {
                    settle(file, made, on: id)
                    isDone = true
                    continue
                }
            }

            if file.isRemoved {
                leave(file)
                continue
            }

            let url = files.waiting(file)
            guard let bytes = try? await Task.detached(operation: { try Data(contentsOf: url) }).value else {
                giveUp(file, AttachmentProblem.unreadable)
                continue
            }

            change(file) { waiting in
                if waiting.attempts == 0 { waiting.known = task.attachments.map(\.id) }
                waiting.attempts += 1
            }
            // on disk before it is sent, as every call that MatDo would do twice (`PendingOp.deed`)
            save()
            await flush()
            sendingFile = file.id
            defer { sendingFile = nil }
            do {
                let saved = try await api.attach(bytes, named: file.name, to: id)
                guard !isForgotten else { return false }
                if let sent = snapshot.files.first(where: { $0.id == file.id }) {
                    if let made = made(by: sent, among: saved.attachments) { settle(sent, made, on: id) } else { leave(sent) }
                }
                isDone = true
            } catch {
                guard !isForgotten, goesOn(after: error, file) else { return isDone }
            }
        }

        return isDone
    }

    /// The attachment a call made: one's own of that name and size that the task did not have before.
    private func made(by file: WaitingFile, among attachments: [DoAttachment]) -> DoAttachment? {
        guard file.attempts > 0 else { return nil }
        return attachments.last { !file.known.contains($0.id) && $0.name == file.name && $0.size == file.size && isMine($0) }
    }

    private func change(_ file: WaitingFile, _ edit: (inout WaitingFile) -> Void) {
        if let index = snapshot.files.firstIndex(where: { $0.id == file.id }) { edit(&snapshot.files[index]) }
    }

    /// MatDo has the file: it is an attachment of the task now – unless it was removed here meanwhile.
    private func settle(_ file: WaitingFile, _ made: DoAttachment, on id: String) {
        snapshot.files.removeAll { $0.id == file.id }
        if file.isRemoved {
            files.drop(file)
            removeAtMatDo(made, from: id)
        } else {
            files.cache(file, as: made)
            sentFiles[file.id] = made
            if var task = snapshot.data.tasks[id], !task.attachments.contains(where: { $0.id == made.id }) {
                task.attachments += [made]
                snapshot.data.tasks[id] = task
            }
        }

        save()
        publish()
    }

    /// The file does not wait any longer.
    private func leave(_ file: WaitingFile) {
        snapshot.files.removeAll { $0.id == file.id }
        files.drop(file)
        save()
        publish()
    }

    private func giveUp(_ file: WaitingFile, _ error: Error) {
        let isWanted = snapshot.files.contains { $0.id == file.id && !$0.isRemoved }
        leave(file)
        if isWanted { tellNotAttached(file.name, ErrorText.of(attaching: error)) }
    }

    /// A file was not sent. What MatDo or a proxy does not take is given up and said, and so is a file MatDo stumbles over time and again; everything else waits for
    /// the next sync. True when the other files have their turn now.
    private func goesOn(after error: Error, _ file: WaitingFile) -> Bool {
        let answer = error as? MatAPIError
        if answer?.isRefusal == true || answer?.status == 413 || answer?.status == 507 && answer?.code != nil {
            giveUp(file, error)
            return true
        }

        tries[file.id] = syncsBegun
        change(file) { waiting in
            // an earlier try may have arrived all the same
            if error.neverArrived { waiting.attempts -= 1 }
            if answer?.status == 500 { waiting.failures += 1 }
        }
        save()
        publish()
        guard answer?.status == 500 else { return false }
        if file.failures + 1 >= PendingOp.maxFailures { giveUp(file, error) }
        return true
    }

    /// Once per start: the copies of attachments that MatDo has no more.
    private func dropOldCopies() {
        guard !hasDroppedCopies, !snapshot.data.tasks.isEmpty else { return }
        hasDroppedCopies = true
        let ids = Set(snapshot.data.tasks.values.flatMap(\.attachments).map(\.id))
        Task.detached { [files] in files.dropCopies(besides: ids) }
    }

    // MARK: projects, sections, labels

    /// A new project; `team` (MatDo) makes it a project of that team (id and name).
    @discardableResult
    func addProject(name: String, color: String, favorite: Bool = false, team: (id: String, name: String)? = nil) -> String {
        let name = name.withoutNulls
        var project = DoProject.new(name: name, color: color, sortOrder: (snapshot.data.projects.values.map { Int($0.sortOrder) }.max() ?? 0) + 1,
                                    by: device, now: now())
        project.isFavorite = favorite
        if keepsRecords {
            snapshot.data.projects[project.id] = project
            dirty("projects", [project.id])
        } else {
            project.fields["id"] = .string(PendingOp.newLocalID())
            var body: [String: JSONValue] = ["name": .string(name), "color": .string(color), "isFavorite": .bool(favorite)]
            if let team {
                project.fields["teamId"] = .string(team.id)
                project.fields["teamName"] = .string(team.name)
                body["teamId"] = .string(team.id)
            }

            snapshot.data.projects[project.id] = project
            enqueue(PendingOp(method: "POST", path: "projects", body: .object(body), kind: .project, localID: project.id))
        }

        changed()
        return project.id
    }

    func updateProject(_ id: String, _ changes: [String: JSONValue]) {
        let id = currentID(id)
        let changes = renumbered(changes).mapValues(\.withoutNulls)
        guard var project = snapshot.data.projects[id], !project.isReadOnly, !changes.isEmpty else { return }
        for (key, value) in changes {
            project.fields[key] = value
        }

        project.stamp(by: device, at: now())
        snapshot.data.projects[id] = project
        if keepsRecords {
            dirty("projects", [id])
        } else {
            enqueue(PendingOp(method: "PATCH", path: "projects/\(id)", body: .object(changes), kind: .project))
        }

        changed()
    }

    /// A project with its tasks (the inbox stays).
    func deleteProject(_ id: String) {
        let id = currentID(id)
        guard let project = snapshot.data.projects[id], !project.isInbox else { return }
        snapshot.data.projects.removeValue(forKey: id)
        let tasks = snapshot.data.tasks.values.filter { $0.projectId == id }.map(\.id)
        tasks.forEach { snapshot.data.tasks.removeValue(forKey: $0) }
        if keepsRecords {
            dirty("projects", [id])
            dirty("tasks", tasks)
        } else {
            enqueue(PendingOp(method: "DELETE", path: "projects/\(id)", kind: .none))
        }

        dropFiles(of: tasks)
        changed()
    }

    func addSection(_ projectID: String, name: String) {
        let projectID = currentID(projectID)
        let name = name.withoutNulls
        guard var project = snapshot.data.projects[projectID] else { return }
        let localID = keepsRecords ? Format.newID() : PendingOp.newLocalID()
        project.sections = project.sections + [DoSection(id: localID, name: name, sortOrder: project.sections.count)]
        project.stamp(by: device, at: now())
        snapshot.data.projects[projectID] = project
        if keepsRecords {
            dirty("projects", [projectID])
        } else {
            enqueue(PendingOp(method: "POST", path: "projects/\(projectID)/sections", body: ["name": .string(name)], kind: .project, localID: localID))
        }

        changed()
    }

    func renameSection(_ projectID: String, sectionID: String, name: String) {
        let projectID = currentID(projectID)
        let sectionID = currentID(sectionID)
        let name = name.withoutNulls
        guard var project = snapshot.data.projects[projectID] else { return }
        project.sections = project.sections.map { section in
            var section = section
            if section.id == sectionID { section.name = name }
            return section
        }
        project.stamp(by: device, at: now())
        snapshot.data.projects[projectID] = project
        if keepsRecords {
            dirty("projects", [projectID])
        } else {
            enqueue(PendingOp(method: "PATCH", path: "sections/\(sectionID)", body: ["name": .string(name)], kind: .project))
        }

        changed()
    }

    /// A section goes; its tasks stay in the project.
    func deleteSection(_ projectID: String, sectionID: String) {
        let projectID = currentID(projectID)
        let sectionID = currentID(sectionID)
        guard var project = snapshot.data.projects[projectID] else { return }
        project.sections = project.sections.filter { $0.id != sectionID }
        project.stamp(by: device, at: now())
        snapshot.data.projects[projectID] = project
        var touched: [String] = []
        for (key, var task) in snapshot.data.tasks where task.sectionId == sectionID {
            task.sectionId = nil
            task.stamp(by: device, at: now())
            snapshot.data.tasks[key] = task
            touched.append(key)
        }

        if keepsRecords {
            dirty("projects", [projectID])
            dirty("tasks", touched)
        } else {
            enqueue(PendingOp(method: "DELETE", path: "sections/\(sectionID)", kind: .project))
        }

        changed()
    }

    /// A new label; one that has the name already is that label (a list keeps every name once).
    @discardableResult
    func addLabel(name: String, color: String) -> String {
        let id = makeLabel(name, color: color)
        changed()
        return id
    }

    private func makeLabel(_ text: String, color: String = "#808080") -> String {
        let name = DoLabel.cleanName(text.withoutNulls)
        if let label = snapshot.data.label(named: name) {
            return label.id
        }

        var label = DoLabel.new(name: name, color: color, sortOrder: snapshot.data.labels.count, by: device, now: now())
        if !keepsRecords { label.fields["id"] = .string(PendingOp.newLocalID()) }
        snapshot.data.labels[label.id] = label
        if keepsRecords {
            dirty("labels", [label.id])
        } else {
            enqueue(PendingOp(method: "POST", path: "labels", body: ["name": .string(name), "color": .string(color)], kind: .label, localID: label.id))
        }

        return label.id
    }

    func updateLabel(_ id: String, _ changes: [String: JSONValue]) {
        let id = currentID(id)
        let changes = changes.mapValues(\.withoutNulls)
        guard var label = snapshot.data.labels[id], !label.isReadOnly, !changes.isEmpty else { return }
        for (key, value) in changes {
            label.fields[key] = value
        }

        label.stamp(by: device, at: now())
        snapshot.data.labels[id] = label
        if keepsRecords {
            dirty("labels", [id])
        } else {
            enqueue(PendingOp(method: "PATCH", path: "labels/\(id)", body: .object(changes), kind: .label))
        }

        changed()
    }

    /// A label goes, and off every task.
    func deleteLabel(_ id: String) {
        let id = currentID(id)
        snapshot.data.labels.removeValue(forKey: id)
        var touched: [String] = []
        for (key, var task) in snapshot.data.tasks where task.labels.contains(id) {
            task.labels = task.labels.filter { $0 != id }
            task.stamp(by: device, at: now())
            snapshot.data.tasks[key] = task
            touched.append(key)
        }

        if keepsRecords {
            dirty("labels", [id])
            dirty("tasks", touched)
        } else {
            enqueue(PendingOp(method: "DELETE", path: "labels/\(id)", kind: .none))
        }

        changed()
    }

    /// The order of the sections of a project (ids in the new order): MatDo gets a `PATCH sections/{id}` with the `sortOrder` of each that moved.
    func reorderSections(_ projectID: String, _ ids: [String]) {
        let projectID = currentID(projectID)
        let ids = ids.map(currentID)
        guard var project = snapshot.data.projects[projectID], !project.isReadOnly else { return }
        let old = project.sections
        var moved: [(id: String, order: Int)] = []
        var sections: [DoSection] = []
        for (order, id) in ids.enumerated() {
            guard var section = old.first(where: { $0.id == id }) else { continue }
            if Int(section.sortOrder) != order || old.firstIndex(of: section) != order {
                moved.append((id, order))
            }

            section.fields["sortOrder"] = .int(Int64(order))
            sections.append(section)
        }

        sections += old.filter { !ids.contains($0.id) }
        guard !moved.isEmpty else { return }
        project.sections = sections
        project.stamp(by: device, at: now())
        snapshot.data.projects[projectID] = project
        if keepsRecords {
            dirty("projects", [projectID])
        } else {
            for entry in moved {
                enqueue(PendingOp(method: "PATCH", path: "sections/\(entry.id)", body: ["sortOrder": .int(Int64(entry.order))], kind: .project))
            }
        }

        changed()
    }

    /// The order of one list of tasks (a section of a project, the loose tasks of a project): `sortOrder` 1, 2, … – MatDo `POST tasks/reorder`.
    func reorder(_ ids: [String]) {
        let ids = ids.map(currentID)
        var touched: [String] = []
        for (index, id) in ids.enumerated() {
            guard var task = snapshot.data.tasks[id], !task.isReadOnly else { continue }
            if task.sortOrder != Double(index + 1) {
                task.sortOrder = Double(index + 1)
                task.stamp(by: device, at: now())
                snapshot.data.tasks[id] = task
                touched.append(id)
            }
        }

        guard !touched.isEmpty else { return }
        if keepsRecords {
            dirty("tasks", touched)
        } else {
            enqueue(PendingOp(method: "POST", path: "tasks/reorder", body: ["ids": .array(ids.map(JSONValue.string))], kind: .none))
        }

        changed()
    }

    /// Whether the keywords can be changed here: a list that syncs has to be read first – the first word written over an account that is not known yet would take
    /// all the others away.
    var canChangeKeywords: Bool { keepsRecords && (isUnsynced || snapshot.data.settings != nil) }

    /// One word more, beside those the list has now (the sync may have brought some while the page was open). False: it is there already, or nothing to write.
    @discardableResult
    func addKeyword(_ word: String, _ kind: KeywordKind) -> Bool {
        let word = word.trimmingCharacters(in: .whitespaces)
        var words = snapshot.data.settings?.keywords ?? [:]
        guard canChangeKeywords, !word.isEmpty, !(words[kind] ?? []).contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return false }
        words[kind, default: []].append(word)
        setKeywords(words)
        return true
    }

    func removeKeyword(_ word: String, _ kind: KeywordKind) {
        var words = snapshot.data.settings?.keywords ?? [:]
        guard canChangeKeywords, words[kind]?.contains(word) == true else { return }
        words[kind]?.removeAll { $0 == word }
        setKeywords(words)
    }

    /// The keywords of a list on this iPhone (with the sync: of the cloud account – MatDo Desktop reads the same record). A MatDo list keeps MatDo's (its page
    /// Einstellungen › Schlüsselwörter).
    func setKeywords(_ keywords: [KeywordKind: [String]]) {
        guard keepsRecords else { return }
        var settings = snapshot.data.settings ?? DoSettings.defaults(by: device, now: now())
        var words: [String: JSONValue] = [:]
        for kind in KeywordKind.allCases {
            words[kind.rawValue] = .array((keywords[kind] ?? []).map(JSONValue.string))
        }

        settings.fields["keywords"] = .object(words)
        settings.fields["revision"] = .int((settings.fields["revision"]?.int ?? 0) + 1)
        settings.fields["updatedAt"] = .string(ISODate.format(now()))
        settings.fields["updatedBy"] = .string(device)
        snapshot.data.settings = settings
        dirty("settings", ["settings"])
        changed()
    }

    // MARK: teams (MatDo, online)

    /// MatDo's API of this list for what needs the network (the teams, the plan of a team); nil for a list on this iPhone or without a token.
    var api: MatDoAPI? {
        guard isMatDo, let token, let server = connection.serverURL else { return nil }
        return matDoAPI(server: server, token: token)
    }

    /// MatDo manages its teams through the app (`teamAdmin`); an older MatDo only shows the team projects.
    var managesTeams: Bool { isMatDo && me?.has("teamAdmin") == true }

    /// A MatDo list with projects of a team: assignees, "Assigned to me".
    var hasTeamProjects: Bool { isMatDo && data.projects.values.contains { $0.teamId != nil } }

    /// A repeating task of a team project can rotate among its members (`rotation`).
    var rotates: Bool { isMatDo && me?.has("rotation") == true }

    /// The teams the projects of this list belong to (id, name), in the order of their names – what the list knows without asking MatDo.
    var teamsOfProjects: [(id: String, name: String)] {
        var seen: [String: String] = [:]
        for project in data.projects.values {
            if let id = project.teamId {
                seen[id] = project.teamName ?? seen[id] ?? id
            }
        }

        return seen.map { (id: $0.key, name: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: what MatDo knows better

    /// MatDo's own reading of the text (live marks), or nil when it cannot be asked (offline, an older MatDo): the local parser stands in.
    func serverParse(_ text: String) async -> ParsePreview? {
        guard me?.has("parse") != false, let api else {
            return nil
        }

        return try? await api.parse(text)
    }

    func localParse(_ text: String, off: Set<TokenKind> = []) -> ParseResult {
        var context = snapshot.data.parseContext(today: today(), now: LocalTime.now(now()))
        // a MatDo that keeps no length would lose the words: they stay in the title
        context.disabled = plansDays ? off : off.union([.duration])
        return QuickAddParser.parse(text, context)
    }

    /// A task completed before MatDo's feed begins, as MatDo just sent it (`CompletedHistory`): to be opened or taken back it has to be in the list, as if
    /// the feed had brought it.
    func take(older task: DoTask) {
        guard isMatDo, snapshot.data.tasks[task.id] == nil else { return }
        snapshot.data.tasks[task.id] = task
        save()
        publish()
    }

    /// The members of a team project (the assignee), MatDo only.
    func members(of projectID: String) async -> [(id: String, name: String)] {
        let projectID = currentID(projectID)
        guard let api, !PendingOp.isLocal(projectID) else {
            return []
        }

        return (try? await api.members(project: projectID)) ?? []
    }

    // MARK: tests

    var snapshotForTests: ListSnapshot { snapshot }
}

private extension MatAPIError {
    /// MatDo itself does not take the call: a 4xx with MatDo's code and message. Without them it is not MatDo that answers – a block page of a proxy, a gateway
    /// that has no route while the server is updated –, and the change waits as it does without network.
    var isRefusal: Bool {
        (400 ..< 500).contains(status) && ![401, 408, 429].contains(status) && hasOwnMessage && code != nil
    }
}

private extension Error {
    /// The request never came to a server: nothing can have been done with it.
    var neverArrived: Bool {
        guard let code = (self as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive]
            .contains(code)
    }
}
