import Foundation
import MatKit
import Observation

/// The check-offs of a page, newest first: those the list has and, of a MatDo list, what is older. MatDo's feed brings the tasks completed in the last 30
/// days only; the ones before are asked for with "Load older" and kept by the page, not by the list.
@MainActor
@Observable
final class CompletedHistory {
    /// So many are shown; "Load older" goes on from there.
    private(set) var limit: Int
    private(set) var isLoading = false
    private(set) var problem: String?
    /// What MatDo sent and the list does not have.
    private var older: [String: DoTask] = [:]
    /// MatDo was asked down to here.
    private var before: Date?
    private var isAtEnd = false
    private let step: Int
    private static let answer = 200

    init(limit: Int) {
        self.limit = limit
        step = limit
    }

    func entries(of store: ListStore, _ include: (DoTask, DoCompletion) -> Bool = { _, _ in true }) -> [CompletedView.Entry] {
        let known = store.data.tasks
        return (Array(known.values) + older.values.filter { known[$0.id] == nil })
            .flatMap { task in task.completions.filter { include(task, $0) }.map { CompletedView.Entry(completion: $0, task: task) } }
            .sorted { ($0.completion.at ?? .distantPast) > ($1.completion.at ?? .distantPast) }
    }

    /// There is more than the page shows: known already, or at MatDo.
    func hasMore(than count: Int, in store: ListStore) -> Bool {
        count > limit || store.isMatDo && !isAtEnd
    }

    /// The next older ones: those the list has, else MatDo is asked until one of them belongs on the page.
    func loadOlder(from store: ListStore, _ include: (DoTask, DoCompletion) -> Bool = { _, _ in true }) async {
        let count = entries(of: store, include).count
        guard count <= limit else {
            limit += step
            return
        }

        guard store.isMatDo, !isLoading else { return }
        guard let api = store.api else {
            problem = String(localized: "Signed out.")
            return
        }

        isLoading = true
        problem = nil
        defer { isLoading = false }
        do {
            repeat {
                // a day less than the feed reaches back: a task may come twice, but none is left out
                let before = self.before ?? store.today().adding(days: -29).date()
                let tasks = try await api.completed(before: before, limit: Self.answer)
                for task in tasks { older[task.id] = task }
                let oldest = tasks.compactMap(\.completedAt).min()
                isAtEnd = tasks.count < Self.answer || oldest == nil
                // those of the same moment may have been cut off (sub-tasks are completed with their task): it is asked for once more
                self.before = min(before.addingTimeInterval(-0.001), (oldest ?? before).addingTimeInterval(0.001))
            } while !isAtEnd && entries(of: store, include).count == count
            limit = max(limit, entries(of: store, include).count)
        } catch {
            problem = ErrorText.of(error)
        }
    }

    /// A task shown here is opened or taken back: then the list has to have it.
    func handOver(_ task: DoTask, to store: ListStore) {
        if older.removeValue(forKey: task.id) != nil {
            store.take(older: task)
        }
    }
}
