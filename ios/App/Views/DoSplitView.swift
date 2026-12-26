import MatKit
import SwiftUI

/// A page of MatDo on a wide screen: what the sidebar shows beside it.
enum DoPage: Hashable {
    case today, upcoming, inbox, search, projects, completed
    case project(String)
    case label(String)
    case filter(String)

    /// The page of a tab of the phone (and back): the tabs and the sidebar show the same when the window changes between narrow and wide.
    init(tab: String) {
        switch tab {
        case "upcoming": self = .upcoming
        case "inbox": self = .inbox
        case "projects": self = .projects
        case "search": self = .search
        default: self = .today
        }
    }

    var tab: String {
        switch self {
        case .today: return "today"
        case .upcoming: return "upcoming"
        case .inbox: return "inbox"
        case .search: return "search"
        default: return "projects"
        }
    }

    /// The same page with the id the list has now: a project or a label made a moment ago gets MatDo's number while its page is open.
    func renumbered(_ current: (String) -> String) -> DoPage {
        switch self {
        case .project(let id): return .project(current(id))
        case .label(let id): return .label(current(id))
        default: return self
        }
    }

    /// The project or the label of the page is not in the list any more: deleted, here or on another device.
    @MainActor
    func isGone(from store: ListStore) -> Bool {
        switch self {
        case .project(let id): return store.project(id) == nil
        case .label(let id): return store.label(id) == nil
        default: return false
        }
    }

    /// What "+" (and ⌘N) puts into a new task here.
    func quickDefaults(today: LocalDate) -> QuickDefaults {
        switch self {
        case .today: return QuickDefaults(dueDate: today)
        case .project(let id): return QuickDefaults(projectId: id)
        case .label(let id): return QuickDefaults(labelIds: [id])
        default: return QuickDefaults()
        }
    }
}

/// MatDo on a wide screen (an iPad, its app in a large window), as Reminders on the iPad: the sidebar – Heute, Demnächst, Eingang, Suche, the projects
/// (folded open or shut), the labels, the filters and Erledigt, the settings – beside the page chosen; a task opened from any page is a column at the right
/// (the inspector), so a list, a board or a calendar keeps the whole width while none is open.
struct DoSplitView: View {
    let store: ListStore
    @Binding var page: DoPage
    /// The task in the column at the right.
    let open: TaskDraft?
    let closeTask: () -> Void
    let openSettings: () -> Void
    @State private var path = NavigationPath()

    var body: some View {
        NavigationSplitView {
            DoSidebar(store: store, page: Binding(get: { page.renumbered(store.currentID) }, set: { if let new = $0 { page = new } }), openSettings: openSettings)
        } detail: {
            NavigationStack(path: $path) {
                content
                    .id(page)
                    // the title in the bar: a large one was there at the start only – after another page was chosen iPadOS left its room empty
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationDestination(for: ProjectsPage.self) { page in
                        Group {
                            switch page {
                            case .project(let id): ProjectTasksView(store: store, projectID: id)
                            case .label(let id): LabelTasksView(store: store, labelID: id)
                            }
                        }
                        .matPushedPage()
                    }
            }
        }
        // Beside the split view and not on the stack: there it belonged to the first page of the stack, and a task of a page pushed onto it – a project of
        // "Alle Projekte", a filter of the search – did not open. Here the page keeps its own bar, too, and upright the sidebar makes room for the task.
        .inspector(isPresented: Binding(get: { open != nil }, set: { if !$0 { closeTask() } })) {
            if let open {
                TaskDetailView(draft: open, onClose: closeTask)
                    .id(open.id)
                    // where iPadOS lays the column over the list, the red "+" shone through it; down to the edge also after typing, when iPadOS still keeps
                    // the room of the keyboard that is gone
                    .background { Color(.systemGroupedBackground).ignoresSafeArea() }
                    .inspectorColumnWidth(min: 340, ideal: 400, max: 520)
            }
        }
        .onChange(of: page) { _, _ in path = NavigationPath() }
        // the page is the root of its stack and cannot go by itself
        .onChange(of: page.isGone(from: store), initial: true) { _, gone in
            if gone { page = .projects }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .today: TodayView(store: store)
        case .upcoming: UpcomingView(store: store)
        case .inbox: InboxView(store: store)
        case .search: SearchView(store: store)
        case .projects: ProjectsView(store: store)
        case .completed: CompletedView(store: store)
        case .project(let id): ProjectTasksView(store: store, projectID: id)
        case .label(let id): LabelTasksView(store: store, labelID: id)
        case .filter(let id):
            if let filter = TaskFilter.presets(for: store).first(where: { $0.id == id }) {
                FilterResultView(store: store, filter: filter)
            } else {
                TodayView(store: store)
            }
        }
    }
}

struct DoSidebar: View {
    let store: ListStore
    @Binding var page: DoPage?
    let openSettings: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.today) private var today
    @AppStorage("sidebar.projects") private var showProjects = true
    @AppStorage("sidebar.labels") private var showLabels = true
    @AppStorage("sidebar.filters") private var showFilters = false

    var body: some View {
        let dueCount = store.due(by: today).count
        let inboxCount = store.data.inbox.map { inbox in store.index.open.filter { $0.projectId == inbox.id }.count } ?? 0
        let projects = store.index.projects.filter { !$0.isInbox }
        let personal = ProjectTree.ordered(projects.filter { $0.teamId == nil })
        let shared = store.teamsOfProjects.flatMap { team in ProjectTree.ordered(projects.filter { $0.teamId == team.id }) }
        List(selection: $page) {
            Section {
                row("Today", "star", .today, "sidebar.today", badge: dueCount)
                    .modifier(SidebarDropTarget(page: .today, store: store))
                row("Upcoming", "calendar", .upcoming, "sidebar.upcoming")
                row("Inbox", "tray", .inbox, "sidebar.inbox", badge: inboxCount)
                    .modifier(SidebarDropTarget(page: .inbox, store: store))
                row("Search", "magnifyingglass", .search, "sidebar.search")
            }

            Section(isExpanded: $showProjects) {
                ForEach(personal + shared) { project in
                    ProjectRow(project: project, count: count(project.id), showTeam: project.teamId != nil,
                               depth: ProjectTree.depth(of: project, in: store.data.projects))
                        .tag(DoPage.project(project.id))
                        .modifier(SidebarDropTarget(page: .project(project.id), store: store))
                        .accessibilityIdentifier("sidebar.project")
                }
                row("All projects", "folder", .projects, "sidebar.projects")
            } header: {
                Text("Projects")
            }

            if !store.index.labels.isEmpty {
                Section(isExpanded: $showLabels) {
                    ForEach(store.index.labels) { label in
                        Label {
                            Text(label.name)
                        } icon: {
                            Image(systemName: "tag.fill")
                                .modifier(RowColor(Color(hexText: label.color)))
                        }
                        .badge(store.index.open.filter { $0.labels.contains(label.id) }.count)
                        .tag(DoPage.label(label.id))
                        .modifier(SidebarDropTarget(page: .label(label.id), store: store))
                        .accessibilityIdentifier("sidebar.label")
                    }
                } header: {
                    Text("Labels")
                }
            }

            Section(isExpanded: $showFilters) {
                ForEach(TaskFilter.presets(for: store)) { filter in
                    Label(filter.title, systemImage: filter.icon)
                        .tag(DoPage.filter(filter.id))
                }
                row("Completed", "checkmark.circle", .completed, "sidebar.completed")
            } header: {
                Text("Filters")
            }

            Section {
                Button(action: openSettings) {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("sidebar.settings")
            }
        }
        .matSidebar(fill: MatTheme.doRed, symbols: MatTheme.doRedText)
        // with two lists the switcher says it: the name stood twice, side by side
        .navigationTitle(model.connections.count > 1 ? "" : store.connection.name)
        .toolbar {
            if model.connections.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    ListSwitcher(isInSidebar: true)
                }
            }
        }
    }

    /// A row: the badge before the tag – a tag inside a badge is no longer the row's, and the row cannot be chosen.
    private func row(_ title: LocalizedStringKey, _ symbol: String, _ tag: DoPage, _ identifier: String, badge: Int = 0) -> some View {
        Label(title, systemImage: symbol)
            .badge(badge)
            .tag(tag)
            .accessibilityIdentifier(identifier)
    }

    private func count(_ projectID: String) -> Int {
        store.index.open.filter { $0.projectId == projectID }.count
    }
}

/// The keys of a keyboard on the iPad (and with one on a phone): ⌘N a new task with the defaults of the page, ⌘F the search, ⌘1 to ⌘5 Heute,
/// Demnächst, Eingang, Projekte, Suche. Invisible: iPadOS lists them when ⌘ is held.
struct DoKeyboardShortcuts: View {
    let newTask: () -> Void
    let show: (DoPage) -> Void

    var body: some View {
        Group {
            Button("New task", action: newTask)
                .keyboardShortcut("n", modifiers: .command)
            Button("Search tasks") { show(.search) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Today") { show(.today) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Upcoming") { show(.upcoming) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Inbox") { show(.inbox) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Projects") { show(.projects) }
                .keyboardShortcut("4", modifiers: .command)
            Button("Search") { show(.search) }
                .keyboardShortcut("5", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
