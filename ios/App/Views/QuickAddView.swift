import MatKit
import SwiftUI
import UIKit

/// The colour of a mark of the parser in the text (as MatDo's editor marks them).
enum MarkColor {
    static func of(_ kind: TokenKind) -> UIColor {
        switch kind {
        case .date, .time, .recurrence, .duration: return .systemGreen
        case .project, .section: return .systemBlue
        case .label: return .systemPurple
        case .priority: return .systemOrange
        case .deadline: return .systemRed
        case .description: return .systemGray
        }
    }
}

/// The quick add, as MatDo's dialog (`_QuickAdd`, `quickadd.js`) and Todoist's: one line read as a task – the parts the parser found are marked in the
/// text and shown as chips below, the x of a chip leaves those words in the title –, a description, and the buttons for what is easier to pick than to
/// type: the date (the schedule sheet of the swipe), the priority, labels, the deadline and, at the foot, the project with its sections; what was picked by
/// hand wins over the text (`QuickChoices`). Typing `#`, `@` or `/` offers projects, labels and sections. A MatCloud list reads the text with the parser
/// of the app; a MatDo list asks MatDo (`parse`, a moment after typing; offline or with a part switched off the app's parser stands in) and adds through
/// MatDo. Return adds and stays open for the next one (in the same project).
struct QuickAddView: View {
    let store: ListStore
    let defaults: QuickDefaults
    /// Remembers what is typed until it is a task or is dropped by hand.
    let keeper: QuickKeeper
    @Environment(\.dismiss) private var dismiss
    @Environment(\.today) private var today
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text: String
    @State private var choices: QuickChoices
    @State private var preview = ParsePreview(ParseResult())
    @State private var serverPreview: (text: String, preview: ParsePreview)?
    @State private var added = 0
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case date, labels, deadline
        var id: String { rawValue }
    }

    init(store: ListStore, defaults: QuickDefaults, keeper: QuickKeeper) {
        self.store = store
        self.defaults = defaults
        self.keeper = keeper
        let typed = keeper.typed(in: store.connection.id)
        _text = State(initialValue: typed.text)
        _choices = State(initialValue: typed.choices)
    }

    private var typed: QuickTyped { QuickTyped(text: text, choices: choices) }

    var body: some View {
        NavigationStack {
            ScrollView {
                // large letters: beside the keyboard of an iPad held across there is no room to spare
                let isTight = typeSize.isAccessibilitySize
                VStack(alignment: .leading, spacing: isTight ? 6 : 12) {
                    MarkedTextView(text: $text, marks: shown.marks, placeholder: String(localized: "e.g. Call mum tomorrow at 5pm #Family @phone p1"),
                                   turn: added, onSubmit: add)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("quickText")
                    TooLongHint(excess: textExcess)

                    TextField("Description", text: $choices.description, axis: .vertical)
                        .font(.subheadline)
                        .lineLimit(1...5)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("quickDescription")
                    TooLongHint(excess: descriptionExcess)

                    if !suggestions.isEmpty {
                        suggestionRow
                    }

                    // in the place of the suggestions: beside them the row of the buttons slid under the foot of the sheet on an iPad with its keyboard
                    if suggestions.isEmpty && (!chips.isEmpty || !choices.off.isEmpty) {
                        chipRow
                    }

                    // never closer to the chips: what a finger may hit of the two rows would lie over one another
                    toolRow
                        .padding(.top, isTight ? 6 : 0)

                    if added > 0 {
                        Label(String(localized: "Added – type the next one or close."), systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(MatTheme.okText)
                            .accessibilityIdentifier("quickAdded")
                    }
                }
                .padding([.horizontal, .bottom])
                .padding(.top, isTight ? 6 : nil)
            }
            .scrollDismissesKeyboard(.never)
            .safeAreaInset(edge: .bottom) {
                footer
            }
            .navigationTitle(String(localized: "New task"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar(Self.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(added > 0 ? String(localized: "Done") : String(localized: "Cancel")) {
                        // "Done" is no "Cancel": the text that still stands there is a task, too
                        if added > 0 {
                            add()
                            // too long for a task: it stays, and the hint says why
                            if isTooLong { return }
                        }

                        keeper.forget(in: store.connection.id)
                        dismiss()
                    }
                    .accessibilityIdentifier("quickClose")
                }
            }
            .onAppear { refresh() }
            .onChange(of: typed) { _, typed in keeper.keep(typed, in: store.connection.id) }
            .onChange(of: text) { refresh() }
            .onChange(of: choices.disabled) { refresh() }
            .onChange(of: choices.renumbered(store.currentID)) { _, current in
                if current != choices { choices = current }
            }
            .task(id: text) {
                // MatDo reads it as MatDo will (its keywords and parser are the truth there) – unless a part is not to be read: MatDo's parse knows no such thing
                guard store.isMatDo, !text.isEmpty, choices.disabled.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                let current = text
                if let answer = await store.serverParse(current), current == text {
                    serverPreview = (current, answer)
                }
            }
            .sheet(item: $sheet) { which in
                switch which {
                case .date:
                    let shown = dueInEffect
                    ScheduleSheet(value: shown, durations: store.plansDays) { value in
                        choices.due = value
                        if value.minutes != shown.minutes { choices.minutesChosen = true }
                    }
                case .labels:
                    NavigationStack {
                        LabelPicker(store: store, selected: $choices.labelIds)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { sheet = nil }
                                        .fontWeight(.semibold)
                                        .accessibilityIdentifier("labelsDone")
                                }
                            }
                    }
                case .deadline:
                    DeadlineSheet(deadline: choices.deadline ?? shown.deadline) { value in
                        choices.deadline = value
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // half high a sheet lets the page below it shine through: its red "+" was a blot in this one
        .presentationBackground(Self.ground)
        // as the page of a task: a swipe does not throw away what was typed
        .interactiveDismissDisabled(!typed.isEmpty)
    }

    /// The ground of the sheet and of its foot, so that the two are one.
    private static let ground = Color(.systemBackground)

    /// The defaults of the page with the ids the list has now.
    private var page: QuickDefaults { store.renumbered(defaults) }

    // MARK: what the text says

    /// MatDo's reading while it belongs to this text (and nothing is switched off), else the app's.
    private var shown: ParsePreview {
        if choices.disabled.isEmpty, let serverPreview, serverPreview.text == text {
            return serverPreview.preview
        }

        return preview
    }

    private func refresh() {
        preview = ParsePreview(store.localParse(text, off: choices.disabled))
    }

    private struct ChipItem: Hashable {
        let icon: String
        let text: String
        let kinds: [TokenKind]
        var color: UIColor { MarkColor.of(kinds[0]) }
    }

    /// What the parser read in the text; each chip's x leaves those words in the title.
    private var chips: [ChipItem] {
        let p = shown
        var out: [ChipItem] = []
        if let due = p.dueDate {
            out.append(ChipItem(icon: "calendar", text: DayText.short(due, today: today) + (p.dueTime.map { " " + DayText.span($0, p.durationMinutes) } ?? ""),
                                kinds: [.date, .time]))
        }

        // beside a time it stands in the span above
        if let minutes = p.durationMinutes, p.dueTime == nil {
            out.append(ChipItem(icon: "hourglass", text: DayText.duration(minutes), kinds: [.duration]))
        }

        if let rule = p.recurrence {
            out.append(ChipItem(icon: "repeat", text: RecurrenceText.describe(rule), kinds: [.recurrence]))
        }

        // a sub-task is where the task above it is, whatever the text says
        if let name = p.projectName, !isSubtask {
            out.append(ChipItem(icon: "number", text: name, kinds: [.project]))
        }

        if let name = p.sectionName, !isSubtask {
            out.append(ChipItem(icon: "rectangle.split.1x2", text: name, kinds: [.section]))
        }

        for label in p.labels {
            out.append(ChipItem(icon: "tag", text: label, kinds: [.label]))
        }

        if let priority = p.priority, priority < 4 {
            out.append(ChipItem(icon: "flag.fill", text: "P\(priority)", kinds: [.priority]))
        }

        if let deadline = p.deadline {
            out.append(ChipItem(icon: "flag.checkered", text: DayText.short(deadline, today: today), kinds: [.deadline]))
        }

        if p.description != nil {
            out.append(ChipItem(icon: "text.alignleft", text: String(localized: "Description"), kinds: [.description]))
        }

        return out
    }

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips, id: \.self) { chip in
                    HStack(spacing: 4) {
                        Image(systemName: chip.icon)
                            .foregroundStyle(Color(chip.color))
                        Text(chip.text)
                            .lineLimit(1)
                        Button {
                            choices.off.formUnion(chip.kinds)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.secondary)
                                .padding(4)
                                .contentShape(Rectangle().inset(by: -13))
                        }
                        .accessibilityLabel(String(localized: "Keep “\(chip.text)” as text"))
                        .accessibilityIdentifier("chipOff")
                    }
                    .font(.subheadline)
                    .padding(.leading, 10)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color(chip.color).opacity(0.15)))
                }

                if !choices.off.isEmpty {
                    Button {
                        choices.off = []
                    } label: {
                        Label("Read everything again", systemImage: "arrow.uturn.backward")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("readAgain")
                }
            }
            // a scroll view takes no tap outside of it: it is as high as what is tapped in it, and takes no more room for that
            .frame(minHeight: 44)
        }
        .padding(.vertical, -7)
        .accessibilityIdentifier("chips")
    }

    // MARK: suggestions while typing #, @, /

    private var suggestions: [QuickSuggestions.Item] {
        let projects = store.index.projects.filter { !$0.isInbox && !$0.isArchived }.map(\.name)
        let sections = store.index.projectsByID[projectInEffect ?? ""]?.sections.map(\.name) ?? []
        return QuickSuggestions.items(for: text, projects: projects, labels: store.index.labels.map(\.name), sections: sections)
    }

    private var suggestionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { item in
                    Button {
                        text = QuickSuggestions.apply(item, to: text)
                    } label: {
                        Text(String(item.prefix) + item.name)
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color(MarkColor.of(item.prefix == "@" ? .label : .project)))
                }
            }
        }
        .accessibilityIdentifier("suggestions")
    }

    // MARK: the buttons

    /// The date the task gets: picked by hand, else the text's, else the page's.
    private var dueInEffect: DueValue {
        let p = shown
        if var due = choices.due {
            if !choices.minutesChosen, let read = p.durationMinutes { due.minutes = read }
            return due
        }

        return DueValue(date: p.dueDate ?? page.dueDate, time: p.dueDate == nil ? page.dueDate.flatMap { _ in page.dueTime } : p.dueTime, rule: p.recurrence,
                        minutes: p.durationMinutes)
    }

    private var dateTitle: String {
        let due = dueInEffect
        return DayText.due(due.date, due.time, due.minutes, today: today) ?? String(localized: "Date")
    }

    private var priorityInEffect: Int {
        choices.priority ?? shown.priority ?? 4
    }

    private var labelsTitle: String {
        let names = choices.labelIds.compactMap { store.index.labelsByID[$0]?.name }
        return names.isEmpty ? String(localized: "Labels") : names.joined(separator: ", ")
    }

    private var toolRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tool(dateTitle, icon: dueInEffect.rule != nil ? "repeat" : "calendar", active: dueInEffect.date != nil || dueInEffect.minutes != nil, tint: .green) {
                    sheet = .date
                }
                .accessibilityIdentifier("quickDate")

                Menu {
                    ForEach(1...4, id: \.self) { level in
                        Button {
                            choices.priority = level
                        } label: {
                            Label(String(localized: "Priority \(level)"), systemImage: level == priorityInEffect ? "checkmark" : "flag")
                        }
                    }
                } label: {
                    toolLabel(priorityInEffect < 4 ? "P\(priorityInEffect)" : String(localized: "Priority"), icon: "flag",
                              active: priorityInEffect < 4, tint: PriorityColor.of(priorityInEffect))
                }
                .accessibilityIdentifier("quickPriority")

                tool(labelsTitle, icon: "tag", active: !choices.labelIds.isEmpty, tint: .purple) {
                    sheet = .labels
                }
                .accessibilityIdentifier("quickLabels")

                let deadline = choices.deadline ?? shown.deadline
                tool(deadline.map { DayText.short($0, today: today) } ?? String(localized: "Deadline"), icon: "flag.checkered",
                     active: deadline != nil, tint: .red) {
                    sheet = .deadline
                }
                .accessibilityIdentifier("quickDeadline")
            }
        }
        .padding(.vertical, -4)
    }

    private func tool(_ title: String, icon: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolLabel(title, icon: icon, active: active, tint: tint)
        }
        .buttonStyle(.plain)
    }

    private func toolLabel(_ title: String, icon: String, active: Bool, tint: Color) -> some View {
        HStack(spacing: 5) {
            // the colour is in the symbol and the outline: words in green or orange are hard to read. `Color.primary`: in the label of a menu the style
            // `.primary` is the accent
            Image(systemName: icon)
                .foregroundStyle(active ? tint : Color.primary)
            Text(title)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().strokeBorder(active ? tint.opacity(0.6) : Color(.separator)))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: the foot: project and section, add

    /// The task goes under another one – until a project is picked by hand, which makes it a task of its own.
    private var parent: DoTask? { choices.defaults(page).parentId.flatMap { store.task($0) } }
    private var isSubtask: Bool { parent != nil }

    /// The project the task goes into: picked by hand, else that of the task above it, else the text's, else the page's, else the inbox.
    private var projectInEffect: String? {
        choices.projectId
            ?? parent?.projectId
            ?? shown.projectName.flatMap { store.data.project(named: $0)?.id }
            ?? page.projectId
            ?? store.data.inbox?.id
    }

    private var sectionInEffect: String? {
        if choices.projectId != nil {
            return choices.sectionId
        }

        if let parent {
            return parent.sectionId
        }

        if let name = shown.sectionName {
            return store.index.projectsByID[projectInEffect ?? ""]?.sections.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
        }

        return projectInEffect == page.projectId ? page.sectionId : nil
    }

    private var projectTitle: String {
        guard let project = projectInEffect.flatMap({ store.index.projectsByID[$0] }) else {
            return String(localized: "Inbox")
        }

        let name = project.isInbox ? String(localized: "Inbox") : project.name
        if let section = sectionInEffect.flatMap({ id in project.sections.first { $0.id == id } }) {
            return name + " / " + section.name
        }

        return name
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Menu {
                projectMenu
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: projectInEffect == store.data.inbox?.id ? "tray" : "number")
                    Text(projectTitle)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(MatTheme.doRedText)
            }
            .accessibilityIdentifier("quickProject")

            Spacer()

            Button(action: add) {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(canAdd ? MatTheme.doRed : Color(.systemGray3)))
                    .hitArea(height: 40)
            }
            .disabled(!canAdd)
            .accessibilityLabel(String(localized: "Add"))
            .accessibilityIdentifier("addTask")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Self.ground)
    }

    /// Inbox, my projects (each with its sections), then the projects of each team.
    @ViewBuilder
    private var projectMenu: some View {
        let open = store.index.projects.filter { !$0.isArchived }
        if let inbox = open.first(where: \.isInbox) {
            projectChoice(inbox)
        }

        Section {
            ForEach(open.filter { !$0.isInbox && $0.teamId == nil }) { project in
                projectChoice(project)
            }
        }

        let teams = Dictionary(grouping: open.filter { $0.teamId != nil }) { $0.teamName ?? String(localized: "Team") }
        ForEach(teams.keys.sorted(), id: \.self) { team in
            Section(team) {
                ForEach(teams[team] ?? []) { project in
                    projectChoice(project)
                }
            }
        }
    }

    @ViewBuilder
    private func projectChoice(_ project: DoProject) -> some View {
        let name = project.isInbox ? String(localized: "Inbox") : project.name
        let current = projectInEffect == project.id
        if project.sections.isEmpty {
            Button {
                choices.projectId = project.id
                choices.sectionId = nil
            } label: {
                Label(name, systemImage: current ? "checkmark" : (project.isInbox ? "tray" : "number"))
            }
        } else {
            Menu {
                Button {
                    choices.projectId = project.id
                    choices.sectionId = nil
                } label: {
                    Label("No section", systemImage: current && sectionInEffect == nil ? "checkmark" : "rectangle")
                }

                ForEach(project.sections) { section in
                    Button {
                        choices.projectId = project.id
                        choices.sectionId = section.id
                    } label: {
                        Label(section.name, systemImage: sectionInEffect == section.id ? "checkmark" : "rectangle.split.1x2")
                    }
                }
            } label: {
                Label(name, systemImage: current ? "checkmark" : (project.isInbox ? "tray" : "number"))
            }
        }
    }

    // MARK: add

    private var canAdd: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isTooLong
    }

    private var textExcess: Int { store.excess(ofQuickAdd: text.trimmingCharacters(in: .whitespacesAndNewlines), off: choices.disabled) }
    private var descriptionExcess: Int { Limits.excess(choices.description, Limits.description) }
    private var isTooLong: Bool { textExcess > 0 || descriptionExcess > 0 }

    private func add() {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = choices.renumbered(store.currentID).known(in: store.data)
        guard !value.isEmpty, !isTooLong, let id = store.quickAdd(value, defaults: choices.defaults(page), off: choices.disabled) else { return }
        if let task = store.task(id) {
            let changes = choices.changes(task)
            if !changes.isEmpty {
                store.update(id, changes)
            }
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // at once: "Done" closes the sheet before the empty text is noticed
        keeper.forget(in: store.connection.id)
        text = ""
        serverPreview = nil
        self.choices = choices.forNext
        added += 1
    }
}

/// What stands in the quick add and is no task yet.
struct QuickTyped: Equatable {
    var text = ""
    var choices = QuickChoices()

    /// Nothing written: what was only picked (a date, a label) is nothing to keep.
    var isEmpty: Bool { (text + choices.description).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Keeps what is typed in the quick add, per list: a reminder or a widget that is tapped closes the sheet, and the next one begins with it – "Cancel" drops it.
/// Not observed: a letter typed must not draw the pages behind the sheet anew.
@MainActor
final class QuickKeeper {
    private var kept: [String: QuickTyped] = [:]

    func typed(in list: String) -> QuickTyped { kept[list] ?? QuickTyped() }

    func keep(_ typed: QuickTyped, in list: String) { kept[list] = typed.isEmpty ? nil : typed }

    func forget(in list: String) { kept[list] = nil }
}

/// The deadline of a new task: the month, "No deadline", "Done".
struct DeadlineSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onDone: (LocalDate?) -> Void
    @State private var date: LocalDate

    init(deadline: LocalDate?, onDone: @escaping (LocalDate?) -> Void) {
        self.onDone = onDone
        _date = State(initialValue: deadline ?? LocalDate.today().adding(days: 7))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Deadline", selection: Binding(get: { date.date() }, set: { date = LocalDate($0) }), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                } footer: {
                    Text("The day it must be done by – the date stays when it is planned.")
                }

                Section {
                    Button(role: .destructive) {
                        onDone(nil)
                        dismiss()
                    } label: {
                        // the role makes only the word red in a list, not the symbol
                        Label("No deadline", systemImage: "flag.slash")
                            .foregroundStyle(MatTheme.errorText)
                    }
                }
            }
            .navigationTitle(String(localized: "Deadline"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(date)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("deadlineDone")
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// A text field that shows the marks of the parser behind the text (UITextView: SwiftUI's TextField has no attributed text on iOS 17). Return adds.
struct MarkedTextView: UIViewRepresentable {
    /// A text view scrolls to the line that is typed before it has grown: with room for all of the text it stands at its first line again.
    private final class WholeTextView: UITextView {
        override func layoutSubviews() {
            super.layoutSubviews()
            if contentSize.height <= bounds.height + 1, contentOffset.y != 0 { contentOffset = .zero }
        }
    }

    @Binding var text: String
    let marks: [ParsePreview.Mark]
    let placeholder: String
    /// Another number puts the cursor into the text: the next task begins here, also when the one before ended in its description.
    let turn: Int
    let onSubmit: () -> Void

    /// As high as its text, so that every line of it shows – up to this, then it scrolls.
    static var limit: CGFloat { max(140, UIFont.preferredFont(forTextStyle: .body).lineHeight * 4) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let room = CGSize(width: width, height: .greatestFiniteMagnitude)
        let hint = text.isEmpty ? uiView.viewWithTag(99)?.sizeThatFits(room).height ?? 0 : 0
        return CGSize(width: width, height: min(max(uiView.sizeThatFits(room).height, hint).rounded(.up), Self.limit))
    }

    func makeUIView(context: Context) -> UITextView {
        let view = WholeTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.returnKeyType = .done
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = true
        view.autocorrectionType = .default
        view.accessibilityIdentifier = "quickText"
        view.accessibilityLabel = String(localized: "New task")
        let label = UILabel()
        label.isAccessibilityElement = false
        label.text = placeholder
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .placeholderText
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        label.tag = 99
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: view.topAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            label.widthAnchor.constraint(equalTo: view.widthAnchor),
        ])
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let styled = Self.styled(text, marks: marks)
        if view.attributedText.string != text || !view.attributedText.isEqual(to: styled) {
            // a text set from outside (a suggestion taken) puts the cursor at its end
            let fromOutside = view.attributedText.string != text
            let selection = view.selectedRange
            view.attributedText = styled
            if fromOutside {
                view.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            } else if selection.location + selection.length <= (text as NSString).length {
                view.selectedRange = selection
            }
        }

        view.viewWithTag(99)?.isHidden = !text.isEmpty
        if context.coordinator.turn != turn {
            context.coordinator.turn = turn
            // not in the middle of the update: the field that loses the cursor writes its text once more
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
    }

    static func styled(_ text: String, marks: [ParsePreview.Mark]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label])
        let length = (text as NSString).length
        for mark in marks where mark.start >= 0 && mark.start + mark.length <= length {
            // only the ground, as in MatDo's web: words in light green or orange could not be read on it
            result.addAttribute(.backgroundColor, value: MarkColor.of(mark.kind).withAlphaComponent(0.22), range: NSRange(location: mark.start, length: mark.length))
        }

        return result
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkedTextView
        var turn: Int

        init(_ parent: MarkedTextView) {
            self.parent = parent
            turn = parent.turn
        }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            view.viewWithTag(99)?.isHidden = !view.text.isEmpty
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n" {
                parent.onSubmit()
                return false
            }

            return true
        }
    }
}
