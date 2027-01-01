import MatKit
import SwiftUI

/// A filter of the open tasks, as MatDo's filter page: text, priority, when it is due, a label, a project.
struct TaskFilter: Identifiable, Hashable {
    enum Due: String, CaseIterable, Identifiable {
        case any, overdue, today, week, none, deadline

        var id: String { rawValue }

        var title: String {
            switch self {
            case .any: return String(localized: "Any date")
            case .overdue: return String(localized: "Overdue")
            case .today: return String(localized: "Today")
            case .week: return String(localized: "Next 7 days")
            case .none: return String(localized: "No date")
            case .deadline: return String(localized: "With a deadline")
            }
        }
    }

    /// Whom a task of a team project is assigned to (MatDo's filter "Zugewiesen").
    enum Assigned: String, CaseIterable, Identifiable {
        case any, me, others

        var id: String { rawValue }

        var title: String {
            switch self {
            case .any: return String(localized: "Anyone")
            case .me: return String(localized: "Assigned to me")
            case .others: return String(localized: "Assigned to others")
            }
        }
    }

    var id: String
    var title: String
    var icon: String
    var text = ""
    var priority: Int?
    var due = Due.any
    var labelID: String?
    var projectID: String?
    var assigned = Assigned.any

    var isActive: Bool {
        !text.isEmpty || priority != nil || due != .any || labelID != nil || projectID != nil || assigned != .any
    }

    static let presets: [TaskFilter] = [
        TaskFilter(id: "all", title: String(localized: "All tasks"), icon: "tray.full"),
        TaskFilter(id: "p1", title: String(localized: "Priority 1"), icon: "flag.fill", priority: 1),
        TaskFilter(id: "overdue", title: String(localized: "Overdue"), icon: "exclamationmark.circle", due: .overdue),
        TaskFilter(id: "week", title: String(localized: "Next 7 days"), icon: "calendar.badge.clock", due: .week),
        TaskFilter(id: "nodate", title: String(localized: "No date"), icon: "calendar.badge.minus", due: .none),
        TaskFilter(id: "deadline", title: String(localized: "With a deadline"), icon: "flag.checkered", due: .deadline),
    ]

    /// The presets of a list, first all its tasks; a MatDo list with team projects also "Assigned to me".
    @MainActor
    static func presets(for store: ListStore) -> [TaskFilter] {
        var list = presets
        if store.hasTeamProjects {
            list.insert(TaskFilter(id: "mine", title: String(localized: "Assigned to me"), icon: "person.crop.circle.badge.checkmark", assigned: .me), at: 1)
        }

        return list
    }

    /// The same filter with the ids the list has now (a label or a project made a moment ago gets MatDo's number).
    func renumbered(_ current: (String) -> String) -> TaskFilter {
        var out = self
        out.labelID = labelID.map(current)
        out.projectID = projectID.map(current)
        return out
    }

    /// What a board and a calendar show: every task that matches; with nothing filtered the tasks of their own – a sub-task belongs to the card of its task.
    @MainActor
    func cards(in store: ListStore, today: LocalDate) -> [DoTask] {
        guard !isActive else {
            return store.index.open.filter { matches($0, store: store, today: today) }
        }

        let children = Set(store.index.children.values.joined().map(\.id))
        return store.index.open.filter { !children.contains($0.id) }
    }

    @MainActor
    func matches(_ task: DoTask, store: ListStore, today: LocalDate) -> Bool {
        if let priority, task.priority != priority { return false }
        if let labelID, !task.labels.contains(labelID) { return false }
        if let projectID, task.projectId != projectID { return false }
        switch assigned {
        case .any: break
        case .me: guard let me = store.me?.id, task.assigneeId == me else { return false }
        case .others: guard let who = task.assigneeId, who != store.me?.id else { return false }
        }

        switch due {
        case .any: break
        case .overdue: guard let date = task.dueDate, date < today else { return false }
        case .today: guard let date = task.dueDate, date <= today else { return false }
        case .week: guard let date = task.dueDate, date <= today.adding(days: 6) else { return false }
        case .none: guard task.dueDate == nil else { return false }
        case .deadline: guard task.deadlineDate != nil else { return false }
        }

        let query = text.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let labels = task.labels.compactMap { store.index.labelsByID[$0]?.name }.joined(separator: " ")
            let haystack = [task.content, task.description ?? "", labels, task.comments.map(\.text).joined(separator: " ")].joined(separator: " ")
            return haystack.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }

        return true
    }
}

/// The order of a list of results, as MatDo's toolbar: manual, date, priority, name, created – ascending or descending.
enum TaskSort: String, CaseIterable, Identifiable {
    case manual, due, priority, name, created

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return String(localized: "Manual")
        case .due: return String(localized: "Date")
        case .priority: return String(localized: "Priority")
        case .name: return String(localized: "Name")
        case .created: return String(localized: "Created")
        }
    }

    func sorted(_ tasks: [DoTask], descending: Bool) -> [DoTask] {
        let list: [DoTask]
        switch self {
        case .manual: list = ListIndex.inOrder(tasks)
        case .due: list = ListIndex.inDueOrder(tasks)
        case .priority: list = ListIndex.inDueOrder(tasks).sorted { $0.priority < $1.priority }
        case .name: list = tasks.sorted { $0.content.localizedStandardCompare($1.content) == .orderedAscending }
        case .created:
            list = tasks.map { (made: $0.createdAt ?? .distantPast, task: $0) }.sorted { ($0.made, $0.task.id) < ($1.made, $1.task.id) }.map(\.task)
        }

        return descending ? list.reversed() : list
    }
}

/// Suche: a text and the filters of MatDo's filter page (priority, date, label, project, assigned – a MatDo list with team projects –, completed) and its
/// order; with nothing set, the presets.
struct SearchView: View {
    @Environment(\.today) private var today
    @WideLayout private var wide
    let store: ListStore
    @State private var filter = TaskFilter(id: "search", title: "", icon: "magnifyingglass")
    @State private var showCompleted = false
    @AppStorage("search.sort") private var sort = TaskSort.due
    @AppStorage("search.descending") private var descending = false

    var body: some View {
        let active = filter.isActive || showCompleted
        let pool = showCompleted ? Array(store.data.tasks.values) : store.index.open
        let results = active ? sort.sorted(pool.filter { filter.matches($0, store: store, today: today) }, descending: descending) : []
        List {
            StatusSections(store: store)

            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Menu {
                            Picker("Priority", selection: $filter.priority) {
                                Text("Any priority").tag(Int?.none)
                                ForEach(1...4, id: \.self) { Text(String(localized: "Priority \($0)")).tag(Int?.some($0)) }
                            }
                        } label: {
                            Chip(text: filter.priority.map { String(localized: "Priority \($0)") } ?? String(localized: "Priority"), on: filter.priority != nil, icon: "flag")
                        }
                        .accessibilityIdentifier("filterPriority")

                        Menu {
                            Picker("Date", selection: $filter.due) {
                                ForEach(TaskFilter.Due.allCases) { Text($0.title).tag($0) }
                            }
                        } label: {
                            Chip(text: filter.due == .any ? String(localized: "Date") : filter.due.title, on: filter.due != .any, icon: "calendar")
                        }
                        .accessibilityIdentifier("filterDate")

                        Menu {
                            Picker("Label", selection: $filter.labelID) {
                                Text("Any label").tag(String?.none)
                                ForEach(store.index.labels) { Text("@" + $0.name).tag(String?.some($0.id)) }
                            }
                        } label: {
                            Chip(text: filter.labelID.flatMap { store.index.labelsByID[$0].map { "@" + $0.name } } ?? String(localized: "Label"),
                                 on: filter.labelID != nil, icon: "tag")
                        }

                        Menu {
                            Picker("Project", selection: $filter.projectID) {
                                Text("Any project").tag(String?.none)
                                ForEach(store.index.projects) { Text($0.isInbox ? String(localized: "Inbox") : $0.name).tag(String?.some($0.id)) }
                            }
                        } label: {
                            Chip(text: filter.projectID.flatMap { id in store.index.projectsByID[id].map { $0.isInbox ? String(localized: "Inbox") : $0.name } }
                                    ?? String(localized: "Project"), on: filter.projectID != nil, icon: "folder")
                        }

                        if store.hasTeamProjects {
                            Menu {
                                Picker("Assigned", selection: $filter.assigned) {
                                    ForEach(TaskFilter.Assigned.allCases) { Text($0.title).tag($0) }
                                }
                            } label: {
                                Chip(text: filter.assigned == .any ? String(localized: "Assigned") : filter.assigned.title, on: filter.assigned != .any, icon: "person")
                            }
                            .accessibilityIdentifier("filterAssigned")
                        }

                        Toggle(isOn: $showCompleted) {
                            Text("Completed")
                        }
                        .toggleStyle(.button)
                        .buttonBorderShape(.capsule)
                        .font(.subheadline)
                        .accessibilityIdentifier("filterCompleted")
                    }
                    // a scroll view takes no tap outside of it: the room of the row is in it
                    .padding(.vertical, 6)
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
            }

            if active {
                Section {
                    ForEach(results) { TaskRow(store: store, task: $0) }
                } header: {
                    Text("\(results.count) tasks")
                }
            } else {
                Section("Filters") {
                    ForEach(TaskFilter.presets(for: store)) { preset in
                        NavigationLink {
                            FilterResultView(store: store, filter: preset)
                                .matPushedPage()
                        } label: {
                            Label(preset.title, systemImage: preset.icon)
                        }
                    }

                    NavigationLink {
                        CompletedView(store: store)
                            .matPushedPage()
                    } label: {
                        Label("Completed", systemImage: "checkmark.circle")
                    }
                }
            }
        }
        .onChange(of: filter.renumbered(store.currentID)) { _, current in
            if current != filter { filter = current }
        }
        // always there on the phone: iOS hid the field until the page was drawn down – a search without a field
        .searchable(text: $filter.text, placement: wide ? .automatic : .navigationBarDrawer(displayMode: .always), prompt: Text("Tasks, labels, comments"))
        .navigationTitle(String(localized: "Search"))
        .pageBar()
        .toolbar {
            ToolbarItem(placement: .page(wide: wide)) {
                SortMenu(sort: $sort, descending: $descending)
            }
        }
        .overlay {
            if active && results.isEmpty {
                ContentUnavailableView.search
            }
        }
    }
}

/// The order of a list (the icon of MatDo's toolbar): the sort and its direction.
struct SortMenu: View {
    @Binding var sort: TaskSort
    @Binding var descending: Bool

    var body: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(TaskSort.allCases) { Text($0.title).tag($0) }
            }

            Toggle("Descending", isOn: $descending)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel(String(localized: "Sort"))
        .accessibilityIdentifier("sort")
    }
}

struct Chip: View {
    let text: String
    let on: Bool
    let icon: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(on ? AnyShapeStyle(MatTheme.doRed.opacity(0.15)) : AnyShapeStyle(.quaternary)))
        .foregroundStyle(on ? MatTheme.doRedText : .primary)
        .hitArea(height: 32, minWidth: 0)
    }
}

/// The tasks of a preset filter – as a list, a board with a column per project or a calendar: the choice of this iPhone (a project keeps its own layout).
struct FilterResultView: View {
    @Environment(\.today) private var today
    let store: ListStore
    let filter: TaskFilter
    @AppStorage private var view: ViewOptions
    @AppStorage private var layout: ProjectLayout
    @WideLayout private var wide
    static let standard = ViewOptions(sort: .due)

    init(store: ListStore, filter: TaskFilter) {
        self.store = store
        self.filter = filter
        _view = AppStorage(wrappedValue: Self.standard, "view.filter.\(store.connection.id).\(filter.id)")
        _layout = AppStorage(wrappedValue: .list, "view.layout.\(store.connection.id).\(filter.id)")
    }

    var body: some View {
        Group {
            switch layout {
            case .board:
                ProjectBoardView(store: store, filter: filter, options: view)
                    .layoutPage(store: store, title: filter.title, defaults: QuickDefaults(), view: $view, standard: Self.standard, layout: $layout)
            case .calendar:
                ProjectCalendarView(store: store, filter: filter)
                    .layoutPage(store: store, title: filter.title, defaults: QuickDefaults(), view: $view, standard: Self.standard, layout: $layout)
            case .list:
                list
            }
        }
        // the title in the bar above a board (see `ProjectTasksView`)
        .navigationBarTitleDisplayMode(wide || layout == .board ? .inline : .large)
    }

    private var list: some View {
        let tasks = view.sorted(store.index.open.filter { filter.matches($0, store: store, today: today) })
        return TaskListPage(store: store, title: filter.title, defaults: QuickDefaults(), isEmpty: tasks.isEmpty && !view.showCompleted,
                     emptyTitle: String(localized: "No tasks"), offersTask: false, view: $view, standardView: Self.standard,
                     layout: $layout) {
            Section {
                ForEach(tasks) { TaskRow(store: store, task: $0) }
            }

            if view.showCompleted {
                CompletedSection(store: store) { task, _ in
                    var open = task
                    open.isCompleted = false
                    return filter.matches(open, store: store, today: today)
                }
            }
        }
    }
}
