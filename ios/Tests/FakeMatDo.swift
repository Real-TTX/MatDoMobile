import Foundation
import MatKit
@testable import MatDo

/// MatDo's app API in memory, as MatDoDesktop `docs/MATDO-API.md` describes it: the change feed with a cursor, the tasks (quick add with its parser, fields,
/// PATCH, complete, reopen, delete, comments – a `clientId` given twice answers the same task), projects, sections, labels, `parse`. It refuses what MatDo
/// refuses, in the same order: an id it does not know, a name that is taken, an empty title – labels only after the task is saved. For the tests: offline, an
/// answer that is lost after the work was done or comes later, an answer of a proxy, a revoked token, a day and a time zone of its own.
/// As **MatDo's module of a MatCloud** (`FakeCloud.module`): `prefix` `/api/v1/do/`, the cloud's token, `adopt` moves the cloud's items in as MatCloud's import
/// does and answers their `legacy-ids`.
final class FakeMatDo: FakeServer, @unchecked Sendable {
    private let lock = NSLock()
    var data = ListData()
    private var rev: Int64 = 0
    private var nextID = 100
    private(set) var clientIDs: [String: String] = [:]
    private var deleted: [(kind: String, id: String, rev: Int64)] = []
    /// The day MatDo has: it reads a text and counts a check-off from it.
    var today = LocalDate(2026, 10, 19)!
    /// A MatDo before the timeline of the day does not know `durationMinutes`.
    var keepsDurations = true
    /// A MatDo before the attachments.
    var keepsFiles = true
    /// The bytes of the attachments by their ids.
    private(set) var files: [String: Data] = [:]
    /// The time zone of the account (`GET me`): the one of the machine unless a test is about another.
    var timeZone = TimeZone.current.identifier
    /// The person lets MatDo make a label that a text names.
    var makesLabels = true
    var offline = false
    /// The next request is done, but its answer never arrives (the network broke on the way back).
    var loseNextAnswer = false
    var token = "mdo_test"
    /// The person whose token it is (`GET me`).
    var me: (id: String, name: String) = ("1", "Admin")
    /// The teams of the person (`GET teams`) and their members.
    var teams: [JSONValue] = [["id": "7", "name": "WG", "description": .null, "color": "#299438", "role": "owner", "members": 2, "projects": 1]]
    var members: [JSONValue] = [["id": "70", "userId": "1", "name": "Admin", "email": "admin@example.com", "role": "owner", "isMe": true],
                                ["id": "71", "userId": "5", "name": "Ben", "email": "ben@example.com", "role": "member", "isMe": false]]
    private(set) var calls: [String] = []
    /// The calls with their bodies (null without one).
    private(set) var sent: [(call: String, body: JSONValue)] = []
    /// Where the API is (`/api/apps/v1/`; MatDo's module on MatCloud: `/api/v1/do/`).
    var prefix = "/api/apps/v1/"
    /// The body of the last call of each kind ("PATCH projects/2").
    private(set) var bodies: [String: JSONValue] = [:]
    /// Every call that contains the text ends in MatDo's page for an error of its own, and nothing is done.
    var stumbles: String?
    /// That page: no JSON, no message.
    static let broken = FakeReply.answer(500, Data("<html><body>An error occurred.</body></html>".utf8))
    private var planned: [(call: String, reply: FakeReply)] = []
    private var lost: [String] = []
    private var held: [String] = []
    private var stopped: [String] = []
    private var waiting: [@Sendable () -> Void] = []

    /// - Parameter seeded: with a project "Arbeit" (section "Planung") and a label "telefon" beside the inbox (else only the inbox, a new account).
    init(seeded: Bool = true) {
        var inbox = DoProject.new(name: "Eingang", isInbox: true, sortOrder: 0, by: "server")
        inbox.fields["id"] = "1"
        save(project: inbox)
        data.settings = DoSettings.defaults(by: "server")
        guard seeded else { return }
        var work = DoProject.new(name: "Arbeit", color: "#246fe0", sortOrder: 1, by: "server")
        work.fields["id"] = "2"
        work.sections = [DoSection(id: "20", name: "Planung", sortOrder: 0)]
        var label = DoLabel.new(name: "telefon", sortOrder: 0, by: "server")
        label.fields["id"] = "30"
        save(project: work)
        save(label: label)
    }

    /// MatCloud's import (MatDesign PRODUCT-MODULES.md section 5): the items of the general sync of `do` become MatDo's records with new ids – the
    /// inbox is MatDo's inbox, tombstones are left, a task keeps its old key as its `clientId` (a create of it with that clientId answers it) –; answers
    /// the `legacy-ids`.
    func adopt(_ cloud: FakeCloud) -> [JSONValue] {
        func records(_ collection: String) -> [[String: JSONValue]] {
            cloud.items(collection).filter { !$0.isDeleted }.compactMap { $0.data.flatMap { try? JSONValue.parse($0) }?.object }
        }

        return lock.withLock {
            var legacy: [JSONValue] = []
            func remember(_ kind: String, _ old: String, _ id: String) {
                legacy.append(["kind": .string(kind), "old": .string(old), "id": .string(id)])
            }

            var projects: [String: String] = [:]
            var sections: [String: String] = [:]
            for fields in records("projects") {
                let old = fields["id"]?.text ?? ""
                var project = DoProject(fields: fields)
                let id = project.isInbox ? "1" : newID()
                if project.isInbox, let inbox = data.projects["1"] {
                    project = inbox
                } else {
                    project.fields["id"] = .string(id)
                }

                project.sections = DoProject(fields: fields).sections.map { section in
                    let new = newID()
                    sections[section.id] = new
                    remember("section", section.id, new)
                    return DoSection(id: new, name: section.name, sortOrder: Int(section.sortOrder))
                }
                projects[old] = id
                remember("project", old, id)
                save(project: project)
            }

            var labels: [String: String] = [:]
            for fields in records("labels") {
                var label = DoLabel(fields: fields)
                let id = newID()
                labels[label.id] = id
                remember("label", label.id, id)
                label.fields["id"] = .string(id)
                save(label: label)
            }

            let moved = records("tasks")
            var tasks: [String: String] = [:]
            for fields in moved {
                tasks[fields["id"]?.text ?? ""] = newID()
            }

            for fields in moved {
                var task = DoTask(fields: fields)
                let old = task.id
                task.fields["id"] = .string(tasks[old]!)
                task.projectId = task.projectId.flatMap { projects[$0] } ?? "1"
                task.sectionId = task.sectionId.flatMap { sections[$0] }
                task.parentId = task.parentId.flatMap { tasks[$0] }
                task.labels = task.labels.compactMap { labels[$0] }
                task.comments = task.comments.map { comment in
                    var comment = comment
                    comment.fields["id"] = .string(newID())
                    return comment
                }
                task.completions = task.completions.map { entry in
                    var entry = entry
                    entry.fields["id"] = .string(newID())
                    return entry
                }
                remember("task", old, task.id)
                clientIDs[old] = task.id
                save(task: task)
            }

            return legacy
        }
    }

    // MARK: what goes wrong on the way

    /// The next call that contains the text gets this answer and nothing is done.
    func answer(_ call: String, with reply: FakeReply) {
        lock.withLock { planned.append((call, reply)) }
    }

    func answerItself() {
        lock.withLock { planned = [] }
    }

    /// The next call that contains the text is done, but its answer never arrives.
    func loseAnswer(to call: String) {
        lock.withLock { lost.append(call) }
    }

    /// The next call that contains the text is done, and its answer waits for `letGo`.
    func holdAnswer(to call: String) {
        lock.withLock { held.append(call) }
    }

    /// The next call that contains the text is on its way until `letGo`: MatDo has not seen it yet.
    func holdCall(to call: String) {
        lock.withLock { stopped.append(call) }
    }

    var isHolding: Bool { lock.withLock { !waiting.isEmpty } }
    var holds: Int { lock.withLock { waiting.count } }

    /// Only the one that has waited longest.
    func letFirstGo() {
        let first: (@Sendable () -> Void)? = lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }
        first?()
    }

    func letGo() {
        let answers = lock.withLock {
            defer { waiting = [] }
            return waiting
        }
        answers.forEach { $0() }
    }

    /// How many calls contain the text ("POST tasks/quick", "/complete").
    func count(_ call: String) -> Int {
        lock.withLock { calls.filter { $0.contains(call) }.count }
    }

    func resetCalls() {
        lock.withLock { calls = [] }
    }

    // MARK: what another device does

    private func stamp<R: Record>(_ record: inout R) {
        rev += 1
        record.revision = rev
        record.updatedAt = Date()
        record.updatedBy = "server"
    }

    private func save(project: DoProject) {
        var p = project
        stamp(&p)
        data.projects[p.id] = p
    }

    private func save(label: DoLabel) {
        var l = label
        stamp(&l)
        data.labels[l.id] = l
    }

    private func save(task: DoTask) {
        var t = task
        stamp(&t)
        data.tasks[t.id] = t
    }

    private func newID() -> String {
        nextID += 1
        return String(nextID)
    }

    private func gone(_ kind: String, _ id: String) {
        rev += 1
        deleted.append((kind, id, rev))
    }

    /// A task made in MatDo's pages (another device).
    @discardableResult
    func addTask(_ content: String, project: String = "1", due: LocalDate? = nil, time: LocalTime? = nil, repeats: String? = nil, labels: [String] = [],
                 assignee: String? = nil) -> String {
        lock.withLock {
            var t = DoTask.new(content: content, projectId: project, by: "web")
            t.fields["id"] = .string(newID())
            t.dueDate = due
            t.dueTime = time
            t.recurrence = repeats
            t.labels = labels
            t.fields["assigneeId"] = .optional(assignee)
            t.fields["source"] = "App"
            save(task: t)
            return t.id
        }
    }

    @discardableResult
    func addProject(_ name: String, team: Bool = false, archived: Bool = false) -> String {
        lock.withLock {
            var p = DoProject.new(name: name, sortOrder: data.projects.count, by: "web")
            p.fields["id"] = .string(newID())
            p.fields["isArchived"] = .bool(archived)
            if team {
                p.fields["teamId"] = "7"
                p.fields["teamName"] = "WG"
            }
            save(project: p)
            return p.id
        }
    }

    @discardableResult
    func addLabel(_ name: String) -> String {
        lock.withLock { makeLabel(name).id }
    }

    @discardableResult
    func addSection(_ name: String, to project: String) -> String {
        lock.withLock {
            let id = newID()
            guard var p = data.projects[project] else { return id }
            p.sections = p.sections + [DoSection(id: id, name: name, sortOrder: p.sections.count)]
            save(project: p)
            return id
        }
    }

    func put(_ id: String, into section: String) {
        lock.withLock {
            guard var t = data.tasks[id] else { return }
            t.sectionId = section
            save(task: t)
        }
    }

    /// A project becomes one of the team "WG" (its members: `members`).
    func makeTeamProject(_ id: String) {
        lock.withLock {
            guard var p = data.projects[id] else { return }
            p.fields["teamId"] = "7"
            p.fields["teamName"] = "WG"
            save(project: p)
        }
    }

    /// Somebody changes a project in MatDo's pages.
    func change(project id: String, _ fields: [String: JSONValue]) {
        lock.withLock {
            guard var p = data.projects[id] else { return }
            p.fields.merge(fields) { _, new in new }
            save(project: p)
        }
    }

    /// Somebody attaches a file in MatDo's pages.
    @discardableResult
    func addFile(_ name: String, to id: String, bytes: Data = Data("Inhalt".utf8), by person: (id: String, name: String) = ("5", "Ben")) -> String {
        lock.withLock { attach(name, bytes, to: id, by: person) }
    }

    /// Somebody removes attachments in MatDo's pages: these stay.
    func change(files id: String, to names: [String]) {
        lock.withLock {
            guard var t = data.tasks[id] else { return }
            t.attachments = t.attachments.filter { names.contains($0.name) }
            save(task: t)
        }
    }

    func rename(_ id: String, _ content: String) {
        lock.withLock {
            guard var t = data.tasks[id] else { return }
            t.content = content
            save(task: t)
        }
    }

    /// Somebody puts a task on another day.
    func plan(_ id: String, on day: LocalDate) {
        lock.withLock {
            guard var t = data.tasks[id] else { return }
            t.dueDate = day
            save(task: t)
        }
    }

    /// Somebody checks a task off in MatDo's pages.
    func complete(_ id: String, by name: String = "Admin", at moment: Date = Date()) {
        lock.withLock {
            for id in data.complete(id, today: today, now: moment, by: name, device: "web") { save(task: data.tasks[id]!) }
        }
    }

    /// Noon of a day that many days before MatDo's.
    func noon(daysAgo days: Int) -> Date { today.adding(days: -days).date(time: LocalTime(12, 0)) }

    func deleteTask(_ id: String) {
        lock.withLock { data.deleteTask(id).forEach { gone("task", $0) } }
    }

    func deleteLabel(_ id: String) {
        lock.withLock { remove(label: id) }
    }

    func deleteProject(_ id: String) {
        lock.withLock { remove(project: id) }
    }

    func task(_ id: String) -> DoTask? { lock.withLock { data.tasks[id] } }
    var tasks: [DoTask] { lock.withLock { Array(data.tasks.values) } }
    func tasks(called content: String) -> [DoTask] { tasks.filter { $0.content == content } }
    func projects(called name: String) -> [DoProject] { lock.withLock { data.projects.values.filter { $0.name == name } } }

    // MARK: the server

    func handle(_ request: URLRequest, body: Data, reply: @escaping @Sendable (FakeReply) -> Void) {
        if offline {
            reply(.fail(.notConnectedToInternet))
            return
        }

        guard let path = request.path(below: prefix) else {
            reply(.error(404, "Nicht gefunden."))
            return
        }

        let method = request.httpMethod ?? "GET"
        let call = "\(method) \(path)"
        let isStopped = lock.withLock {
            guard take(call, from: &stopped) else { return false }
            waiting.append { self.handle(request, body: body, reply: reply) }
            return true
        }
        if isStopped { return }
        lock.withLock {
            calls.append(call)
            sent.append((call, (try? JSONValue.parse(body)) ?? .null))
        }
        if path == "device/start" {
            reply(.json(200, ["deviceCode": "dc", "userCode": "WXYZ-1234", "verificationUrl": "https://matdo.test/Account/Apps/Link?code=WXYZ-1234", "interval": 1, "expiresIn": 600]))
            return
        }

        if path == "device/poll" {
            reply(.json(200, ["token": .string(token), "accountName": .string(me.name)]))
            return
        }

        guard request.bearer == lock.withLock({ token }) else {
            reply(.error(401, "Bitte melde dich an."))
            return
        }

        if let own = lock.withLock({ planned.firstIndex { call.contains($0.call) }.map { planned.remove(at: $0).reply } }) {
            reply(own)
            return
        }

        let json = (try? JSONValue.parse(body)) ?? .null
        if lock.withLock({ () -> Bool in
            bodies[call] = json
            return stumbles.map(call.contains) ?? false
        }) {
            reply(Self.broken)
            return
        }

        let answer = lock.withLock { attachments(method, path, request, body) ?? Self.kept(json, path).map { route(method, path, $0, request) } ?? Self.broken }
        if loseNextAnswer {
            loseNextAnswer = false
            reply(.fail(.networkConnectionLost))
            return
        }

        if lock.withLock({ take(call, from: &lost) }) {
            reply(.fail(.networkConnectionLost))
            return
        }

        let waits = lock.withLock {
            guard take(call, from: &held) else { return false }
            waiting.append { reply(answer) }
            return true
        }
        if !waits {
            reply(answer)
        }
    }

    private func take(_ call: String, from list: inout [String]) -> Bool {
        guard let index = list.firstIndex(where: { call.contains($0) }) else { return false }
        list.remove(at: index)
        return true
    }

    /// The body with its texts as far as MatDo keeps them: it cuts them without a word, in UTF-16 units. nil: its database does not take the text – the cut went
    /// through a character, or it has a U+0000.
    private static func kept(_ body: JSONValue, _ path: String) -> JSONValue? {
        guard var fields = body.object else { return body }
        let isComment = path.hasSuffix("/comments")
        let limits = ["content": 500, "description": path.hasPrefix("teams") ? .max : 10_000, "name": path.hasPrefix("labels") ? 60 : 120, "text": isComment ? 5_000 : 2_000]
        for (key, limit) in limits {
            guard let text = fields[key]?.string else { continue }
            guard let cut = kept(text, limit) else { return nil }
            fields[key] = .string(cut)
        }

        if path.hasPrefix("teams"), (fields["description"]?.string ?? "").utf16.count > 1_000 { return nil }
        return .object(fields)
    }

    private static func kept(_ text: String, _ limit: Int) -> String? {
        guard !text.unicodeScalars.contains("\0") else { return nil }
        let units = Array(text.utf16)
        guard units.count > limit else { return text }
        return UTF16.isLeadSurrogate(units[limit - 1]) ? nil : String(decoding: units[..<limit], as: UTF16.self)
    }

    private static let missing = FakeReply.error(404, "Nicht gefunden.")

    private func makeLabel(_ name: String) -> DoLabel {
        var l = DoLabel.new(name: DoLabel.cleanName(name), sortOrder: data.labels.count, by: "server")
        l.fields["id"] = .string(newID())
        save(label: l)
        return data.labels[l.id]!
    }

    private func remove(label id: String) {
        data.labels.removeValue(forKey: id)
        for var t in data.tasks.values where t.labels.contains(id) {
            t.labels = t.labels.filter { $0 != id }
            save(task: t)
        }
        gone("label", id)
    }

    private func remove(project id: String) {
        data.projects.removeValue(forKey: id)
        for task in data.tasks.values.filter({ $0.projectId == id }).map(\.id) {
            data.tasks.removeValue(forKey: task)
            gone("task", task)
        }
        gone("project", id)
    }

    /// Whether a name is taken: once among one's own projects, once in a team, the archive counts, and the words for the inbox.
    private func taken(_ name: String, team: String?, except: String? = nil) -> FakeReply? {
        guard data.project(taking: name, team: team, except: except) != nil else { return nil }
        return .error(422, "Ein Projekt „\(name)“ gibt es schon.", field: "name")
    }

    /// The labels of a body onto a task that is saved already: one that is not there refuses all of them, null takes all off.
    private func putLabels(_ body: JSONValue, on id: String) -> FakeReply? {
        guard let value = body["labels"] else { return nil }
        let labels = value.array?.compactMap(\.text) ?? []
        guard labels.allSatisfy({ data.labels[$0] != nil }) else { return .error(422, "Ein Label gibt es nicht mehr.", field: "labels") }
        var t = data.tasks[id]!
        t.labels = labels
        save(task: t)
        return nil
    }

    private func known(_ body: JSONValue) -> FakeReply? {
        guard let client = body["clientId"]?.string, let id = clientIDs[client] else { return nil }
        return data.tasks[id].map { .json(200, $0.json) } ?? Self.missing
    }

    private func route(_ method: String, _ path: String, _ body: JSONValue, _ request: URLRequest) -> FakeReply {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, parts.count, parts.first ?? "") {
        case ("GET", 1, "me"):
            return .json(200, ["id": .string(me.id), "name": .string(me.name), "email": "admin@example.com", "timeZone": .string(timeZone), "today": .string(today.iso),
                               "keywords": data.settings!.fields["keywords"]!, "features": .array((["quick", "parse", "comments", "teams", "teamAdmin", "rotation", "reorder"] + (keepsDurations ? ["duration"] : []) + (keepsFiles ? ["attachments"] : [])).map(JSONValue.string))])
        case ("GET", 1, "changes"):
            let since = request.query("since").flatMap { Int64($0) }
            let full = since == nil
            let cut = since ?? .min
            // the whole list: what was completed more than 30 days ago is left out
            let oldest = today.adding(days: -30).date()
            return .json(200, [
                "full": .bool(full),
                "projects": .array(data.projects.values.filter { $0.revision > cut }.map(\.json)),
                "labels": .array(data.labels.values.filter { $0.revision > cut }.map(\.json)),
                "tasks": .array(data.tasks.values.filter { $0.revision > cut && !(full && $0.isCompleted && ($0.completedAt ?? oldest) < oldest) }.map(\.json)),
                "settings": .object(data.settings!.fields),
                "deleted": .array(full ? [] : deleted.filter { $0.rev > cut }.map { ["kind": .string($0.kind), "id": .string($0.id)] }),
                "cursor": .string(String(rev)),
            ])
        case ("GET", 2, "tasks") where parts[1] == "completed":
            let before = request.query("before").flatMap { ISODate.parse($0) } ?? .distantFuture
            let limit = min(max(request.query("limit").flatMap { Int($0) } ?? 100, 1), 500)
            let done = data.tasks.values.filter { $0.isCompleted && ($0.completedAt ?? .distantPast) < before }
                .sorted { ($0.completedAt!, $0.id) > ($1.completedAt!, $1.id) }
            return .json(200, .array(done.prefix(limit).map(\.json)))
        case ("POST", 2, "tasks") where parts[1] == "quick":
            return known(body) ?? quick(body)
        case ("POST", 1, "tasks"):
            return known(body) ?? make(body)
        case ("POST", 2, "tasks") where parts[1] == "reorder":
            for (index, id) in (body["ids"]?.array ?? []).compactMap(\.text).enumerated() {
                if var t = data.tasks[id] {
                    t.sortOrder = Double(index + 1)
                    save(task: t)
                }
            }

            return .answer(204, Data())
        case ("PATCH", 2, "tasks"):
            return change(parts[1], body)
        case ("POST", 3, "tasks") where parts[2] == "complete" || parts[2] == "reopen":
            guard data.tasks[parts[1]] != nil else { return Self.missing }
            let ids = parts[2] == "complete" ? data.complete(parts[1], today: today, by: "Admin", device: "server") : data.reopen(parts[1], device: "server")
            if ids.isEmpty && parts[2] == "reopen" {
                return .error(409, "Das lässt sich nicht mehr zurücknehmen.")
            }

            for id in ids {
                save(task: data.tasks[id]!)
            }

            return .json(200, data.tasks[parts[1]]!.json)
        case ("POST", 3, "tasks") where parts[2] == "comments":
            guard var t = data.tasks[parts[1]] else { return Self.missing }
            var comment = DoComment(author: "Admin", text: body["text"]?.string ?? "")
            comment.fields["id"] = .string(newID())
            comment.fields["authorId"] = "1"
            t.comments = t.comments + [comment]
            save(task: t)
            return .json(200, data.tasks[t.id]!.json)
        case ("DELETE", 4, "tasks") where parts[2] == "comments":
            guard var t = data.tasks[parts[1]], t.comments.contains(where: { $0.id == parts[3] }) else { return Self.missing }
            t.comments = t.comments.filter { $0.id != parts[3] }
            save(task: t)
            return .json(200, data.tasks[t.id]!.json)
        case ("DELETE", 2, "tasks"):
            guard data.tasks[parts[1]] != nil else { return Self.missing }
            data.deleteTask(parts[1]).forEach { gone("task", $0) }
            return .answer(204, Data())
        case ("POST", 1, "projects"):
            let name = body["name"]?.string ?? ""
            if let refusal = taken(name, team: body["teamId"]?.text) { return refusal }
            var p = DoProject.new(name: name, color: body["color"]?.string ?? "#808080", sortOrder: data.projects.count, by: "server")
            p.fields["id"] = .string(newID())
            if let team = body["teamId"]?.text {
                p.fields["teamId"] = .string(team)
                p.fields["teamName"] = "WG"
            }
            for key in ["parentId", "isFavorite", "isArchived", "sortOrder", "view"] where body[key] != nil {
                p.fields[key] = body[key]
            }
            p.sections = (body["sections"]?.array ?? []).enumerated().map { index, entry in
                DoSection(id: newID(), name: entry.string ?? entry["name"]?.string ?? "", sortOrder: Int(entry["sortOrder"]?.int ?? Int64(index)))
            }
            save(project: p)
            return .json(201, data.projects[p.id]!.json)
        case ("PATCH", 2, "projects"):
            guard var p = data.projects[parts[1]] else { return Self.missing }
            if let name = body["name"]?.string, let refusal = taken(name, team: body["teamId"].map(\.text) ?? p.teamId, except: p.id) { return refusal }
            for (key, value) in body.object ?? [:] {
                p.fields[key] = value
            }
            if let team = body["teamId"] {
                p.fields["teamName"] = team == .null ? .null : "WG"
            }
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("DELETE", 2, "projects"):
            guard data.projects[parts[1]] != nil else { return Self.missing }
            remove(project: parts[1])
            return .answer(204, Data())
        case ("POST", 3, "projects") where parts[2] == "sections":
            guard var p = data.projects[parts[1]] else { return Self.missing }
            let name = body["name"]?.string ?? ""
            if data.section(taking: name, in: p.id) != nil { return .error(422, "Einen Abschnitt „\(name)“ gibt es in diesem Projekt schon.", field: "name") }
            p.sections = p.sections + [DoSection(id: newID(), name: name, sortOrder: p.sections.count)]
            save(project: p)
            return .json(201, data.projects[p.id]!.json)
        case ("PATCH", 2, "sections"), ("DELETE", 2, "sections"):
            guard var p = data.projects.values.first(where: { $0.sections.contains { $0.id == parts[1] } }) else { return Self.missing }
            p.sections = p.sections.compactMap { section in
                guard section.id == parts[1] else { return section }
                guard method == "PATCH" else { return nil }
                var section = section
                if let order = body["sortOrder"] { section.fields["sortOrder"] = order }
                if let name = body["name"]?.string { section.name = name }
                return section
            }
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("GET", 3, "projects") where parts[2] == "members":
            guard data.projects[parts[1]]?.teamId != nil else { return .json(200, .array([])) }
            return .json(200, .array(members.map { ["id": $0["userId"] ?? .null, "name": $0["name"] ?? .null] }))
        case ("GET", 1, "teams"):
            return .json(200, .array(teams))
        case ("PATCH", 2, "teams"):
            guard let index = teams.firstIndex(where: { $0["id"]?.text == parts[1] }), var team = teams[index].object else { return Self.missing }
            team.merge(body.object ?? [:]) { _, new in new }
            teams[index] = .object(team)
            return .json(200, teams[index])
        case ("GET", 3, "teams") where parts[2] == "members":
            return .json(200, .array(members))
        case ("GET", 3, "teams") where parts[2] == "plan":
            return .json(200, ["teamId": .string(parts[1]), "teamName": "WG", "weekStart": "2026-10-19", "weekEnd": "2026-10-25", "anyPlan": true,
                               "members": .array(members),
                               "entries": [["taskId": "9", "content": "Bad putzen", "projectId": "2", "projectName": "Haushalt", "date": "2026-10-21",
                                            "assigneeId": "5", "assigneeName": "Ben", "isNext": true, "done": false, "doneBy": .null],
                                           ["taskId": "9", "content": "Bad putzen", "projectId": "2", "projectName": "Haushalt", "date": "2026-10-19",
                                            "assigneeId": "1", "assigneeName": "Admin", "isNext": false, "done": true, "doneBy": "Admin"]]])
        case ("POST", 1, "labels"):
            let name = DoLabel.cleanName(body["name"]?.string ?? "")
            if data.label(named: name) != nil { return .error(422, "Ein Label mit diesem Namen gibt es schon.", field: "name") }
            return .json(201, makeLabel(name).json)
        case ("PATCH", 2, "labels"):
            guard var l = data.labels[parts[1]] else { return Self.missing }
            for (key, value) in body.object ?? [:] {
                l.fields[key] = value
            }
            save(label: l)
            return .json(200, data.labels[l.id]!.json)
        case ("DELETE", 2, "labels"):
            guard data.labels[parts[1]] != nil else { return Self.missing }
            remove(label: parts[1])
            return .answer(204, Data())
        case ("POST", 1, "parse"):
            let result = QuickAddParser.parse(body["text"]?.string ?? "", data.parseContext(today: today, now: LocalTime(10, 0)!))
            return .json(200, ["content": .string(result.title), "dueDate": .optional(result.dueDate?.iso), "priority": .optional(result.priority),
                               "projectName": .optional(result.project), "labels": .array(result.labels.map(JSONValue.string)),
                               "marks": .array(result.tokens.map { ["start": .int(Int64($0.start)), "length": .int(Int64($0.length)),
                                                                    "kind": .string($0.kind.rawValue.prefix(1).uppercased() + $0.kind.rawValue.dropFirst())] })])
        default:
            return Self.missing
        }
    }

    // MARK: the attachments

    @discardableResult
    private func attach(_ name: String, _ bytes: Data, to id: String, by person: (id: String, name: String)) -> String {
        let file = newID()
        guard var task = data.tasks[id] else { return file }
        files[file] = bytes
        task.attachments += [DoAttachment(fields: ["id": .string(file), "name": .string(name), "size": .int(Int64(bytes.count)), "contentType": "application/octet-stream",
                                                   "createdAt": .string(ISODate.format(Date())), "createdBy": .string(person.name), "createdById": .string(person.id)])]
        save(task: task)
        return file
    }

    /// The calls with bytes; nil: another call.
    private func attachments(_ method: String, _ path: String, _ request: URLRequest, _ body: Data) -> FakeReply? {
        let parts = path.split(separator: "/").map(String.init)
        guard keepsFiles, parts.first == "attachments" || parts.last == "attachments" else { return nil }
        if method == "POST", parts.count == 3 {
            guard data.tasks[parts[1]] != nil else { return .json(404, ["error": "not_found", "message": "Nicht gefunden."]) }
            let name = request.query("name") ?? ""
            if name.isEmpty { return .json(422, ["error": "invalid", "field": "name", "message": "Die Datei hat keinen Namen."]) }
            if body.isEmpty { return .json(422, ["error": "invalid", "field": "body", "message": "Die Datei ist leer."]) }
            attach(name, body, to: parts[1], by: me)
            return .json(201, data.tasks[parts[1]]!.json)
        }

        guard parts.count == 2, var task = data.tasks.values.first(where: { $0.attachments.contains { $0.id == parts[1] } }) else {
            return .json(404, ["error": "not_found", "message": "Nicht gefunden."])
        }
        if method == "GET" { return .answer(200, files[parts[1]] ?? Data()) }
        guard task.attachments.first(where: { $0.id == parts[1] })?.createdById == me.id else {
            return .json(403, ["error": "forbidden", "message": "Einen Anhang entfernt nur, wer ihn angehängt hat."])
        }
        task.attachments = task.attachments.filter { $0.id != parts[1] }
        files.removeValue(forKey: parts[1])
        save(task: task)
        return .json(200, data.tasks[task.id]!.json)
    }

    // MARK: the tasks

    /// `POST tasks/quick`: the text with MatDo's day; the project, section, parent, date and time sent are defaults.
    private func quick(_ body: JSONValue) -> FakeReply {
        if let project = body["projectId"]?.text, data.projects[project] == nil {
            return .error(422, "Das Projekt gibt es nicht.", field: "projectId")
        }

        let parent = body["parentId"]?.text.map { data.tasks[$0] }
        if let parent, parent == nil {
            return .error(422, "Die übergeordnete Aufgabe gibt es nicht.", field: "parentId")
        }

        let result = QuickAddParser.parse(body["text"]?.string ?? "", data.parseContext(today: today, now: LocalTime(10, 0)!))
        guard !result.title.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .error(422, "Der Titel fehlt.", field: "text")
        }

        guard let title = Self.kept(result.title, 500) else { return Self.broken }
        let named = result.project.flatMap { data.project(named: $0) }
        let shown = body["projectId"]?.text.flatMap { data.projects[$0] }.flatMap { $0.isArchived ? nil : $0 }
        let project = parent.flatMap { $0?.projectId }.flatMap { data.projects[$0] } ?? named ?? shown ?? data.projects["1"]!
        var t = DoTask.new(content: title, projectId: project.id, by: "server")
        t.fields["id"] = .string(newID())
        t.dueDate = result.dueDate ?? body["dueDate"]?.string.flatMap(LocalDate.init(iso:))
        t.dueTime = result.dueTime ?? (result.dueDate == nil ? body["dueTime"]?.string.flatMap(LocalTime.init(text:)) : nil)
        t.durationMinutes = result.durationMinutes
        t.recurrence = result.recurrence
        t.deadlineDate = result.deadline
        t.description = result.description
        t.priority = result.priority ?? 4
        t.labels = result.labels.compactMap { name in data.label(named: name)?.id ?? (makesLabels ? makeLabel(name).id : nil) }
        if let parent = parent.flatMap({ $0 }) {
            t.parentId = parent.id
            t.sectionId = parent.sectionId
        } else {
            t.sectionId = result.section.flatMap { data.section(taking: $0, in: project.id)?.id }
                ?? body["sectionId"]?.text.flatMap { id in project.sections.contains { $0.id == id } ? id : nil }
        }

        save(task: t)
        if let client = body["clientId"]?.string {
            clientIDs[client] = t.id
        }

        return .json(201, data.tasks[t.id]!.json)
    }

    /// Where a body puts a task: an id MatDo does not know refuses it.
    private func place(_ t: inout DoTask, _ body: JSONValue, isNew: Bool) -> FakeReply? {
        if let id = body["parentId"]?.text {
            guard let parent = data.tasks[id], id != t.id else { return .error(422, "Die übergeordnete Aufgabe gibt es nicht.", field: "parentId") }
            t.parentId = id
            t.projectId = parent.projectId
            t.sectionId = parent.sectionId
        } else {
            if body["parentId"] != nil { t.parentId = nil }
            if let project = body["projectId"], isNew ? project != .null : true {
                guard let id = project.text, data.projects[id] != nil else { return .error(422, "Das Projekt gibt es nicht.", field: "projectId") }
                if id != t.projectId {
                    t.projectId = id
                    t.sectionId = nil
                    t.parentId = nil
                }
            }
        }

        if let section = body["sectionId"] {
            if let id = section.text, data.projects[t.projectId ?? ""]?.sections.contains(where: { $0.id == id }) != true {
                return .error(422, "Den Abschnitt gibt es in diesem Projekt nicht.", field: "sectionId")
            }
            t.sectionId = section.text
        }

        return nil
    }

    /// `POST tasks`.
    private func make(_ body: JSONValue) -> FakeReply {
        guard let content = body["content"]?.string, !content.isEmpty else {
            return .error(422, "Der Titel fehlt.", field: "content")
        }

        var t = DoTask.new(content: content, projectId: "1", by: "server")
        for (key, value) in body.object ?? [:] where !["clientId", "projectId", "sectionId", "parentId", "labels"].contains(key) {
            t.fields[key] = value
        }

        t.fields["id"] = .string(newID())
        if let refusal = place(&t, body, isNew: true) { return refusal }
        save(task: t)
        if let client = body["clientId"]?.string {
            clientIDs[client] = t.id
        }

        return putLabels(body, on: t.id) ?? .json(201, data.tasks[t.id]!.json)
    }

    /// `PATCH tasks/{id}`; the sub-tasks go along into another project.
    private func change(_ id: String, _ body: JSONValue) -> FakeReply {
        guard var t = data.tasks[id] else { return Self.missing }
        if let content = body["content"]?.string, content.isEmpty {
            return .error(422, "Der Titel fehlt.", field: "content")
        }

        if let refusal = place(&t, body, isNew: false) { return refusal }
        for (key, value) in body.object ?? [:] where !["projectId", "sectionId", "parentId", "labels"].contains(key) {
            t.fields[key] = value
        }

        save(task: t)
        for child in data.descendants(of: id) {
            guard var c = data.tasks[child], c.projectId != t.projectId || c.sectionId != t.sectionId else { continue }
            c.projectId = t.projectId
            c.sectionId = t.sectionId
            save(task: c)
        }

        return putLabels(body, on: id) ?? .json(200, data.tasks[id]!.json)
    }
}
