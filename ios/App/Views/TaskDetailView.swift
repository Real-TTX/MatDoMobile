import MatKit
import SwiftUI

/// The page of a task: title, description, date with time and repetition (presets and a rule of one's own), deadline, priority, labels, project,
/// section and parent, the assignee (team projects of MatDo), sub-tasks, comments, attachments and the history of check-offs. Changes are kept in a draft (`TaskDraft`) and
/// saved with "Save" – only the fields that changed are sent –, by the check, and when another task is opened instead; "Cancel" asks before it throws them away.
struct TaskDetailView: View {
    let draft: TaskDraft
    /// Closes the column of a wide screen (a sheet closes itself).
    var onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.quickAdd) private var quickAdd
    @Environment(\.today) private var today
    @State private var check = TaskCheck()
    @State private var editingDue = false
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var doomedComment: DoComment?
    @State private var attachments = AttachmentDesk()
    @State private var members: [(id: String, name: String)] = []

    private var store: ListStore { draft.store }
    private var taskID: String { draft.taskID }
    private var id: String { draft.currentID }

    var body: some View {
        NavigationStack {
            Group {
                if let task = draft.task {
                    if onClose == nil {
                        form(task)
                            .solidBar()
                    } else {
                        // In the column the ground of a bar is white, whatever colour it is given. There the form begins below the bar instead: it touches
                        // the edge no longer, so nothing of it scrolls under the buttons.
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 1)
                            form(task)
                        }
                        .background { Color(.systemGroupedBackground).ignoresSafeArea() }
                    }
                } else {
                    ContentUnavailableView("This task is gone", systemImage: "questionmark.circle", description: Text("It was deleted, perhaps on another device."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // a column beside the list (a wide screen): both at its top right, never over the list
                ToolbarItem(placement: onClose == nil ? .cancellationAction : .primaryAction) {
                    cancelButton
                        .accessibilityIdentifier("cancelTask")
                        .confirmationDialog(String(localized: "Discard changes?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) {
                                draft.discard()
                                close()
                            }
                            .accessibilityIdentifier("discardChanges")
                            if draft.canSave {
                                Button("Save") {
                                    draft.save()
                                    close()
                                }
                                .accessibilityIdentifier("keepChanges")
                            }
                        }
                }
                ToolbarItem(placement: onClose == nil ? .confirmationAction : .primaryAction) {
                    Button("Save") {
                        draft.save()
                        close()
                    }
                    .fontWeight(.semibold)
                    .disabled(!draft.canSave)
                    .accessibilityIdentifier("saveTask")
                }
            }
            // a change from another device or from the list beside the column, and the numbers MatDo gives to what was made a moment ago
            .onChange(of: [store.task(taskID), draft.task.map(store.renumbered)]) { draft.follow() }
            .task(id: draft.task?.projectId) {
                if let project = draft.task?.projectId, store.index.projectsByID[project]?.teamId != nil {
                    members = await store.members(of: project)
                } else {
                    members = []
                }
            }
            .sheet(isPresented: $editingDue) {
                if let task = draft.task {
                    // the same sheet as the swipe and the menu; here it changes the draft (saved with "Save")
                    ScheduleSheet(value: DueValue(task), plannedAt: task.isPlannedOnce ? task.time : nil, durations: store.plansDays) { value in
                        for (key, field) in Schedule.changes(task, to: value) {
                            draft.task?.fields[key] = field
                        }
                    }
                }
            }
        }
        .environment(\.isTaskColumn, onClose != nil)
        .interactiveDismissDisabled(draft.hasChanges)
        // the rows of the sub-tasks: their schedule sheet and the question before a delete
        .modifier(TaskActionsHost(store: store))
    }

    @ViewBuilder
    private var cancelButton: some View {
        if onClose == nil {
            Button("Cancel", action: cancel)
        } else {
            Button(action: cancel) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(String(localized: "Cancel"))
            .keyboardShortcut(.cancelAction)
        }
    }

    private func cancel() {
        if draft.hasChanges { confirmDiscard = true } else { close() }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func binding<T>(_ path: WritableKeyPath<DoTask, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { draft.task?[keyPath: path] ?? fallback }, set: { draft.task?[keyPath: path] = $0 })
    }

    private func form(_ task: DoTask) -> some View {
        let live = store.task(taskID) ?? task
        return Form {
            sections(task, live: live)
                // the column has the rows of the phone's page: its own are grey, as if nothing in them could be changed
                .listRowBackground(onClose == nil ? nil : Color(.secondarySystemGroupedBackground))
        }
        .disabled(task.isReadOnly)
        .alert(String(localized: "Delete “\(live.content)”?"), isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                draft.discard()
                close()
                store.delete(taskID)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if confirmDelete, !store.data.descendants(of: id).isEmpty {
                Text("Its sub-tasks go with it.")
            }
        }
        .alert(String(localized: "Delete the comment?"),
               isPresented: Binding(get: { doomedComment != nil }, set: { if !$0 { doomedComment = nil } }), presenting: doomedComment) { item in
            Button("Delete", role: .destructive) { store.deleteComment(taskID, commentID: item.id) }
            Button("Cancel", role: .cancel) {}
        }
        .modifier(AttachmentSheets(desk: attachments, store: store, taskID: taskID))
    }

    private func sections(_ task: DoTask, live: DoTask) -> some View {
        Group {
            if task.isReadOnly {
                Section {
                    Label("A newer version of MatDo wrote this task: it is shown, not changed.", systemImage: "lock")
                        .font(.footnote)
                }
            }

            Section {
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        draft.save()
                        // the page closes once the store has the check-off: a second tap would find a task that is done and open it again
                        if live.isCompleted { store.reopen(taskID) } else { check.complete(taskID, shown: store.task(taskID)?.dueDate, in: store, then: close) }
                    } label: {
                        CheckCircle(priority: task.priority, done: live.isCompleted || check.isRunning)
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.isTooLong)
                    .padding(.top, 4)
                    .accessibilityLabel(live.isCompleted ? String(localized: "Reopen") : String(localized: "Complete"))
                    .accessibilityIdentifier("checkTask")
                    TextField("Title", text: binding(\.content, ""), axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("title")
                }

                TooLongHint(excess: draft.titleExcess)
                TextField("Description", text: Binding(get: { draft.task?.description ?? "" }, set: { draft.task?.description = $0 }), axis: .vertical)
                    .lineLimit(2...8)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("description")
                TooLongHint(excess: draft.descriptionExcess)
            }

            Section {
                Button {
                    editingDue = true
                } label: {
                    LabeledContent {
                        Text(dueText(task))
                            .foregroundStyle(task.dueDate.map { $0 < today } == true && !live.isCompleted ? MatTheme.errorText : .secondary)
                    } label: {
                        Label("Date", systemImage: "calendar")
                    }
                }
                .tint(.primary)
                .accessibilityIdentifier("due")

                OptionalDateRow(title: String(localized: "Deadline"), icon: "flag.checkered", date: binding(\.deadlineDate, nil))

                Picker(selection: binding(\.priority, 4)) {
                    ForEach(1...4, id: \.self) { p in
                        Text(String(localized: "Priority \(p)")).tag(p)
                    }
                } label: {
                    Label {
                        Text("Priority")
                    } icon: {
                        Image(systemName: "flag.fill").foregroundStyle(PriorityColor.of(task.priority))
                    }
                }

                NavigationLink {
                    LabelPicker(store: store, selected: binding(\.labels, []))
                } label: {
                    LabeledContent {
                        Text(task.labels.compactMap { store.index.labelsByID[$0].map { "@" + $0.name } }.joined(separator: " "))
                            .lineLimit(1)
                    } label: {
                        Label("Labels", systemImage: "tag")
                    }
                }
            }

            Section {
                Picker(selection: Binding(get: { draft.task?.projectId ?? "" }, set: { value in
                    draft.task?.projectId = value
                    draft.task?.sectionId = nil
                    draft.task?.parentId = nil
                })) {
                    ForEach(store.index.projects) { project in
                        Text(project.isInbox ? String(localized: "Inbox") : project.name).tag(project.id)
                    }
                } label: {
                    Label("Project", systemImage: "folder")
                }

                let sections = store.index.projectsByID[task.projectId ?? ""]?.sections ?? []
                if !sections.isEmpty {
                    Picker(selection: binding(\.sectionId, nil)) {
                        Text("No section").tag(String?.none)
                        ForEach(sections) { Text($0.name).tag(String?.some($0.id)) }
                    } label: {
                        Label("Section", systemImage: "rectangle.split.1x2")
                    }
                }

                if let parent = task.parentId.flatMap(store.task) {
                    LabeledContent {
                        Text(parent.content).lineLimit(1)
                    } label: {
                        Label("Sub-task of", systemImage: "arrow.turn.left.up")
                    }

                    Button("Make it a task of its own") {
                        draft.task?.parentId = nil
                    }
                }

                if store.index.projectsByID[task.projectId ?? ""]?.teamId != nil {
                    Picker(selection: Binding(get: { draft.task?.assigneeId }, set: { value in
                        draft.task?.fields["assigneeId"] = .optional(value)
                        draft.task?.fields["assigneeName"] = .optional(members.first { $0.id == value }?.name)
                    })) {
                        Text("Nobody").tag(String?.none)
                        if let id = task.assigneeId, !members.contains(where: { $0.id == id }) {
                            Text(task.assigneeName ?? id).tag(String?.some(id))
                        }

                        ForEach(members, id: \.id) { member in
                            Text(member.name).tag(String?.some(member.id))
                        }
                    } label: {
                        Label("Assigned to", systemImage: "person")
                    }
                    .accessibilityIdentifier("assignee")

                    if store.rotates && task.isRepeating && !members.isEmpty {
                        NavigationLink {
                            RotationPicker(members: members, chosen: Binding(get: { draft.task?.rotation ?? [] }, set: { ids in
                                draft.task?.fields["rotation"] = .array(ids.map(JSONValue.string))
                                if let first = ids.first, !ids.contains(draft.task?.assigneeId ?? "") {
                                    draft.task?.fields["assigneeId"] = .string(first)
                                    draft.task?.fields["assigneeName"] = .optional(members.first { $0.id == first }?.name)
                                }
                            }))
                        } label: {
                            LabeledContent {
                                Text(task.rotation.isEmpty ? String(localized: "Nobody")
                                     : task.rotation.map { id in members.first { $0.id == id }?.name ?? id }.joined(separator: " → "))
                                    .lineLimit(1)
                            } label: {
                                Label("Takes turns", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .accessibilityIdentifier("rotation")
                    }
                }
            }

            Section {
                ForEach(store.index.children[id] ?? []) { child in
                    TaskRow(store: store, task: child, options: RowOptions(showProject: false))
                }

                Button {
                    draft.save()
                    quickAdd(QuickDefaults(projectId: task.projectId, sectionId: task.sectionId, parentId: id))
                } label: {
                    Label("Add sub-task", systemImage: "plus")
                }
                .disabled(task.isReadOnly || draft.isTooLong)
            } header: {
                Text("Sub-tasks")
            }

            Section {
                ForEach(live.comments) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.text)
                        HStack {
                            Text(item.author)
                            if let at = item.createdAt {
                                Text(DayText.moment(at))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("commentRow")
                    // no `role: .destructive`: the list would take the row away before the question is answered
                    .swipeActions {
                        if canDelete(item) {
                            Button {
                                doomedComment = item
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                }

                HStack {
                    TextField("Comment", text: Binding(get: { draft.comment }, set: { draft.comment = $0 }), axis: .vertical)
                        .accessibilityIdentifier("comment")
                    Button {
                        store.addComment(taskID, text: draft.comment)
                        draft.comment = ""
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .disabled(draft.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.commentExcess > 0)
                    .accessibilityLabel(String(localized: "Send comment"))
                }

                TooLongHint(excess: draft.commentExcess)
            } header: {
                Text("Comments")
            }

            AttachmentsSection(desk: attachments, store: store, taskID: taskID)

            if !live.completions.isEmpty {
                Section("History") {
                    ForEach(live.completions.prefix(20)) { entry in
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.at.map { DayText.moment($0) } ?? "")
                                if let due = entry.dueDate.map({ DayText.short($0, today: today) }) {
                                    Text(entry.nextDue.map { String(localized: "Due: \(due) · next: \(DayText.short($0, today: today))") }
                                         ?? String(localized: "Due: \(due)"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let by = entry.by {
                                Text(by)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    // the role makes only the word red in a list, not the symbol
                    Label("Delete task", systemImage: "trash")
                        .foregroundStyle(task.isReadOnly ? .secondary : MatTheme.errorText)
                }
                .disabled(task.isReadOnly)
            } footer: {
                if let created = task.createdAt {
                    Text("Created \(DayText.moment(created))")
                }
            }
        }
    }

    /// Only one's own comment can be deleted in MatDo (a list on this iPhone has only one's own).
    private func canDelete(_ comment: DoComment) -> Bool {
        guard store.isMatDo else { return true }
        if let author = comment.authorId {
            return author == store.me?.id
        }

        return comment.author == store.me?.name
    }

    private func dueText(_ task: DoTask) -> String {
        guard var text = DayText.due(task, today: today) else {
            return String(localized: "No date")
        }

        if task.isPlannedOnce {
            text += " · " + String(localized: "only this time")
        }

        if let rule = task.recurrence {
            text += " · " + RecurrenceText.describe(rule)
        }

        return text
    }
}

/// A date that may be missing (the deadline): a switch and the date.
struct OptionalDateRow: View {
    let title: String
    let icon: String
    @Binding var date: LocalDate?

    var body: some View {
        Toggle(isOn: Binding(get: { date != nil }, set: { date = $0 ? (date ?? LocalDate.today().adding(days: 7)) : nil })) {
            Label(title, systemImage: icon)
        }

        if let current = date {
            DatePicker(title, selection: Binding(get: { current.date() }, set: { date = LocalDate($0) }), displayedComponents: .date)
                .labelsHidden()
        }
    }
}

/// The labels of a task: every label of the list, checked or not; a new one made here.
struct LabelPicker: View {
    let store: ListStore
    @Binding var selected: [String]
    @Environment(\.isTaskColumn) private var inColumn
    @State private var newName = ""

    var body: some View {
        let excess = Limits.excess(DoLabel.cleanName(newName), Limits.label)
        List {
            Group {
                ForEach(store.index.labels) { label in
                    Button {
                        if selected.contains(label.id) { selected.removeAll { $0 == label.id } } else { selected.append(label.id) }
                    } label: {
                        HStack {
                            Image(systemName: "tag.fill").foregroundStyle(Color(hexText: label.color))
                            // the style `.primary` is the accent in a button
                            Text(label.name).foregroundStyle(Color.primary)
                            Spacer()
                            if selected.contains(label.id) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("New label", text: $newName)
                            .accessibilityIdentifier("newLabel")
                        Button("Add") {
                            // one of that name is chosen, not made twice
                            let label = store.addLabel(name: newName, color: "#808080")
                            if !selected.contains(label) { selected.append(label) }
                            newName = ""
                        }
                        .disabled(DoLabel.cleanName(newName).isEmpty || excess > 0)
                        .accessibilityIdentifier("addNewLabel")
                    }

                    TooLongHint(excess: excess)
                }
            }
            .listRowBackground(inColumn ? Color(.secondarySystemGroupedBackground) : nil)
        }
        .matGroupedBackground()
        .navigationTitle(String(localized: "Labels"))
        .pageBar()
    }
}

private struct TaskColumnKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The page stands in the column at the right of a wide screen: iPadOS gives lists there a white ground and grey rows, as if nothing in them could be
    /// changed. A page pushed there sets the rows and the ground of the phone, as the page of the task does.
    var isTaskColumn: Bool {
        get { self[TaskColumnKey.self] }
        set { self[TaskColumnKey.self] = newValue }
    }
}

/// The repetition: none, MatDo's presets for the date, or a rule of one's own – every n days/weeks/months/years, weekdays, the day of the month,
/// from the check-off, an end date.
struct RepeatEditor: View {
    let due: LocalDate
    @Binding var rule: String?
    @State private var choice: RepeatChoice

    init(due: LocalDate, rule: Binding<String?>) {
        self.due = due
        _rule = rule
        _choice = State(initialValue: RepeatChoice(rule.wrappedValue, due: due))
    }

    /// Every change is the rule at once.
    private func change(_ edit: (inout RepeatChoice) -> Void) {
        edit(&choice)
        rule = choice.rule
    }

    private var parts: Binding<RepeatChoice.Parts> {
        Binding(get: { choice.parts }, set: { parts in change { $0.change(parts) } })
    }

    var body: some View {
        Form {
            Section {
                row(String(localized: "Never"), nil)
                ForEach(choice.presets, id: \.self) { preset in
                    row(preset == "wd" ? String(localized: "Every weekday (Mon–Fri)") : RecurrenceText.describe(preset), preset)
                }
            }

            Section {
                Toggle("Own rule", isOn: Binding(get: { choice.isOwn }, set: { on in change { $0.setOwn(on) } }))
                    .accessibilityIdentifier("ownRule")
                if choice.isOwn {
                    Stepper(value: parts.every, in: 1...365) {
                        Text("Interval: \(choice.parts.every)")
                    }

                    Picker("Unit", selection: parts.unit) {
                        Text("Days").tag(Character("d"))
                        Text("Weeks").tag(Character("w"))
                        Text("Months").tag(Character("m"))
                        Text("Years").tag(Character("y"))
                    }
                    .pickerStyle(.segmented)

                    if choice.parts.unit == "w" {
                        HStack {
                            ForEach(1...7, id: \.self) { day in
                                let isOn = choice.parts.days.contains(day)
                                Button {
                                    if isOn { parts.wrappedValue.days.remove(day) } else { parts.wrappedValue.days.insert(day) }
                                } label: {
                                    Text(RecurrenceText.weekdayShort(day))
                                        .font(.footnote.weight(.medium))
                                        .frame(maxWidth: .infinity, minHeight: 32)
                                        .background(Circle().fill(isOn ? MatTheme.doRed : Color(.tertiarySystemFill)))
                                        .foregroundStyle(isOn ? .white : .primary)
                                        .hitArea(height: 32, minWidth: 0)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(RecurrenceText.weekdayName(day))
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                    }

                    if choice.parts.unit == "m" {
                        Picker("Day of the month", selection: parts.monthPart) {
                            Text("Same day").tag("")
                            ForEach(Recurrence.monthParts(due), id: \.self) { part in
                                Text(RecurrenceText.describe("m:1:" + part)).tag(part)
                            }
                        }
                    }

                    Toggle("Counted from the check-off", isOn: parts.fromDone)
                    OptionalDateRow(title: String(localized: "Ends"), icon: "calendar.badge.checkmark", date: parts.until)
                }
            } footer: {
                if choice.isOwn, let rule = choice.rule {
                    Text(RecurrenceText.describe(rule))
                }
            }
        }
        .navigationTitle(String(localized: "Repeat"))
        .solidBar()
    }

    private func row(_ title: String, _ preset: String?) -> some View {
        let isOn = !choice.isOwn && choice.rule == preset
        return Button {
            change { $0.choose(preset) }
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
