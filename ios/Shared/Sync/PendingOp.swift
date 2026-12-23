import Foundation
import MatKit

/// A change of a MatDo list waiting to be sent (the offline queue): the call as MatDo takes it, replayed in order. A record made here has an id of its own
/// (`local-…`) until MatDo answers with its number; later calls that name it are sent with the number (`idMap`). A task is made with a `clientId`, so a
/// second try never makes it twice; for the calls MatDo would carry out again (`deed`) the queue first looks whether the last try arrived.
/// What a queue of an older version of the app does not have is optional.
struct PendingOp: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case task, project, label, none
    }

    var id = Format.newID()
    var method: String
    var path: String
    var body: JSONValue?
    /// What the answer is (`task` → it replaces the task).
    var kind: Kind
    /// The id of what was made here and gets MatDo's number with the answer: the task, project, section or label – and the comment or the check-off.
    var localID: String?
    /// How often it was sent, counted before each try: with 0 MatDo has never seen it.
    var attempts = 0
    /// How often MatDo stumbled over it (500) while it did everything else.
    var failures: Int?

    // What happened here, for a call that is sent later than it was made.

    /// A check-off: the day it was made on. MatDo counts from the day it gets it.
    var day: LocalDate?
    var madeAt: Date?
    /// A quick add: the task as this iPhone read the text, as the body of `POST tasks`.
    var fields: JSONValue?
    /// A check-off, or one taken back: the date it was for.
    var due: LocalDate?
    /// Taking a check-off back: which one.
    var taken: String?
    /// What the list had of the same kind before (the check-offs of the task, comments with the same text): never taken for the one this call makes.
    var known: [String]?

    static let localPrefix = "local-"

    static func newLocalID() -> String {
        localPrefix + Format.newID()
    }

    /// An id made here – exactly `local-<uuid>`: a title or a comment may well begin with "local-".
    static func isLocal(_ id: String?) -> Bool {
        guard let id, id.hasPrefix(localPrefix) else { return false }
        return UUID(uuidString: String(id.dropFirst(localPrefix.count))) != nil
    }

    /// What MatDo would do once more if it got the call a second time.
    enum Deed {
        case complete, reopen, comment, project, section, label
    }

    var deed: Deed? {
        guard method == "POST" else { return nil }
        let parts = path.split(separator: "/")
        switch (parts.first, parts.count, parts.last) {
        case ("tasks", 3, "complete"): return .complete
        case ("tasks", 3, "reopen"): return .reopen
        case ("tasks", 3, "comments"): return .comment
        case ("projects", 1, _): return .project
        case ("projects", 3, "sections"): return .section
        case ("labels", 1, _): return .label
        default: return nil
        }
    }

    /// It makes a task (`POST tasks`, `tasks/quick`).
    var makesTask: Bool { method == "POST" && (path == "tasks" || path == "tasks/quick") }

    /// It makes a project, a section or a label.
    var makesPlace: Bool { deed == .project || deed == .section || deed == .label }

    /// The record the call is about (the task of a comment, the project of a section), as the path names it.
    var subject: String? {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? String(parts[1]) : nil
    }
}
