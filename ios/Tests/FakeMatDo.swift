import Foundation
import MatKit
@testable import MatDo

/// MatDo's app API in memory, as ThixDo `docs/MATDO-API.md` describes it: the change feed with a cursor, the tasks (quick add with its parser, fields,
/// PATCH, complete, reopen, delete, comments – a `clientId` given twice answers the same task), projects, sections, labels, `parse`. Modes for the tests:
/// offline, an answer that is lost after the work was done, a revoked token. As **MatDo's module of a MatCloud** (`FakeCloud.module`): `prefix`
/// `/api/v1/do/`, the cloud's token, `adopt` moves the cloud's items in as MatCloud's import does and answers their `legacy-ids`.
final class FakeMatDo: FakeServer, @unchecked Sendable {
    private let lock = NSLock()
    var data = ListData()
    private var rev: Int64 = 0
    private var nextID = 100
    private(set) var clientIDs: [String: String] = [:]
    private var deleted: [(kind: String, id: String, rev: Int64)] = []
    var today = LocalDate(2026, 10, 19)!
    var offline = false
    /// The next request is done, but its answer never arrives (the network broke on the way back).
    var loseNextAnswer = false
    var token = "mdo_test"
    /// The teams of the person (`GET teams`) and their members.
    var teams: [JSONValue] = [["id": "7", "name": "WG", "description": .null, "color": "#299438", "role": "owner", "members": 2, "projects": 1]]
    var members: [JSONValue] = [["id": "70", "userId": "1", "name": "Admin", "email": "admin@example.com", "role": "owner", "isMe": true],
                                ["id": "71", "userId": "5", "name": "Ben", "email": "ben@example.com", "role": "member", "isMe": false]]
    private(set) var calls: [String] = []
    /// The calls with their bodies (null without one).
    private(set) var sent: [(call: String, body: JSONValue)] = []
    /// Where the API is (`/api/apps/v1/`; MatDo's module on MatCloud: `/api/v1/do/`).
    var prefix = "/api/apps/v1/"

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
                remember("task", old, task.id)
                clientIDs[old] = task.id
                save(task: task)
            }

            return legacy
        }
    }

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

    /// A task made in MatDo's pages (another device).
    @discardableResult
    func addTask(_ content: String, project: String = "1", due: LocalDate? = nil) -> String {
        lock.withLock {
            var t = DoTask.new(content: content, projectId: project, by: "web")
            t.fields["id"] = .string(newID())
            t.dueDate = due
            t.fields["source"] = "App"
            save(task: t)
            return t.id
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

    func rename(_ id: String, _ content: String) {
        lock.withLock {
            guard var t = data.tasks[id] else { return }
            t.content = content
            save(task: t)
        }
    }

    func task(_ id: String) -> DoTask? { lock.withLock { data.tasks[id] } }
    var tasks: [DoTask] { lock.withLock { Array(data.tasks.values) } }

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
        lock.withLock {
            calls.append("\(method) \(path)")
            sent.append(("\(method) \(path)", (try? JSONValue.parse(body)) ?? .null))
        }
        if path == "device/start" {
            reply(.json(200, ["deviceCode": "dc", "userCode": "WXYZ-1234", "verificationUrl": "https://matdo.test/Account/Apps/Link?code=WXYZ-1234", "interval": 1, "expiresIn": 600]))
            return
        }

        if path == "device/poll" {
            reply(.json(200, ["token": .string(token), "accountName": "Admin"]))
            return
        }

        guard request.bearer == lock.withLock({ token }) else {
            reply(.error(401, "Bitte melde dich an."))
            return
        }

        let json = (try? JSONValue.parse(body)) ?? .null
        let answer = lock.withLock { route(method, path, json, request) }
        if loseNextAnswer {
            loseNextAnswer = false
            reply(.fail(.networkConnectionLost))
            return
        }

        reply(answer)
    }

    private func route(_ method: String, _ path: String, _ body: JSONValue, _ request: URLRequest) -> FakeReply {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, parts.count, parts.first ?? "") {
        case ("GET", 1, "me"):
            return .json(200, ["id": "1", "name": "Admin", "email": "admin@example.com", "timeZone": "Europe/Berlin", "today": .string(today.iso),
                               "keywords": data.settings!.fields["keywords"]!, "features": ["quick", "parse", "comments", "teams", "teamAdmin", "rotation", "reorder"]])
        case ("GET", 1, "changes"):
            let since = request.query("since").flatMap { Int64($0) }
            let full = since == nil
            let cut = since ?? .min
            let tasks = data.tasks.values.filter { $0.revision > cut && (full ? !$0.isCompleted || true : true) }
            return .json(200, [
                "full": .bool(full),
                "projects": .array(data.projects.values.filter { $0.revision > cut }.map(\.json)),
                "labels": .array(data.labels.values.filter { $0.revision > cut }.map(\.json)),
                "tasks": .array(tasks.map(\.json)),
                "settings": .object(data.settings!.fields),
                "deleted": .array(full ? [] : deleted.filter { $0.rev > cut }.map { ["kind": .string($0.kind), "id": .string($0.id)] }),
                "cursor": .string(String(rev)),
            ])
        case ("POST", 2, "tasks") where parts[1] == "quick":
            if let client = body["clientId"]?.string, let existing = clientIDs[client], let t = data.tasks[existing] {
                return .json(200, t.json)
            }

            let text = body["text"]?.string ?? ""
            let result = QuickAddParser.parse(text, data.parseContext(today: today, now: LocalTime(10, 0)!))
            var t = DoTask.new(content: result.title, projectId: result.project.flatMap { data.project(named: $0)?.id } ?? body["projectId"]?.text ?? "1", by: "server")
            t.fields["id"] = .string(newID())
            t.dueDate = result.dueDate ?? body["dueDate"]?.string.flatMap(LocalDate.init(iso:))
            t.dueTime = result.dueTime
            t.recurrence = result.recurrence
            t.priority = result.priority ?? 4
            t.labels = result.labels.compactMap { data.label(named: $0)?.id }
            t.parentId = body["parentId"]?.text
            t.sectionId = body["sectionId"]?.text
            t.fields["source"] = "Mobile"
            save(task: t)
            if let client = body["clientId"]?.string {
                clientIDs[client] = t.id
            }

            return .json(200, data.tasks[t.id]!.json)
        case ("POST", 1, "tasks"):
            if let client = body["clientId"]?.string, let existing = clientIDs[client], let t = data.tasks[existing] {
                return .json(200, t.json)
            }

            var t = DoTask(fields: body.object ?? [:])
            t.fields.removeValue(forKey: "clientId")
            t.fields["id"] = .string(newID())
            if let parent = t.parentId.flatMap({ data.tasks[$0] }) {
                t.projectId = parent.projectId
                t.sectionId = parent.sectionId
            } else if t.projectId == nil {
                t.projectId = "1"
            }
            save(task: t)
            if let client = body["clientId"]?.string {
                clientIDs[client] = t.id
            }

            return .json(200, data.tasks[t.id]!.json)
        case ("POST", 2, "tasks") where parts[1] == "reorder":
            for (index, id) in (body["ids"]?.array ?? []).compactMap(\.text).enumerated() {
                if var t = data.tasks[id] {
                    t.sortOrder = Double(index + 1)
                    save(task: t)
                }
            }

            return .answer(204, Data())
        case ("PATCH", 2, "sections"):
            guard var p = data.projects.values.first(where: { $0.sections.contains { $0.id == parts[1] } }) else { return .error(404, "Nicht gefunden.") }
            p.sections = p.sections.map { section in
                var section = section
                if section.id == parts[1] {
                    if let order = body["sortOrder"] { section.fields["sortOrder"] = order }
                    if let name = body["name"]?.string { section.name = name }
                }
                return section
            }
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("PATCH", 2, "projects"):
            guard var p = data.projects[parts[1]] else { return .error(404, "Nicht gefunden.") }
            for (key, value) in body.object ?? [:] {
                p.fields[key] = value
            }
            if let team = body["teamId"] {
                p.fields["teamName"] = team == .null ? .null : "WG"
            }
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("GET", 3, "projects") where parts[2] == "members":
            guard data.projects[parts[1]]?.teamId != nil else { return .json(200, .array([])) }
            return .json(200, .array(members.map { ["id": $0["userId"] ?? .null, "name": $0["name"] ?? .null] }))
        case ("GET", 1, "teams"):
            return .json(200, .array(teams))
        case ("GET", 3, "teams") where parts[2] == "members":
            return .json(200, .array(members))
        case ("GET", 3, "teams") where parts[2] == "plan":
            return .json(200, ["teamId": .string(parts[1]), "teamName": "WG", "weekStart": "2026-10-19", "weekEnd": "2026-10-25", "anyPlan": true,
                               "members": .array(members),
                               "entries": [["taskId": "9", "content": "Bad putzen", "projectId": "2", "projectName": "Haushalt", "date": "2026-10-21",
                                            "assigneeId": "5", "assigneeName": "Ben", "isNext": true, "done": false, "doneBy": .null],
                                           ["taskId": "9", "content": "Bad putzen", "projectId": "2", "projectName": "Haushalt", "date": "2026-10-19",
                                            "assigneeId": "1", "assigneeName": "Admin", "isNext": false, "done": true, "doneBy": "Admin"]]])
        case ("PATCH", 2, "tasks"):
            guard var t = data.tasks[parts[1]] else { return .error(404, "Nicht gefunden.") }
            if let content = body["content"]?.string, content.isEmpty {
                return .error(422, "Der Titel fehlt.", field: "content")
            }

            for (key, value) in body.object ?? [:] {
                t.fields[key] = value
            }

            save(task: t)
            return .json(200, data.tasks[t.id]!.json)
        case ("POST", 3, "tasks") where parts[2] == "complete" || parts[2] == "reopen":
            guard data.tasks[parts[1]] != nil else { return .error(404, "Nicht gefunden.") }
            let ids = parts[2] == "complete" ? data.complete(parts[1], today: today, by: "Admin", device: "server") : data.reopen(parts[1], device: "server")
            for id in ids {
                save(task: data.tasks[id]!)
            }

            return .json(200, data.tasks[parts[1]]!.json)
        case ("POST", 3, "tasks") where parts[2] == "comments":
            guard var t = data.tasks[parts[1]] else { return .error(404, "Nicht gefunden.") }
            t.comments = t.comments + [DoComment(author: "Admin", text: body["text"]?.string ?? "")]
            save(task: t)
            return .json(200, data.tasks[t.id]!.json)
        case ("DELETE", 2, "tasks"):
            guard data.tasks[parts[1]] != nil else { return .error(404, "Nicht gefunden.") }
            for id in data.deleteTask(parts[1]) {
                rev += 1
                deleted.append(("task", id, rev))
            }

            return .answer(204, Data())
        case ("POST", 1, "projects"):
            if data.projects.values.contains(where: { $0.teamId == nil && $0.name.caseInsensitiveCompare(body["name"]?.string ?? "") == .orderedSame }) {
                return .error(422, "Ein Projekt dieses Namens gibt es schon.", field: "name")
            }

            var p = DoProject.new(name: body["name"]?.string ?? "", color: body["color"]?.string ?? "#808080", sortOrder: data.projects.count, by: "server")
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
            return .json(200, data.projects[p.id]!.json)
        case ("DELETE", 2, "projects"):
            guard let p = data.projects[parts[1]] else { return .error(404, "Nicht gefunden.") }
            guard !p.isInbox else { return .error(409, "Der Eingang bleibt.") }
            data.projects.removeValue(forKey: p.id)
            rev += 1
            deleted.append(("project", p.id, rev))
            for t in data.tasks.values where t.projectId == p.id {
                data.tasks.removeValue(forKey: t.id)
                deleted.append(("task", t.id, rev))
            }
            return .answer(204, Data())
        case ("DELETE", 2, "sections"):
            guard var p = data.projects.values.first(where: { $0.sections.contains { $0.id == parts[1] } }) else { return .error(404, "Nicht gefunden.") }
            p.sections = p.sections.filter { $0.id != parts[1] }
            for var t in data.tasks.values where t.sectionId == parts[1] {
                t.sectionId = nil
                save(task: t)
            }
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("PATCH", 2, "labels"):
            guard var l = data.labels[parts[1]] else { return .error(404, "Nicht gefunden.") }
            for (key, value) in body.object ?? [:] {
                l.fields[key] = value
            }
            save(label: l)
            return .json(200, data.labels[l.id]!.json)
        case ("DELETE", 2, "labels"):
            guard data.labels[parts[1]] != nil else { return .error(404, "Nicht gefunden.") }
            data.labels.removeValue(forKey: parts[1])
            rev += 1
            deleted.append(("label", parts[1], rev))
            return .answer(204, Data())
        case ("DELETE", 4, "tasks") where parts[2] == "comments":
            guard var t = data.tasks[parts[1]] else { return .error(404, "Nicht gefunden.") }
            t.comments = t.comments.filter { $0.id != parts[3] }
            save(task: t)
            return .json(200, data.tasks[t.id]!.json)
        case ("POST", 3, "projects") where parts[2] == "sections":
            guard var p = data.projects[parts[1]] else { return .error(404, "Nicht gefunden.") }
            p.sections = p.sections + [DoSection(id: newID(), name: body["name"]?.string ?? "", sortOrder: p.sections.count)]
            save(project: p)
            return .json(200, data.projects[p.id]!.json)
        case ("POST", 1, "labels"):
            if data.labels.values.contains(where: { $0.name.caseInsensitiveCompare(body["name"]?.string ?? "") == .orderedSame }) {
                return .error(422, "Ein Label dieses Namens gibt es schon.", field: "name")
            }

            var l = DoLabel.new(name: body["name"]?.string ?? "", sortOrder: data.labels.count, by: "server")
            l.fields["id"] = .string(newID())
            save(label: l)
            return .json(200, data.labels[l.id]!.json)
        case ("POST", 1, "parse"):
            let result = QuickAddParser.parse(body["text"]?.string ?? "", data.parseContext(today: today, now: LocalTime(10, 0)!))
            return .json(200, ["content": .string(result.title), "dueDate": .optional(result.dueDate?.iso), "priority": .optional(result.priority),
                               "projectName": .optional(result.project), "labels": .array(result.labels.map(JSONValue.string)),
                               "marks": .array(result.tokens.map { ["start": .int(Int64($0.start)), "length": .int(Int64($0.length)),
                                                                    "kind": .string($0.kind.rawValue.prefix(1).uppercased() + $0.kind.rawValue.dropFirst())] })])
        default:
            return .error(404, "Nicht gefunden.")
        }
    }
}
