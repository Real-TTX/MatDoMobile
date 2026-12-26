import MatKit
import SwiftUI

/// Settings (the gear): at the top the app – its logo, its name, the version –, the connections (the lists) and signing in, the keywords of the list shown, the reminders (at the time or before, the daily overview) and the number on the icon,
/// the name of this device, the language, about.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var adding: SignInTarget?
    @State private var reminders = Reminders.enabled
    @State private var badge = Reminders.badge
    @State private var deviceName = Connections.deviceName
    @State private var denied = false
    @State private var naming = false
    @State private var newName = ""
    @State private var minutesBefore = Reminders.minutesBefore
    @State private var digest = Reminders.digest
    @State private var digestTime = LocalDate.today().date(time: Reminders.digestTime)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // logo, name and version only: never a server or an account in the head, it is on every screenshot
                    MatAppHeader(logo: Image("Logo"), name: "MatDo", lines: [String(localized: "Version \(Self.version)")])
                }

                Section {
                    ForEach(model.connections) { connection in
                        NavigationLink {
                            if connection.isLocal {
                                LocalListView(connection: connection)
                            } else {
                                ConnectionView(connection: connection)
                            }
                        } label: {
                            ConnectionRow(connection: connection, store: model.stores[connection.id], shown: connection.id == model.currentID && model.connections.count > 1)
                        }
                        .accessibilityIdentifier("connection")
                    }

                    Button {
                        newName = model.suggestedLocalName
                        naming = true
                    } label: {
                        Label("Add a list on this iPhone", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addLocal")
                    Button {
                        adding = .cloud(listID: nil)
                    } label: {
                        Label("Connect MatCloud", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addCloud")
                    Button {
                        adding = .matdo(listID: nil)
                    } label: {
                        Label("Connect server", systemImage: "plus")
                    }
                    .accessibilityIdentifier("addMatDo")
                } header: {
                    Text("Connections")
                } footer: {
                    Text("A list on this iPhone needs no account. Synced with MatCloud, it is the same as in MatDo on your computers (one list per account). A list on a server has its teams.")
                }

                if let store = model.current {
                    Section {
                        NavigationLink {
                            KeywordsView(store: store)
                        } label: {
                            Label("Keywords", systemImage: "textformat")
                        }
                        .accessibilityIdentifier("keywords")
                    } footer: {
                        Text("Words the quick add reads, as “Project GARDEN” – those of the list shown.")
                    }
                }

                Section {
                    Toggle("Reminders at the time of a task", isOn: $reminders)
                        .onChange(of: reminders) { _, on in
                            Reminders.enabled = on
                            planAgain()
                        }
                    if reminders {
                        Picker("Remind", selection: $minutesBefore) {
                            ForEach(Reminders.leadChoices, id: \.self) { minutes in
                                Text(minutes == 0 ? String(localized: "At the time") : minutes == 60 ? String(localized: "An hour before")
                                     : String(localized: "\(minutes) minutes before")).tag(minutes)
                            }
                        }
                        .accessibilityIdentifier("reminderLead")
                        .onChange(of: minutesBefore) { _, value in
                            Reminders.minutesBefore = value
                            planAgain()
                        }
                    }

                    Toggle("Daily overview", isOn: $digest)
                        .accessibilityIdentifier("digest")
                        .onChange(of: digest) { _, on in
                            Reminders.digest = on
                            planAgain()
                        }
                    if digest {
                        DatePicker("Time of the overview", selection: $digestTime, displayedComponents: .hourAndMinute)
                            .onChange(of: digestTime) { _, value in
                                Reminders.digestTime = LocalTime.now(value)
                                planAgain()
                            }
                    }

                    Toggle("Number on the app icon", isOn: $badge)
                        .onChange(of: badge) { _, on in
                            Reminders.badge = on
                            planAgain()
                        }
                    if denied {
                        Button("Allow notifications in the settings of iOS") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                openURL(url)
                            }
                        }
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("A task with a time reminds you then, with “Mark done” and “Tomorrow”; the overview says every day what is due. The number counts what is due today and overdue.")
                }

                Section {
                    TextField("Name of this device", text: $deviceName)
                        .onChange(of: deviceName) { _, value in Connections.setDeviceName(value) }
                } header: {
                    Text("This device")
                } footer: {
                    Text("Your other devices show it with what you changed here.")
                }

                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        LabeledContent("Language", value: Self.language)
                            .foregroundStyle(Color.primary)
                    }
                    NavigationLink("About") { AboutView() }
                        .accessibilityIdentifier("about")
                } footer: {
                    Text("MatDo speaks German and English. The language is changed in the settings of iOS.")
                }
            }
            .matReadableWidth()
            .navigationTitle(String(localized: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .solidBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("closeSettings")
                }
            }
            .sheet(item: $adding) { target in
                SignInView(target: target, server: nil) { adding = nil }
            }
            .alert(String(localized: "New list on this iPhone"), isPresented: $naming) {
                TextField("Name", text: $newName)
                    .accessibilityIdentifier("localName")
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    model.startLocal(name: name.isEmpty ? model.suggestedLocalName : name)
                    dismiss()
                }
                .accessibilityIdentifier("addLocalConfirm")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its tasks stay on this iPhone; no account needed.")
            }
            // also on the way back from the settings of iOS
            .task(id: phase) {
                if phase == .active { await checkPermission() }
            }
        }
    }

    /// After a switch of the notifications. iOS asks first, if it has not yet: what is planned before the answer it does not take.
    private func planAgain() {
        Task {
            if reminders || digest || badge { await Reminders.requestPermission() }
            await checkPermission()
            await Reminders.shared.plan()
        }
    }

    private func checkPermission() async {
        let isDenied = await Reminders.isDenied()
        denied = isDenied && (reminders || digest || badge)
    }

    static var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = Locale(identifier: code)
        return locale.localizedString(forLanguageCode: code)?.capitalized(with: locale) ?? code
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

struct ConnectionRow: View {
    let connection: Connection
    let store: ListStore?
    var shown = false

    /// What waits for the person in that list, also in one that is not shown.
    private var problem: (text: String, color: Color)? {
        if store?.saveProblem != nil { return (String(localized: "Not saved"), MatTheme.errorText) }
        if store?.state == .signedOut { return (String(localized: "Signed out"), MatTheme.warningText) }
        return nil
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: connection.symbol)
                .foregroundStyle(MatTheme.doRedText)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.name)
                Text(verbatim: connection.isLocal ? connection.detail : String(localized: "Server") + " · " + connection.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let problem {
                    Text(verbatim: problem.text)
                        .font(.caption)
                        .foregroundStyle(problem.color)
                }
            }
            Spacer()
            if shown {
                Text("Shown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The list of a server: its name, the account, where the sync stands, connecting again, disconnecting.
struct ConnectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connection: Connection
    @State private var name = ""
    @State private var signingIn = false
    @State private var confirmDisconnect = false

    var body: some View {
        let store = model.stores[connection.id]
        Form {
            if let store { ConnectionStatus(store: store) }

            Section {
                TextField("Name", text: $name)
                    .onSubmit { save() }
                LabeledContent("Address") { Text(address: connection.detail) }
                if let account = store?.me?.name ?? connection.accountName, !account.isEmpty {
                    LabeledContent("Account", value: account)
                }
            }

            if let store {
                Section {
                    LabeledContent("Last sync", value: store.lastSync.map { DayText.moment($0) } ?? String(localized: "Never"))
                    LabeledContent("Changes waiting", value: "\(store.pending)")
                    LabeledContent("Tasks", value: "\(store.index.open.count)")
                    Button("Sync now") {
                        Task { await store.sync() }
                    }
                    .disabled(store.isSyncing)
                } header: {
                    Text("Sync")
                }
            }

            Section {
                Button("Connect again") { signingIn = true }
                if model.currentID != connection.id {
                    Button("Show this list") {
                        model.show(connection.id)
                    }
                }
            }

            Section {
                Button("Disconnect …", role: .destructive) {
                    confirmDisconnect = true
                }
                .accessibilityIdentifier("disconnect")
            }
        }
        .matReadableWidth()
        .navigationTitle(connection.name)
        .solidBar()
        .environment(\.signInAgain, SignInAgainAction { signingIn = true })
        .onAppear { name = connection.name }
        .onDisappear { save() }
        .sheet(isPresented: $signingIn) {
            SignInView(target: .matdo(listID: connection.id), server: connection.signInServer) { signingIn = false }
        }
        .alert(String(localized: "Disconnect “\(connection.name)”?"), isPresented: $confirmDisconnect) {
            Button("Disconnect", role: .destructive) {
                model.remove(connection)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: PartingText.server(waiting: store?.pending ?? 0))
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed != connection.name, model.connections.contains(where: { $0.id == connection.id }) {
            model.rename(connection, to: trimmed)
        }
    }
}

/// What the list of a page of the settings has to say: its changes could not be written, or the sync does not go on.
private struct ConnectionStatus: View {
    let store: ListStore

    var body: some View {
        SaveProblemSection(store: store)

        if SyncBanner.isShown(store) {
            Section {
                SyncBanner(store: store)
                    .bannerRow()
            }
        }
    }
}

/// What the question before a list goes from this iPhone says: what stays, and what would be lost.
enum PartingText {
    static func server(waiting: Int) -> String {
        [waiting > 0 ? String(localized: "\(waiting) changes have not reached the server and would be lost.")
                     : String(localized: "The list stays on the server; this iPhone forgets it."),
         // MatDo has no call to sign out
         String(localized: "On the server you sign it out under Settings › Connected apps.")].joined(separator: " ")
    }

    /// - Parameter hasFiles: attachments of before the sync, which are only on this iPhone.
    static func cloud(waiting: Int, hasFiles: Bool = false) -> String {
        [waiting > 0 ? String(localized: "\(waiting) changes have not reached MatCloud and would be lost.") : nil, String(localized: "In MatCloud the list stays."),
         hasFiles ? String(localized: "The attachments would be lost.") : nil]
            .compactMap { $0 }.joined(separator: " ")
    }
}

/// A list on this iPhone: its name, what it holds, the sync with MatCloud (switched on by a sign-in in the browser, off keeps the list here), deleting it.
struct LocalListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connection: Connection
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var confirmUnlink = false
    @State private var signingIn: SignInTarget?
    @State private var unlinking = false

    var body: some View {
        // the connection as it is now (the sync may have been switched since the page opened)
        let current = model.connections.first { $0.id == connection.id } ?? connection
        let store = model.stores[connection.id]
        let open = store?.index.open.count ?? 0
        Form {
            if let store { ConnectionStatus(store: store) }

            Section {
                TextField("Name", text: $name)
                    .onSubmit { save() }
                    .accessibilityIdentifier("listName")
                LabeledContent("Tasks", value: "\(open)")
                LabeledContent("Projects", value: "\(max((store?.index.projects.count ?? 1) - 1, 0))")
                if model.currentID != connection.id {
                    Button("Show this list") {
                        model.show(connection.id)
                    }
                }
            } footer: {
                Text("The list is kept on this iPhone (and in its backup). With the sync switched on, it is in MatCloud too.")
            }

            Section {
                Toggle(isOn: Binding(get: { current.syncsWithCloud || signingIn != nil }, set: { on in
                    if on {
                        signingIn = .cloud(listID: connection.id)
                    } else {
                        confirmUnlink = true
                    }
                })) {
                    Label("Sync with MatCloud", systemImage: "cloud")
                }
                // the list is switched off at once, the answer of the cloud may take its time
                .disabled(unlinking && current.syncsWithCloud)
                .accessibilityIdentifier("cloudSync")

                if current.syncsWithCloud, let store {
                    if let account = current.accountName, !account.isEmpty {
                        LabeledContent("Account", value: account)
                    }

                    if !current.usesMatCloud {
                        LabeledContent("Address") { Text(address: current.serverURL.map(MatServer.display) ?? current.server) }
                    }

                    LabeledContent("Last sync", value: store.lastSync.map { DayText.moment($0) } ?? String(localized: "Never"))
                    LabeledContent("Changes waiting", value: "\(store.pending)")
                    Button("Sync now") {
                        Task { await store.sync() }
                    }
                    .disabled(store.isSyncing)
                }
            } header: {
                Text("MatCloud")
            } footer: {
                Text(current.syncsWithCloud
                     ? String(localized: "The same list as in MatDo on your computers. When you disconnect, it stays on this iPhone as it is.")
                     : String(localized: "Sign in to MatCloud in the browser: the tasks of this list and those of your account are merged. Each account has one list."))
            }

            Section {
                Button("Delete list", role: .destructive) {
                    confirmDelete = true
                }
                .accessibilityIdentifier("deleteList")
            } footer: {
                Text(current.syncsWithCloud ? String(localized: "Deletes the list from this iPhone; in MatCloud it stays.")
                                            : String(localized: "Deletes the list and its tasks from this iPhone. This cannot be undone."))
            }
        }
        .matReadableWidth()
        .navigationTitle(current.name)
        .solidBar()
        .environment(\.signInAgain, SignInAgainAction { signingIn = .cloud(listID: connection.id) })
        .onAppear { name = connection.name }
        .onDisappear { save() }
        .sheet(item: $signingIn) { target in
            SignInView(target: target, server: current.signInServer) { signingIn = nil }
        }
        .alert(String(localized: "Delete “\(current.name)” and its tasks?"), isPresented: $confirmDelete) {
            Button("Delete list", role: .destructive) {
                model.remove(current)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if current.syncsWithCloud {
                Text(verbatim: PartingText.cloud(waiting: store?.pending ?? 0, hasFiles: store?.files.hasFiles ?? false))
            } else {
                Text("\(open) tasks") + Text(verbatim: " · ") + Text("This cannot be undone.")
            }
        }
        .alert(String(localized: "Disconnect MatCloud?"), isPresented: $confirmUnlink) {
            Button("Disconnect", role: .destructive) {
                unlinking = true
                Task {
                    await model.unlinkCloud(current)
                    unlinking = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The list stays on this iPhone as it is, and in MatCloud too. This iPhone is signed out of MatCloud.")
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, let current = model.connections.first(where: { $0.id == connection.id }), trimmed != current.name {
            model.rename(current, to: trimmed)
        }
    }
}
