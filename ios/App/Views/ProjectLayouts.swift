import MatKit
import SwiftUI

// The layouts of a project besides the list (MatDoDesktop docs/CONCEPT.md › A project as a list, a board or a calendar; MatDo's `_Board`/`_Calendar`):
// chosen in "Ansicht" (`ViewMenu`), kept as the project's field `view`.

extension View {
    /// What every page of a project has around its layout: the title, "Ansicht" with the layout, the "+" with the project, pull to refresh.
    func layoutPage(store: ListStore, title: String, defaults: QuickDefaults, view: Binding<ViewOptions>, standard: ViewOptions,
                    layout: Binding<ProjectLayout>?) -> some View {
        modifier(LayoutPage(store: store, title: title, defaults: defaults, view: view, standard: standard, layout: layout))
    }
}

private struct LayoutPage: ViewModifier {
    @WideLayout private var wide
    let store: ListStore
    let title: String
    let defaults: QuickDefaults
    let view: Binding<ViewOptions>
    let standard: ViewOptions
    let layout: Binding<ProjectLayout>?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                AddButton(defaults: defaults)
            }
            .refreshable {
                await store.sync()
            }
            .navigationTitle(title)
            .pageBar()
            .toolbar {
                ToolbarItem(placement: .page(wide: wide)) {
                    ViewMenu(options: view, standard: standard, layout: layout)
                }
            }
    }
}

/// What a list says above its tasks – not saved, offline, signed out, loading – for the layouts that are no list. It stands in the stack of the page.
struct PageStatus: View {
    let store: ListStore

    var body: some View {
        if store.saveProblem != nil || store.isLoading || SyncBanner.isShown(store) {
            VStack(alignment: .leading, spacing: 10) {
                SaveProblemBanner(store: store)
                if store.isLoading { LoadingRow() }
                SyncBanner(store: store)
            }
        }
    }
}

// MARK: - board

/// The board (Kanban, as Todoist's and MatDo's): a column for the tasks without a section ("Ohne Abschnitt"), then one per section, side by side –
/// a column is most of the screen wide and the board snaps from one to the next. A card is a task of its own (check, title, date, priority, labels, its
/// sub-tasks counted). A card dragged (a long press, then move) onto another card goes before it, onto a column to its end: another column = another
/// section (`ListStore.update` with `sectionId`, sub-tasks along; a sub-task becomes a task of its own), then the order of that column
/// (`ListStore.reorder`, with the manual order). The long-press menu and VoiceOver's actions move a card to the column left or right as well.
///
/// Of a filter (`filter`, "All tasks") a column is a project: the inbox and every project with a task that matches; a card moved into another one goes to
/// that project, its place there is the sort's.
struct ProjectBoardView: View {
    let store: ListStore
    /// The project, or nil: the tasks of `filter`.
    var projectID: String?
    var filter: TaskFilter?
    let options: ViewOptions
    var addSection: () -> Void = {}
    var renameSection: (DoSection) -> Void = { _ in }
    var deleteSection: (DoSection) -> Void = { _ in }
    @Environment(\.today) private var today
    @Environment(\.quickAdd) private var quickAdd

    struct Column: Identifiable {
        let projectID: String
        /// Of the board of a filter: the project the column is.
        var project: DoProject?
        var section: DoSection?
        let tasks: [DoTask]

        var id: String { project?.id ?? section?.id ?? "" }

        var name: String {
            guard let project else { return section?.name ?? String(localized: "Without a section") }
            return project.isInbox ? String(localized: "Inbox") : project.name
        }
    }

    private var columns: [Column] {
        guard let projectID else {
            return filter.map { Self.columns(of: $0, in: store, options: options, today: today) } ?? []
        }

        let sections = store.data.projects[projectID]?.sections ?? []
        let top = store.index.byProject[projectID] ?? []
        let loose = top.filter { task in task.sectionId == nil || !sections.contains { $0.id == task.sectionId } }
        return [Column(projectID: projectID, tasks: options.sorted(loose))]
            + sections.map { section in Column(projectID: projectID, section: section, tasks: options.sorted(top.filter { $0.sectionId == section.id })) }
    }

    /// A column per project with a card, in the order of the projects; the inbox always while nothing is filtered.
    static func columns(of filter: TaskFilter, in store: ListStore, options: ViewOptions, today: LocalDate) -> [Column] {
        let inbox = store.data.inbox?.id ?? ""
        let cards = Dictionary(grouping: filter.cards(in: store, today: today)) { $0.projectId ?? inbox }
        return (store.index.projects + store.index.archived).compactMap { project in
            let tasks = cards[project.id] ?? []
            guard !tasks.isEmpty || project.isInbox && !filter.isActive else { return nil }
            return Column(projectID: project.id, project: project, tasks: options.sorted(tasks))
        }
    }

    var body: some View {
        // What belongs above the columns stands in this stack, never in a `safeAreaInset`, and the board itself keeps away from the bar: a view that scrolls
        // only across and begins right at the safe area moves its content down by the height of the bar once more. The columns then began a quarter down the
        // screen and ended behind the tab bar.
        VStack(spacing: 0) {
            PageStatus(store: store)
                .padding([.horizontal, .top], 16)
            board
                .padding(.top, 8)
        }
        .background(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private var board: some View {
        let columns = columns
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(columns) { column in
                    columnView(column, columns: columns)
                }

                if projectID != nil {
                    Button {
                        addSection()
                    } label: {
                        Label("Add column", systemImage: "plus")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MatTheme.doRedText)
                    .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.6, 240) }
                    .accessibilityIdentifier("boardAddColumn")
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .scrollTargetBehavior(.viewAligned)
        .overlay {
            if columns.isEmpty && !store.isLoading {
                ContentUnavailableView(String(localized: "No tasks"), systemImage: "checkmark.circle")
            }
        }
        .accessibilityIdentifier("board")
    }

    private func columnView(_ column: Column, columns: [Column]) -> some View {
        let name = column.name
        let key = group(column).key
        let targeted = TaskDrag.shared.isTargeted(key)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let project = column.project {
                    Circle()
                        .fill(Color(hexText: project.color))
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)
                }
                Text(name)
                    .font(.headline)
                Text("\(column.tasks.count)")
                    .foregroundStyle(.secondary)
                Spacer()
                if let section = column.section {
                    Menu {
                        Button { renameSection(section) } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { deleteSection(section) } label: { Label("Delete section", systemImage: "trash") }
                            .tint(.red)
                    } label: {
                        Image(systemName: "ellipsis")
                            .hitArea(height: 24)
                    }
                    .padding(.trailing, -7)
                    .accessibilityLabel(String(localized: "Section menu"))
                    .accessibilityIdentifier("sectionMenu")
                }
            }
            // with and without the menu: the cards of all columns begin on one line
            .frame(minHeight: 28)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("boardHeader")

            ScrollView(.vertical) {
                VStack(spacing: 8) {
                    ForEach(column.tasks) { task in
                        BoardCard(store: store, task: task, moves: moves(task, in: column, columns: columns))
                            .modifier(TaskDragSource(store: store, task: task, enabled: store.canEdit(task.id)))
                            .overlay(alignment: .top) {
                                // where it lands (the manual order)
                                if group(column).manual && TaskDrag.shared.isTargeted(key, spot: task.id) {
                                    DropLook.line
                                        .offset(y: -5.5)
                                }
                            }
                            .taskDrop(key, spot: task.id) { id in
                                ListDrop.accepts(id, into: group(column), before: task.id, in: store)
                            } perform: { id in
                                drop([id], into: column, before: task)
                            }
                    }

                    Button {
                        quickAdd(QuickDefaults(projectId: column.projectID, sectionId: column.section?.id))
                    } label: {
                        Label("Add a task", systemImage: "plus")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(MatTheme.doRedText)
                    .accessibilityIdentifier("boardAdd")
                }
                .padding(.bottom, AddButton.room)
            }
            .scrollIndicators(.hidden)
        }
        .padding(10)
        .background {
            if targeted {
                DropLook.highlight(cornerRadius: 14)
            } else {
                RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground))
            }
        }
        .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.86, 340) }
        .taskDrop(key, spot: "column") { id in
            ListDrop.accepts(id, into: group(column), before: nil, in: store)
        } perform: { id in
            drop([id], into: column, before: nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("boardColumn")
    }

    /// The columns left and right of a card's (the menu and VoiceOver).
    private func moves(_ task: DoTask, in column: Column, columns: [Column]) -> [BoardCard.Move] {
        guard let index = columns.firstIndex(where: { $0.id == column.id }) else { return [] }
        var out: [BoardCard.Move] = []
        if index > 0 {
            let left = columns[index - 1]
            out.append(BoardCard.Move(title: String(localized: "To \(left.name)"), icon: "arrow.left") {
                _ = drop([task.id], into: left, before: nil)
            })
        }

        if index < columns.count - 1 {
            let right = columns[index + 1]
            out.append(BoardCard.Move(title: String(localized: "To \(right.name)"), icon: "arrow.right") {
                _ = drop([task.id], into: right, before: nil)
            })
        }

        return out
    }

    /// A column as the group of a drop: its section, its cards, the manual order – or its project.
    func group(_ column: Column) -> DropGroup {
        if column.project != nil {
            return DropGroup(kind: .project(column.projectID), members: column.tasks.map(\.id))
        }

        return DropGroup(kind: .section(project: column.projectID, section: column.section?.id), members: column.tasks.map(\.id), manual: options.sort == .manual)
    }

    /// A card put down: the section when it changes (with its sub-tasks; a sub-task leaves its parent), then the order of the column (`ListDrop`); a
    /// drop that changes nothing is refused.
    @discardableResult
    func drop(_ ids: [String], into column: Column, before: DoTask?) -> Bool {
        guard let id = ids.first else { return false }
        return ListDrop.take(id, into: group(column), before: before?.id, in: store)
    }
}

/// A card of the board: the check, the title, the date, the priority, the labels and its sub-tasks; a tap opens the task.
struct BoardCard: View {
    struct Move {
        let title: String
        let icon: String
        let action: () -> Void
    }

    @Environment(\.openTask) private var openTask
    let store: ListStore
    let task: DoTask
    let moves: [Move]
    @State private var check = TaskCheck()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TaskCheckButton(store: store, task: task, check: check)

            VStack(alignment: .leading, spacing: 4) {
                Text(task.content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if task.priority < 4 {
                    Label {
                        Text(verbatim: "P\(task.priority)")
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "flag.fill")
                            .foregroundStyle(PriorityColor.of(task.priority))
                    }
                    .font(.caption.weight(.semibold))
                }

                TaskMeta(store: store, task: task, showProject: false, childCount: store.index.children[task.id]?.count ?? 0)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.systemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            openTask(task.id)
        }
        .contextMenu {
            ForEach(moves, id: \.title) { move in
                Button(action: move.action) { Label(move.title, systemImage: move.icon) }
            }

            TaskMenu(store: store, task: task)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openTask(task.id) }
        .accessibilityAction(named: Text(task.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"))) { check.toggle(task, in: store) }
        .accessibilityActions {
            ForEach(moves, id: \.title) { move in
                Button(move.title, action: move.action)
            }
        }
        .accessibilityIdentifier("boardCard")
    }
}

// MARK: - calendar

/// The calendar of a project (as MatDo's): a month – compact, with a dot per task; a tap chooses the day, whose tasks and "+" stand below it; a tap
/// on the chosen day again adds a task there – or a week, a row per day with its tasks and "+". The tasks of the project by their due date (time first),
/// the later dates of a repeating task dimmed with the repeat symbol (shown, not moved); the tasks without a date in a strip under it. A task dragged
/// (a long press, then move) onto a day gets that day and keeps its time and repetition (`Schedule.moved`: a repeating task moves only this date),
/// onto the strip it loses its date. Month or week is this iPhone's choice (`calendar.week`).
/// Of a filter (`filter`, "All tasks"): the tasks of every project that match, each with its project.
struct ProjectCalendarView: View {
    let store: ListStore
    /// The project, or nil: the tasks of `filter`.
    var projectID: String?
    var filter: TaskFilter?
    @Environment(\.quickAdd) private var quickAdd
    @AppStorage("calendar.week") private var week = false
    /// A wide screen: the month with the titles of the tasks in its days, the chosen day beside it.
    @WideLayout private var wide
    @Environment(\.today) private var today
    @State private var anchor = LocalDate.today()
    @State private var selected = LocalDate.today()
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var weekdayWidth: CGFloat = 26
    /// The red circle of today, as large as its number needs it.
    @ScaledMetric(relativeTo: .body) private var dayCircle: CGFloat = 30

    private var mode: ProjectCalendar.Mode { week ? .week : .month }

    /// What the month has room for: a wide screen is not wide enough for everything when it stands upright or a task is open beside it.
    struct MonthLayout: Equatable {
        static let dayWidth: CGFloat = 320
        static let spacing: CGFloat = 16
        static let padding: CGFloat = 8
        /// The chosen day stands beside the month, else below it.
        let isBeside: Bool
        /// The titles of the tasks stand in the days, else a dot for each.
        let hasTitles: Bool

        /// - Parameter width: what the page has beside the sidebar.
        init(wide: Bool, width: CGFloat) {
            isBeside = wide && width >= 720
            let month = width - 2 * Self.spacing - (isBeside ? Self.dayWidth + Self.spacing : 0)
            hasTitles = wide && (month - 2 * Self.padding) / 7 >= 60
        }
    }

    private var month: MonthLayout { MonthLayout(wide: wide, width: width) }

    var body: some View {
        let tasks = shownTasks
        let days = ProjectCalendar.days(mode, anchor: anchor, today: today, tasks: tasks)
        let undated = undatedTasks
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageStatus(store: store)
                header(days: days)
                if week {
                    ForEach(days) { day in
                        weekDay(day, today: today)
                    }
                } else if month.isBeside {
                    HStack(alignment: .top, spacing: MonthLayout.spacing) {
                        // a grid takes only half of a stack by itself
                        monthGrid(days)
                            .frame(maxWidth: .infinity)
                        if let day = days.first(where: { $0.date == selected }) {
                            dayList(day)
                                .frame(width: MonthLayout.dayWidth)
                        }
                    }
                } else {
                    monthGrid(days)
                    if let day = days.first(where: { $0.date == selected }) {
                        dayList(day)
                    }
                }

                undatedStrip(undated)
            }
            .padding(.horizontal, MonthLayout.spacing)
            .padding(.top, 8)
            .padding(.bottom, AddButton.room)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Color(.systemGroupedBackground))
        .accessibilityIdentifier("calendar")
        .onChange(of: today) { before, now in
            // midnight: what was on today goes on with it, a day or a week that was chosen stays
            if selected == before { selected = now }
            if anchor == before { anchor = now }
        }
    }

    /// Every open task of the project (or of the filter), sub-tasks too.
    private var shownTasks: [DoTask] {
        if let filter {
            return store.index.open.filter { filter.matches($0, store: store, today: today) }
        }

        return store.data.tasks.values.filter { $0.projectId == projectID && !$0.isCompleted }
    }

    private var undatedTasks: [DoTask] {
        let tasks = filter?.cards(in: store, today: today) ?? projectID.flatMap { store.index.byProject[$0] } ?? []
        return tasks.filter { $0.dueDate == nil }
    }

    private func header(days: [CalendarDay]) -> some View {
        let (from, to) = ProjectCalendar.range(mode, anchor)
        let title = week && from.month != to.month
            ? "\(DayText.format(from, "d MMM")) – \(DayText.format(to, "d MMM yyyy"))"
            : DayText.format(week ? from : anchor, "MMMM yyyy")
        return VStack(alignment: .leading, spacing: 10) {
            // large letters: the buttons below the title, which else broke in the middle of the month's name
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    period(title, from)
                    Spacer(minLength: 0)
                    pageButtons
                }
                VStack(alignment: .leading, spacing: 6) {
                    period(title, from)
                    HStack(spacing: 6) { pageButtons }
                }
            }

            Picker("Period", selection: $week) {
                Text("Month").tag(false)
                Text("Week").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("calendarPeriod")
        }
    }

    private func period(_ title: String, _ from: LocalDate) -> some View {
        // the number of the week under it: beside a week of two months it pushed the buttons into a row of their own
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier("calendarTitle")
            if week {
                Text("Week \(ProjectCalendar.weekNumber(from))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var pageButtons: some View {
        Button { page(-1) } label: { Image(systemName: "chevron.left").hitArea(height: 36) }
            .accessibilityLabel(week ? String(localized: "Previous week") : String(localized: "Previous month"))
            .accessibilityIdentifier("calendarBack")
        Button {
            anchor = today
            selected = today
        } label: {
            Text("Today").hitArea(height: 36)
        }
        .accessibilityIdentifier("calendarToday")
        Button { page(1) } label: { Image(systemName: "chevron.right").hitArea(height: 36) }
            .accessibilityLabel(week ? String(localized: "Next week") : String(localized: "Next month"))
            .accessibilityIdentifier("calendarNext")
    }

    private func page(_ by: Int) {
        anchor = ProjectCalendar.step(mode, anchor, by: by)
        if !week {
            selected = anchor
        }
    }

    // ---- the month

    private func monthGrid(_ days: [CalendarDay]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return LazyVGrid(columns: columns, spacing: 2) {
            ForEach(1...7, id: \.self) { iso in
                Text(RecurrenceText.weekdayShort(iso))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
            }

            ForEach(days) { day in
                monthCell(day)
            }
        }
        .padding(MonthLayout.padding)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func monthCell(_ day: CalendarDay) -> some View {
        let chosen = day.date == selected
        let hasTitles = month.hasTitles
        return Button {
            if chosen {
                quickAdd(QuickDefaults(projectId: projectID, dueDate: day.date))
            } else {
                withAnimation(.snappy) { selected = day.date }
            }
        } label: {
            VStack(spacing: 3) {
                Text("\(day.date.day)")
                    .font(.callout.weight(day.isToday ? .bold : .regular))
                    .foregroundStyle(day.isToday ? Color.white : day.inPeriod ? Color.primary : Color.secondary)
                    // seven columns on a phone leave no more room: with very large letters the number gets smaller instead of "1…"
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 2)
                    .frame(width: min(dayCircle, 40), height: min(dayCircle, 40))
                    .background(Circle().fill(day.isToday ? MatTheme.doRed : .clear))
                if hasTitles {
                    // room for the titles: the first three, then how many more
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(day.items.prefix(3)) { item in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(PriorityColor.of(item.task.priority))
                                    .frame(width: 5, height: 5)
                                Text(item.task.content)
                                    .lineLimit(1)
                            }
                            .opacity(item.occurrence ? 0.5 : 1)
                        }
                        if day.items.count > 3 {
                            Text("+\(day.items.count - 3)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                } else {
                    HStack(spacing: 3) {
                        ForEach(day.items.prefix(3)) { item in
                            Circle()
                                .fill(PriorityColor.of(item.task.priority))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .frame(height: 5)
                }
            }
            .frame(maxWidth: .infinity, minHeight: hasTitles ? 96 : 48, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 10).fill(highlight(day.date.iso, chosen: chosen)))
            // the whole day takes the tap, not only its number: a clear ground takes none
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .modifier(dayDrop(day.date))
        .accessibilityLabel(DayText.format(day.date, "EEEE d MMMM"))
        .accessibilityValue(day.items.isEmpty ? "" : String(localized: "Tasks: \(day.items.count)"))
        .accessibilityHint(chosen ? String(localized: "Adds a task on this day") : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("calendarDay")
    }

    private func dayList(_ day: CalendarDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(DayText.heading(day.date))
                    .font(.headline)
                Text("\(day.items.count)")
                    .foregroundStyle(.secondary)
                addButton(day.date)
                Spacer()
            }

            if day.items.isEmpty {
                Text("Nothing due")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }

            ForEach(day.items) { item in
                CalendarTaskRow(store: store, item: item, showsProject: projectID == nil)
            }
        }
        .accessibilityIdentifier("calendarDayList")
    }

    // ---- the week

    private func weekDay(_ day: CalendarDay, today: LocalDate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(RecurrenceText.weekdayShort(day.date.isoWeekday))
                    .foregroundStyle(.secondary)
                    // the numbers and the "+" of the days stand in a line
                    .frame(minWidth: weekdayWidth, alignment: .leading)
                Text("\(day.date.day)")
                    .font(.headline)
                    .foregroundStyle(day.isToday ? Color.white : Color.primary)
                    .frame(minWidth: dayCircle, minHeight: dayCircle)
                    .background(Circle().fill(day.isToday ? MatTheme.doRed : .clear))
                // at the day, not at the edge: there the round "+" of the page stood on the one of a day
                addButton(day.date)
                Spacer()
            }

            ForEach(day.items) { item in
                CalendarTaskRow(store: store, item: item, showsProject: projectID == nil)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(highlight(day.date.iso, chosen: false)))
        .overlay {
            if TaskDrag.shared.isTargeted(dropKey(day.date)) {
                RoundedRectangle(cornerRadius: 14).strokeBorder(MatTheme.doRed, lineWidth: 1.5)
            }
        }
        .modifier(dayDrop(day.date))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DayText.format(day.date, "EEEE d MMMM"))
        .accessibilityIdentifier("calendarWeekDay")
    }

    private func addButton(_ day: LocalDate) -> some View {
        Button {
            quickAdd(QuickDefaults(projectId: projectID, dueDate: day))
        } label: {
            Image(systemName: "plus")
                .hitArea(height: 36)
        }
        .foregroundStyle(MatTheme.doRedText)
        .accessibilityLabel(String(localized: "Add a task on \(DayText.format(day, "EEEE d MMMM"))"))
        .accessibilityIdentifier("calendarAdd")
    }

    // ---- without a date

    /// No "+" of its own: the round one of the page makes a task without a date, and stood on it.
    private func undatedStrip(_ tasks: [DoTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Without a date", systemImage: "calendar.badge.minus")
                    .font(.headline)
                Text("\(tasks.count)")
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if tasks.isEmpty {
                Text("No tasks without a date.")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }

            ForEach(tasks) { task in
                CalendarTaskRow(store: store, item: CalendarItem(task: task, date: today, occurrence: false), showsTime: false,
                                showsProject: projectID == nil)
            }
        }
        .padding(12)
        .background {
            let targeted = TaskDrag.shared.isTargeted(dropKey(nil))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(targeted ? MatTheme.doRed : Color(.separator), style: StrokeStyle(lineWidth: 1.5, dash: targeted ? [] : [5, 4]))
                .background(RoundedRectangle(cornerRadius: 14).fill(targeted ? DropLook.fill : .clear))
        }
        .modifier(dayDrop(nil))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendarUndated")
    }

    // ---- dropping

    private func highlight(_ iso: String, chosen: Bool) -> Color {
        TaskDrag.shared.target == "calendar." + iso ? DropLook.fill : chosen ? MatTheme.doRed.opacity(0.1) : week ? Color(.secondarySystemGroupedBackground) : .clear
    }

    private func dropKey(_ day: LocalDate?) -> String {
        "calendar." + (day?.iso ?? "none")
    }

    /// A day (or the strip without a date) as a drop target: lit while a task of the project it would move is over it.
    private func dayDrop(_ day: LocalDate?) -> CalendarDayDrop {
        CalendarDayDrop(key: dropKey(day), accepts: { canDrop($0, on: day) }, perform: { drop([$0], on: day) })
    }

    private func canDrop(_ id: String, on day: LocalDate?) -> Bool {
        guard let task = store.task(id), store.canEdit(id), !task.isCompleted else { return false }
        return (projectID == nil || task.projectId == projectID) && task.dueDate != day
    }

    /// A task onto a day: that day, its time and repetition stay (only this date); onto the strip: no date (time and repetition go too).
    private func drop(_ ids: [String], on day: LocalDate?) -> Bool {
        guard let id = ids.first, canDrop(id, on: day), let task = store.task(id) else {
            return false
        }

        store.schedule(id, Schedule.moved(task, to: day))
        if let day {
            selected = day
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }
}

/// A task in the calendar: the check, its time, the title; a later date of a repeating task dimmed with the repeat symbol (it opens the task, it is not
/// dragged). A tap opens the task, a long press its menu.
struct CalendarTaskRow: View {
    @Environment(\.openTask) private var openTask
    let store: ListStore
    let item: CalendarItem
    var showsTime = true
    /// The calendar of a filter: which project it is of.
    var showsProject = false
    @State private var check = TaskCheck()

    var body: some View {
        let task = item.task
        let row = HStack(spacing: 10) {
            if item.occurrence {
                Image(systemName: "repeat")
                    .foregroundStyle(PriorityColor.of(task.priority))
                    .frame(width: 22, height: 22)
            } else {
                TaskCheckButton(store: store, task: task, check: check)
            }

            if showsTime, let time = item.time {
                Text(DayText.time(time))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(task.content)
                    .lineLimit(2)
                if showsProject, let project = store.index.projectsByID[task.projectId ?? ""] {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(hexText: project.color))
                            .frame(width: 7, height: 7)
                        Text(project.isInbox ? String(localized: "Inbox") : project.name)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.systemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: item.occurrence ? [4, 3] : [])))
        .opacity(item.occurrence ? 0.6 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            openTask(task.id)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openTask(task.id) }
        .accessibilityValue(item.occurrence ? String(localized: "Repeats") : task.spokenPriority)
        .accessibilityIdentifier(item.occurrence ? "calendarOccurrence" : "calendarTask")

        if item.occurrence {
            row
        } else {
            row
                .accessibilityAction(named: Text(task.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"))) { check.toggle(task, in: store) }
                .contextMenu {
                    TaskMenu(store: store, task: task)
                }
                .modifier(TaskDragSource(store: store, task: task, enabled: store.canEdit(task.id)))
        }
    }
}

/// A day of the calendar (or its strip without a date) as a drop target (`TaskDropDelegate`).
struct CalendarDayDrop: ViewModifier {
    let key: String
    let accepts: (String) -> Bool
    let perform: (String) -> Bool

    func body(content: Content) -> some View {
        content.taskDrop(key, accepts: accepts, perform: perform)
    }
}
