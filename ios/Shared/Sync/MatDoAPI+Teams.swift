import Foundation
import MatKit

/// A team of the person (MatDo `GET teams`): their role, how many members and projects it has.
struct MatDoTeam: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String?
    var color: String
    var isOwner: Bool
    var members: Int
    var projects: Int

    /// A team known only by its projects (the page of the team reads the rest).
    init(id: String, name: String) {
        self.id = id
        self.name = name
        color = "#d03d33"
        isOwner = false
        members = 0
        projects = 0
    }

    init?(json: JSONValue) {
        guard let id = json["id"]?.text else { return nil }
        self.id = id
        name = json["name"]?.string ?? ""
        description = json["description"]?.string
        color = json["color"]?.string ?? "#d03d33"
        isOwner = json["role"]?.string == "owner"
        members = Int(json["members"]?.int ?? 0)
        projects = Int(json["projects"]?.int ?? 0)
    }

    /// The fields of an editor that differ from the team as it was when the editor opened; a description that was cleared is null.
    func changes(name: String, description: String, color: String) -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        if self.name != name { changes["name"] = .string(name) }
        if (self.description ?? "") != description { changes["description"] = description.isEmpty ? .some(.null) : .some(.string(description)) }
        if self.color != color { changes["color"] = .string(color) }
        return changes
    }
}

/// A member of a team: `id` is the membership (role, removing), `userId` the person (assignee, rotation).
struct MatDoTeamMember: Identifiable, Hashable, Sendable {
    var id: String
    var userId: String
    var name: String
    var email: String
    var isOwner: Bool
    var isMe: Bool

    init?(json: JSONValue) {
        guard let id = json["id"]?.text, let userId = json["userId"]?.text else { return nil }
        self.id = id
        self.userId = userId
        name = json["name"]?.string ?? ""
        email = json["email"]?.string ?? ""
        isOwner = json["role"]?.string == "owner"
        isMe = json["isMe"]?.bool ?? false
    }

    /// A team keeps at least one owner: the only one can neither leave nor become a member.
    func isOnlyOwner(in members: [MatDoTeamMember]) -> Bool {
        isOwner && members.filter(\.isOwner).count == 1
    }
}

/// The cleaning plan of a team for a week (MatDo `GET teams/{id}/plan`, the page `/Teams/Putzplan`).
struct TeamPlan: Sendable {
    struct Entry: Identifiable, Hashable, Sendable {
        var taskId: String
        var content: String
        var projectName: String
        var date: LocalDate
        var assigneeId: String?
        var assigneeName: String?
        var isNext: Bool
        var done: Bool
        var doneBy: String?

        var id: String { "\(taskId)/\(date.iso)/\(done)" }

        /// Where a turn stands.
        enum Turn {
            /// Due, and to be checked off here.
            case open
            case done
            /// A turn to come, or one the list does not have.
            case other
        }

        /// The list knows a check-off at once, also without a network; the plan only when it was loaded again.
        @MainActor
        func turn(in store: ListStore) -> Turn {
            if done { return .done }
            guard isNext, let task = store.task(taskId) else { return .other }
            if task.dueDate == date { return task.isCompleted ? .done : .open }
            return task.completions.contains { $0.dueDate == date } ? .done : .other
        }
    }

    var weekStart: LocalDate
    var weekEnd: LocalDate
    var anyPlan: Bool
    var members: [MatDoTeamMember]
    var entries: [Entry]

    init(json: JSONValue) {
        let today = LocalDate.today()
        weekStart = json["weekStart"]?.string.flatMap(LocalDate.init(iso:)) ?? today
        weekEnd = json["weekEnd"]?.string.flatMap(LocalDate.init(iso:)) ?? today.adding(days: 6)
        anyPlan = json["anyPlan"]?.bool ?? false
        members = (json["members"]?.array ?? []).compactMap(MatDoTeamMember.init(json:))
        entries = (json["entries"]?.array ?? []).compactMap { e in
            guard let task = e["taskId"]?.text, let date = e["date"]?.string.flatMap(LocalDate.init(iso:)) else { return nil }
            return Entry(taskId: task, content: e["content"]?.string ?? "", projectName: e["projectName"]?.string ?? "", date: date,
                         assigneeId: e["assigneeId"]?.text, assigneeName: e["assigneeName"]?.string, isNext: e["isNext"]?.bool ?? false,
                         done: e["done"]?.bool ?? false, doneBy: e["doneBy"]?.string)
        }
    }

    /// The entries whose turn-holder is not (or no longer) a member.
    var unassigned: [Entry] {
        entries.filter { entry in entry.assigneeId.map { id in !members.contains { $0.userId == id } } ?? true }
    }

    func entries(of member: MatDoTeamMember) -> [Entry] {
        entries.filter { $0.assigneeId == member.userId }
    }
}

/// The teams of MatDo's API for apps (`teams…`, feature `teamAdmin`): they need the network – the views say so without it.
extension MatDoAPI {
    func teams() async throws -> [MatDoTeam] {
        (try await call("GET", "teams")?.array ?? []).compactMap(MatDoTeam.init(json:))
    }

    func createTeam(name: String, description: String?, color: String) async throws -> MatDoTeam? {
        try await call("POST", "teams", body: ["name": .string(name), "description": .optional(description), "color": .string(color)]).flatMap(MatDoTeam.init(json:))
    }

    /// Only what was changed (`MatDoTeam.changes`): what is not in the body stays as MatDo has it.
    func updateTeam(_ id: String, _ changes: [String: JSONValue]) async throws -> MatDoTeam? {
        try await call("PATCH", "teams/\(id)", body: .object(changes)).flatMap(MatDoTeam.init(json:))
    }

    func deleteTeam(_ id: String) async throws {
        _ = try await call("DELETE", "teams/\(id)")
    }

    func teamMembers(_ id: String) async throws -> [MatDoTeamMember] {
        (try await call("GET", "teams/\(id)/members")?.array ?? []).compactMap(MatDoTeamMember.init(json:))
    }

    func addTeamMember(_ id: String, email: String) async throws -> [MatDoTeamMember] {
        (try await call("POST", "teams/\(id)/members", body: ["email": .string(email)])?.array ?? []).compactMap(MatDoTeamMember.init(json:))
    }

    func setTeamRole(_ id: String, member: String, owner: Bool) async throws -> [MatDoTeamMember] {
        (try await call("PATCH", "teams/\(id)/members/\(member)", body: ["role": .string(owner ? "owner" : "member")])?.array ?? [])
            .compactMap(MatDoTeamMember.init(json:))
    }

    func removeTeamMember(_ id: String, member: String) async throws {
        _ = try await call("DELETE", "teams/\(id)/members/\(member)")
    }

    func plan(team id: String, from: LocalDate?) async throws -> TeamPlan {
        let query = from.map { [URLQueryItem(name: "from", value: $0.iso)] } ?? []
        return TeamPlan(json: try await call("GET", "teams/\(id)/plan", query: query) ?? .null)
    }
}
