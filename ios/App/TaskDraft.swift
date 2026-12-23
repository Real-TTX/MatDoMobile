import Foundation
import MatKit
import Observation

/// A task open on its page: the task with what was changed there, and a comment that is typed but not sent. It belongs to the main view and not to the page,
/// for it outlives a page: the column of a wide window and the sheet of a narrow one show the same draft when the window changes, and going on to the next
/// task saves the one before. Only "Discard" throws something away.
@MainActor
@Observable
final class TaskDraft: Identifiable {
    let store: ListStore
    let taskID: String
    /// The task as the page shows it (nil: there is none).
    var task: DoTask?
    var comment = ""
    /// The task the changes are counted from.
    private var original: DoTask?
    /// The page is going away: it stays as it is while it does.
    @ObservationIgnored private var isLeft = false

    init(store: ListStore, taskID: String) {
        self.store = store
        self.taskID = taskID
        task = store.task(taskID)
        original = task
    }

    /// The page goes on to another task, or closes (nil): what was changed in the one before is saved. The same task again stays as it is, and so does one with a
    /// text that is too long to be saved: its page says so, and only the person can shorten it or throw it away.
    static func open(_ id: String?, after open: TaskDraft?, in store: ListStore) -> TaskDraft? {
        if let id, let open, open.store === store, open.currentID == store.currentID(id) {
            return open
        }

        if let open, open.isTooLong {
            return open
        }

        open?.leave()
        return id.map { TaskDraft(store: store, taskID: $0) }
    }

    /// The id the task has now: one made a moment ago gets MatDo's number while its page is open.
    var currentID: String { store.currentID(taskID) }

    /// Where a task is, in three fields that belong together: a section of another project would be none.
    private static let place: Set<String> = ["projectId", "sectionId", "parentId"]

    /// The fields the person changed, as they are on the page (`follow` runs at every key: a space just typed has to stay).
    private var edited: [String: JSONValue] {
        guard let task = task.map(store.renumbered), let original = original.map(store.renumbered) else { return [:] }
        func isEdited(_ key: String) -> Bool { !Merge.same(task.fields[key], original.fields[key]) }
        var edited: [String: JSONValue] = [:]
        for key in Set(task.fields.keys).union(original.fields.keys).subtracting(Merge.bookkeeping).subtracting(Merge.byID)
        where key != "id" && (isEdited(key) || Self.place.contains(key) && Self.place.contains(where: isEdited)) {
            edited[key] = task.fields[key] ?? .null
        }

        return edited
    }

    /// The fields to send: the title without spaces around it, and never an empty one – a task has a title.
    private var changes: [String: JSONValue] {
        var changes = edited
        if let title = changes["content"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) {
            changes["content"] = title.isEmpty || title == original?.content ? .none : .some(.string(title))
        }

        return changes
    }

    private var typedComment: String { comment.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Something on the page would be sent and is not in the list yet.
    var hasChanges: Bool { !changes.isEmpty || !typedComment.isEmpty }

    var canSave: Bool {
        store.canEdit(taskID) && !isTooLong && task?.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// By how many characters what was typed is too long (`Limits`).
    var titleExcess: Int { Limits.excess(task?.content, Limits.title, changedFrom: original?.content) }
    var descriptionExcess: Int { Limits.excess(task?.description, Limits.description, changedFrom: original?.description) }
    var commentExcess: Int { Limits.excess(comment, Limits.comment) }

    /// Something typed is longer than the servers keep: they would cut it off.
    var isTooLong: Bool { store.canEdit(taskID) && (titleExcess > 0 || descriptionExcess > 0 || commentExcess > 0) }

    /// Sends the fields that changed – only those – and the comment that still stands in its field. Nothing while something is too long.
    func save() {
        guard store.canEdit(taskID), !isTooLong else { return }
        store.addComment(taskID, text: typedComment)
        store.update(taskID, changes)
        discard()
    }

    /// The page as the list has the task.
    func discard() {
        original = store.task(taskID) ?? original
        task = original
        comment = ""
    }

    /// The page closes, or shows another task, without an answer about what was changed: it is saved.
    func leave() {
        if hasChanges { save() }
        isLeft = true
    }

    /// The list has the task differently now – another device, a check-off, a day given to it in the list – or a record its number of MatDo: the page shows
    /// that, except where the person changed something. Of a task that was deleted meanwhile it says so, unless something typed would go with it.
    func follow() {
        guard !isLeft else { return }
        guard let stored = store.task(taskID) else {
            if !hasChanges { task = nil }
            return
        }

        var next = stored
        for (key, value) in edited {
            next.fields[key] = value
        }

        if original != stored { original = stored }
        if task != next { task = next }
    }
}
