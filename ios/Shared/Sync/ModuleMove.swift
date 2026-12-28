import Foundation
import MatKit

/// The move of a MatCloud list onto MatDo's module of its cloud, once (MatDesign `docs/PRODUCT-MODULES.md` sections 4 and 5): MatCloud moved the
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
/// - **An old state of this iPhone never goes over a newer one**: MatCloud's move gave every record its own time, so a later time alone says little; together
///   with a value that is not the base's any more it means that somebody changed it in MatDo later. Then theirs stays: that field is not sent, a record deleted
///   here stays, a check-off is not made a second time. Without a base the later version counts as a whole.
/// - **The records shown**: MatDo's full feed with these changes laid over it, until MatDo's answers and the next feed replace them.
enum ModuleMove {
    /// The fields of a task MatDo's `PATCH tasks/{id}` takes (the moves apart: `projectId`, `sectionId`, `parentId`).
    static let taskFields = ["content", "description", "priority", "dueDate", "dueTime", "durationMinutes", "plannedAt", "recurrence", "recurrenceText", "deadlineDate", "sortOrder", "labels"]
    static let projectFields = ["name", "color", "parentId", "isFavorite", "isArchived", "sortOrder", "view"]
    /// The inbox keeps its name and is never moved or archived (MatDo 409 `inbox`).
    static let inboxFields = ["color", "isFavorite", "view"]
    static let labelFields = ["name", "color", "isFavorite", "sortOrder"]
    /// What a `POST tasks` never carries: the bookkeeping, what MatDo keeps itself, what has calls of its own.
    static let notInCreate: Set<String> = ["id", "revision", "updatedAt", "updatedBy", "createdAt", "comments", "completions", "formatVersion", "isCompleted",
                                           "completedAt", "assigneeId", "assigneeName", "source", "rotation", "clientId",
                                           "attachments"]

    /// The snapshot after the move: `cloudModule`, MatDo's records with this device's changes over them, the queue that sends those, the cursor of the
    /// feed, the old ids in `idMap`; the state of the general sync emptied (`libraries` stays).
    /// - Parameter changed: when the records were changed here, where their own time does not say it.
    static func plan(_ old: ListSnapshot, legacy: [LegacyID], feed: MatDoChanges, me: MatDoMe, changed: [String: Date] = [:]) -> ListSnapshot {
        var planner = Planner(old: old, legacy: legacy, feed: feed, changed: changed)
        planner.run()

        var result = old
        result.data = planner.data
        if result.data.settings == nil, let keywords = me.keywords {
            result.data.settings = DoSettings(fields: ["id": "settings", "keywords": keywords])
        }

        result.queue = planner.ops + old.queue
        for (from, to) in planner.renames where from != to && Int64(from) == nil {
            result.idMap[from] = to
        }

        result.cursor = feed.cursor
        result.me = me
        result.cloudModule = true
        result.latest = 0
        result.bases = [:]
        result.dirty = [:]
        result.tooLong = [:]
        result.basesOf = nil
        result.linkBasics = false
        return result
    }

    private struct Planner {
        let old: ListSnapshot
        let feed: MatDoChanges
        let changed: [String: Date]
        var legacy: [String: [String: String]] = [:]
        let feedProjects: [String: DoProject]
        let feedLabels: [String: DoLabel]
        let feedTasks: [String: DoTask]
        /// The tasks MatCloud moved.
        let movedTasks: Set<String>

        var projects: [String: String] = [:]
        var sections: [String: String] = [:]
        var labels: [String: String] = [:]
        var tasks: [String: String] = [:]
        /// Projects and labels made here that are MatDo's of the same name: they become that one as it is (no create, no change).
        var byName: Set<String> = []
        var data = ListData()
        var ops: [PendingOp] = []

        var renames: [String: String] { projects.merging(sections) { a, _ in a }.merging(labels) { a, _ in a }.merging(tasks) { a, _ in a } }

        init(old: ListSnapshot, legacy entries: [LegacyID], feed: MatDoChanges, changed: [String: Date]) {
            self.old = old
            self.changed = changed
            self.feed = feed
            for entry in entries {
                legacy[entry.kind, default: [:]][entry.old] = entry.id
            }

            feedProjects = Dictionary(feed.projects.map { ($0.id, $0) }) { a, _ in a }
            feedLabels = Dictionary(feed.labels.map { ($0.id, $0) }) { a, _ in a }
            feedTasks = Dictionary(feed.tasks.map { ($0.id, $0) }) { a, _ in a }
            movedTasks = Set(entries.filter { $0.kind == "task" }.map(\.id))
        }

        func isDirty(_ collection: String, _ id: String) -> Bool {
            old.dirty[ListSnapshot.key(collection, id)] != nil
        }

        func base(_ collection: String, _ id: String) -> [String: JSONValue]? {
            old.bases[ListSnapshot.key(collection, id)]?.object
        }

        static func isLocal(_ id: String) -> Bool { PendingOp.isLocal(id) }

        /// The id of what was made here until MatDo answers.
        static func local(_ id: String) -> String { UUID(uuidString: id) == nil ? PendingOp.newLocalID() : PendingOp.localPrefix + id }

        // MARK: what somebody changed in MatDo later

        /// When the record was changed here (a deleted one: when it was deleted).
        func moment(_ collection: String, _ id: String, _ fields: [String: JSONValue]? = nil) -> Date {
            let key = ListSnapshot.key(collection, id)
            return changed[key] ?? fields?["updatedAt"]?.string.flatMap(ISODate.parse) ?? old.dirty[key] ?? .distantPast
        }

        static func isNewer<R: Record>(_ there: R?, than moment: Date) -> Bool {
            there?.updatedAt.map { $0 > moment } ?? false
        }

        /// The fields in which MatDo's version is not the base any more (the base with MatDo's ids).
        static func changedThere(_ base: [String: JSONValue], _ there: [String: JSONValue], _ keys: [String]) -> Set<String> {
            func plain(_ value: JSONValue?) -> JSONValue? {
                if value?.string == "" { return .null }
                // the order of the labels says nothing
                if let list = value?.array { return .array(list.compactMap(\.text).sorted().map(JSONValue.string)) }
                return value
            }

            return Set(keys.filter { !same(plain(base[$0]), plain(there[$0])) })
        }

        static let places = ["projectId", "sectionId", "parentId"]

        /// MatDo's entry of a check-off: the move kept its moment and its date.
        static func match(_ entry: DoCompletion, in entries: [DoCompletion]) -> DoCompletion? {
            entries.first { other in
                other.id == entry.id || other.dueDate == entry.dueDate && abs((other.at ?? .distantPast).timeIntervalSince(entry.at ?? .distantFuture)) < 1
            }
        }

        /// The same record under the same id: a list that was a MatDo list on this cloud before. In another account the number is somebody else's record.
        static func isSame(_ a: [String: JSONValue], _ b: [String: JSONValue]) -> Bool {
            if let x = a["createdAt"]?.string.flatMap(ISODate.parse), let y = b["createdAt"]?.string.flatMap(ISODate.parse) {
                return abs(x.timeIntervalSince(y)) < 1
            }

            let name = (a["content"] ?? a["name"])?.string ?? ""
            return !name.isEmpty && name.isSameName(as: (b["content"] ?? b["name"])?.string ?? "")
        }

        // MARK: the ids

        mutating func mapIDs() {
            let inbox = feed.projects.first(where: \.isInbox)
            for project in old.data.projects.values {
                if let id = legacy["project"]?[project.id] ?? feedProjects[project.id].flatMap({ Self.isSame($0.fields, project.fields) ? $0.id : nil }) {
                    projects[project.id] = id
                } else if project.isInbox, let inbox {
                    projects[project.id] = inbox.id
                } else if isDirty("projects", project.id) {
                    let same = feed.projects.first { !$0.isInbox && $0.teamId == nil && $0.name.caseInsensitiveCompare(project.name) == .orderedSame }
                    projects[project.id] = same?.id ?? Self.local(project.id)
                    if same != nil { byName.insert(project.id) }
                }
            }

            for project in old.data.projects.values {
                guard let target = projects[project.id] else { continue }
                let theirs = feedProjects[target]?.sections ?? []
                for section in project.sections {
                    if let id = legacy["section"]?[section.id] ?? theirs.first(where: { target == project.id && $0.id == section.id })?.id {
                        sections[section.id] = id
                    } else if let same = theirs.first(where: { $0.name.caseInsensitiveCompare(section.name) == .orderedSame }) {
                        sections[section.id] = same.id
                    } else if isDirty("projects", project.id) {
                        sections[section.id] = Self.local(section.id)
                    }
                }
            }

            for label in old.data.labels.values {
                if let id = legacy["label"]?[label.id] ?? feedLabels[label.id].flatMap({ Self.isSame($0.fields, label.fields) ? $0.id : nil }) {
                    labels[label.id] = id
                } else if isDirty("labels", label.id) {
                    let same = feed.labels.first { $0.name.caseInsensitiveCompare(label.name) == .orderedSame }
                    labels[label.id] = same?.id ?? Self.local(label.id)
                    if same != nil { byName.insert(label.id) }
                }
            }

            for task in old.data.tasks.values {
                if let id = legacy["task"]?[task.id] ?? feedTasks[task.id].flatMap({ Self.isSame($0.fields, task.fields) ? $0.id : nil }) {
                    tasks[task.id] = id
                } else if isDirty("tasks", task.id) {
                    tasks[task.id] = Self.local(task.id)
                }
            }
        }

        /// The id of a deleted record on MatDo (it has no local record any more).
        func deletedID<R: Record>(_ kind: String, _ id: String, _ there: R?) -> String? {
            legacy[kind]?[id] ?? there.flatMap { there in base(kind + "s", id).map { Self.isSame($0, there.fields) } == true ? id : nil }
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
                let keys = inbox ? inboxFields : projectFields
                let isNewer = Self.isNewer(feedProjects[target], than: moment("projects", project.id, project.fields))
                var patch = (inbox || isNewer) && based == nil || byName.contains(project.id) ? [:] : Self.diff(mine, theirs, keys)
                if isNewer, based != nil, let there = feedProjects[target] {
                    for key in Self.changedThere(theirs, there.fields, keys) { patch.removeValue(forKey: key) }
                }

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
                        let there = isNewer ? feedProjects[target]?.sections.first { $0.id == id } : nil
                        if before.name != section.name, there.map({ $0.name == before.name }) != false { change["name"] = .string(section.name) }
                        if before.sortOrder != section.sortOrder, there.map({ $0.sortOrder == before.sortOrder }) != false { change["sortOrder"] = .int(Int64(section.sortOrder)) }
                        if !change.isEmpty {
                            sectionOps.append(PendingOp(method: "PATCH", path: "sections/\(id)", body: .object(change), kind: .project))
                        }
                    }
                }

                let kept = Set(project.sections.compactMap { sections[$0.id] })
                var gone: Set<String> = []
                for section in theirSections where !Self.isLocal(section.id) && !kept.contains(section.id) && based != nil {
                    // renamed in MatDo since, or a task was put into it: it stays
                    if isNewer, feedProjects[target]?.sections.first(where: { $0.id == section.id })?.name != section.name { continue }
                    if feed.tasks.contains(where: { $0.sectionId == section.id && isMadeThere($0, after: moment("projects", project.id, project.fields)) }) { continue }
                    gone.insert(section.id)
                    sectionOps.append(PendingOp(method: "DELETE", path: "sections/\(section.id)", kind: .project))
                }

                var shown = feedProjects[target] ?? DoProject(fields: mine)
                for (key, value) in patch { shown.fields[key] = value }
                let mySections = DoProject(fields: mine).sections
                let there = feedProjects[target]?.sections ?? []
                // MatDo's, those of here in the place of the same ones, and what was made here
                shown.sections = there.filter { !gone.contains($0.id) }.map { section in
                    guard sectionOps.contains(where: { $0.method == "PATCH" && $0.path == "sections/\(section.id)" }) else { return section }
                    return mySections.first { $0.id == section.id } ?? section
                } + mySections.filter { mine in !there.contains { $0.id == mine.id } && (Self.isLocal(mine.id) || feedProjects[target] == nil) }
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

                let based = base("labels", label.id)
                let theirs = based ?? feedLabels[target]?.fields ?? [:]
                var patch = Self.diff(mine, theirs, labelFields)
                if let there = feedLabels[target], Self.isNewer(there, than: moment("labels", label.id, label.fields)) {
                    let stay = based.map { Self.changedThere($0, there.fields, labelFields) } ?? Set(labelFields)
                    patch = patch.filter { !stay.contains($0.key) }
                }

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
                        for entry in task.completions.reversed() where !before.contains(entry.id) { checks.append(Self.checkOff(target, entry)) }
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
                            ops.append(Self.write(comment, on: target, there: []))
                        }
                    } else {
                        if task.isCompleted {
                            ops.append(Self.checkOff(target, task.completions.first ?? DoCompletion(at: task.updatedAt ?? Date(), by: "", dueDate: task.dueDate, nextDue: nil)))
                        }

                        for comment in task.comments {
                            ops.append(Self.write(comment, on: target, there: []))
                        }
                    }

                    if mine["projectId"] == .null { mine["projectId"] = .optional(inbox) }
                    var shown = DoTask(fields: mine)
                    shown.completions = shown.completions.map(Self.madeHere)
                    shown.comments = shown.comments.map(Self.madeHere)
                    data.tasks[target] = shown
                    continue
                }

                planChange(task, target, mine)
            }
        }

        static func madeHere(_ entry: DoCompletion) -> DoCompletion {
            var entry = entry
            entry.fields["id"] = .string(local(entry.id))
            return entry
        }

        static func madeHere(_ comment: DoComment) -> DoComment {
            var comment = comment
            comment.fields["id"] = .string(local(comment.id))
            return comment
        }

        /// A check-off made here, as `ListStore.complete` sends it: for which date and on which day it was.
        static func checkOff(_ target: String, _ entry: DoCompletion, there: [DoCompletion]? = nil) -> PendingOp {
            var op = PendingOp(method: "POST", path: "tasks/\(target)/complete", kind: .task, localID: madeHere(entry).id)
            op.day = entry.at.map { LocalDate($0) }
            op.madeAt = entry.at
            op.due = entry.dueDate
            op.known = there?.map(\.id)
            return op
        }

        static func write(_ comment: DoComment, on target: String, there: [DoComment]) -> PendingOp {
            PendingOp(method: "POST", path: "tasks/\(target)/comments", body: ["text": .string(comment.text)], kind: .task, localID: madeHere(comment).id,
                      madeAt: comment.createdAt, known: there.filter { $0.text == comment.text }.map(\.id))
        }

        /// A task MatDo has: only what was changed here, and nothing over what somebody changed there later.
        private mutating func planChange(_ task: DoTask, _ target: String, _ mine: [String: JSONValue]) {
            let based = base("tasks", task.id)
            let there = feedTasks[target]
            let theirs = based.map(mapped) ?? there?.fields ?? [:]
            let moment = self.moment("tasks", task.id, task.fields)
            let isNewer = Self.isNewer(there, than: moment)
            let keepsAll = based == nil && isNewer
            let stay = isNewer && based != nil ? Self.changedThere(theirs, there?.fields ?? [:], taskFields + Self.places) : []
            let movedThere = !stay.isDisjoint(with: Self.places)

            // a check-off or reopen: MatDo's own (history, repetition); the dates it moves are not sent
            var checks: [PendingOp] = []
            var completions = there?.completions ?? task.completions
            if let based {
                let before = (based["completions"]?.array ?? []).compactMap { $0.object.map(DoCompletion.init(fields:)) }
                let known = Set(before.map(\.id))
                let kept = Set(task.completions.map(\.id))
                // made in MatDo since: the same date is not done a second time
                let since = (there?.completions ?? []).filter { Self.match($0, in: before) == nil }
                for entry in task.completions.reversed() where !known.contains(entry.id) {
                    if there?.isCompleted == true && task.isCompleted || since.contains(where: { $0.dueDate == entry.dueDate }) { continue }
                    checks.append(Self.checkOff(target, entry, there: there?.completions ?? []))
                    if there != nil { completions.insert(Self.madeHere(entry), at: 0) }
                }

                for entry in before where !kept.contains(entry.id) {
                    var op = PendingOp(method: "POST", path: "tasks/\(target)/reopen", kind: .task, madeAt: moment, due: entry.dueDate)
                    if there != nil {
                        // MatDo takes back the newest one: only when that is still the one meant
                        guard let newest = completions.first, !Self.isLocal(newest.id), Self.match(entry, in: [newest]) != nil else { continue }
                        op.taken = newest.id
                        completions.removeFirst()
                    }

                    checks.append(op)
                }
            } else if let there, !isNewer, there.isCompleted != task.isCompleted {
                if task.isCompleted {
                    let entry = task.completions.first ?? DoCompletion(at: moment, by: "", dueDate: task.dueDate, nextDue: nil)
                    checks.append(Self.checkOff(target, entry, there: there.completions))
                    completions.insert(Self.madeHere(entry), at: 0)
                } else {
                    checks.append(PendingOp(method: "POST", path: "tasks/\(target)/reopen", kind: .task, madeAt: moment, due: there.completions.first?.dueDate,
                                            taken: there.completions.first?.id))
                }
            }

            var patch: [String: JSONValue] = [:]
            if !keepsAll {
                patch = Self.diff(mine, theirs, taskFields)
                if !movedThere { patch.merge(Self.moves(mine, theirs)) { _, new in new } }
                patch = patch.filter { !stay.contains($0.key) }
                let isChecked = Set(task.completions.map(\.id)) != Set(task.completionIDs(in: based)) && based != nil || !checks.isEmpty
                if isChecked {
                    patch.removeValue(forKey: "dueDate")
                    patch.removeValue(forKey: "deadlineDate")
                }
            }

            if !patch.isEmpty {
                ops.append(PendingOp(method: "PATCH", path: "tasks/\(target)", body: .object(patch), kind: .task))
            }

            ops += checks

            // comments: new ones are written, one deleted here goes (MatDo's comment of the same text)
            let theirComments = (theirs["comments"]?.array ?? []).compactMap { $0.object.map(DoComment.init(fields:)) }
            let known = based != nil ? Set(theirComments.map(\.id)) : []
            let theirTexts = based == nil ? theirComments.map(\.text) : []
            var comments = there?.comments ?? task.comments.filter { known.contains($0.id) }
            if based != nil, there != nil {
                let kept = Set(task.comments.map(\.id))
                for comment in theirComments where !kept.contains(comment.id) {
                    if let index = comments.firstIndex(where: { $0.text == comment.text }) {
                        ops.append(PendingOp(method: "DELETE", path: "tasks/\(target)/comments/\(comments[index].id)", kind: .task))
                        comments.remove(at: index)
                    }
                }
            }

            for comment in task.comments where !known.contains(comment.id) && !theirTexts.contains(comment.text) {
                ops.append(Self.write(comment, on: target, there: there?.comments ?? []))
                comments.append(Self.madeHere(comment))
            }

            // shown until MatDo answers: its own version with what goes there
            var shown = there ?? DoTask(fields: mine)
            for (key, value) in patch { shown.fields[key] = value }
            if !movedThere, !keepsAll, mine["projectId"] != .null {
                for key in Self.places { shown.fields[key] = mine[key] ?? .null }
            }

            if !checks.isEmpty {
                for key in ["isCompleted", "completedAt"] + (stay.contains("dueDate") ? [] : ["dueDate", "deadlineDate"]) { shown.fields[key] = mine[key] ?? .null }
            }

            shown.completions = completions
            shown.comments = comments
            if shown.projectId == nil { shown.projectId = data.inbox?.id }
            data.tasks[target] = shown
        }

        /// Made in MatDo after that moment (a record that was moved is an old one).
        func isMadeThere(_ task: DoTask, after moment: Date) -> Bool {
            !movedTasks.contains(task.id) && (task.fields["createdAt"]?.string.flatMap(ISODate.parse) ?? .distantPast) > moment
        }

        /// A record deleted here was changed in MatDo after that: it stays. Its place in the order is no change.
        func isKept<R: Record>(_ collection: String, _ id: String, _ there: R, _ keys: [String]) -> Bool {
            guard let based = base(collection, id), Self.isNewer(there, than: moment(collection, id)) else { return false }
            let mine = collection == "tasks" ? mapped(based) : collection == "projects" ? mappedProject(based) : based
            return !Self.changedThere(mine, there.fields, keys.filter { $0 != "sortOrder" }).isEmpty
        }

        func isKept(task id: String, _ target: String) -> Bool {
            guard let there = feedTasks[target] else { return false }
            if isKept("tasks", id, there, taskFields + Self.places + ["isCompleted"]) { return true }
            guard let based = base("tasks", id), Self.isNewer(there, than: moment("tasks", id)) else { return false }
            return there.comments.count > (based["comments"]?.array?.count ?? 0) || there.completions.count > (based["completions"]?.array?.count ?? 0)
        }

        mutating func planDeletes() {
            // what is kept keeps the tasks above it and its project: a delete takes along everything below
            let deleted = old.dirty.keys.filter { $0.hasPrefix("tasks/") }.map { String($0.dropFirst("tasks/".count)) }.filter { old.data.tasks[$0] == nil }
            var stays: Set<String> = []
            for id in deleted {
                if let target = deletedID("task", id, feedTasks[id]), isKept(task: id, target) { stays.insert(target) }
            }

            func holds(_ id: String, project: Bool, since moment: Date) -> Bool {
                feed.tasks.contains { task in
                    guard stays.contains(task.id) || isMadeThere(task, after: moment) else { return false }
                    if project { return task.projectId == id }
                    var above = task.parentId
                    for _ in 0 ..< 20 {
                        guard let step = above else { return false }
                        if step == id { return true }
                        above = feedTasks[step]?.parentId
                    }

                    return false
                }
            }

            for key in old.dirty.keys.sorted() {
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                let id = parts[1]
                switch parts[0] {
                case "tasks" where old.data.tasks[id] == nil:
                    guard let target = deletedID("task", id, feedTasks[id]), data.tasks[target] != nil, !stays.contains(target),
                          !holds(target, project: false, since: moment("tasks", id)) else { continue }
                    ops.append(PendingOp(method: "DELETE", path: "tasks/\(target)", kind: .none))
                    _ = data.deleteTask(target)
                case "projects" where old.data.projects[id] == nil:
                    guard let target = deletedID("project", id, feedProjects[id]), let project = data.projects[target], !project.isInbox,
                          !isKept("projects", id, project, projectFields), !holds(target, project: true, since: moment("projects", id)) else { continue }
                    ops.append(PendingOp(method: "DELETE", path: "projects/\(target)", kind: .none))
                    data.projects.removeValue(forKey: target)
                    for task in data.tasks.values where task.projectId == target { data.tasks.removeValue(forKey: task.id) }
                case "labels" where old.data.labels[id] == nil:
                    guard let target = deletedID("label", id, feedLabels[id]), let label = data.labels[target],
                          !isKept("labels", id, label, labelFields) else { continue }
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
