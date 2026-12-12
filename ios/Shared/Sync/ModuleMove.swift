import Foundation
import MatKit

/// The move of a ThixCloud list onto MatDo's module of its cloud, once (MatDesign `docs/PRODUCT-MODULES.md` sections 4 and 5): MatCloud moved the
/// account's items of the general sync into MatDo and answers their old keys (`GET legacy-ids`). This turns the snapshot of the list into the snapshot of a
/// MatDo list on MatCloud – without a network of its own, so it is tested by itself:
///
/// - **The ids**: every record gets MatDo's id – by `legacy-ids`; a record MatDo has under the same id (a list that was a MatDo list on this cloud
///   before); the inbox is MatDo's inbox; a project or label made here whose name MatDo already has is that one (no duplicate) – or, made here and never
///   pushed, `local-<old id>` until MatDo answers its create (the queue's `idMap`). The old ids stay in `idMap`, so `ListStore.currentID` finds the
///   record of a widget, a reminder or a shortcut under its new id.
/// - **What this device had not pushed** (`dirty`, against `bases`): replayed through MatDo's API by the queue – changed = `PATCH` with only the fields
///   changed against the base (no base: against MatDo's version), a check-off or reopen as MatDo's `complete`/`reopen`, new comments as comments; made here
///   = `POST` (a task with its old key as `clientId`: a lost answer never makes it twice, and MatCloud's import keeps the old key as the moved task's
///   `ClientId`, so a task the cloud already had is answered, not made again), with its sections, check-off and comments; deleted = `DELETE`. Projects and
///   labels go first (parents before children), then the sections, the tasks (parents first) and the deletes. `settings` is not replayed: the keywords are
///   MatDo's (`me.keywords`, changed in its web).
/// - **The records shown**: MatDo's full feed with these changes laid over it, until MatDo's answers and the next feed replace them.
enum ModuleMove {
    /// The fields of a task MatDo's `PATCH tasks/{id}` takes (the moves apart: `projectId`, `sectionId`, `parentId`).
    static let taskFields = ["content", "description", "priority", "dueDate", "dueTime", "recurrence", "recurrenceText", "deadlineDate", "sortOrder", "labels"]
    static let projectFields = ["name", "color", "parentId", "isFavorite", "isArchived", "sortOrder", "view"]
    /// The inbox keeps its name and is never moved or archived (MatDo 409 `inbox`).
    static let inboxFields = ["color", "isFavorite", "view"]
    static let labelFields = ["name", "color", "isFavorite", "sortOrder"]
    /// What a `POST tasks` never carries: the bookkeeping, what MatDo keeps itself, what has calls of its own.
    static let notInCreate: Set<String> = ["id", "revision", "updatedAt", "updatedBy", "createdAt", "comments", "completions", "formatVersion", "isCompleted",
                                           "completedAt", "assigneeId", "assigneeName", "source", "rotation", "clientId"]

    /// The snapshot after the move: `cloudModule`, MatDo's records with this device's changes over them, the queue that sends those, the cursor of the
    /// feed, the old ids in `idMap`; the state of the general sync emptied (`libraries` stays).
    static func plan(_ old: ListSnapshot, legacy: [LegacyID], feed: MatDoChanges, me: MatDoMe) -> ListSnapshot {
        var planner = Planner(old: old, legacy: legacy, feed: feed)
        planner.run()

        var result = old
        result.data = planner.data
        if result.data.settings == nil, let keywords = me.keywords {
            result.data.settings = DoSettings(fields: ["id": "settings", "keywords": keywords])
        }

        result.queue = planner.ops + old.queue
        for (from, to) in planner.renames where from != to {
            result.idMap[from] = to
        }

        result.cursor = feed.cursor
        result.me = me
        result.cloudModule = true
        result.latest = 0
        result.bases = [:]
        result.dirty = [:]
        result.linkBasics = false
        return result
    }

    private struct Planner {
        let old: ListSnapshot
        let feed: MatDoChanges
        var legacy: [String: [String: String]] = [:]
        let feedProjects: [String: DoProject]
        let feedLabels: [String: DoLabel]
        let feedTasks: [String: DoTask]

        var projects: [String: String] = [:]
        var sections: [String: String] = [:]
        var labels: [String: String] = [:]
        var tasks: [String: String] = [:]
        /// Projects and labels made here that are MatDo's of the same name: they become that one as it is (no create, no change).
        var byName: Set<String> = []
        var data = ListData()
        var ops: [PendingOp] = []

        var renames: [String: String] { projects.merging(labels) { a, _ in a }.merging(tasks) { a, _ in a } }

        init(old: ListSnapshot, legacy entries: [LegacyID], feed: MatDoChanges) {
            self.old = old
            self.feed = feed
            for entry in entries {
                legacy[entry.kind, default: [:]][entry.old] = entry.id
            }

            feedProjects = Dictionary(feed.projects.map { ($0.id, $0) }) { a, _ in a }
            feedLabels = Dictionary(feed.labels.map { ($0.id, $0) }) { a, _ in a }
            feedTasks = Dictionary(feed.tasks.map { ($0.id, $0) }) { a, _ in a }
        }

        func isDirty(_ collection: String, _ id: String) -> Bool {
            old.dirty[ListSnapshot.key(collection, id)] != nil
        }

        func base(_ collection: String, _ id: String) -> [String: JSONValue]? {
            old.bases[ListSnapshot.key(collection, id)]?.object
        }

        static func isLocal(_ id: String) -> Bool { PendingOp.isLocal(id) }

        // MARK: the ids

        mutating func mapIDs() {
            let inbox = feed.projects.first(where: \.isInbox)
            for project in old.data.projects.values {
                if let id = legacy["project"]?[project.id] ?? feedProjects[project.id]?.id {
                    projects[project.id] = id
                } else if project.isInbox, let inbox {
                    projects[project.id] = inbox.id
                } else if isDirty("projects", project.id) {
                    let same = feed.projects.first { !$0.isInbox && $0.teamId == nil && $0.name.caseInsensitiveCompare(project.name) == .orderedSame }
                    projects[project.id] = same?.id ?? PendingOp.localPrefix + project.id
                    if same != nil { byName.insert(project.id) }
                }
            }

            for project in old.data.projects.values {
                guard let target = projects[project.id] else { continue }
                let theirs = feedProjects[target]?.sections ?? []
                for section in project.sections {
                    if let id = legacy["section"]?[section.id] ?? theirs.first(where: { $0.id == section.id })?.id {
                        sections[section.id] = id
                    } else if let same = theirs.first(where: { $0.name.caseInsensitiveCompare(section.name) == .orderedSame }) {
                        sections[section.id] = same.id
                    } else if isDirty("projects", project.id) {
                        sections[section.id] = PendingOp.localPrefix + section.id
                    }
                }
            }

            for label in old.data.labels.values {
                if let id = legacy["label"]?[label.id] ?? feedLabels[label.id]?.id {
                    labels[label.id] = id
                } else if isDirty("labels", label.id) {
                    let same = feed.labels.first { $0.name.caseInsensitiveCompare(label.name) == .orderedSame }
                    labels[label.id] = same?.id ?? PendingOp.localPrefix + label.id
                    if same != nil { byName.insert(label.id) }
                }
            }

            for task in old.data.tasks.values {
                if let id = legacy["task"]?[task.id] ?? feedTasks[task.id]?.id {
                    tasks[task.id] = id
                } else if isDirty("tasks", task.id) {
                    tasks[task.id] = PendingOp.localPrefix + task.id
                }
            }
        }

        /// The id of a deleted record on MatDo (it has no local record any more).
        func deletedID(_ kind: String, _ id: String, feedHas: Bool) -> String? {
            legacy[kind]?[id] ?? (feedHas ? id : nil)
        }

        // MARK: the references, in MatDo's ids

        /// A task's fields with MatDo's ids: a reference to a record MatDo will never know goes (`null`; labels left out).
        func mapped(_ fields: [String: JSONValue]) -> [String: JSONValue] {
            var out = fields
            if let id = fields["id"]?.text { out["id"] = .optional(tasks[id] ?? id) }
            out["projectId"] = .optional(fields["projectId"]?.text.flatMap { projects[$0] })
            out["sectionId"] = .optional(fields["sectionId"]?.text.flatMap { sections[$0] })
            out["parentId"] = .optional(fields["parentId"]?.text.flatMap { tasks[$0] })
            if let list = fields["labels"]?.array {
                out["labels"] = .array(list.compactMap { $0.text.flatMap { labels[$0] } }.map(JSONValue.string))
            }

            return out
        }

        func mappedProject(_ fields: [String: JSONValue]) -> [String: JSONValue] {
            var out = fields
            if let id = fields["id"]?.text { out["id"] = .optional(projects[id] ?? id) }
            out["parentId"] = .optional(fields["parentId"]?.text.flatMap { projects[$0] })
            if let list = fields["sections"]?.array {
                out["sections"] = .array(list.map { entry in
                    guard var section = entry.object, let id = section["id"]?.text else { return entry }
                    section["id"] = .optional(sections[id] ?? id)
                    return .object(section)
                })
            }

            return out
        }

        static func same(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
            let a = a ?? .null
            let b = b ?? .null
            if let x = a.double, let y = b.double {
                return x == y
            }

            return a == b
        }

        static func diff(_ mine: [String: JSONValue], _ theirs: [String: JSONValue], _ keys: [String]) -> [String: JSONValue] {
            var out: [String: JSONValue] = [:]
            for key in keys where !same(mine[key], theirs[key]) {
                out[key] = mine[key] ?? .null
            }

            return out
        }

        /// Where a task moved (`projectId`, `sectionId`, `parentId` in MatDo's ids): a sub-task moved along with its parent sends nothing (MatDo moves
        /// it; a `projectId` of its own would take it off its parent), nor does one whose project MatDo will never know.
        static func moves(_ mine: [String: JSONValue], _ theirs: [String: JSONValue]) -> [String: JSONValue] {
            let moved = ["projectId", "sectionId", "parentId"].filter { !same(mine[$0], theirs[$0]) }
            guard !moved.isEmpty, mine["projectId"] != .null else { return [:] }
            if moved.contains("parentId") {
                if mine["parentId"] == .null {
                    return ["parentId": .null, "projectId": mine["projectId"] ?? .null, "sectionId": mine["sectionId"] ?? .null]
                }

                return ["parentId": mine["parentId"] ?? .null]
            }

            guard mine["parentId"] == .null else { return [:] }
            return ["projectId": mine["projectId"] ?? .null, "sectionId": mine["sectionId"] ?? .null, "parentId": .null]
        }

        // MARK: the plan

        mutating func run() {
            mapIDs()

            // MatDo's records first, this device's changes over them
            feed.projects.forEach { data.projects[$0.id] = $0 }
            feed.labels.forEach { data.labels[$0.id] = $0 }
            feed.tasks.forEach { data.tasks[$0.id] = $0 }
            data.settings = feed.settings

            planProjects()
            planLabels()
            planTasks()
            planDeletes()
        }

        func depth(_ id: String, parent: (String) -> String?) -> Int {
            var depth = 0
            var seen: Set<String> = [id]
            var current = parent(id)
            while let step = current, seen.insert(step).inserted {
                depth += 1
                current = parent(step)
            }

            return depth
        }

        func order(_ id: String, _ target: String, parent: (String) -> String?) -> Order {
            Order(depth: depth(id, parent: parent), made: Self.isLocal(target) ? 1 : 0, id: id)
        }

        struct Order: Comparable {
            var depth: Int
            var made: Int
            var id: String

            static func < (a: Order, b: Order) -> Bool {
                (a.depth, a.made, a.id) < (b.depth, b.made, b.id)
            }
        }

        mutating func planProjects() {
            // parents first; at each depth the changes, then what is made here, by the old id (the same order every time)
            let changed = old.data.projects.values.filter { isDirty("projects", $0.id) && projects[$0.id] != nil }
                .map { (record: $0, order: order($0.id, projects[$0.id]!) { old.data.projects[$0]?.parentId }) }
                .sorted { $0.order < $1.order }.map(\.record)
            var sectionOps: [PendingOp] = []
            for project in changed {
                let target = projects[project.id]!
                let mine = mappedProject(project.fields)
                if Self.isLocal(target) {
                    var body: [String: JSONValue] = [:]
                    for key in projectFields where mine[key] != nil && mine[key] != .null {
                        body[key] = mine[key]
                    }

                    body["sections"] = .array(project.sections.map { ["name": .string($0.name), "sortOrder": .int(Int64($0.sortOrder))] })
                    ops.append(PendingOp(method: "POST", path: "projects", body: .object(body), kind: .project, localID: target))
                    data.projects[target] = DoProject(fields: mine)
                    continue
                }

                let based = base("projects", project.id)
                let theirs = based.map(mappedProject) ?? feedProjects[target]?.fields ?? [:]
                let inbox = project.isInbox || feedProjects[target]?.isInbox == true
                // an inbox this device never pushed (the sync just switched on) is not sent: MatDo's inbox stays as it is
                let patch = (inbox && based == nil) || byName.contains(project.id) ? [:] : Self.diff(mine, theirs, inbox ? inboxFields : projectFields)
                if !patch.isEmpty {
                    ops.append(PendingOp(method: "PATCH", path: "projects/\(target)", body: .object(patch), kind: .project))
                }

                // the sections: made here, renamed or moved, deleted here
                let theirSections = (theirs["sections"]?.array ?? []).compactMap { $0.object.map(DoSection.init(fields:)) }
                for section in project.sections {
                    guard let id = sections[section.id] else { continue }
                    if Self.isLocal(id) {
                        sectionOps.append(PendingOp(method: "POST", path: "projects/\(target)/sections",
                                                    body: ["name": .string(section.name), "sortOrder": .int(Int64(section.sortOrder))], kind: .project, localID: id))
                    } else if let before = theirSections.first(where: { $0.id == id }) {
                        var change: [String: JSONValue] = [:]
                        if before.name != section.name { change["name"] = .string(section.name) }
                        if before.sortOrder != section.sortOrder { change["sortOrder"] = .int(Int64(section.sortOrder)) }
                        if !change.isEmpty {
                            sectionOps.append(PendingOp(method: "PATCH", path: "sections/\(id)", body: .object(change), kind: .project))
                        }
                    }
                }

                let kept = Set(project.sections.compactMap { sections[$0.id] })
                for section in theirSections where !Self.isLocal(section.id) && !kept.contains(section.id) && based != nil {
                    sectionOps.append(PendingOp(method: "DELETE", path: "sections/\(section.id)", kind: .project))
                }

                var shown = feedProjects[target] ?? DoProject(fields: mine)
                for (key, value) in patch { shown.fields[key] = value }
                shown.fields["sections"] = mine["sections"]
                data.projects[target] = shown
            }

            ops += sectionOps
        }

        mutating func planLabels() {
            for label in old.data.labels.values where isDirty("labels", label.id) && !byName.contains(label.id) {
                guard let target = labels[label.id] else { continue }
                var mine = label.fields
                mine["id"] = .string(target)
                if Self.isLocal(target) {
                    var body: [String: JSONValue] = [:]
                    for key in labelFields where mine[key] != nil && mine[key] != .null {
                        body[key] = mine[key]
                    }

                    ops.append(PendingOp(method: "POST", path: "labels", body: .object(body), kind: .label, localID: target))
                    data.labels[target] = DoLabel(fields: mine)
                    continue
                }

                let theirs = base("labels", label.id) ?? feedLabels[target]?.fields ?? [:]
                let patch = Self.diff(mine, theirs, labelFields)
                guard !patch.isEmpty else { continue }
                ops.append(PendingOp(method: "PATCH", path: "labels/\(target)", body: .object(patch), kind: .label))
                var shown = feedLabels[target] ?? DoLabel(fields: mine)
                for (key, value) in patch { shown.fields[key] = value }
                data.labels[target] = shown
            }
        }

        mutating func planTasks() {
            let changed = old.data.tasks.values.filter { isDirty("tasks", $0.id) && tasks[$0.id] != nil }
                .map { (record: $0, order: order($0.id, tasks[$0.id]!) { old.data.tasks[$0]?.parentId }) }
                .sorted { $0.order < $1.order }.map(\.record)
            let inbox = data.inbox?.id
            for task in changed {
                let target = tasks[task.id]!
                var mine = mapped(task.fields)
                if Self.isLocal(target) {
                    var body: [String: JSONValue] = [:]
                    for (key, value) in mine where !notInCreate.contains(key) {
                        if ["projectId", "sectionId", "parentId"].contains(key) && value == .null { continue }
                        body[key] = value
                    }

                    // the old key as clientId: the same one whenever this is sent again, and MatCloud's import stored it as the ClientId of the task it
                    // moved – a create of a task the cloud already had (not in legacy-ids any more) answers that task instead of making a second
                    body["clientId"] = .string(UUID(uuidString: task.id).map { _ in task.id } ?? Format.newID())
                    ops.append(PendingOp(method: "POST", path: "tasks", body: .object(body), kind: .task, localID: target))
                    if let based = base("tasks", task.id) {
                        // the cloud had it (not in legacy-ids any more): MatDo answers the create with the task it moved, as it was – what this device
                        // changed against the base follows as a PATCH, its check-offs and comments counted against the base too
                        let theirs = mapped(based)
                        var patch = Self.diff(mine, theirs, taskFields)
                        patch.merge(Self.moves(mine, theirs)) { _, new in new }
                        let before = Set(task.completionIDs(in: based))
                        let now = Set(task.completions.map(\.id))
                        var checks: [PendingOp] = []
                        for _ in now.subtracting(before) { checks.append(PendingOp(method: "POST", path: "tasks/\(target)/complete", kind: .task)) }
                        for _ in before.subtracting(now) { checks.append(PendingOp(method: "POST", path: "tasks/\(target)/reopen", kind: .task)) }
                        if !checks.isEmpty {
                            patch.removeValue(forKey: "dueDate")
                            patch.removeValue(forKey: "deadlineDate")
                        }

                        if !patch.isEmpty {
                            ops.append(PendingOp(method: "PATCH", path: "tasks/\(target)", body: .object(patch), kind: .task))
                        }

                        ops += checks
                        let known = Set((based["comments"]?.array ?? []).compactMap { $0["id"]?.text })
                        for comment in task.comments where !known.contains(comment.id) {
                            ops.append(PendingOp(method: "POST", path: "tasks/\(target)/comments", body: ["text": .string(comment.text)], kind: .task))
                        }
                    } else {
                        if task.isCompleted {
                            ops.append(PendingOp(method: "POST", path: "tasks/\(target)/complete", kind: .task))
                        }

                        for comment in task.comments {
                            ops.append(PendingOp(method: "POST", path: "tasks/\(target)/comments", body: ["text": .string(comment.text)], kind: .task))
                        }
                    }

                    if mine["projectId"] == .null { mine["projectId"] = .optional(inbox) }
                    data.tasks[target] = DoTask(fields: mine)
                    continue
                }

                let based = base("tasks", task.id)
                let feedTask = feedTasks[target]
                let theirs = based.map(mapped) ?? feedTask?.fields ?? [:]
                var patch = Self.diff(mine, theirs, taskFields)

                patch.merge(Self.moves(mine, theirs)) { _, new in new }

                // a check-off or reopen: MatDo's own (history, repetition); the dates it moves are not sent
                var checks: [PendingOp] = []
                if based != nil {
                    let before = Set(task.completionIDs(in: based))
                    let now = Set(task.completions.map(\.id))
                    let added = now.subtracting(before).count
                    let removed = before.subtracting(now).count
                    for _ in 0..<added { checks.append(PendingOp(method: "POST", path: "tasks/\(target)/complete", kind: .task)) }
                    for _ in 0..<removed { checks.append(PendingOp(method: "POST", path: "tasks/\(target)/reopen", kind: .task)) }
                } else if let feedTask, feedTask.isCompleted != task.isCompleted {
                    checks.append(PendingOp(method: "POST", path: "tasks/\(target)/\(task.isCompleted ? "complete" : "reopen")", kind: .task))
                }

                if !checks.isEmpty {
                    patch.removeValue(forKey: "dueDate")
                    patch.removeValue(forKey: "deadlineDate")
                }

                if !patch.isEmpty {
                    ops.append(PendingOp(method: "PATCH", path: "tasks/\(target)", body: .object(patch), kind: .task))
                }

                ops += checks

                // comments: new ones are written, one deleted here goes (MatDo's comment of the same text)
                let theirComments = (theirs["comments"]?.array ?? []).compactMap { $0.object.map(DoComment.init(fields:)) }
                let known = based != nil ? Set(theirComments.map(\.id)) : []
                let theirTexts = based == nil ? theirComments.map(\.text) : []
                for comment in task.comments where !known.contains(comment.id) && !theirTexts.contains(comment.text) {
                    ops.append(PendingOp(method: "POST", path: "tasks/\(target)/comments", body: ["text": .string(comment.text)], kind: .task))
                }

                if based != nil {
                    var available = feedTask?.comments ?? []
                    let kept = Set(task.comments.map(\.id))
                    for comment in theirComments where !kept.contains(comment.id) {
                        if let index = available.firstIndex(where: { $0.text == comment.text }) {
                            ops.append(PendingOp(method: "DELETE", path: "tasks/\(target)/comments/\(available[index].id)", kind: .task))
                            available.remove(at: index)
                        }
                    }
                }

                if mine["projectId"] == .null { mine["projectId"] = .optional(feedTask?.projectId ?? inbox) }
                mine["revision"] = .int(min(task.revision, feedTask?.revision ?? task.revision))
                data.tasks[target] = DoTask(fields: mine)
            }
        }

        mutating func planDeletes() {
            for key in old.dirty.keys.sorted() {
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                let id = parts[1]
                switch parts[0] {
                case "tasks" where old.data.tasks[id] == nil:
                    guard let target = deletedID("task", id, feedHas: feedTasks[id] != nil), data.tasks[target] != nil else { continue }
                    ops.append(PendingOp(method: "DELETE", path: "tasks/\(target)", kind: .none))
                    _ = data.deleteTask(target)
                case "projects" where old.data.projects[id] == nil:
                    guard let target = deletedID("project", id, feedHas: feedProjects[id] != nil), let project = data.projects[target], !project.isInbox else { continue }
                    ops.append(PendingOp(method: "DELETE", path: "projects/\(target)", kind: .none))
                    data.projects.removeValue(forKey: target)
                    for task in data.tasks.values where task.projectId == target { data.tasks.removeValue(forKey: task.id) }
                case "labels" where old.data.labels[id] == nil:
                    guard let target = deletedID("label", id, feedHas: feedLabels[id] != nil), data.labels[target] != nil else { continue }
                    ops.append(PendingOp(method: "DELETE", path: "labels/\(target)", kind: .none))
                    data.labels.removeValue(forKey: target)
                    for var task in data.tasks.values where task.labels.contains(target) {
                        task.labels = task.labels.filter { $0 != target }
                        data.tasks[task.id] = task
                    }
                default:
                    break
                }
            }
        }
    }
}

private extension DoTask {
    /// The ids of the check-offs of the version a base had.
    func completionIDs(in base: [String: JSONValue]?) -> [String] {
        (base?["completions"]?.array ?? []).compactMap { $0["id"]?.text }
    }
}
