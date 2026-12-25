import MatKit
import SwiftUI

/// "Planen": the date of a task – one sheet for the swipe, the long press and the page of a task, as MatDo's panel of a date (`_DuePop`, `pick.js`)
/// and Todoist's scheduler. The quick days with the day they mean (a tap takes it at once), "No date", the month to pick any day, the time, how
/// long it takes and the repetition (MatDo's presets and a rule of one's own) – those with "Done". A new day keeps the time; a repeating task moves only this occurrence
/// (`Schedule.resolve`). For several tasks at once (`many`: Heute › Überfällig › "Verschieben") only the day – each task keeps its own time and
/// repetition (`Schedule.moved`) – and no day is marked as the current one.
struct ScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.today) private var today
    /// The title of the task (the swipe and the menu; the page of a task shows its own) – or what the tasks are.
    let title: String?
    let original: DueValue
    let many: Bool
    /// This occurrence of a repeating task was moved to that time in the timeline, just this once.
    let plannedAt: LocalTime?
    /// The list keeps how long a task takes (`ListStore.plansDays`).
    let durations: Bool
    let onDone: (DueValue) -> Void
    @State private var value: DueValue

    /// How long a task takes, as MatDo offers it (`DuePopModel.Durations`), in minutes.
    static let lengths = [5, 10, 15, 20, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480]

    init(title: String? = nil, value: DueValue, many: Bool = false, plannedAt: LocalTime? = nil, durations: Bool = true, onDone: @escaping (DueValue) -> Void) {
        self.title = title
        original = value
        self.many = many
        self.plannedAt = plannedAt
        self.durations = durations
        self.onDone = onDone
        _value = State(initialValue: value)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Schedule.quickDays(today: today), id: \.quick) { item in
                        quickRow(item.quick, item.date)
                    }

                    Button {
                        commit(DueValue(minutes: value.minutes))
                    } label: {
                        HStack {
                            Label("No date", systemImage: "calendar.badge.minus")
                                .foregroundStyle(MatTheme.errorText)
                            Spacer()
                            if value.date == nil && !many {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("schedule.none")
                } header: {
                    if let title {
                        Text(title)
                            .lineLimit(2)
                            .textCase(nil)
                    }
                }

                Section {
                    DatePicker("Date", selection: Binding(get: { (value.date ?? today).date() }, set: { value.date = LocalDate($0) }),
                               displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .accessibilityIdentifier("scheduleCalendar")
                }

                if !many {
                    timeAndRepetition
                }
            }
            .navigationTitle(String(localized: "Schedule"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("scheduleCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { commit(value) }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("dueDone")
                }
            }
        }
    }

    /// The time and the repetition of one task.
    @ViewBuilder
    private var timeAndRepetition: some View {
        Section {
            Toggle(isOn: Binding(get: { value.time != nil }, set: { on in
                value.time = on ? (value.time ?? LocalTime(9, 0)) : nil
                if on && value.date == nil { value.date = today }
            })) {
                Label("Time", systemImage: "clock")
            }
            .accessibilityIdentifier("scheduleTime")

            if let current = value.time {
                DatePicker("Time", selection: Binding(get: { (value.date ?? today).date(time: current) }, set: { value.time = LocalTime.now($0) }),
                           displayedComponents: .hourAndMinute)
            }

            if durations {
                Picker(selection: $value.minutes) {
                    Text("Not set").tag(Int?.none)
                    ForEach(lengths, id: \.self) { Text(DayText.duration($0)).tag(Int?.some($0)) }
                } label: {
                    Label("Duration", systemImage: "hourglass")
                }
                .accessibilityIdentifier("scheduleDuration")
            }
        } footer: {
            if let plannedAt, value.date == original.date, value.time == original.time {
                Text("Only this time at \(DayText.time(plannedAt))")
            }
        }

        Section {
            NavigationLink {
                RepeatEditor(due: value.date ?? today, rule: $value.rule)
            } label: {
                LabeledContent {
                    Text(value.rule.map { RecurrenceText.describe($0) } ?? String(localized: "Never"))
                        .lineLimit(2)
                } label: {
                    Label("Repeat", systemImage: "repeat")
                }
            }
            .accessibilityIdentifier("scheduleRepeat")
        } footer: {
            if original.rule != nil && value.rule == original.rule && value.date != original.date {
                Text("Only this occurrence moves; the repetition stays.")
            }
        }
    }

    /// Those offered, and the one the task has (a text or the timeline may say any).
    private var lengths: [Int] { Set(Self.lengths + [original.minutes, value.minutes].compactMap { $0 }).sorted() }

    private func quickRow(_ quick: Schedule.Quick, _ date: LocalDate) -> some View {
        Button {
            commit(DueValue(date: date, time: value.time, rule: value.rule, minutes: value.minutes))
        } label: {
            HStack {
                Label(quick.title, systemImage: quick.icon)
                Spacer()
                Text(DayText.format(date, "EEE d MMM"))
                    .foregroundStyle(.secondary)
                if value.date == date && !many {
                    Image(systemName: "checkmark")
                        .foregroundStyle(MatTheme.doRedText)
                }
            }
        }
        .tint(.primary)
        .accessibilityIdentifier("schedule." + quick.rawValue)
    }

    private func commit(_ chosen: DueValue) {
        onDone(Schedule.resolve(chosen, was: original, today: today))
        dismiss()
    }
}

extension Schedule.Quick {
    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .tomorrow: return String(localized: "Tomorrow")
        case .laterThisWeek: return String(localized: "Later this week")
        case .weekend: return String(localized: "This weekend")
        case .nextWeek: return String(localized: "Next week")
        }
    }
}

/// What a row asks of the page around it: the schedule sheet and the question before a delete. The page presents them (`TaskActionsHost`), not
/// the row – a row of a list that presents a dialog loses it when the list takes the row away.
struct TaskActions {
    var schedule: (String) -> Void = { _ in }
    var delete: (String) -> Void = { _ in }
}

private struct TaskActionsKey: EnvironmentKey {
    static let defaultValue = TaskActions()
}

extension EnvironmentValues {
    var taskActions: TaskActions {
        get { self[TaskActionsKey.self] }
        set { self[TaskActionsKey.self] = newValue }
    }
}

/// Presents the schedule sheet and the question before a delete for the rows inside (the tabs; the sub-tasks on the page of a task).
struct TaskActionsHost: ViewModifier {
    let store: ListStore
    /// The task as it was when its sheet opened: what the person changes is counted from that. "Done" without a change sends nothing then – a repeating task that
    /// somebody checked off meanwhile stays on its next day.
    @State private var scheduling: DoTask?
    @State private var deleting: String?

    func body(content: Content) -> some View {
        let doomed = deleting.flatMap(store.task)
        content
            .environment(\.taskActions, TaskActions(schedule: { scheduling = store.task($0) }, delete: { deleting = $0 }))
            .sheet(item: $scheduling) { task in
                ScheduleSheet(title: task.content, value: DueValue(task), plannedAt: task.isPlannedOnce ? task.time : nil, durations: store.plansDays) { value in
                    store.update(task.id, Schedule.changes(task, to: value))
                }
            }
            .confirmationDialog(doomed.map { String(localized: "Delete “\($0.content)”?") } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: doomed) { task in
                Button("Delete", role: .destructive) {
                    store.delete(task.id)
                    deleting = nil
                }
                .accessibilityIdentifier("confirmDelete")
            } message: { task in
                if !store.data.descendants(of: task.id).isEmpty {
                    Text("Its sub-tasks go with it.")
                }
            }
            .closedByRoute {
                scheduling = nil
                deleting = nil
            }
    }
}

extension View {
    /// What a page shows above itself makes room when a reminder, a widget or Siri leads somewhere else (`AppModel.route`): iOS shows one sheet at a time, and
    /// the page asked for would stay hidden behind this one. Only for what holds nothing typed.
    func closedByRoute(_ close: @escaping () -> Void) -> some View {
        modifier(ClosedByRoute(close: close))
    }
}

private struct ClosedByRoute: ViewModifier {
    @Environment(AppModel.self) private var model
    let close: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: model.routes) { close() }
    }
}
