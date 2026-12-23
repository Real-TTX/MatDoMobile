import Foundation
import WidgetKit

/// Keeps the widgets' snapshot (`WidgetFeed`) up to date: written a moment after a change of a list and when the list shown changes, then the widgets are
/// drawn again – only when something they show is different (iOS counts how often an app has its widgets drawn). The check-offs made in a widget are made
/// here through the stores (`apply`).
@MainActor
final class WidgetSync {
    static let shared = WidgetSync()

    private var pending: Task<Void, Never>?
    private var writing: Task<Bool, Never>?
    /// What the widgets have (nil: not read yet, or it could not be written).
    private var shown: WidgetSnapshot?
    private var isDue = false
    private var observing = false

    /// - Parameter always: also when nothing changed – the widgets left out a task that is still open.
    func updateSoon(always: Bool = false) {
        isDue = isDue || always
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await update()
        }
    }

    /// Returns when it is written: an intent or an app in the background has no time after that.
    func update() async {
        if shown == nil {
            shown = await Task.detached { WidgetFeed.read() }.value
        }

        let model = AppModel.shared
        guard model.isLoaded else { return }
        let snapshot = Self.snapshot(model.connections.compactMap { model.stores[$0.id] }, current: model.currentID)
        guard isDue || shown?.shows(sameAs: snapshot) != true else {
            _ = await writing?.value
            return
        }

        isDue = false
        shown = snapshot
        let previous = writing
        let task = Task.detached {
            _ = await previous?.value
            return WidgetFeed.write(snapshot)
        }
        writing = task
        if await task.value {
            WidgetCenter.shared.reloadAllTimelines()
        } else {
            shown = nil
        }
    }

    /// A check-off in a widget while the app runs: made at once (the extension posts a Darwin notification).
    func observe() {
        guard !observing else { return }
        observing = true
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in AppModel.shared.applyWidgetActions() }
        }, WidgetFeed.actionNotification as CFString, nil, .deliverImmediately)
    }

    static func snapshot(_ stores: [ListStore], current: String?) -> WidgetSnapshot {
        WidgetSnapshot(written: Date(), current: current, lists: stores.map(list))
    }

    /// One list: its open tasks, the dated ones first (nearest first), at most `WidgetFeed.taskLimit`.
    static func list(_ store: ListStore) -> WidgetList {
        let data = store.data
        let index = store.index
        let tasks = ListIndex.inDueOrder(index.open).prefix(WidgetFeed.taskLimit).map { task in
            WidgetTask(id: task.id, content: task.content, due: task.dueDate, time: task.dueTime, priority: task.priority, project: task.projectId,
                       parent: task.parentId, labels: task.labels, recurring: task.recurrence != nil, order: task.sortOrder, theirs: store.isMine(task) ? nil : true)
        }

        return WidgetList(id: store.connection.id, name: store.connection.name, kind: store.connection.kind.rawValue, inbox: data.inbox?.id,
                          projects: index.projects.filter { !$0.isInbox }.map { WidgetTag(id: $0.id, name: $0.name, color: $0.color) },
                          labels: index.labels.map { WidgetTag(id: $0.id, name: $0.name, color: $0.color) },
                          tasks: Array(tasks))
    }

    /// Makes the check-offs of the widgets through the stores, each on the day it was made: only a task still open with the date the widget showed (a repeating
    /// task the app moved on meanwhile is not checked off twice). Answers how many were made.
    @discardableResult
    static func apply(_ actions: [WidgetAction], stores: [String: ListStore]) -> Int {
        var made = 0
        for action in actions {
            guard let store = stores[action.list], let task = store.task(action.task), !task.isCompleted, task.dueDate == action.due else {
                continue
            }

            store.complete(task.id, at: action.at)
            made += 1
        }

        return made
    }
}
