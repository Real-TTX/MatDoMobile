import MatKit
import SwiftUI

/// The colours of the priorities, as MatDo (p1 danger, p2 warning, p3 info, p4 the muted text).
enum PriorityColor {
    static func of(_ priority: Int) -> Color {
        switch priority {
        case 1: return Color(light: 0xD1242F, dark: 0xFF6B6B)
        case 2: return Color(light: 0xC26A00, dark: 0xFFB347)
        case 3: return Color(light: 0x1F6FEB, dark: 0x6CB6FF)
        default: return .secondary
        }
    }
}

extension Color {
    /// `#4073ff` (a colour of MatDo's palette).
    init(hexText: String) {
        let digits = hexText.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        self.init(hex: UInt32(digits, radix: 16) ?? 0x808080)
    }
}

extension View {
    /// What is tapped is at least 44 points high and wide, while the row stays as high as the symbol in it is (`height`).
    func hitArea(height: CGFloat, minWidth: CGFloat = 44) -> some View {
        frame(minWidth: minWidth, minHeight: 44)
            .contentShape(Rectangle())
            .padding(.vertical, (height - 44) / 2)
    }
}

/// The round check in the colour of the priority; the tick shows when it is done.
struct CheckCircle: View {
    let priority: Int
    let done: Bool

    var body: some View {
        let color = PriorityColor.of(priority)
        ZStack {
            Circle()
                .fill(done ? color : color.opacity(0.12))
            Circle()
                .strokeBorder(color, lineWidth: 1.5)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
        .contentShape(Rectangle().inset(by: -11))
    }
}

/// The check-off of one place where a task is shown: the circle fills, a moment later the store has it. Whatever is tapped until then is the second tap of a
/// double tap and does nothing – a repeating task would be open again already, on its next day, and lose that one, too.
@MainActor
@Observable
final class TaskCheck {
    /// The circle is filled, the store does not know yet.
    private(set) var isRunning = false

    /// The round check: done, or open again.
    func toggle(_ task: DoTask, in store: ListStore) {
        if task.isCompleted {
            store.reopen(task.id)
        } else {
            complete(task.id, shown: task.dueDate, in: store)
        }
    }

    /// - Parameters:
    ///   - shown: the date that is checked off. When the task is on another one by the time the store is to have it – somebody else was faster –, nothing happens.
    ///   - then: once the store has it (the page of the task closes).
    @discardableResult
    func complete(_ id: String, shown: LocalDate? = nil, in store: ListStore, then: @escaping @MainActor () -> Void = {}) -> Task<Void, Never>? {
        guard !isRunning else { return nil }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.15)) { isRunning = true }
        return Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if shown == nil || store.task(id)?.dueDate == shown {
                store.complete(id)
            }

            isRunning = false
            then()
        }
    }
}

/// The round check to tap, the same in a list, on the board and in the calendar.
struct TaskCheckButton: View {
    let store: ListStore
    let task: DoTask
    let check: TaskCheck

    var body: some View {
        Button {
            check.toggle(task, in: store)
        } label: {
            CheckCircle(priority: task.priority, done: task.isCompleted || check.isRunning)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(task.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"))
        .accessibilityIdentifier("check")
    }
}

/// What a row shows besides the title.
struct RowOptions {
    var showProject = true
    var depth = 0
    var childCount = 0
    var folded = false
    var onFold: (() -> Void)?
}

/// A task in a list: the check (complete; a repeating task moves on), the title, its date, repetition, deadline, labels, project; swipes and the long
/// press as in MatDo's phone app and Todoist (right = complete, left = schedule / delete – both asked by the page, `TaskActions`; the menu: edit,
/// schedule, priority, project, delete).
struct TaskRow: View {
    @Environment(\.openTask) private var openTask
    @Environment(\.taskActions) private var actions
    /// A wide screen: the row is dragged (`TaskDrag`) onto the sidebar, another group of its list or a place in the order of its own.
    @WideLayout private var wide
    let store: ListStore
    let task: DoTask
    var options = RowOptions()
    @State private var check = TaskCheck()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if options.depth > 0 {
                Color.clear.frame(width: CGFloat(options.depth) * 18, height: 1)
            }

            TaskCheckButton(store: store, task: task, check: check)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(task.content)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let description = task.description, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                TaskMeta(store: store, task: task, showProject: options.showProject, childCount: options.childCount)
            }

            if options.childCount > 0, let onFold = options.onFold {
                Button(action: onFold) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(options.folded ? 0 : 90))
                        .foregroundStyle(.secondary)
                        .hitArea(height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(options.folded ? String(localized: "Show sub-tasks") : String(localized: "Hide sub-tasks"))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            openTask(task.id)
        }
        .modifier(TaskDragSource(store: store, task: task, enabled: wide && !task.isCompleted && store.canEdit(task.id)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        // a double tap opens the task, never the check that is in the element, too
        .accessibilityAction { openTask(task.id) }
        .accessibilityValue(task.spokenPriority)
        .accessibilityAction(named: Text(task.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"))) { check.toggle(task, in: store) }
        .accessibilityAction(named: Text("Schedule")) { actions.schedule(task.id) }
        .accessibilityAction(named: Text("Delete")) { actions.delete(task.id) }
        .accessibilityIdentifier("task")
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                check.toggle(task, in: store)
            } label: {
                Label(task.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"), systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark")
            }
            .tint(.green)
        }
        // no `role: .destructive`: the list would take the row away at once (it counts on the data to follow) – and the question before the delete,
        // asked by the page, would never come; the row stays until the delete is confirmed
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !task.isCompleted {
                Button {
                    actions.schedule(task.id)
                } label: {
                    Label("Schedule", systemImage: "calendar")
                }
                .tint(.orange)
            }

            Button {
                actions.delete(task.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
        }
        .contextMenu {
            TaskMenu(store: store, task: task)
        }
    }
}

extension DoTask {
    /// The priority in words, which the eye sees in the colour of the check; the lowest one is none.
    var spokenPriority: String { priority < 4 ? String(localized: "Priority \(priority)") : "" }
}

/// The line under the title: date and time (red when overdue: a day before today, as MatDo's web), repetition, deadline, sub-tasks, comments, labels,
/// assignee, project.
struct TaskMeta: View {
    @Environment(\.today) private var today
    let store: ListStore
    let task: DoTask
    var showProject = true
    var childCount = 0

    var body: some View {
        let parts = metaParts(today: today)
        if !parts.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ForEach(parts.indices, id: \.self) { parts[$0] } }
                VStack(alignment: .leading, spacing: 2) { ForEach(parts.indices, id: \.self) { parts[$0] } }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func metaParts(today: LocalDate) -> [AnyView] {
        var parts: [AnyView] = []
        if let due = task.dueDate, let text = DayText.due(task, today: today) {
            let color: Color = task.isCompleted ? .secondary : due < today ? MatTheme.errorText : due == today ? MatTheme.okText : .secondary
            parts.append(AnyView(HStack(spacing: 3) {
                Image(systemName: "calendar")
                Text(text)
                if task.isRepeating {
                    Image(systemName: "repeat")
                }
            }.foregroundStyle(color)))
        } else if let minutes = task.durationMinutes {
            parts.append(AnyView(Label(DayText.duration(minutes), systemImage: "hourglass").labelStyle(.compactMeta)))
        }

        if let deadline = task.deadlineDate {
            parts.append(AnyView(Label(DayText.short(deadline, today: today), systemImage: "flag")
                .labelStyle(.compactMeta)
                .foregroundStyle(deadline < today && !task.isCompleted ? MatTheme.errorText : Color.secondary)))
        }

        if childCount > 0 {
            parts.append(AnyView(Label("\(childCount)", systemImage: "list.bullet.indent").labelStyle(.compactMeta)
                .accessibilityLabel(String(localized: "Sub-tasks: \(childCount)"))))
        }

        if !task.comments.isEmpty {
            parts.append(AnyView(Label("\(task.comments.count)", systemImage: "text.bubble").labelStyle(.compactMeta)
                .accessibilityLabel(String(localized: "Comments: \(task.comments.count)"))))
        }

        for id in task.labels {
            if let label = store.index.labelsByID[id] {
                parts.append(dot(label.color, "@" + label.name))
            }
        }

        if let assignee = task.assigneeName {
            parts.append(AnyView(Label(assignee, systemImage: "person").labelStyle(.compactMeta)))
        }

        if showProject, let project = store.index.projectsByID[task.projectId ?? ""] {
            parts.append(dot(project.color, project.isInbox ? String(localized: "Inbox") : project.name))
        }

        return parts
    }

    /// A label or a project: its colour as a dot – as small text many of the colours could not be read.
    private func dot(_ color: String, _ name: String) -> AnyView {
        AnyView(HStack(spacing: 4) {
            Circle().fill(Color(hexText: color)).frame(width: 7, height: 7)
            Text(name)
        })
    }
}

struct CompactMetaLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == CompactMetaLabelStyle {
    static var compactMeta: CompactMetaLabelStyle { CompactMetaLabelStyle() }
}

/// The menu of a task (long press): edit, schedule (the schedule sheet), priority, project, delete.
struct TaskMenu: View {
    @Environment(\.openTask) private var openTask
    @Environment(\.taskActions) private var actions
    let store: ListStore
    let task: DoTask

    var body: some View {
        Button {
            openTask(task.id)
        } label: {
            Label("Edit", systemImage: "pencil")
        }

        Button {
            actions.schedule(task.id)
        } label: {
            Label("Schedule", systemImage: "calendar")
        }

        Menu {
            ForEach(1...4, id: \.self) { p in
                Button {
                    store.update(task.id, ["priority": .int(Int64(p))])
                } label: {
                    Label(String(localized: "Priority \(p)"), systemImage: task.priority == p ? "checkmark" : "flag")
                }
            }
        } label: {
            Label("Priority", systemImage: "flag")
        }

        // "Projekt", as the field of MatDo's page of a task: the project and, where it has them, its sections (the one of the task is ticked)
        Menu {
            ForEach(store.index.projects) { project in
                let name = project.isInbox ? String(localized: "Inbox") : project.name
                let here = task.projectId == project.id
                if project.sections.isEmpty {
                    Button {
                        move(to: project.id, section: nil)
                    } label: {
                        Label(name, systemImage: here ? "checkmark" : project.isInbox ? "tray" : project.teamId != nil ? "person.2" : "number")
                    }
                } else {
                    Menu {
                        Button {
                            move(to: project.id, section: nil)
                        } label: {
                            Label("No section", systemImage: here && task.sectionId == nil ? "checkmark" : "tray")
                        }

                        ForEach(project.sections) { section in
                            Button {
                                move(to: project.id, section: section.id)
                            } label: {
                                Label(section.name, systemImage: here && task.sectionId == section.id ? "checkmark" : "rectangle.split.1x2")
                            }
                        }
                    } label: {
                        Label(name, systemImage: here ? "checkmark" : project.isInbox ? "tray" : project.teamId != nil ? "person.2" : "number")
                    }
                }
            }
        } label: {
            Label("Project", systemImage: "folder")
        }
        .accessibilityIdentifier("menuProject")

        Divider()
        Button(role: .destructive) {
            actions.delete(task.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
        // the accent of the app is a red, too: without it the symbol of a menu takes that one
        .tint(.red)
    }
}

extension TaskMenu {
    /// Into a project (and a section of it): the sub-tasks go along, a parent stays behind.
    fileprivate func move(to project: String, section: String?) {
        guard task.projectId != project || task.sectionId != section else { return }
        store.update(task.id, ["projectId": .string(project), "sectionId": .optional(section), "parentId": .null])
    }
}

/// Opens the page of a task (set by the main view).
struct OpenTaskAction {
    var action: (String) -> Void = { _ in }

    func callAsFunction(_ id: String) {
        action(id)
    }
}

private struct OpenTaskKey: EnvironmentKey {
    static let defaultValue = OpenTaskAction()
}

/// Opens the quick add with the defaults of the page.
struct QuickAddAction {
    var action: (QuickDefaults) -> Void = { _ in }

    func callAsFunction(_ defaults: QuickDefaults) {
        action(defaults)
    }
}

private struct QuickAddKey: EnvironmentKey {
    static let defaultValue = QuickAddAction()
}

private struct TodayKey: EnvironmentKey {
    static var defaultValue: LocalDate { .today() }
}

extension EnvironmentValues {
    /// The day every page goes by (`AppModel.day`): a page that asked `LocalDate.today()` itself would stay on yesterday until something else draws it again.
    var today: LocalDate {
        get { self[TodayKey.self] }
        set { self[TodayKey.self] = newValue }
    }

    var openTask: OpenTaskAction {
        get { self[OpenTaskKey.self] }
        set { self[OpenTaskKey.self] = newValue }
    }

    var quickAdd: QuickAddAction {
        get { self[QuickAddKey.self] }
        set { self[QuickAddKey.self] = newValue }
    }
}
