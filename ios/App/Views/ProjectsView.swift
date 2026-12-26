import MatKit
import SwiftUI

/// Projekte, as the menu of MatDo's web: the favourites, my projects (the inbox first), the projects of each team (a MatDo list), the teams, the labels,
/// the filters, Erledigt and the archive. A project or a label is changed by its context menu (edit, favourite, archive, delete).
struct ProjectsView: View {
    let store: ListStore
    @State private var newProject = false
    @State private var newLabel = false
    @State private var editingProject: DoProject?
    @State private var editingLabel: DoLabel?
    @State private var doomedLabel: DoLabel?
    @State private var showArchive = false

    var body: some View {
        let projects = store.index.projects
        let favorites = projects.filter { $0.isFavorite && !$0.isInbox }
        let favoriteLabels = store.index.labels.filter(\.isFavorite)
        let personal = ProjectTree.ordered(projects.filter { $0.teamId == nil })
        List {
            StatusSections(store: store)

            if !favorites.isEmpty || !favoriteLabels.isEmpty {
                Section {
                    ForEach(favorites) { project in projectLink(project) }
                    ForEach(favoriteLabels) { label in labelLink(label) }
                } header: {
                    Text("Favorites")
                }
            }

            Section {
                ForEach(personal) { project in projectLink(project) }
                Button {
                    newProject = true
                } label: {
                    Label("Add project", systemImage: "plus")
                }
                .accessibilityIdentifier("addProject")
            } header: {
                Text("My projects")
            }

            ForEach(store.teamsOfProjects, id: \.id) { team in
                let mine = ProjectTree.ordered(projects.filter { $0.teamId == team.id })
                if !mine.isEmpty {
                    Section {
                        ForEach(mine) { project in projectLink(project) }
                    } header: {
                        HStack {
                            Label(team.name, systemImage: "person.2")
                            Spacer()
                            if store.managesTeams {
                                NavigationLink {
                                    TeamView(store: store, team: MatDoTeam(id: team.id, name: team.name))
                                        .matPushedPage()
                                } label: {
                                    Image(systemName: "gearshape")
                                        .hitArea(height: 22)
                                }
                                .accessibilityLabel(String(localized: "Manage team \(team.name)"))
                            }
                        }
                    }
                }
            }

            if store.managesTeams {
                Section {
                    NavigationLink {
                        TeamsView(store: store)
                            .matPushedPage()
                    } label: {
                        Label("Teams", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("teams")
                } header: {
                    Text("Collaboration")
                }
            }

            Section {
                ForEach(store.index.labels) { label in labelLink(label) }
                Button {
                    newLabel = true
                } label: {
                    Label("Add label", systemImage: "plus")
                }
                .accessibilityIdentifier("addLabel")
            } header: {
                Text("Labels")
            }

            Section {
                ForEach(TaskFilter.presets(for: store)) { filter in
                    NavigationLink {
                        FilterResultView(store: store, filter: filter)
                            .matPushedPage()
                    } label: {
                        Label(filter.title, systemImage: filter.icon)
                    }
                }

                NavigationLink {
                    CompletedView(store: store)
                        .matPushedPage()
                } label: {
                    Label("Completed", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier("completed")
            } header: {
                Text("Filters")
            }

            if !store.index.archived.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showArchive) {
                        ForEach(store.index.archived) { project in projectLink(project) }
                    } label: {
                        Label(String(localized: "Archive (\(store.index.archived.count))"), systemImage: "archivebox")
                    }
                    .accessibilityIdentifier("archive")
                }
            }
        }
        .matReadableWidth()
        .navigationTitle(String(localized: "Projects"))
        .pageBar()
        .refreshable { await store.sync() }
        .sheet(isPresented: $newProject) {
            ProjectEditor(store: store, project: nil)
        }
        .sheet(isPresented: $newLabel) {
            LabelEditor(store: store, label: nil)
        }
        .sheet(item: $editingProject) { project in
            ProjectEditor(store: store, project: project)
        }
        .sheet(item: $editingLabel) { label in
            LabelEditor(store: store, label: label)
        }
        .alert(String(localized: "Delete the label “\(doomedLabel?.name ?? "")”?"),
               isPresented: Binding(get: { doomedLabel != nil }, set: { if !$0 { doomedLabel = nil } }), presenting: doomedLabel) { label in
            Button("Delete label", role: .destructive) { store.deleteLabel(label.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It is removed from all tasks.")
        }
    }

    private func projectLink(_ project: DoProject) -> some View {
        NavigationLink {
            ProjectTasksView(store: store, projectID: project.id)
                .matPushedPage()
        } label: {
            ProjectRow(project: project, count: count(project.id), showTeam: false, depth: ProjectTree.depth(of: project, in: store.data.projects))
        }
        .accessibilityIdentifier("project")
        .contextMenu {
            let offers = project.offers
            if offers.contains(.edit) {
                Button {
                    editingProject = project
                } label: {
                    Label("Edit project", systemImage: "pencil")
                }
            }

            if offers.contains(.favorite) {
                Button {
                    store.updateProject(project.id, ["isFavorite": .bool(!project.isFavorite)])
                } label: {
                    Label(project.isFavorite ? String(localized: "Remove from favorites") : String(localized: "Add to favorites"),
                          systemImage: project.isFavorite ? "star.slash" : "star")
                }
            }

            if offers.contains(.archive) {
                Button {
                    store.updateProject(project.id, ["isArchived": .bool(!project.isArchived)])
                } label: {
                    Label(project.isArchived ? String(localized: "Restore from the archive") : String(localized: "Archive"),
                          systemImage: project.isArchived ? "tray.and.arrow.up" : "archivebox")
                }
            }
        }
    }

    private func labelLink(_ label: DoLabel) -> some View {
        NavigationLink {
            LabelTasksView(store: store, labelID: label.id)
                .matPushedPage()
        } label: {
            HStack {
                Image(systemName: "tag.fill")
                    .foregroundStyle(Color(hexText: label.color))
                Text(label.name)
                if label.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
                Spacer()
                let open = store.index.open.filter { $0.labels.contains(label.id) }.count
                if open > 0 {
                    Text("\(open)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("label")
        .contextMenu {
            Button {
                editingLabel = label
            } label: {
                Label("Edit label", systemImage: "pencil")
            }

            Button {
                store.updateLabel(label.id, ["isFavorite": .bool(!label.isFavorite)])
            } label: {
                Label(label.isFavorite ? String(localized: "Remove from favorites") : String(localized: "Add to favorites"),
                      systemImage: label.isFavorite ? "star.slash" : "star")
            }

            Button(role: .destructive) {
                doomedLabel = label
            } label: {
                Label("Delete label", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    private func count(_ projectID: String) -> Int {
        store.index.open.filter { $0.projectId == projectID }.count
    }
}

/// Sub-projects (a project with a parent, MatDo's `parentId`): under their parent, indented.
enum ProjectTree {
    static func ordered(_ projects: [DoProject]) -> [DoProject] {
        let ids = Set(projects.map(\.id))
        var out: [DoProject] = []
        func walk(_ parent: String?, _ depth: Int) {
            for project in projects where (parent == nil ? project.parentId.map { !ids.contains($0) } ?? true : project.parentId == parent) {
                guard !out.contains(where: { $0.id == project.id }), depth < 8 else { continue }
                out.append(project)
                walk(project.id, depth + 1)
            }
        }

        walk(nil, 0)
        return out + projects.filter { p in !out.contains { $0.id == p.id } }
    }

    static func depth(of project: DoProject, in all: [String: DoProject]) -> Int {
        var depth = 0
        var current = project.parentId
        var seen: Set<String> = [project.id]
        while let id = current, seen.insert(id).inserted, let parent = all[id], depth < 8 {
            depth += 1
            current = parent.parentId
        }

        return depth
    }

    /// The projects that may be the parent of this one: not itself, nothing below it, not the inbox, the same team.
    static func parents(for project: DoProject?, teamID: String?, in all: [String: DoProject]) -> [DoProject] {
        all.values.filter { candidate in
            guard !candidate.isInbox, !candidate.isArchived, candidate.teamId == teamID, candidate.id != project?.id else { return false }
            guard let project else { return true }
            var current = candidate.parentId
            var seen: Set<String> = []
            while let id = current, seen.insert(id).inserted {
                if id == project.id { return false }
                current = all[id]?.parentId
            }

            return true
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct ProjectRow: View {
    let project: DoProject
    let count: Int
    var showTeam = true
    var depth = 0

    var body: some View {
        HStack(spacing: 12) {
            if depth > 0 {
                Color.clear.frame(width: CGFloat(depth) * 18, height: 1)
            }

            Image(systemName: project.isInbox ? "tray.fill" : project.teamId != nil ? "person.2.fill" : "circle.fill")
                .font(project.isInbox || project.teamId != nil ? .body : .caption)
                .modifier(RowColor(project.isInbox ? MatTheme.doRedText : Color(hexText: project.color)))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(project.isInbox ? String(localized: "Inbox") : project.name)
                if showTeam, let team = project.teamName {
                    Text(team)
                        .font(.caption)
                        .modifier(RowColor(.secondary))
                }
            }

            if project.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .modifier(RowColor(.yellow))
            }

            Spacer()
            if count > 0 {
                Text("\(count)")
                    .modifier(RowColor(.secondary))
            }
        }
    }
}

/// What stands in a row in a colour of its own, or paler than its name. On the red of the row chosen (the sidebar of the iPad) none of it can be read: there it is
/// white. A modifier, for the row itself does not know that it is chosen – only what lies inside it.
struct RowColor: ViewModifier {
    @Environment(\.backgroundProminence) private var ground
    private let style: AnyShapeStyle

    init(_ style: some ShapeStyle) { self.style = AnyShapeStyle(style) }

    func body(content: Content) -> some View { content.foregroundStyle(ground == .increased ? AnyShapeStyle(.white) : style) }
}

/// A new project or the one edited (as MatDo's page of a project): name, colour of MatDo's palette, favourite, archived, and on a MatDo server the team
/// it belongs to (personal or one of the person's teams; changing it takes the assignees off its tasks, as MatDo does).
struct ProjectEditor: View {
    let store: ListStore
    let project: DoProject?
    /// A new project of this team (from the page of a team).
    var team: (id: String, name: String)?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = "#246fe0"
    @State private var favorite = false
    @State private var archived = false
    @State private var teamID: String?
    @State private var parentID: String?
    @State private var teams: [(id: String, name: String)] = []
    @State private var confirmTeam = false
    /// The project as it was when the editor opened: what differs from it was changed here.
    @State private var original: DoProject?

    /// The project as the list has it now: one made a moment ago gets MatDo's number while it is edited.
    private var current: DoProject? { project.map { store.project($0.id) ?? $0 } }

    /// MatDo keeps a name once (among one's own projects, within a team; the archive counts): the project that has it.
    private var namesake: DoProject? {
        store.isMatDo && !name.trimmingCharacters(in: .whitespaces).isEmpty ? store.data.namesake(of: current, named: name, team: teamID) : nil
    }

    private var excess: Int { Limits.excess(name, Limits.name, changedFrom: original?.name) }

    var body: some View {
        let namesake = namesake
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("projectName")
                    Toggle("Favorite", isOn: $favorite)
                    if project != nil {
                        Toggle("Archived", isOn: $archived)
                            .accessibilityIdentifier("projectArchived")
                    }

                    let parents = ProjectTree.parents(for: current, teamID: teamID, in: store.data.projects)
                    if !parents.isEmpty || parentID != nil {
                        Picker(selection: $parentID) {
                            Text("None").tag(String?.none)
                            ForEach(parents) { Text($0.name).tag(String?.some($0.id)) }
                        } label: {
                            Label("Inside project", systemImage: "folder")
                        }
                        .accessibilityIdentifier("projectParent")
                    }
                } footer: {
                    if excess > 0 {
                        TooLongHint(excess: excess)
                    } else if let namesake {
                        let name = name.trimmingCharacters(in: .whitespaces)
                        Text(namesake.isArchived ? String(localized: "There is a project called “\(name)” in the archive already.")
                                                 : String(localized: "There is a project called “\(name)” already."))
                            .foregroundStyle(MatTheme.errorText)
                    }
                }

                if store.isMatDo && (!teams.isEmpty || teamID != nil) {
                    Section {
                        Picker(selection: $teamID) {
                            Text("Personal – only me").tag(String?.none)
                            ForEach(teams, id: \.id) { team in
                                Text(String(localized: "Team \(team.name)")).tag(String?.some(team.id))
                            }
                        } label: {
                            Label("Shared with", systemImage: "person.2")
                        }
                        .accessibilityIdentifier("projectTeam")
                    } footer: {
                        Text("Every member of the team sees the project and changes its tasks and sections. Only the owners change the project itself.")
                    }
                }

                Section("Colour") {
                    ColorChoice(color: $color)
                }
            }
            .matReadableWidth()
            .navigationTitle(project == nil ? String(localized: "New project") : String(localized: "Edit project"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let current, original?.teamId != teamID, store.data.tasks.values.contains(where: { $0.projectId == current.id && $0.assigneeId != nil }) {
                            confirmTeam = true
                        } else {
                            save()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || namesake != nil || excess > 0)
                    .accessibilityIdentifier("saveProject")
                }
            }
            .alert(String(localized: "Move the project?"), isPresented: $confirmTeam) {
                Button("Move") { save() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its tasks lose their assignees and the people who take turns.")
            }
            .onAppear {
                if let project = current {
                    guard original == nil else { return }
                    original = project
                    name = project.name
                    color = project.color
                    favorite = project.isFavorite
                    archived = project.isArchived
                    teamID = project.teamId
                    parentID = project.parentId
                } else {
                    teamID = team?.id
                }

                teams = store.teamsOfProjects
                if let team, !teams.contains(where: { $0.id == team.id }) {
                    teams.append(team)
                }
            }
            .onChange(of: teamID) { _, team in
                // a parent is a project of the same team
                if let parent = parentID, store.project(parent)?.teamId != team {
                    parentID = nil
                }
            }
            .task {
                // every team of the person, also one without a project yet
                if store.managesTeams, let api = store.api, let all = try? await api.teams() {
                    teams = all.map { (id: $0.id, name: $0.name) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let chosen = teamID.flatMap { id in teams.first { $0.id == id } }
        if let original {
            store.updateProject(original.id, original.changes(name: trimmed, color: color, favorite: favorite, archived: archived, parentID: parentID,
                                                              team: teamID.map { (id: $0, name: chosen?.name) }))
        } else {
            let id = store.addProject(name: trimmed, color: color, favorite: favorite, team: store.isMatDo ? chosen : nil)
            if let parentID {
                store.updateProject(id, ["parentId": .string(parentID)])
            }
        }

        dismiss()
    }
}

/// A new label or the one edited: name (one word – spaces become "-", as MatDo), colour, favourite.
struct LabelEditor: View {
    let store: ListStore
    let label: DoLabel?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = "#808080"
    @State private var favorite = false
    /// The label as it was when the editor opened: what differs from it was changed here.
    @State private var original: DoLabel?

    var body: some View {
        let clean = DoLabel.cleanName(name)
        let excess = Limits.excess(clean, Limits.label, changedFrom: original?.name)
        let own = label.map { store.currentID($0.id) }
        let taken = store.data.labels.values.contains { $0.id != own && $0.name.caseInsensitiveCompare(clean) == .orderedSame }
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("labelName")
                    Toggle("Favorite", isOn: $favorite)
                } footer: {
                    if excess > 0 {
                        TooLongHint(excess: excess)
                    } else if taken {
                        Text("You have a label of this name already.")
                            .foregroundStyle(MatTheme.errorText)
                    } else if clean != name.trimmingCharacters(in: .whitespaces) && !clean.isEmpty {
                        Text("A label is one word: @\(clean)")
                    }
                }

                Section("Colour") {
                    ColorChoice(color: $color)
                }
            }
            .matReadableWidth()
            .navigationTitle(label == nil ? String(localized: "New label") : String(localized: "Edit label"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let original {
                            store.updateLabel(original.id, original.changes(name: clean, color: color, favorite: favorite))
                        } else {
                            let id = store.addLabel(name: clean, color: color)
                            if favorite {
                                store.updateLabel(id, ["isFavorite": true])
                            }
                        }
                        dismiss()
                    }
                    .disabled(clean.isEmpty || taken || excess > 0)
                    .accessibilityIdentifier("saveLabel")
                }
            }
            .onAppear {
                if let label = label.map({ store.label($0.id) ?? $0 }), original == nil {
                    original = label
                    name = label.name
                    color = label.color
                    favorite = label.isFavorite
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }
}

/// The colours of MatDo's palette as dots, each at least 44 points wide and high to tap: eight in a row, five where the screen is too narrow for that.
struct ColorChoice: View {
    @Binding var color: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            dots(inRow: 8)
            dots(inRow: 5)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6))
    }

    private func dots(inRow count: Int) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(stride(from: 0, to: Format.colors.count, by: count)), id: \.self) { start in
                GridRow {
                    ForEach(Format.colors[start ..< min(start + count, Format.colors.count)], id: \.self) { dot($0) }
                }
            }
        }
    }

    private func dot(_ value: String) -> some View {
        let isChosen = value.lowercased() == color.lowercased()
        return Button {
            color = value
        } label: {
            Circle()
                .fill(Color(hexText: value))
                .frame(width: 28, height: 28)
                .overlay {
                    if isChosen {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    }
                }
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.name(of: value))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// What MatDo's web calls the colour; one of another client as it is stored.
    static func name(of color: String) -> String {
        switch color.lowercased() {
        case "#d03d33": return String(localized: "Red")
        case "#eb8909": return String(localized: "Orange")
        case "#c9a400": return String(localized: "Yellow")
        case "#7ecc49": return String(localized: "Light green")
        case "#299438": return String(localized: "Green")
        case "#158fad": return String(localized: "Teal")
        case "#14aaf5": return String(localized: "Sky blue")
        case "#246fe0": return String(localized: "Blue")
        case "#884dff": return String(localized: "Violet")
        case "#af38eb": return String(localized: "Purple")
        case "#e05194": return String(localized: "Pink")
        case "#b8255f": return String(localized: "Berry")
        case "#ff8d85": return String(localized: "Salmon")
        case "#808080": return String(localized: "Grey")
        case "#ccac93": return String(localized: "Taupe")
        default: return color
        }
    }
}
