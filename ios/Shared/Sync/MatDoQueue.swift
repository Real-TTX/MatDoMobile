import Foundation
import MatKit

// The queue of a MatDo list (`PendingOp`): how a call is made ready to be sent, and what MatDo's answer or refusal does to the list. `ListStore` does the
// sending; what is here are rules on the snapshot. They keep three promises: what a person wrote is not lost on the way, nothing is done twice, and
// everything stays on the day it was meant for.
//
// Never write `condition ? record.json : nil` here: a `JSONValue` takes the literal `nil` as the value null. "Not done" became an answer that way and the
// call was lost, and a field that was to be left out was sent as null, which clears it in MatDo.

/// What MatDo has now, asked for before a call is sent that it may have had already. It holds what changed after the cursor of the list; a record that is
/// not in it is as the list knows it.
struct MatDoLook {
    private(set) var tasks: [String: DoTask]
    private(set) var projects: [String: DoProject]
    private(set) var labels: [String: DoLabel]
    private let full: Bool
    private let deletedLabels: Set<String>

    init(_ changes: MatDoChanges) {
        tasks = Dictionary(changes.tasks.map { ($0.id, $0) }) { _, new in new }
        projects = Dictionary(changes.projects.map { ($0.id, $0) }) { _, new in new }
        labels = Dictionary(changes.labels.map { ($0.id, $0) }) { _, new in new }
        full = changes.full
        deletedLabels = Set(changes.deleted.filter { $0.kind == "label" }.map(\.id))
    }

    /// An answer that came after the look is newer than what it says.
    mutating func take(_ answer: JSONValue?, _ kind: PendingOp.Kind) {
        switch kind {
        case .task: if let task = DoTask(json: answer) { tasks[task.id] = task }
        case .project: if let project = DoProject(json: answer) { projects[project.id] = project }
        case .label: if let label = DoLabel(json: answer) { labels[label.id] = label }
        case .none: break
        }
    }

    func isGone(label id: String) -> Bool {
        full ? labels[id] == nil : deletedLabels.contains(id)
    }

    /// As it is right after it was made: nobody has put anything into it.
    func isUntouched(_ project: DoProject) -> Bool {
        project.sections.isEmpty && !tasks.values.contains { $0.projectId == project.id } && !projects.values.contains { $0.parentId == project.id }
    }
}

extension ListSnapshot {
    /// MatDo's id of a record; nil for one made here that MatDo does not have.
    func known(_ id: String) -> String? {
        let now = current(id)
        return PendingOp.isLocal(now) ? nil : now
    }

    /// The id a record has now: the old one of a list that was moved onto MatDo's module → `local-…` → MatDo's number. A number is always MatDo's own.
    func current(_ id: String) -> String {
        var now = id
        for _ in 0 ..< 4 {
            guard Int64(now) == nil, let next = idMap[now] ?? entryIDs[now], next != now else { break }
            now = next
        }

        return now
    }

    // MARK: deleted here while a call waited

    /// What a call makes or changes is still on this iPhone (a delete is about what is gone).
    private func isHere(_ op: PendingOp) -> Bool {
        if op.makesPlace {
            return name(of: op) != nil
        }

        if op.makesTask {
            return op.localID.map { data.tasks[$0] != nil } ?? true
        }

        guard op.method != "DELETE", let id = op.subject.map({ known($0) ?? $0 }) else { return true }
        switch op.path.prefix(while: { $0 != "/" }) {
        case "tasks" where op.kind == .task: return data.tasks[id] != nil
        case "projects": return data.projects[id] != nil
        case "sections": return data.projects.values.contains { $0.sections.contains { $0.id == id } }
        case "labels": return data.labels[id] != nil
        default: return true
        }
    }

    /// The name that the project, the section or the label a call is to make has here by now.
    private func name(of op: PendingOp) -> String? {
        guard let local = op.localID else { return nil }
        switch op.deed {
        case .project: return data.projects[local]?.name
        case .section: return data.projects.values.flatMap(\.sections).first { $0.id == local }?.name
        case .label: return data.labels[local]?.name
        default: return nil
        }
    }

    /// Made here and deleted again before MatDo heard of it: such a call is not sent. Neither are the tasks that went with their project or with the task
    /// above them.
    func isMoot(_ op: PendingOp) -> Bool {
        guard let local = op.localID, !isHere(op) else { return false }
        if op.makesPlace {
            return op.attempts == 0
        }

        // a task that was deleted by itself has its own delete in the queue: MatDo may have it already
        guard op.makesTask, !queue.contains(where: { $0.method == "DELETE" && $0.path == "tasks/\(local)" }) else { return false }
        return isInsideUnknown(op.fields ?? op.body)
    }

    /// The project or the task above is one that MatDo never got.
    private func isInsideUnknown(_ fields: JSONValue?) -> Bool {
        ["projectId", "parentId"].contains { key in fields?[key]?.text.map { known($0) == nil } ?? false }
    }

    /// A task of MatDo's was put into a project, or under a task, that was made here and deleted again before MatDo heard of it. It went along, and MatDo,
    /// which never gets that project, has to delete the task itself. True when the queue changed.
    mutating func deleteWithItsPlace(_ op: PendingOp) -> Bool {
        guard op.method == "PATCH", op.kind == .task, !isHere(op), isInsideUnknown(op.body), let index = queue.firstIndex(where: { $0.id == op.id }) else {
            return false
        }

        queue[index] = PendingOp(id: op.id, method: "DELETE", path: op.path, kind: .none)
        return true
    }

    // MARK: before a call is sent

    /// The call with MatDo's numbers in place of the ids made here. What MatDo did not take – its message was shown then – is left out: the task goes to the
    /// inbox, or without that section, parent or label. nil: the call is about such a record itself.
    func resolve(_ op: PendingOp) -> PendingOp? {
        var call = op
        var path: [String] = []
        for part in op.path.split(separator: "/") {
            guard let part = known(String(part)) else { return nil }
            path.append(part)
        }

        call.path = path.joined(separator: "/")
        guard var body = op.body?.object else {
            return call
        }

        if let project = body["projectId"]?.text, known(project) == nil {
            body["projectId"] = data.inbox.flatMap { known($0.id) }.map(JSONValue.string)
            if op.method == "POST" {
                body.removeValue(forKey: "sectionId")
            } else {
                body["sectionId"] = .null
            }
        }

        for key in ["projectId", "sectionId", "parentId"] {
            if let id = body[key]?.text {
                body[key] = .optional(known(id))
            }
        }

        for key in ["labels", "ids"] {
            if let ids = body[key]?.array {
                body[key] = .array(ids.compactMap { $0.text.flatMap(known).map(JSONValue.string) })
            }
        }

        call.body = .object(body)
        return call
    }

    /// Whether MatDo did already what this call asks for – the answer to an earlier try was lost, or somebody else did the same meanwhile –: the record
    /// that shows it.
    func done(_ op: PendingOp, in look: MatDoLook) -> JSONValue? {
        let subject = op.subject.flatMap(known)
        let name = op.body?["name"]?.string ?? ""
        switch op.deed {
        case .complete:
            guard let task = subject.flatMap({ look.tasks[$0] }), task.isCompleted || op.madeAt != nil && checkOff(of: op, in: task) != nil else { return nil }
            return task.json
        case .reopen:
            guard let task = subject.flatMap({ look.tasks[$0] }), op.madeAt != nil, !task.isCompleted else { return nil }
            let taken = op.taken.flatMap(known)
            guard taken.map({ id in !task.completions.contains { $0.id == id } }) ?? (task.dueDate == op.due) else { return nil }
            return task.json
        case .comment:
            guard let task = subject.flatMap({ look.tasks[$0] }), comment(of: op, in: task) != nil else { return nil }
            return task.json
        // What was deleted here again is deleted in MatDo next: then it must be the one this call made, not one of the same name that somebody works with.
        case .project:
            let team = op.body?["teamId"]?.text
            guard let made = look.projects.values.first(where: { data.projects[$0.id] == nil && $0.teamId == team && $0.name.isSameName(as: name) }),
                  isHere(op) || look.isUntouched(made) else { return nil }
            return made.json
        case .section:
            guard let project = subject.flatMap({ look.projects[$0] }) else { return nil }
            let before = Set(data.projects[project.id]?.sections.map(\.id) ?? [])
            guard let made = project.sections.first(where: { !before.contains($0.id) && $0.name.isKeptName(of: name) }),
                  isHere(op) || !look.tasks.values.contains(where: { $0.sectionId == made.id }) else { return nil }
            return project.json
        case .label:
            guard let made = look.labels.values.first(where: { data.labels[$0.id] == nil && $0.name.isSameName(as: DoLabel.cleanName(name)) }),
                  isHere(op) || !look.tasks.values.contains(where: { $0.labels.contains(made.id) }) else { return nil }
            return made.json
        case nil:
            return nil
        }
    }

    /// The check-off a call made, or somebody else before it: the newest one for its date that the list did not have before. MatDo writes the date the task has
    /// there – when somebody put it on another day meanwhile, it is not the one that was seen here.
    /// - Parameter sent: MatDo has just answered the call: the newest is its.
    private func checkOff(of op: PendingOp, in task: DoTask, sent: Bool = false) -> DoCompletion? {
        let before = Set((op.known ?? []).map { known($0) ?? $0 })
        let new = task.completions.filter { !before.contains($0.id) }
        if let same = new.first(where: { $0.dueDate == op.due }) {
            return same
        }

        // a queue of the version before does not say what the list had
        guard op.known != nil else { return nil }
        if sent {
            return new.first
        }

        // its answer was lost
        if op.attempts > 0, let name = me?.name, let mine = new.first(where: { $0.by == name }) {
            return mine
        }

        // a later day than the one seen here is done: so is that one. An earlier one says nothing, the task may have come to this day by it
        return new.last { entry in
            guard let due = op.due else { return true }
            return entry.dueDate.map { $0 > due } ?? false
        }
    }

    /// The comment a call wrote: one's own, with its text, that the list did not have before.
    private func comment(of op: PendingOp, in task: DoTask) -> DoComment? {
        let text = Self.kept(op.body?["text"]?.string ?? "")
        let before = Set((op.known ?? []).map { known($0) ?? $0 })
        return task.comments.last { comment in
            !before.contains(comment.id) && Self.kept(comment.text) == text && (comment.authorId == nil || me?.id == nil || comment.authorId == me?.id)
        }
    }

    /// The text of a comment as far as it can be compared: MatDo takes the spaces around it off and cuts a very long one.
    private static func kept(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).cut(to: Limits.comment)
    }

    // MARK: MatDo did it

    /// MatDo has done what the call asked for: it leaves the queue, and what was made here goes on with MatDo's number. The answer itself is shown only when
    /// nothing else waits: it knows nothing of the changes behind it, and the feed read after the queue brings every record that changed.
    /// - Parameter seen: `done` found it – the call was not sent now.
    mutating func settle(_ op: PendingOp, _ answer: JSONValue?, seen: Bool = false) {
        queue.removeAll { $0.id == op.id }
        switch op.kind {
        case .task:
            guard let task = DoTask(json: answer) else { return }
            switch op.deed {
            case .complete:
                let found = checkOff(of: op, in: task, sent: !seen)
                let isTheirs = found.map { $0.by != me?.name && $0.id == task.completions.first?.id } ?? false
                if seen, op.attempts == 0 || isTheirs {
                    // it was taken back here before MatDo heard of it, and somebody else has really done it since: theirs stays
                    queue.removeAll { $0.deed == .reopen && $0.taken != nil && $0.taken == op.localID }
                }

                guard let made = found else { break }
                if let local = op.localID {
                    entryIDs[local] = made.id
                    if var mine = data.tasks[task.id] {
                        mine.completions = mine.completions.map { $0.id == local ? made : $0 }
                        data.tasks[task.id] = mine
                    }
                }

                // somebody else's check-off was counted from the day it was made on
                if !seen || op.attempts > 0 && made.by == me?.name {
                    queue.insert(contentsOf: corrections(of: op, made, in: task), at: 0)
                }
            case .comment:
                if let local = op.localID, let made = comment(of: op, in: task) {
                    entryIDs[local] = made.id
                    if var mine = data.tasks[task.id] {
                        mine.comments = mine.comments.map { $0.id == local ? made : $0 }
                        data.tasks[task.id] = mine
                    }
                }
            default:
                if let local = op.localID {
                    rename(local, to: task.id)
                }
            }

            if queue.isEmpty {
                data.tasks[task.id] = task
            }
        case .project:
            guard let project = DoProject(json: answer) else { return }
            if let local = op.localID {
                if op.deed == .section {
                    let name = op.body?["name"]?.string ?? ""
                    if let section = project.sections.last(where: { $0.name.isKeptName(of: name) }) {
                        rename(local, to: section.id)
                    }
                } else {
                    // made together with its sections (the move of a MatCloud list): each of them is the one of its name in the answer
                    let made = data.projects[local]?.sections ?? []
                    rename(local, to: project.id)
                    for section in made where op.body?["sections"] != nil && PendingOp.isLocal(section.id) {
                        if let same = project.sections.first(where: { $0.name.isKeptName(of: section.name) }) { rename(section.id, to: same.id) }
                    }
                }
            }

            if queue.isEmpty {
                data.projects[project.id] = project
            }
        case .label:
            guard let label = DoLabel(json: answer) else { return }
            if let local = op.localID {
                rename(local, to: label.id)
            }

            if queue.isEmpty {
                data.labels[label.id] = label
            }
        case .none:
            break
        }
    }

    /// MatDo counts a check-off from the day it gets it. Sent on a later day than it was made, it took a repeating task too far – or ended it, past the last
    /// day of the repetition –: the calls that bring the task to the date it has here. None when this very check-off is taken back by a call that still
    /// waits (MatDo does that only while the task is on the date it went on to).
    private func corrections(of op: PendingOp, _ made: DoCompletion, in task: DoTask) -> [PendingOp] {
        guard let day = op.day, let wanted = Recurrence.nextDue(task.recurrence, due: made.dueDate, today: day), wanted != made.nextDue,
              !queue.contains(where: { $0.deed == .reopen && $0.taken != nil && $0.taken == op.localID }) else {
            return []
        }

        var calls: [PendingOp] = []
        if made.nextDue == nil, task.isCompleted {
            calls.append(PendingOp(method: "POST", path: "tasks/\(task.id)/reopen", kind: .task, madeAt: op.madeAt, due: made.dueDate, taken: made.id))
        } else if task.dueDate != made.nextDue {
            // moved since
            return []
        }

        var body: [String: JSONValue] = ["dueDate": .string(wanted.iso)]
        if let deadline = task.deadlineDate, let from = made.nextDue ?? made.dueDate {
            body["deadlineDate"] = .string(deadline.adding(days: wanted.dayNumber - from.dayNumber).iso)
        }

        calls.append(PendingOp(method: "PATCH", path: "tasks/\(task.id)", body: .object(body), kind: .task))
        return calls
    }

    /// A record made here goes on under MatDo's number, and every reference to it follows. MatDo may have had a record of that name already: then what was
    /// put into the one made here belongs to that one.
    private mutating func rename(_ local: String, to id: String) {
        idMap[local] = id
        if var task = data.tasks.removeValue(forKey: local), data.tasks[id] == nil {
            task.fields["id"] = .string(id)
            data.tasks[id] = task
        }

        if var project = data.projects.removeValue(forKey: local) {
            if var theirs = data.projects[id] {
                theirs.sections += project.sections.filter { known($0.id) == nil }
                data.projects[id] = theirs
            } else {
                project.fields["id"] = .string(id)
                data.projects[id] = project
            }
        }

        if var label = data.labels.removeValue(forKey: local), data.labels[id] == nil {
            label.fields["id"] = .string(id)
            data.labels[id] = label
        }

        for (key, var project) in data.projects where project.parentId == local || project.sections.contains(where: { $0.id == local }) {
            if project.parentId == local {
                project.fields["parentId"] = .string(id)
            }

            let taken = project.sections.contains { $0.id == id }
            project.sections = project.sections.compactMap { section in
                guard section.id == local else { return section }
                var section = section
                section.fields["id"] = .string(id)
                return taken ? nil : section
            }

            data.projects[key] = project
        }

        for (key, var task) in data.tasks {
            var touched = false
            if task.parentId == local { task.parentId = id; touched = true }
            if task.projectId == local { task.projectId = id; touched = true }
            if task.sectionId == local { task.sectionId = id; touched = true }
            if task.labels.contains(local) {
                task.labels = task.labels.contains(id) ? task.labels.filter { $0 != local } : task.labels.map { $0 == local ? id : $0 }
                touched = true
            }

            if touched { data.tasks[key] = task }
        }
    }

    // MARK: MatDo refused it

    /// MatDo does not take a call. A name it has already means the record of that name; else what it objects to is left out and the rest sent again; only
    /// when nothing is left the change is given up. Answers what to tell the person (nil: everything is as they wanted it).
    /// - Parameter look: what MatDo has now, for a refused name or label.
    mutating func refuse(_ op: PendingOp, _ error: MatAPIError, look: MatDoLook?) -> String? {
        guard !isHere(op) else {
            return adapt(op, to: error, look)
        }

        // It was deleted here meanwhile: nobody has to hear of it, and nothing is made another way. What MatDo has under the name of a place is another one:
        // the delete that waits behind this call must never reach it.
        if op.makesPlace || op.makesTask && error.field != "labels" {
            drop(op)
        } else {
            _ = adapt(op, to: error, look)
        }

        return nil
    }

    private mutating func adapt(_ op: PendingOp, to error: MatAPIError, _ look: MatDoLook?) -> String? {
        guard let index = queue.firstIndex(where: { $0.id == op.id }) else {
            return nil
        }

        if error.status == 404 && (op.method == "DELETE" || op.makesTask) {
            // it is gone already – or an earlier try made it (the answer was lost) and it was deleted in MatDo since
            drop(op)
            return nil
        }

        // what the refused change did here is taken back by reading the whole list again: the feed would not bring a record that did not change
        cursor = nil
        if error.field == "name", let name = name(of: op), var body = op.body?.object, !name.isSameName(as: body["name"]?.string ?? "") {
            // it was renamed here since: that is the name it is to get, and MatDo's record of the first one is none of its business
            body["name"] = .string(name)
            queue[index].body = .object(body)
            queue[index].attempts = 0
            return nil
        }

        if error.field == "name", let local = op.localID, let theirs = namesake(of: op, look) {
            queue.remove(at: index)
            rename(local, to: theirs.id)
            if theirs.isInbox {
                return error.message
            }

            if theirs.isArchived {
                // the person wants to have it: it comes back out of the archive
                data.projects[theirs.id]?.fields["isArchived"] = false
                queue.insert(PendingOp(method: "PATCH", path: "projects/\(theirs.id)", body: ["isArchived": false], kind: .project), at: 0)
            }

            return nil
        }

        // what it is about is named in the message: it may have been written days ago
        let title = self.title(of: op)
        guard let rest = self.rest(of: op, after: error, look) else {
            drop(op)
            return title.isEmpty ? error.message : String(localized: "“\(title)” was not saved: \(error.message)")
        }

        queue[index].path = rest.path
        queue[index].body = rest.body
        if op.makesTask, error.field == "labels", let local = op.localID, var body = rest.body?.object, let labels = body.removeValue(forKey: "labels") {
            // MatDo made the task before it looked at its labels, and answers the next try with that task: the labels that are left are a change of it
            queue[index].body = .object(body)
            queue.insert(PendingOp(method: "PATCH", path: "tasks/\(local)", body: ["labels": labels], kind: .task), at: index + 1)
        }

        if title.isEmpty {
            return error.message
        }

        if rest.path != op.path {
            // nothing of it was left out, only sent another way
            return nil
        }

        return op.makesTask && op.body?["projectId"] != nil && rest.body?["projectId"] == nil
            ? String(localized: "“\(title)” is in the inbox now. \(error.message)")
            : String(localized: "“\(title)” is saved, but not all of it: \(error.message)")
    }

    /// What a call is about, as the person knows it: the name of what it makes, else of what it changes. Empty where there is none (the order of a list).
    func title(of op: PendingOp) -> String {
        let made = op.localID.flatMap { data.tasks[$0]?.content }
        let written = op.body?["content"]?.string ?? op.body?["text"]?.string ?? op.body?["name"]?.string ?? ""
        return (made ?? (op.makesPlace ? nil : subjectName(op)) ?? written).shortened(60)
    }

    /// The name of the record a call changes, as the list has it.
    private func subjectName(_ op: PendingOp) -> String? {
        guard let id = op.subject.map({ known($0) ?? $0 }) else { return nil }
        switch op.path.prefix(while: { $0 != "/" }) {
        case "tasks": return data.tasks[id]?.content
        case "projects": return data.projects[id]?.name
        case "sections": return data.projects.values.flatMap(\.sections).first { $0.id == id }?.name
        case "labels": return data.labels[id]?.name
        default: return nil
        }
    }

    private struct Namesake {
        var id: String
        var isInbox = false
        var isArchived = false
    }

    /// The record of MatDo that has the name a project, a section or a label was to get.
    private func namesake(of op: PendingOp, _ look: MatDoLook?) -> Namesake? {
        let name = op.body?["name"]?.string ?? ""
        var theirs = ListData()
        theirs.projects = data.projects.filter { !PendingOp.isLocal($0.key) }.merging(look?.projects ?? [:]) { _, new in new }
        theirs.labels = data.labels.filter { !PendingOp.isLocal($0.key) }.merging(look?.labels ?? [:]) { _, new in new }
        switch op.deed {
        case .project:
            return theirs.project(taking: name, team: op.body?["teamId"]?.text).map { Namesake(id: $0.id, isInbox: $0.isInbox, isArchived: $0.isArchived) }
        case .section:
            let sections = op.subject.flatMap(known).flatMap { theirs.projects[$0]?.sections } ?? []
            return sections.first { !PendingOp.isLocal($0.id) && $0.name.isSameName(as: name) }.map { Namesake(id: $0.id) }
        case .label:
            return theirs.label(named: DoLabel.cleanName(name)).map { Namesake(id: $0.id) }
        default:
            return nil
        }
    }

    /// What is left of a call when that is taken out which MatDo refused; nil when nothing is.
    private func rest(of op: PendingOp, after error: MatAPIError, _ look: MatDoLook?) -> PendingOp? {
        guard let before = op.body?.object else {
            return nil
        }

        // not allowed to write there: the place is what it objects to
        let refused: String? = op.makesTask && error.status == 403 ? "projectId" : error.field
        if refused == "name" && op.makesPlace {
            return nil
        }

        var rest = op
        var body = before
        switch refused {
        case "projectId":
            // the place as a whole; a task that is only changed stays where it is
            for key in op.makesTask ? ["projectId", "sectionId"] : ["projectId", "sectionId", "parentId"] {
                body.removeValue(forKey: key)
            }
        case "labels":
            // only those that are gone, when it is known which
            let labels = (body["labels"]?.array ?? []).compactMap(\.text)
            let left = labels.filter { id in known(id).map { look?.isGone(label: $0) != true } ?? false }
            if left.isEmpty || left.count == labels.count {
                body.removeValue(forKey: "labels")
            } else {
                body["labels"] = .array(left.map(JSONValue.string))
            }
        case let field?:
            body.removeValue(forKey: field)
        case nil:
            break
        }

        if op.path == "tasks/quick", body == before || body["text"] == nil {
            // nothing of the text is left as a title for MatDo (or it says no to something this app does not know): the task as this iPhone read the text
            guard let fields = op.fields else { return nil }
            rest.path = "tasks"
            rest.body = fields
            return rest
        }

        if op.path == "tasks", body == before || body["content"] == nil {
            body = before.filter { ["content", "clientId"].contains($0.key) }
        }

        guard body != before, !body.isEmpty else {
            return nil
        }

        rest.body = .object(body)
        return rest
    }

    /// A call that is not sent any more goes, and with it what it made here; what was put into that stays.
    mutating func drop(_ op: PendingOp) {
        queue.removeAll { $0.id == op.id }
        guard let local = op.localID, known(local) == nil else {
            return
        }

        switch op.deed {
        case .project:
            data.projects.removeValue(forKey: local)
            let inbox = data.inbox?.id
            for (key, var task) in data.tasks where task.projectId == local {
                task.projectId = inbox
                task.sectionId = nil
                data.tasks[key] = task
            }
        case .section:
            for (key, var project) in data.projects where project.sections.contains(where: { $0.id == local }) {
                project.sections = project.sections.filter { $0.id != local }
                data.projects[key] = project
            }

            for (key, var task) in data.tasks where task.sectionId == local {
                task.sectionId = nil
                data.tasks[key] = task
            }
        case .label:
            data.labels.removeValue(forKey: local)
            for (key, var task) in data.tasks where task.labels.contains(local) {
                task.labels = task.labels.filter { $0 != local }
                data.tasks[key] = task
            }
        case .comment:
            if let id = op.subject.flatMap(known), var task = data.tasks[id] {
                task.comments = task.comments.filter { $0.id != local }
                data.tasks[id] = task
            }
        case .complete, .reopen:
            break
        case nil:
            data.tasks.removeValue(forKey: local)
            for (key, var task) in data.tasks where task.parentId == local {
                task.parentId = nil
                data.tasks[key] = task
            }
        }
    }
}

extension String {
    /// Names are the same whatever their case is, and without the spaces around them (as MatDo compares them).
    func isSameName(as other: String) -> Bool {
        trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(other.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    func shortened(_ length: Int) -> String {
        count > length ? prefix(length).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : self
    }
}
