import MatKit
import SwiftUI

/// The view of a page, as the "Ansicht" of Todoist and the view options of MatDo's web: the order of its tasks and whether what was checked off
/// shows – kept per page on this iPhone (`@AppStorage("view.<page>")`). A project's page adds its layout (list, board, calendar) on top: that is the
/// project's field `view` (FORMAT.md), the same on every device, not a choice of this iPhone.
struct ViewOptions: Equatable, RawRepresentable {
    var sort: TaskSort
    var descending = false
    var showCompleted = false

    init(sort: TaskSort, descending: Bool = false, showCompleted: Bool = false) {
        self.sort = sort
        self.descending = descending
        self.showCompleted = showCompleted
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "|").map(String.init)
        guard parts.count >= 3, let sort = TaskSort(rawValue: parts[0]) else {
            return nil
        }

        self.init(sort: sort, descending: parts[1] == "1", showCompleted: parts[2] == "1")
    }

    var rawValue: String {
        [sort.rawValue, descending ? "1" : "0", showCompleted ? "1" : "0"].joined(separator: "|")
    }

    /// The tasks in the order chosen (manual = the order of the list).
    func sorted(_ tasks: [DoTask]) -> [DoTask] {
        sort.sorted(tasks, descending: descending)
    }

    /// Whether the page shows another order than its own (the button is then filled).
    func differs(from standard: ViewOptions) -> Bool {
        self != standard
    }
}

/// The button "Ansicht" beside the settings: the layout of a project (list, board, calendar), sort by, descending, show completed.
struct ViewMenu: View {
    @Binding var options: ViewOptions
    let standard: ViewOptions
    /// A project's layout (nil on the other pages).
    var layout: Binding<ProjectLayout>?

    var body: some View {
        Menu {
            if let layout {
                Section {
                    Picker(selection: layout) {
                        ForEach(ProjectLayout.allCases) { choice in
                            Label(choice.title, systemImage: choice.icon).tag(choice)
                        }
                    } label: {
                        Label("Layout", systemImage: "square.grid.2x2")
                    }
                    .pickerStyle(.inline)
                    .accessibilityIdentifier("viewLayout")
                }
            }

            Section {
                Picker(selection: $options.sort) {
                    ForEach(TaskSort.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Sort by", systemImage: "arrow.up.arrow.down")
                }
                .pickerStyle(.menu)

                Toggle(isOn: $options.descending) {
                    Label("Descending", systemImage: "arrow.down")
                }
            }

            Section {
                Toggle(isOn: $options.showCompleted) {
                    Label("Show completed", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier("viewShowCompleted")
            }

            if options.differs(from: standard) {
                Button {
                    options = standard
                } label: {
                    Label("Back to the default", systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            Image(systemName: options.differs(from: standard) ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(String(localized: "View"))
        .accessibilityIdentifier("viewMenu")
    }
}

/// What was checked off, as a section below the open tasks of a page ("Show completed"): every check-off of the tasks given – a repeating task's too,
/// which stays open –, newest first, 200 at a time; the newest one of a task can be taken back by a swipe.
struct CompletedSection: View {
    let store: ListStore
    var title = String(localized: "Completed")
    /// The page is one of days (Heute, Demnächst): nothing older belongs on it.
    var isRecent = false
    /// The check-offs that belong to the page.
    let include: (DoTask, DoCompletion) -> Bool
    @State private var history = CompletedHistory(limit: 200)

    var body: some View {
        let entries = history.entries(of: store, include)
        Section {
            if entries.isEmpty {
                Text("Nothing completed")
                    .foregroundStyle(.secondary)
            }

            ForEach(entries.prefix(history.limit)) { entry in
                CompletedRow(store: store, entry: entry, history: history, showDay: true)
            }

            if !isRecent, history.hasMore(than: entries.count, in: store) {
                LoadOlderRow(history: history) { await history.loadOlder(from: store, include) }
            }
        } header: {
            HStack {
                Text(title)
                // the style `.secondary` would be a lighter grey than the one a header has already
                Text("\(entries.count)")
                    .foregroundStyle(Color.secondary)
            }
        }
        .accessibilityIdentifier("completedSection")
    }
}

/// The foot of the check-offs: the older ones (`CompletedHistory`), or why they did not come.
struct LoadOlderRow: View {
    let history: CompletedHistory
    let load: () async -> Void

    var body: some View {
        if let problem = history.problem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        Button {
            Task { await load() }
        } label: {
            HStack(spacing: 8) {
                Text(history.problem == nil ? String(localized: "Load older") : String(localized: "Try again"))
                if history.isLoading {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(history.isLoading)
        .accessibilityIdentifier("loadOlder")
    }
}

extension DoCompletion {
    /// Checked off on that day (in this iPhone's time zone).
    func isOn(_ day: LocalDate) -> Bool {
        at.map { LocalDate($0) == day } ?? false
    }
}
