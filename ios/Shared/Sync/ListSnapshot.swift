import Foundation
import MatKit

/// What the app keeps of a list between starts (Application Support, one file per connection): the records, and what its sync needs – the cursor and
/// the queue of a MatDo list, the latest revision, the bases and the changes not pushed yet of a MatCloud list (until its cloud has MatDo's module: then it
/// keeps what a MatDo list keeps).
struct ListSnapshot: Codable, Equatable, Sendable {
    static let currentSchema = 1

    var schema = ListSnapshot.currentSchema
    var data = ListData()
    var lastSync: Date?

    // MatDo
    var cursor: String?
    var queue: [PendingOp] = []
    /// MatDo's number of what was made here (a task, a project, a section, a label), for good: a page, a widget or a shortcut may still have the id of before.
    var idMap: [String: String] = [:]
    /// The same for the check-offs and comments made since the start – every one of them for good would only make the file grow.
    var entryIDs: [String: String] = [:]
    var me: MatDoMe?
    /// Calls that make MatDo itself stumble time and again, and what needs them: they wait here, so that the queue goes on without them, and are tried again at
    /// the next start (`StuckCalls.swift`).
    var stuck: [PendingOp] = []
    /// The files that are not at MatDo yet, in their order (`AttachmentFiles.waiting` has their bytes).
    var files: [WaitingFile] = []

    // MatCloud
    var latest: Int64 = 0
    /// The version of each item as the cloud had it last (`collection/key`; null = deleted there): the base of the merge per field.
    var bases: [String: JSONValue] = [:]
    /// The items changed here and not pushed yet, with the moment of the change (a delete has no record to carry it).
    var dirty: [String: Date] = [:]
    /// The items of `dirty` that are too long for the cloud, with the change the person was told of: they wait here until they change again.
    var tooLong: [String: Date] = [:]
    /// The other lists of the person (`libraries`), as they came.
    var libraries: [String: JSONValue] = [:]
    /// The sync with MatCloud was just switched on: after the first pull the settings and the inbox go up if the cloud has none.
    var linkBasics = false
    /// The cloud has MatDo's module (`GET /api/v1/do/me` answered): the list was moved once (`ModuleMove`) and is a MatDo list on MatCloud since – the
    /// fields of MatDo above (cursor, queue, `idMap`, `me`) count, those of the general sync are empty (only `libraries` is kept).
    var cloudModule = false
    /// The sync is switched off, and `bases` is still what the cloud of this account had: switched on again with it, only what was changed here goes up.
    var basesOf: Connection?

    /// What the person has to know of changes a server did not take as they were made, one below the other: kept until they have been told.
    var untold: String?
    /// The file of the list before this one could not be read and was put aside under this name: kept until the person has been told.
    var putAside: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 0
        data = try c.decodeIfPresent(ListData.self, forKey: .data) ?? ListData()
        lastSync = try c.decodeIfPresent(Date.self, forKey: .lastSync)
        cursor = try c.decodeIfPresent(String.self, forKey: .cursor)
        queue = try c.decodeIfPresent([PendingOp].self, forKey: .queue) ?? []
        idMap = try c.decodeIfPresent([String: String].self, forKey: .idMap) ?? [:]
        entryIDs = try c.decodeIfPresent([String: String].self, forKey: .entryIDs) ?? [:]
        me = try c.decodeIfPresent(MatDoMe.self, forKey: .me)
        latest = try c.decodeIfPresent(Int64.self, forKey: .latest) ?? 0
        bases = try c.decodeIfPresent([String: JSONValue].self, forKey: .bases) ?? [:]
        dirty = try c.decodeIfPresent([String: Date].self, forKey: .dirty) ?? [:]
        tooLong = try c.decodeIfPresent([String: Date].self, forKey: .tooLong) ?? [:]
        libraries = try c.decodeIfPresent([String: JSONValue].self, forKey: .libraries) ?? [:]
        linkBasics = try c.decodeIfPresent(Bool.self, forKey: .linkBasics) ?? false
        cloudModule = try c.decodeIfPresent(Bool.self, forKey: .cloudModule) ?? false
        basesOf = try c.decodeIfPresent(Connection.self, forKey: .basesOf)
        stuck = try c.decodeIfPresent([PendingOp].self, forKey: .stuck) ?? []
        files = try c.decodeIfPresent([WaitingFile].self, forKey: .files) ?? []
        untold = try c.decodeIfPresent(String.self, forKey: .untold)
        putAside = try c.decodeIfPresent(String.self, forKey: .putAside)
    }

    static func key(_ collection: String, _ id: String) -> String {
        "\(collection)/\(id)"
    }

    /// Something that may not get lost differs. How far the server was read (the cursor, the latest revision, the moment) does not count: without it the
    /// next sync only reads the same changes once more.
    func matters(besides other: ListSnapshot) -> Bool {
        var mine = self
        mine.cursor = other.cursor
        mine.latest = other.latest
        mine.lastSync = other.lastSync
        return mine != other
    }
}

// MARK: - the file

extension ListSnapshot {
    /// What the file of a list holds.
    enum Stored {
        /// There is no file: a new list.
        case missing
        case loaded(ListSnapshot)
        /// The file is there, but iOS does not hand it out: the iPhone was not unlocked since it started.
        case locked
        /// Damaged, or written by a newer version of the app.
        case unreadable
    }

    static func read(_ file: URL) -> Stored {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return .missing
        }

        guard let bytes = try? Data(contentsOf: file) else {
            return .locked
        }

        // a file of a lower schema is read (every field that came later is optional), one of a higher schema would lose what this version does not know
        guard var stored = try? JSONDecoder().decode(ListSnapshot.self, from: bytes), stored.schema <= currentSchema else {
            return .unreadable
        }

        stored.schema = currentSchema
        return .loaded(stored)
    }

    /// `<id>.damaged-20261222-101500.json` beside the file: what is kept of a file that could not be read.
    static func asideName(of file: URL, at now: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return "\(file.deletingPathExtension().lastPathComponent)\(asideMark)\(format.string(from: now)).json"
    }

    static let asideMark = ".damaged-"
}

/// Why the file of a list could not be written. For a list only on this iPhone it is the one copy, for the others it holds the changes still waiting.
enum SaveProblem: Equatable, Sendable {
    case noSpace
    case other

    init(_ error: Error) {
        var next: NSError? = error as NSError
        while let error = next {
            let full = error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError
                || error.domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains(error.code)
            if full {
                self = .noSpace
                return
            }

            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }

        self = .other
    }
}

/// Writes the snapshots one after the other, off the main thread.
actor SnapshotWriter {
    static let shared = SnapshotWriter()

    func write(_ snapshot: ListSnapshot, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The file of a list that was removed, with what was put aside of it.
    func remove(_ url: URL) {
        let files = FileManager.default
        try? files.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        let aside = url.deletingPathExtension().lastPathComponent + ListSnapshot.asideMark
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(aside) {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
