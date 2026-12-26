import MatKit
import SwiftUI

extension ListStore {
    /// What an empty page says: how the first task is made as long as there is none at all, else what belongs on the page.
    func emptyText(_ page: String?) -> String? {
        data.tasks.isEmpty ? String(localized: "Add your first task – the quick add reads dates, #projects, @labels and p1–p4.") : page
    }

    /// The list of a server that was never read here: what is in it is not known, so no page may say that it is empty.
    var isUnread: Bool { !isUnsynced && lastSync == nil && data.tasks.isEmpty && state != .ok && state != .idle }
}

/// A list of tasks with what every list has: the state of the sync above it, pull to refresh, the "+" with the defaults of the page, and the empty
/// state that offers the first task (MatDesign LIST-11).
struct TaskListPage<Content: View>: View {
    let store: ListStore
    let title: String
    let defaults: QuickDefaults
    let isEmpty: Bool
    var emptyTitle = String(localized: "Nothing to do")
    var emptyText: String?
    /// The empty page offers a task: not a filter, which a new task would not be in.
    var offersTask = true
    /// The view of the page (the button "Ansicht" beside the settings) and its default; nil = no such button.
    var view: Binding<ViewOptions>?
    var standardView = ViewOptions(sort: .manual)
    /// A project's layout in the same menu (nil on the other pages).
    var layout: Binding<ProjectLayout>?
    @ViewBuilder let content: () -> Content
    @WideLayout private var wide
    @Environment(\.quickAdd) private var quickAdd

    var body: some View {
        List {
            StatusSections(store: store)

            content()
        }
        .listStyle(.insetGrouped)
        .matGroupedBackground()
        // the last row can be scrolled above the round "+"
        .contentMargins(.bottom, AddButton.room, for: .scrollContent)
        .modifier(ListDropZone(store: store))
        .overlay {
            if isEmpty && !store.isLoading {
                if store.isUnread {
                    if store.state != .signedOut { unread }
                } else {
                    empty
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            AddButton(defaults: defaults)
        }
        .refreshable {
            await store.sync()
        }
        .navigationTitle(title)
        .pageBar()
        .toolbar {
            if let view {
                ToolbarItem(placement: .page(wide: wide)) {
                    ViewMenu(options: view, standard: standardView, layout: layout)
                }
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: "checkmark.circle")
        } description: {
            if let emptyText {
                Text(emptyText)
            }
        } actions: {
            if offersTask {
                Button {
                    quickAdd(defaults)
                } label: {
                    Text("Add a task")
                }
                .buttonStyle(.borderedProminent)
                .tint(MatTheme.doRed)
                .accessibilityIdentifier("addFirst")
            }
        }
    }

    /// The first sync failed; the line above says why.
    private var unread: some View {
        NotLoadedView { await store.sync() }
    }
}

/// A page whose first load did not work: why, and the way to try again.
struct NotLoadedView: View {
    /// nil when the page says it above.
    var problem: String?
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Not loaded yet", systemImage: "arrow.clockwise")
        } description: {
            if let problem {
                Text(problem)
            }
        } actions: {
            Button {
                Task { await retry() }
            } label: {
                Text("Try again")
            }
            .accessibilityIdentifier("loadAgain")
        }
    }
}

extension ToolbarItemPlacement {
    /// The buttons of a page. On a wide screen a task is a column at the right with its own buttons at the top right: those of the page beside it stand on
    /// the page's side.
    static func page(wide: Bool) -> ToolbarItemPlacement { wide ? .topBarLeading : .topBarTrailing }
}

/// A task and its open sub-tasks as rows (indented; folded ones hidden). With a group (wide) its rows take a task dropped on them (`ListDropTarget`):
/// onto a task = before it, onto a sub-task = after its family.
struct TaskTree: View {
    let store: ListStore
    let tasks: [DoTask]
    var showProject = false
    @Binding var folded: Set<String>
    var group: DropGroup?

    var body: some View {
        ForEach(rows, id: \.task.id) { row in
            TaskRow(store: store, task: row.task, options: RowOptions(showProject: showProject, depth: row.depth, childCount: row.children,
                                                                      folded: folded.contains(row.task.id), onFold: {
                withAnimation {
                    if folded.contains(row.task.id) { folded.remove(row.task.id) } else { folded.insert(row.task.id) }
                }
            }))
            .modifier(ListDropTarget(store: store, group: group, before: row.before, spot: row.task.id, showsLine: row.depth == 0))
        }
    }

    private var rows: [(task: DoTask, depth: Int, children: Int, before: String?)] {
        var out: [(DoTask, Int, Int, String?)] = []
        func walk(_ list: [DoTask], _ depth: Int, _ next: String?) {
            for task in list {
                let children = store.index.children[task.id] ?? []
                out.append((task, depth, children.count, depth == 0 ? task.id : next))
                if !folded.contains(task.id) && depth < 8 {
                    walk(children, depth + 1, next)
                }
            }
        }

        for (index, task) in tasks.enumerated() {
            walk([task], 0, index + 1 < tasks.count ? tasks[index + 1].id : nil)
        }
        return out
    }
}

// MARK: - Heute

struct TodayView: View {
    @Environment(\.today) private var today
    let store: ListStore
    /// The overdue tasks being rescheduled, as they were when "Reschedule" was tapped.
    @State private var rescheduling: [DoTask]?
    @AppStorage("view.today") private var view = Self.standard
    @AppStorage("today.layout") private var look = DayLook.list
    @WideLayout private var wide
    static let standard = ViewOptions(sort: .due)

    var body: some View {
        let due = store.due(by: today)
        let overdue = view.sorted(due.filter { $0.dueDate! < today })
        let todays = view.sorted(due.filter { $0.dueDate! == today })
        Group {
            if look == .timeline && store.plansDays {
                DayTimelineView(store: store, day: today, overdue: ListIndex.inDueOrder(overdue), tasks: ListIndex.inDueOrder(todays)) { rescheduling = overdue }
                    .overlay(alignment: .bottomTrailing) {
                        AddButton(defaults: QuickDefaults(dueDate: today))
                    }
                    .refreshable { await store.sync() }
                    .navigationTitle(String(localized: "Today"))
                    .pageBar()
            } else {
                list(overdue, todays)
            }
        }
        .toolbar {
            // a MatDo that keeps no length has no timeline
            if store.plansDays {
                ToolbarItem(placement: .page(wide: wide)) {
                    DayLookButton(look: $look)
                }
            }
        }
        // the sheet of the swipe for every overdue task: each takes the day chosen and keeps its time and repetition
        .sheet(isPresented: Binding(get: { rescheduling != nil }, set: { if !$0 { rescheduling = nil } })) {
            let tasks = rescheduling ?? []
            ScheduleSheet(title: String(localized: "Overdue tasks: \(tasks.count)"), value: DueValue(date: today), many: true) { value in
                store.reschedule(tasks, to: value.date)
            }
        }
        .closedByRoute { rescheduling = nil }
    }

    private func list(_ overdue: [DoTask], _ todays: [DoTask]) -> some View {
        TaskListPage(store: store, title: String(localized: "Today"), defaults: QuickDefaults(dueDate: today),
                     isEmpty: overdue.isEmpty && todays.isEmpty && !view.showCompleted,
                     emptyTitle: String(localized: "Nothing due today"), emptyText: String(localized: "Enjoy the day – or add what you want to do today."),
                     view: $view, standardView: Self.standard) {
            if !overdue.isEmpty {
                Section {
                    ForEach(overdue) { TaskRow(store: store, task: $0) }
                } header: {
                    HStack {
                        Text("Overdue")
                        Spacer()
                        Button {
                            rescheduling = overdue
                        } label: {
                            Text("Reschedule")
                                .hitArea(height: 20)
                        }
                        .font(.footnote)
                        .textCase(nil)
                        .accessibilityIdentifier("rescheduleOverdue")
                    }
                }
            }

            if !todays.isEmpty {
                let group = DropGroup(kind: .day(today))
                Section {
                    ForEach(todays) { task in
                        TaskRow(store: store, task: task)
                            .modifier(ListDropTarget(store: store, group: group, before: nil, spot: task.id))
                    }
                } header: {
                    Text(DayText.heading(today))
                        .modifier(ListDropTarget(store: store, group: group, before: nil))
                }
            }

            if view.showCompleted {
                CompletedSection(store: store, title: String(localized: "Completed today"), isRecent: true) { _, completion in completion.isOn(today) }
            }
        }
    }
}

// MARK: - Demnächst

struct UpcomingView: View {
    @Environment(\.today) private var today
    let store: ListStore
    static let days = 14
    @AppStorage("view.upcoming") private var view = Self.standard
    static let standard = ViewOptions(sort: .due)

    var body: some View {
        let end = today.adding(days: Self.days - 1)
        let tasks = view.sorted(store.due(by: end))
        let overdue = tasks.filter { $0.dueDate! < today }
        TaskListPage(store: store, title: String(localized: "Upcoming"), defaults: QuickDefaults(dueDate: today.adding(days: 1)),
                     isEmpty: tasks.isEmpty && !view.showCompleted, emptyTitle: String(localized: "Nothing in the next two weeks"),
                     emptyText: store.emptyText(String(localized: "Tasks with a date show up here.")), view: $view, standardView: Self.standard) {
            if !overdue.isEmpty {
                Section("Overdue") {
                    ForEach(overdue) { TaskRow(store: store, task: $0) }
                }
            }

            ForEach(0..<Self.days, id: \.self) { offset in
                let day = today.adding(days: offset)
                let list = tasks.filter { $0.dueDate == day }
                if !list.isEmpty {
                    // a task dropped onto a day takes it (its time and repetition stay)
                    let group = DropGroup(kind: .day(day))
                    Section {
                        ForEach(list) { task in
                            TaskRow(store: store, task: task)
                                .modifier(ListDropTarget(store: store, group: group, before: nil, spot: task.id))
                        }
                        AddInSectionRow(defaults: QuickDefaults(dueDate: day))
                            .modifier(ListDropTarget(store: store, group: group, before: nil, spot: "add"))
                    } header: {
                        Text(offset == 0 ? String(localized: "Today") + " · " + DayText.heading(day)
                             : offset == 1 ? String(localized: "Tomorrow") + " · " + DayText.heading(day) : DayText.heading(day))
                            .modifier(ListDropTarget(store: store, group: group, before: nil))
                    }
                }
            }

            if view.showCompleted {
                // the check-offs of what was due in these two weeks (or is checked off today)
                CompletedSection(store: store, isRecent: true) { _, completion in
                    completion.isOn(today) || completion.dueDate.map { $0 >= today && $0 <= end } ?? false
                }
            }
        }
    }
}

// MARK: - Eingang, a project

struct InboxView: View {
    let store: ListStore

    var body: some View {
        if let inbox = store.data.inbox {
            ProjectTasksView(store: store, projectID: inbox.id)
        } else {
            TaskListPage(store: store, title: String(localized: "Inbox"), defaults: QuickDefaults(), isEmpty: true, emptyText: store.emptyText(nil)) {}
        }
    }
}

/// A project: its tasks without a section, then each section; sub-tasks under their task, foldable.
struct ProjectTasksView: View {
    let store: ListStore
    /// The id the page was opened with. A project made a moment ago gets MatDo's number while its page is open: `projectID` is the one it has now.
    private let pageID: String
    private var projectID: String { store.currentID(pageID) }
    @State private var folded: Set<String> = []
    @State private var addingSection = false
    @State private var editing = false
    @State private var sectionName = ""
    @State private var renaming: DoSection?
    /// A name that another section of the project has, as it was typed, and the section it was meant for (nil = a new one).
    @State private var taken: (name: String, section: DoSection?)?
    @State private var nameIsTaken = false
    @State private var nameIsTooLong = false
    @State private var confirmDelete = false
    /// The section to be deleted, in the list or on the board.
    @State private var doomed: DoSection?
    @State private var reordering = false
    @State private var orderingSections = false
    @State private var showTeam = false
    @AppStorage private var view: ViewOptions
    static let standard = ViewOptions(sort: .manual)
    @Environment(\.dismiss) private var dismiss
    @WideLayout private var wide

    init(store: ListStore, projectID: String) {
        self.store = store
        pageID = projectID
        _view = AppStorage(wrappedValue: Self.standard, "view.project.\(store.connection.id).\(projectID)")
    }

    var body: some View {
        let project = store.data.projects[projectID]
        let top = store.index.byProject[projectID] ?? []
        let sections = project?.sections ?? []
        let loose = top.filter { task in task.sectionId == nil || !sections.contains { $0.id == task.sectionId } }
        let title = project.map { $0.isInbox ? String(localized: "Inbox") : $0.name } ?? ""
        let shownLayout = reordering ? .list : project?.layout ?? .list
        let isEmpty = top.isEmpty && sections.isEmpty && !view.showCompleted
        Group {
        switch shownLayout {
        case .board:
            ProjectBoardView(store: store, projectID: projectID, options: view,
                             addSection: { sectionName = ""; addingSection = true },
                             renameSection: { renaming = $0; sectionName = $0.name },
                             deleteSection: { doomed = $0 })
                .layoutPage(store: store, title: title, defaults: QuickDefaults(projectId: projectID), view: $view, standard: Self.standard, layout: layoutBinding)
        case .calendar:
            ProjectCalendarView(store: store, projectID: projectID)
                .layoutPage(store: store, title: title, defaults: QuickDefaults(projectId: projectID), view: $view, standard: Self.standard, layout: layoutBinding)
        case .list:
        TaskListPage(store: store, title: title, defaults: QuickDefaults(projectId: projectID), isEmpty: isEmpty, emptyText: isEmpty ? emptyText(project) : nil,
                     view: reordering ? nil : $view, standardView: Self.standard, layout: reordering ? nil : layoutBinding) {
            if reordering {
                // the order of each part by dragging (MatDo's drag and drop; sub-tasks move with their task)
                if !loose.isEmpty {
                    Section {
                        ForEach(loose) { ReorderRow(task: $0) }
                            .onMove { move(loose, $0, $1) }
                    }
                }

                ForEach(sections) { section in
                    let list = top.filter { $0.sectionId == section.id }
                    Section(section.name) {
                        ForEach(list) { ReorderRow(task: $0) }
                            .onMove { move(list, $0, $1) }
                    }
                }
            } else {
            if !loose.isEmpty {
                let shown = view.sorted(loose)
                Section {
                    TaskTree(store: store, tasks: shown, folded: $folded, group: dropGroup(nil, shown))
                }
            }

            ForEach(sections) { section in
                let list = top.filter { $0.sectionId == section.id }
                let shown = view.sorted(list)
                let group = dropGroup(section.id, shown)
                Section {
                    TaskTree(store: store, tasks: shown, folded: $folded, group: group)
                    AddInSectionRow(defaults: QuickDefaults(projectId: projectID, sectionId: section.id))
                        .modifier(ListDropTarget(store: store, group: group, before: nil, spot: "add"))
                } header: {
                    // under another section's heading = into that section (at its top)
                    HStack {
                        Text(section.name)
                        // the style `.secondary` would be a lighter grey than the one a header has already
                        Text("\(list.count)")
                            .foregroundStyle(Color.secondary)
                        Spacer()
                        Menu {
                            Button { renaming = section; sectionName = section.name } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { doomed = section } label: { Label("Delete section", systemImage: "trash") }
                                .tint(.red)
                        } label: {
                            Image(systemName: "ellipsis")
                                .hitArea(height: 24)
                        }
                        .padding(.trailing, -7)
                        .accessibilityLabel(String(localized: "Section menu"))
                        .accessibilityIdentifier("sectionMenu")
                    }
                    .modifier(ListDropTarget(store: store, group: group, before: shown.first?.id))
                }
            }

            // as the filter "Erledigt" of the web's page of a project (Ansicht › Show completed)
            if view.showCompleted {
                CompletedSection(store: store) { task, _ in task.projectId == projectID }
            }
            }
        }
        }
        }
        // The title in the bar: the board scrolls sideways and in its columns, so a large title would never collapse – it stood above the columns for good,
        // and on the iPad its room stayed empty under the small one (user 11.12.2026 "zu viel Abstand oben drüber"). Said here and not in the branch of the
        // board: a mode that came with the layout left the room of the large title behind.
        .navigationBarTitleDisplayMode(wide || shownLayout == .board ? .inline : .large)
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .toolbar {
            ToolbarItem(placement: .page(wide: wide)) {
                if reordering {
                    Button("Done") { withAnimation { reordering = false } }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("reorderDone")
                } else {
                Menu {
                    Button { sectionName = ""; addingSection = true } label: { Label("Add section", systemImage: "rectangle.stack.badge.plus") }
                    if top.count > 1 && view.sort == .manual && (project?.layout ?? .list) == .list {
                        Button { withAnimation { reordering = true } } label: { Label("Reorder tasks", systemImage: "arrow.up.arrow.down") }
                            .accessibilityIdentifier("reorderTasks")
                    }

                    if sections.count > 1 {
                        Button { orderingSections = true } label: { Label("Reorder sections", systemImage: "list.number") }
                    }

                    if let project, !project.isInbox {
                        let offers = project.offers
                        if offers.contains(.edit) {
                            Button { editing = true } label: { Label("Edit project", systemImage: "pencil") }
                                .accessibilityIdentifier("editProject")
                        }
                        if store.managesTeams {
                            if project.teamId != nil {
                                // who is in it, inviting by address, roles, leaving – as the web's pages of a team
                                Button { showTeam = true } label: { Label("Team and members", systemImage: "person.2") }
                                    .accessibilityIdentifier("projectTeam")
                            } else if offers.contains(.edit) {
                                Button { editing = true } label: { Label("Share with a team", systemImage: "person.badge.plus") }
                            }
                        }
                        if offers.contains(.delete) {
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete project", systemImage: "trash") }
                                .tint(.red)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("projectMenu")
                }
            }
        }
        .navigationDestination(isPresented: $showTeam) {
            if let id = project?.teamId {
                TeamView(store: store, team: MatDoTeam(id: id, name: project?.teamName ?? ""))
                    .matPushedPage()
            }
        }
        .sheet(isPresented: $orderingSections) {
            SectionOrderSheet(store: store, projectID: projectID)
        }
        .alert(String(localized: "Add section"), isPresented: $addingSection) {
            TextField("Name", text: $sectionName)
            Button("Add") { saveSection(nil) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(String(localized: "Rename section"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $sectionName)
            Button("Save") {
                if let section = renaming { saveSection(section) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert(String(localized: "There is a section called “\(taken?.name ?? "")” in this project already."), isPresented: $nameIsTaken) {
            Button("Choose another name") {
                if let section = taken?.section { renaming = section } else { addingSection = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(Limits.hint(Limits.excess(sectionName, Limits.name)) ?? "", isPresented: $nameIsTooLong) {
            Button("Choose another name") {
                if let section = taken?.section { renaming = section } else { addingSection = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(String(localized: "Delete the project with its tasks?"), isPresented: $confirmDelete) {
            Button("Delete project", role: .destructive) { store.deleteProject(projectID) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(String(localized: "Delete the section “\(doomed?.name ?? "")”?"),
               isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { section in
            Button("Delete section", role: .destructive) { store.deleteSection(projectID, sectionID: section.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its tasks stay in the project.")
        }
        // deleted, here or on another device: the page goes (beside the sidebar it is the first of its stack and cannot, there `DoSplitView` shows another one)
        .onChange(of: project == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .sheet(isPresented: $editing) {
            if let project {
                ProjectEditor(store: store, project: project)
            }
        }
    }
}

extension ProjectTasksView {
    /// Of a project in which something was done already nobody says "yet"; the inbox is no project.
    private func emptyText(_ project: DoProject?) -> String? {
        let isNew = project?.isInbox == false && !store.data.tasks.values.contains { $0.projectId == projectID }
        return store.emptyText(isNew ? String(localized: "No tasks in this project yet.") : nil)
    }

    /// Adds a section or gives one another name. MatDo keeps a name once in a project and would refuse it with the next sync, when the question is long gone:
    /// it is said here, and what was typed stays in the field.
    private func saveSection(_ section: DoSection?) {
        let name = sectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != section?.name else { return }
        if Limits.excess(name, Limits.name) > 0 {
            taken = (name, section)
            nameIsTooLong = true
        } else if store.isMatDo, store.data.section(taking: name, in: projectID, except: section.map { store.currentID($0.id) }) != nil {
            taken = (name, section)
            nameIsTaken = true
        } else if let section {
            store.renameSection(projectID, sectionID: section.id, name: name)
        } else {
            store.addSection(projectID, name: name)
        }
    }

    /// The project's layout as the "Ansicht" menu changes it: the project's field `view` (FORMAT.md) – a `PATCH` of MatDo, a record of a local list –,
    /// so every device shows it; nil for a project of a newer client (shown, not changed).
    fileprivate var layoutBinding: Binding<ProjectLayout>? {
        guard let project = store.data.projects[projectID], !project.isReadOnly else {
            return nil
        }

        let store = store
        let id = projectID
        return Binding {
            store.data.projects[id]?.layout ?? .list
        } set: { layout in
            if layout != store.data.projects[id]?.layout {
                store.updateProject(id, ["view": .string(layout.rawValue)])
            }
        }
    }
}

/// A task while its list is put in order: the title and what it has below it.
private struct ReorderRow: View {
    let task: DoTask

    var body: some View {
        HStack(spacing: 12) {
            CheckCircle(priority: task.priority, done: false)
            Text(task.content)
                .lineLimit(2)
        }
        .accessibilityIdentifier("reorderRow")
    }
}

extension ProjectTasksView {
    /// A part of the project (its tasks without a section, a section) as the group of a drop: its tasks as shown, the manual order.
    fileprivate func dropGroup(_ section: String?, _ shown: [DoTask]) -> DropGroup {
        DropGroup(kind: .section(project: projectID, section: section), members: shown.map(\.id), manual: view.sort == .manual)
    }

    /// The new order of one part of the project: MatDo `tasks/reorder`, a list on this iPhone its records.
    fileprivate func move(_ list: [DoTask], _ from: IndexSet, _ to: Int) {
        var ids = list.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        store.reorder(ids)
    }
}

/// The order of the sections of a project, by dragging.
struct SectionOrderSheet: View {
    let store: ListStore
    let projectID: String
    @Environment(\.dismiss) private var dismiss
    @State private var ids: [String] = []

    var body: some View {
        let sections = store.data.projects[projectID]?.sections ?? []
        NavigationStack {
            List {
                ForEach(ids, id: \.self) { id in
                    Label(sections.first { $0.id == store.currentID(id) }?.name ?? "", systemImage: "rectangle.split.1x2")
                }
                .onMove { ids.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(String(localized: "Reorder sections"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.reorderSections(projectID, ids)
                        dismiss()
                    }
                }
            }
            .onAppear { ids = sections.map(\.id) }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }
}

/// "Add a task" at the foot of a section.
struct AddInSectionRow: View {
    @Environment(\.quickAdd) private var quickAdd
    let defaults: QuickDefaults

    var body: some View {
        Button {
            quickAdd(defaults)
        } label: {
            Label("Add a task", systemImage: "plus")
                .font(.subheadline)
        }
    }
}

// MARK: - a label, the completed

struct LabelTasksView: View {
    let store: ListStore
    /// As the page of a project: opened with this id, `labelID` is the one it has now.
    private let pageID: String
    private var labelID: String { store.currentID(pageID) }
    @AppStorage private var view: ViewOptions
    static let standard = ViewOptions(sort: .due)
    @Environment(\.dismiss) private var dismiss

    init(store: ListStore, labelID: String) {
        self.store = store
        pageID = labelID
        _view = AppStorage(wrappedValue: Self.standard, "view.label.\(store.connection.id).\(labelID)")
    }

    var body: some View {
        let label = store.index.labelsByID[labelID]
        let tasks = view.sorted(store.index.open.filter { $0.labels.contains(labelID) })
        TaskListPage(store: store, title: label.map { "@" + $0.name } ?? "", defaults: QuickDefaults(labelIds: [labelID]),
                     isEmpty: tasks.isEmpty && !view.showCompleted, emptyText: store.emptyText(String(localized: "No open tasks with this label.")),
                     view: $view, standardView: Self.standard) {
            Section {
                ForEach(tasks) { TaskRow(store: store, task: $0) }
            }

            if view.showCompleted {
                CompletedSection(store: store) { task, _ in task.labels.contains(labelID) }
            }
        }
        // as the page of a project
        .onChange(of: label == nil) { _, isGone in
            if isGone { dismiss() }
        }
    }
}

/// Erledigt: every check-off, newest first, day by day; the newest one of a task can be taken back.
struct CompletedView: View {
    @Environment(\.today) private var today
    let store: ListStore
    @State private var history = CompletedHistory(limit: 500)

    struct Entry: Identifiable {
        let completion: DoCompletion
        let task: DoTask
        var id: String { task.id + "/" + completion.id }
    }

    var body: some View {
        let entries = history.entries(of: store)
        let hasMore = history.hasMore(than: entries.count, in: store)
        let days = Dictionary(grouping: entries.prefix(history.limit)) { LocalDate($0.completion.at ?? Date()) }
        List {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                let short = DayText.short(day, today: today)
                Section(short == DayText.heading(day) ? short : short + " · " + DayText.heading(day)) {
                    ForEach(days[day]!.sorted { ($0.completion.at ?? .distantPast) > ($1.completion.at ?? .distantPast) }) { entry in
                        CompletedRow(store: store, entry: entry, history: history)
                    }
                }
            }

            if hasMore {
                Section {
                    if entries.isEmpty {
                        Text("Nothing completed")
                            .foregroundStyle(.secondary)
                    }

                    LoadOlderRow(history: history) { await history.loadOlder(from: store) }
                }
            }
        }
        .matReadableWidth()
        .matGroupedBackground()
        .overlay {
            if entries.isEmpty && !hasMore {
                ContentUnavailableView("Nothing completed yet", systemImage: "checkmark.circle", description: Text("What you check off shows here."))
            }
        }
        .navigationTitle(String(localized: "Completed"))
        .pageBar()
        .refreshable { await store.sync() }
    }
}

struct CompletedRow: View {
    @Environment(\.openTask) private var openTask
    @Environment(\.today) private var today
    let store: ListStore
    let entry: CompletedView.Entry
    let history: CompletedHistory
    /// The day too (a list not grouped by day: Ansicht › Show completed).
    var showDay = false

    var body: some View {
        let canUndo = entry.task.completions.first?.id == entry.completion.id
            && (entry.task.isCompleted ? entry.completion.nextDue == nil : entry.completion.nextDue != nil && entry.task.dueDate == entry.completion.nextDue)
        HStack(spacing: 12) {
            CheckCircle(priority: entry.task.priority, done: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.task.content)
                HStack(spacing: 6) {
                    if let at = entry.completion.at {
                        Text((showDay ? DayText.short(LocalDate(at), today: today) + " " : "") + DayText.time(at))
                    }

                    if let next = entry.completion.nextDue {
                        Label(DayText.short(next, today: today), systemImage: "repeat")
                            .labelStyle(.compactMeta)
                    }

                    if let by = entry.completion.by, store.connection.kind == .matdo {
                        Text(by)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityIdentifier("completedRow")
        .swipeActions(edge: .leading) {
            if canUndo {
                Button {
                    history.handOver(entry.task, to: store)
                    store.reopen(entry.task.id)
                } label: {
                    Label("Reopen", systemImage: "arrow.uturn.backward")
                }
                .tint(.blue)
            }
        }
    }

    private func open() {
        history.handOver(entry.task, to: store)
        openTask(entry.task.id)
    }
}
