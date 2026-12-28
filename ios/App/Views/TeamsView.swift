import MatKit
import SwiftUI

private extension ListStore {
    /// The pages of the teams ask MatDo itself. Without a token there is nobody to ask, and they say what the list says: signed out.
    func teamsAPI() throws -> MatDoAPI {
        guard let api else { throw MatProblem.signedOut }
        return api
    }
}

/// What went wrong on a page of the teams that shows something already.
private struct TeamProblemSection: View {
    let problem: String
    /// Loads the page again; nil after a change that MatDo refused.
    var retry: (() async -> Void)?

    var body: some View {
        Section {
            HStack(spacing: 8) {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("teamProblem")
                if let retry {
                    Button {
                        Task { await retry() }
                    } label: {
                        Text("Try again")
                            .fontWeight(.semibold)
                            .hitArea(height: 18)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("loadAgain")
                }
            }
            .font(.footnote)
        }
    }
}

/// Teams (MatDo lists with `teamAdmin`, as the page `/Teams`): the teams of the person, a new one. Teams exist only on a MatDo server – a list on
/// this iPhone or in MatCloud has none, so this page is never offered there.
struct TeamsView: View {
    @WideLayout private var wide
    let store: ListStore
    /// nil until MatDo has answered.
    @State private var teams: [MatDoTeam]?
    @State private var problem: String?
    @State private var creating = false

    var body: some View {
        List {
            if let problem, teams != nil {
                TeamProblemSection(problem: problem, retry: load)
            }

            if let teams, !teams.isEmpty {
                Section {
                    ForEach(teams) { team in
                        NavigationLink {
                            TeamView(store: store, team: team)
                                .matPushedPage()
                        } label: {
                            TeamRow(team: team)
                        }
                        .accessibilityIdentifier("team")
                    }
                } footer: {
                    Text("Every member sees the projects of a team and changes their tasks. Only the owners change the projects themselves.")
                }
            }
        }
        .matReadableWidth()
        .matGroupedBackground()
        .overlay {
            if let teams {
                if teams.isEmpty && problem == nil {
                    ContentUnavailableView {
                        Label("No teams yet", systemImage: "person.2")
                    } description: {
                        Text("A team shares projects with people who have an account on this server.")
                    } actions: {
                        Button("New team") { creating = true }
                            .buttonStyle(.borderedProminent)
                            .tint(MatTheme.doRed)
                            .accessibilityIdentifier("newTeamFirst")
                    }
                }
            } else if let problem {
                NotLoadedView(problem: problem, retry: load)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "Teams"))
        .pageBar()
        .toolbar {
            ToolbarItem(placement: .page(wide: wide)) {
                Button {
                    creating = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "New team"))
                .accessibilityIdentifier("newTeam")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $creating) {
            TeamEditor(store: store, team: nil) { _ in
                Task { await load() }
            }
        }
    }

    private func load() async {
        problem = nil
        do {
            teams = try await store.teamsAPI().teams()
        } catch {
            problem = ErrorText.of(error)
        }
    }
}

struct TeamRow: View {
    let team: MatDoTeam

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .foregroundStyle(Color(hexText: team.color))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(team.name)
                Text(team.isOwner ? String(localized: "Owner · members: \(team.members) · projects: \(team.projects)")
                                  : String(localized: "Member · members: \(team.members) · projects: \(team.projects)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One team (as `/Teams/Members`): its members – an owner adds people by the address of their account, changes roles and removes members –, its
/// projects, the cleaning plan, changing and deleting it (an owner), leaving it (every member but the last owner).
struct TeamView: View {
    @WideLayout private var wide
    let store: ListStore
    @State var team: MatDoTeam
    @Environment(\.dismiss) private var dismiss
    @State private var members: [MatDoTeamMember] = []
    /// The members are there; only then does an empty list mean anything.
    @State private var loaded = false
    @State private var problem: String?
    /// A change that did not go through.
    @State private var refused: String?
    @State private var adding = false
    @State private var email = ""
    @State private var editing = false
    @State private var newProject = false
    @State private var confirmDelete = false
    @State private var confirmLeave = false
    @State private var removing: MatDoTeamMember?
    @State private var busy = false

    var body: some View {
        let projects = store.data.projects.values.filter { $0.teamId == team.id && !$0.isArchived }
            .sorted { $0.sortOrder == $1.sortOrder ? $0.name < $1.name : $0.sortOrder < $1.sortOrder }
        List {
            if let refused {
                TeamProblemSection(problem: refused)
            } else if let problem {
                TeamProblemSection(problem: problem, retry: load)
            }

            if let description = team.description, !description.isEmpty {
                Section {
                    Text(description)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                if !loaded && problem == nil {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading …")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(members) { member in
                    MemberRow(member: member)
                        .swipeActions {
                            if team.isOwner && !member.isMe {
                                Button {
                                    removing = member
                                } label: {
                                    Label("Remove", systemImage: "person.badge.minus")
                                }
                                .tint(.red)
                            }
                        }
                        .contextMenu {
                            if team.isOwner {
                                if !member.isOnlyOwner(in: members) {
                                    Button {
                                        run { try await $0.setTeamRole(team.id, member: member.id, owner: !member.isOwner) }
                                    } label: {
                                        Label(member.isOwner ? String(localized: "Make member") : String(localized: "Make owner"),
                                              systemImage: member.isOwner ? "person" : "crown")
                                    }
                                }

                                if !member.isMe {
                                    Button(role: .destructive) {
                                        removing = member
                                    } label: {
                                        Label("Remove from the team", systemImage: "person.badge.minus")
                                    }
                                    .tint(.red)
                                }
                            }
                        }
                }

                if team.isOwner {
                    Button {
                        email = ""
                        adding = true
                    } label: {
                        Label("Add member", systemImage: "person.badge.plus")
                    }
                    .accessibilityIdentifier("addMember")
                }
            } header: {
                Text("Members")
            } footer: {
                if team.isOwner {
                    Text("Members are added by the e-mail address of their account on this server.")
                }
            }

            Section {
                ForEach(projects) { project in
                    NavigationLink {
                        ProjectTasksView(store: store, projectID: project.id)
                            .matPushedPage()
                    } label: {
                        ProjectRow(project: project, count: store.index.open.filter { $0.projectId == project.id }.count, showTeam: false)
                    }
                }

                Button {
                    newProject = true
                } label: {
                    Label("New team project", systemImage: "folder.badge.plus")
                }
                .accessibilityIdentifier("newTeamProject")
            } header: {
                Text("Projects")
            }

            Section {
                NavigationLink {
                    PutzplanView(store: store, team: team)
                        .matPushedPage()
                } label: {
                    Label("Cleaning plan", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("putzplan")
            } footer: {
                Text("Repeating tasks that go round the members in turn, week by week.")
            }

            Section {
                if let me = members.first(where: \.isMe), !me.isOnlyOwner(in: members) {
                    Button("Leave the team", role: .destructive) { confirmLeave = true }
                }

                if team.isOwner {
                    Button("Delete team", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("deleteTeam")
                }
            } footer: {
                if team.isOwner {
                    Text("Deleting the team keeps its projects: they become your own.")
                }
            }
        }
        .matReadableWidth()
        .disabled(busy)
        .navigationTitle(team.name)
        .pageBar()
        .toolbar {
            if team.isOwner {
                ToolbarItem(placement: .page(wide: wide)) {
                    Button("Edit") { editing = true }
                        .accessibilityIdentifier("editTeam")
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert(String(localized: "Add member"), isPresented: $adding) {
            TextField("E-mail address", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("memberEmail")
            Button("Add") {
                let address = email.trimmingCharacters(in: .whitespaces)
                run { try await $0.addTeamMember(team.id, email: address) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The person needs an account on this server with exactly this e-mail address.")
        }
        .alert(String(localized: "Remove “\(removing?.name ?? "")” from the team?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let member = removing {
                    run {
                        try await $0.removeTeamMember(team.id, member: member.id)
                        return try await $0.teamMembers(team.id)
                    }
                }
                removing = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tasks assigned to them lose the assignee.")
        }
        .alert(String(localized: "Leave “\(team.name)”?"), isPresented: $confirmLeave) {
            Button("Leave the team", role: .destructive) {
                guard let me = members.first(where: \.isMe) else { return }
                end { try await $0.removeTeamMember(team.id, member: me.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You no longer see its projects.")
        }
        .alert(String(localized: "Delete “\(team.name)”?"), isPresented: $confirmDelete) {
            Button("Delete team", role: .destructive) {
                end { try await $0.deleteTeam(team.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its projects become your own projects; the other members no longer see them.")
        }
        .sheet(isPresented: $editing) {
            TeamEditor(store: store, team: team) { changed in
                if let changed { team = changed }
                Task { await store.sync() }
            }
        }
        .sheet(isPresented: $newProject) {
            ProjectEditor(store: store, project: nil, team: (team.id, team.name))
        }
    }

    private func load() async {
        problem = nil
        refused = nil
        do {
            let api = try store.teamsAPI()
            members = try await api.teamMembers(team.id)
            loaded = true
            if let fresh = try await api.teams().first(where: { $0.id == team.id }) {
                team = fresh
            }
        } catch {
            problem = ErrorText.of(error)
        }
    }

    /// A change of the members: the list as MatDo answers it, then the list of tasks (assignees may have gone).
    private func run(_ work: @escaping (MatDoAPI) async throws -> [MatDoTeamMember]) {
        busy = true
        refused = nil
        Task {
            do {
                let api = try store.teamsAPI()
                members = try await work(api)
                loaded = true
                problem = nil
                if let fresh = try? await api.teams().first(where: { $0.id == team.id }) {
                    team = fresh
                }

                await store.sync()
            } catch {
                refused = ErrorText.of(error)
            }

            busy = false
        }
    }

    /// Leaving and deleting: the page goes once MatDo has done it.
    private func end(_ work: @escaping (MatDoAPI) async throws -> Void) {
        busy = true
        refused = nil
        Task {
            do {
                try await work(store.teamsAPI())
                await store.sync()
                dismiss()
            } catch {
                refused = ErrorText.of(error)
            }

            busy = false
        }
    }
}

struct MemberRow: View {
    let member: MatDoTeamMember

    var body: some View {
        HStack(spacing: 12) {
            Text(initials)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(MatTheme.doRed))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(member.name)
                    if member.isMe {
                        Text("(you)")
                            .foregroundStyle(.secondary)
                    }
                }

                Text(member.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
            Text(member.isOwner ? String(localized: "Owner") : String(localized: "Member"))
                .font(.caption)
                .foregroundStyle(member.isOwner ? MatTheme.doRedText : .secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("member")
    }

    private var initials: String {
        let parts = member.name.split(separator: " ").prefix(2).compactMap(\.first)
        return parts.isEmpty ? "?" : String(parts).uppercased()
    }
}

/// A new team or the one changed: name, description, colour (MatDo's palette).
struct TeamEditor: View {
    let store: ListStore
    let team: MatDoTeam?
    var saved: (MatDoTeam?) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var color = "#d03d33"
    @State private var problem: String?
    @State private var busy = false
    /// The team as it was when the editor opened: what differs from it was changed here.
    @State private var original: MatDoTeam?

    var body: some View {
        let nameExcess = Limits.excess(name, Limits.name, changedFrom: original?.name)
        let descriptionExcess = Limits.excess(description, Limits.teamDescription, changedFrom: original?.description)
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("teamName")
                    TooLongHint(excess: nameExcess)
                    TextField("Description", text: $description, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("teamDescription")
                    TooLongHint(excess: descriptionExcess)
                }

                Section("Colour") {
                    ColorChoice(color: $color)
                }

                if let problem {
                    Section {
                        Text(problem)
                            .foregroundStyle(MatTheme.errorText)
                    }
                }
            }
            .matReadableWidth()
            .disabled(busy)
            .navigationTitle(team == nil ? String(localized: "New team") : String(localized: "Edit team"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || nameExcess > 0 || descriptionExcess > 0 || busy)
                        .accessibilityIdentifier("saveTeam")
                }
            }
            .onAppear {
                if let team, original == nil {
                    original = team
                    name = team.name
                    description = team.description ?? ""
                    color = team.color
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }

    private func save() {
        let trimmed = name.withoutNulls.trimmingCharacters(in: .whitespaces)
        let text = description.withoutNulls.trimmingCharacters(in: .whitespacesAndNewlines)
        let changes = original?.changes(name: trimmed, description: text, color: color)
        if changes?.isEmpty == true {
            dismiss()
            return
        }

        busy = true
        problem = nil
        Task {
            do {
                let api = try store.teamsAPI()
                let result: MatDoTeam?
                if let original, let changes {
                    result = try await api.updateTeam(original.id, changes)
                } else {
                    result = try await api.createTeam(name: trimmed, description: text.isEmpty ? nil : text, color: color)
                }

                saved(result)
                dismiss()
            } catch {
                problem = ErrorText.of(error)
            }

            busy = false
        }
    }
}

/// The cleaning plan of a team ("Putzplan", as `/Teams/Putzplan`): a week, person by person, of the repeating tasks that go round – whose turn it is,
/// the check-off of the one due now, what was done already (and by whom); the weeks ahead are a preview of the rotation.
struct PutzplanView: View {
    @Environment(\.today) private var today
    let store: ListStore
    let team: MatDoTeam
    /// The Monday chosen with the arrows; nil = this week.
    @State private var chosen: LocalDate?
    @State private var answer: (week: LocalDate, plan: TeamPlan)?
    @State private var problem: String?

    private var week: LocalDate { chosen ?? today.monday }
    /// The plan of the week shown; what MatDo said about another one is not shown under it.
    private var plan: TeamPlan? { answer?.week == week ? answer?.plan : nil }

    var body: some View {
        let plan = plan
        List {
            Section {
                HStack {
                    Button {
                        show(week.adding(days: -7))
                    } label: {
                        Image(systemName: "chevron.left")
                            .hitArea(height: 40)
                    }
                    .accessibilityLabel(String(localized: "Previous week"))
                    Spacer()
                    VStack(spacing: 2) {
                        Text(DayText.format(week, "d MMM") + " – " + DayText.withYear(week.adding(days: 6)))
                            .font(.headline)
                        if week != today.monday {
                            Button {
                                show(nil)
                            } label: {
                                Text("This week")
                                    .hitArea(height: 16)
                            }
                            .font(.caption)
                        } else {
                            Text("This week")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        show(week.adding(days: 7))
                    } label: {
                        Image(systemName: "chevron.right")
                            .hitArea(height: 40)
                    }
                    .accessibilityLabel(String(localized: "Next week"))
                }
                .buttonStyle(.borderless)
            }

            if let problem, plan != nil {
                TeamProblemSection(problem: problem, retry: load)
            }

            if let plan, plan.anyPlan {
                ForEach(plan.members) { member in
                    let entries = plan.entries(of: member)
                    Section {
                        if entries.isEmpty {
                            Text("Nothing this week")
                                .foregroundStyle(.secondary)
                        }

                        ForEach(entries) { entry in
                            PlanRow(store: store, entry: entry) { reloadAfterCheck() }
                        }
                    } header: {
                        Text(member.isMe ? String(localized: "\(member.name) (you)") : member.name)
                    }
                }

                if !plan.unassigned.isEmpty {
                    Section("No one yet") {
                        ForEach(plan.unassigned) { entry in
                            PlanRow(store: store, entry: entry) { reloadAfterCheck() }
                        }
                    }
                }
            }
        }
        .matReadableWidth()
        .overlay {
            if let plan {
                if !plan.anyPlan {
                    ContentUnavailableView {
                        Label("No cleaning plan yet", systemImage: "arrow.triangle.2.circlepath")
                    } description: {
                        Text("Open a repeating task of a team project and choose under “Takes turns” who takes part.")
                    }
                }
            } else if let problem {
                NotLoadedView(problem: problem, retry: load)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "Cleaning plan"))
        .navigationBarTitleDisplayMode(.inline)
        .solidBar()
        .task(id: week) { await load() }
        .refreshable { await load() }
    }


    /// The week is loaded by the `task` of the page, which drops the one before that is still under way.
    private func show(_ monday: LocalDate?) {
        chosen = monday
        problem = nil
    }

    private func reloadAfterCheck() {
        Task {
            await store.sync()
            await load()
        }
    }

    private func load() async {
        let asked = week
        problem = nil
        do {
            let plan = try await store.teamsAPI().plan(team: team.id, from: asked)
            if asked == week { answer = (asked, plan) }
        } catch {
            if asked == week { problem = ErrorText.of(error) }
        }
    }
}

private struct PlanRow: View {
    @Environment(\.openTask) private var openTask
    let store: ListStore
    let entry: TeamPlan.Entry
    let checked: () -> Void
    @State private var check = TaskCheck()

    var body: some View {
        let turn = entry.turn(in: store)
        HStack(spacing: 12) {
            if turn == .done {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
            } else if turn == .open {
                Button {
                    check.complete(entry.taskId, shown: entry.date, in: store, then: checked)
                } label: {
                    CheckCircle(priority: store.task(entry.taskId)?.priority ?? 4, done: check.isRunning)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Complete"))
                .accessibilityIdentifier("planCheck")
            } else {
                Image(systemName: "circle.dashed")
                    .foregroundStyle(.tertiary)
                    .font(.title3)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.content)
                    .strikethrough(turn == .done)
                    .foregroundStyle(turn == .done ? .secondary : .primary)
                HStack(spacing: 6) {
                    Text(DayText.format(entry.date, "EEE d MMM"))
                    Text(entry.projectName)
                    if entry.done, let by = entry.doneBy {
                        Text(String(localized: "done by \(by)"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isThere { openTask(entry.taskId) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isThere ? .isButton : [])
        .accessibilityAction { if isThere { openTask(entry.taskId) } }
        .accessibilityActions {
            if turn == .open {
                Button("Complete") { check.complete(entry.taskId, shown: entry.date, in: store, then: checked) }
            }
        }
    }

    /// The task is in this list, too: the plan comes from MatDo itself.
    private var isThere: Bool { store.task(entry.taskId) != nil }
}

/// The people a repeating task of a team project goes round in turn (the rotation, "Putzplan"): the members chosen, in order – moved by dragging.
struct RotationPicker: View {
    let members: [(id: String, name: String)]
    @Binding var chosen: [String]
    @Environment(\.isTaskColumn) private var inColumn

    var body: some View {
        List {
            Group {
                Section {
                    ForEach(chosen, id: \.self) { id in
                        HStack {
                            Text("\((chosen.firstIndex(of: id) ?? 0) + 1).")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Text(members.first { $0.id == id }?.name ?? id)
                            Spacer()
                            Button {
                                chosen.removeAll { $0 == id }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                                    .hitArea(height: 22)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Remove"))
                        }
                    }
                    .onMove { from, to in chosen.move(fromOffsets: from, toOffset: to) }
                } header: {
                    Text("In turn")
                } footer: {
                    Text("Each check-off hands the task to the next person; after the last one it starts again.")
                }

                let others = members.filter { !chosen.contains($0.id) }
                if !others.isEmpty {
                    Section("Members") {
                        ForEach(others, id: \.id) { member in
                            Button {
                                chosen.append(member.id)
                            } label: {
                                Label(member.name, systemImage: "plus.circle")
                            }
                        }
                    }
                }
            }
            .listRowBackground(inColumn ? Color(.secondarySystemGroupedBackground) : nil)
        }
        .matReadableWidth()
        .matGroupedBackground()
        .environment(\.editMode, .constant(.active))
        .navigationTitle(String(localized: "Takes turns"))
        // also in the column of the iPad, where a ground would be white
        .pageBar()
    }
}
