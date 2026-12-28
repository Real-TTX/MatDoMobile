import Foundation
import MatKit

// A call MatDo stumbles over (500) every time, while everything else works: at the head of the queue it would stop the whole list, and for good. After
// `PendingOp.maxFailures` it is put aside with the later calls that need it, the queue goes on, and what it was about stays in the list as it is here. The
// next start tries it again: MatDo may have been repaired.

extension PendingOp {
    static let maxFailures = 3

    /// The records a call makes or changes, as the first two parts of a path name them ("tasks/7").
    fileprivate func records(_ id: (String) -> String) -> Set<String> {
        var records: Set<String> = []
        let kind = String(path.prefix { $0 != "/" })
        if let subject, !makesTask {
            records.insert("\(kind)/\(id(subject))")
        }

        if let localID, makesTask || makesPlace {
            records.insert("\(deed == .section ? "sections" : kind)/\(id(localID))")
        }

        return records
    }

    /// The records named in the fields of a call.
    fileprivate func named(_ id: (String) -> String) -> Set<String> {
        var named: Set<String> = []
        for (key, kind) in [("projectId", "projects"), ("parentId", method == "PATCH" && path.hasPrefix("projects/") ? "projects" : "tasks"), ("sectionId", "sections")] {
            if let value = body?[key]?.text ?? fields?[key]?.text { named.insert("\(kind)/\(id(value))") }
        }

        for label in (body?["labels"]?.array ?? fields?["labels"]?.array ?? []).compactMap(\.text) {
            named.insert("labels/\(id(label))")
        }

        return named
    }
}

extension ListSnapshot {
    private func now(_ id: String) -> String { known(id) ?? id }

    /// A call waits with those that are stuck: it changes the same record after them, or it needs what they make.
    private func needs(_ op: PendingOp, _ held: [PendingOp]) -> Bool {
        let records = held.reduce(into: Set<String>()) { $0.formUnion($1.records(now)) }
        let made = held.reduce(into: Set<String>()) { all, call in
            if let local = call.localID, call.makesTask || call.makesPlace {
                all.formUnion(call.records(now).filter { $0.hasSuffix("/\(now(local))") })
            }
        }
        return !records.isDisjoint(with: op.records(now)) || !made.isDisjoint(with: op.named(now))
    }

    /// Puts a change into the queue – or to what is stuck already, when it needs that. Deleting what is stuck lets go of it, and of what waited for it.
    mutating func enqueue(_ op: PendingOp) {
        if op.method == "DELETE", letGo(of: op) {
            return
        }

        if !stuck.isEmpty, needs(op, stuck) {
            stuck.append(op)
        } else {
            queue.append(op)
        }
    }

    /// A delete of something a stuck call makes or changes: that call is over. What else was stuck may have been stuck because of it and goes back to the queue.
    /// True when MatDo never had it, so that there is nothing to delete there.
    private mutating func letGo(of op: PendingOp) -> Bool {
        guard let id = op.path.split(separator: "/").last.map({ now(String($0)) }) else { return false }
        let isEntry = op.path.split(separator: "/").count > 2
        let records = op.records(now)
        func isOver(_ call: PendingOp) -> Bool {
            call.localID.map(now) == id || !isEntry && !call.records(now).isDisjoint(with: records)
        }

        guard stuck.contains(where: isOver) else { return false }
        queue = stuck.filter { !isOver($0) } + queue
        stuck = []
        return PendingOp.isLocal(id)
    }

    /// Puts a call aside with the later ones that need it.
    mutating func setAside(_ op: PendingOp) {
        guard let index = queue.firstIndex(where: { $0.id == op.id }) else { return }
        var held = [queue[index]]
        var rest = Array(queue[..<index])
        for call in queue[(index + 1)...] {
            if needs(call, held) { held.append(call) } else { rest.append(call) }
        }

        queue = rest
        stuck += held.filter { $0.method != "DELETE" || $0.id == op.id }
        // deleted while the call before was still on its way
        for call in held where call.method == "DELETE" && call.id != op.id {
            enqueue(call)
        }
    }

    /// What was put aside has another try, before everything else.
    mutating func tryStuckAgain() {
        queue = stuck + queue
        stuck = []
    }

    /// The list was read from MatDo, which knows nothing of what is stuck: that stays in the list as it is here.
    /// - Parameter before: the list before it was read.
    mutating func keepStuck(from before: ListData) {
        for op in stuck {
            if op.method == "DELETE" {
                remove(op)
            } else if let local = op.localID, op.makesTask || op.makesPlace {
                keep(op, local, from: before)
            } else if op.path == "tasks/reorder" {
                for (index, id) in (op.body?["ids"]?.array ?? []).compactMap(\.text).enumerated() {
                    data.tasks[now(id)]?.sortOrder = Double(index + 1)
                }
            } else if let id = op.subject.map(now) {
                change(op, id, from: before)
            }
        }
    }

    /// Something MatDo never got.
    private mutating func keep(_ op: PendingOp, _ local: String, from before: ListData) {
        switch op.deed {
        case .project:
            data.projects[local] = before.projects[local]
        case .label:
            data.labels[local] = before.labels[local]
        case .section:
            guard let project = op.subject.map(now), let section = before.projects[project]?.sections.first(where: { $0.id == local }),
                  data.projects[project]?.sections.contains(where: { $0.id == local }) == false else { return }
            data.projects[project]?.sections.append(section)
        default:
            guard var task = before.tasks[local] else { return }
            if data.projects[task.projectId ?? ""] == nil {
                // the project went meanwhile: on no page the task would be as good as lost
                task.projectId = data.inbox?.id
                task.sectionId = nil
            }

            if let parent = task.parentId, data.tasks[parent] == nil { task.parentId = nil }
            data.tasks[local] = task
        }
    }

    /// A change MatDo does not have, over the record as it came.
    private mutating func change(_ op: PendingOp, _ id: String, from before: ListData) {
        func current(_ value: JSONValue) -> JSONValue {
            if let list = value.array { return .array(list.map(current)) }
            guard let text = value.string, PendingOp.isLocal(text) else { return value }
            return .string(now(text))
        }

        let fields = (op.body?.object ?? [:]).mapValues(current)

        switch (op.path.prefix { $0 != "/" }, op.deed) {
        case ("tasks", .comment):
            guard let comment = before.tasks[id]?.comments.first(where: { $0.id == op.localID }), var task = data.tasks[id],
                  !task.comments.contains(where: { $0.id == comment.id }) else { return }
            task.comments += [comment]
            data.tasks[id] = task
        case ("tasks", .complete), ("tasks", .reopen):
            if data.tasks[id] != nil, let task = before.tasks[id] { data.tasks[id] = task }
        case ("tasks", _):
            data.tasks[id]?.fields.merge(fields) { _, mine in mine }
        case ("projects", _):
            data.projects[id]?.fields.merge(fields) { _, mine in mine }
        case ("labels", _):
            data.labels[id]?.fields.merge(fields) { _, mine in mine }
        case ("sections", _):
            for (key, var project) in data.projects where project.sections.contains(where: { $0.id == id }) {
                project.sections = project.sections.map { section in
                    var section = section
                    if section.id == id { section.fields.merge(fields) { _, mine in mine } }
                    return section
                }
                data.projects[key] = project
            }
        default:
            break
        }
    }

    /// Something deleted here that MatDo still has.
    private mutating func remove(_ op: PendingOp) {
        let parts = op.path.split(separator: "/").map { now(String($0)) }
        guard parts.count > 1 else { return }
        switch (parts[0], parts.count) {
        case ("tasks", 2):
            data.deleteTask(parts[1])
        case ("tasks", 4):
            guard var task = data.tasks[parts[1]] else { return }
            task.comments = task.comments.filter { $0.id != parts[3] }
            data.tasks[parts[1]] = task
        case ("projects", 2):
            data.projects.removeValue(forKey: parts[1])
            data.tasks = data.tasks.filter { $0.value.projectId != parts[1] }
        case ("labels", 2):
            data.labels.removeValue(forKey: parts[1])
        case ("sections", 2):
            for (key, var project) in data.projects where project.sections.contains(where: { $0.id == parts[1] }) {
                project.sections = project.sections.filter { $0.id != parts[1] }
                data.projects[key] = project
            }
        default:
            break
        }
    }
}
