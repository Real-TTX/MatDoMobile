import MatKit
import SwiftUI

/// The tabs (Heute, Demnächst, Eingang, Projekte, Suche) of the list shown; the gear opens the settings, "+" the quick add with the defaults of the page,
/// a tap on a task its page. On a wide screen (an iPad) the sidebar of `DoSplitView` instead of the tabs, a task in a column at the right.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @WideLayout private var wide
    @State private var tab = "today"
    /// The page beside the sidebar on a wide screen (kept in step with `tab` when the window changes between narrow and wide).
    @State private var widePage: DoPage = .today
    /// The quick add that is open. Its box keeps its identity as long as the sheet is there: a new one would be a new, empty sheet.
    @State private var quick: DefaultsBox?
    /// What was typed in a quick add that a route closed.
    @State private var typed = QuickKeeper()
    /// The task whose page is open: a sheet on the phone, a column on a wide screen – one draft for both.
    @State private var open: TaskDraft?
    @State private var settings = false
    @State private var signingIn = false
    /// The pages pushed on the tab Projekte (a project or a label a shortcut opened).
    @State private var projectsPath = NavigationPath()

    var body: some View {
        if let store = model.current {
            // the numbers of MatDo's menu: due today and overdue, the open tasks of the inbox
            let dueCount = store.due(by: model.day).count
            let inboxCount = store.data.inbox.map { inbox in store.index.open.filter { $0.projectId == inbox.id }.count } ?? 0
            Group {
                if wide {
                    DoSplitView(store: store, page: $widePage, open: open) { show(nil, in: store) } openSettings: { settings = true }
                } else {
                    tabs(store, dueCount: dueCount, inboxCount: inboxCount)
                }
            }
            .background {
                DoKeyboardShortcuts {
                    if quick == nil { quick = DefaultsBox(store: store, defaults: pageDefaults) }
                } show: { target in
                    widePage = target
                    tab = target.tab
                }
            }
            .onChange(of: wide) { _, wide in
                if wide {
                    if widePage.tab != tab { widePage = DoPage(tab: tab) }
                } else {
                    tab = widePage.tab
                    switch widePage {
                    case .project(let id): projectsPath = NavigationPath([ProjectsPage.project(id)])
                    case .label(let id): projectsPath = NavigationPath([ProjectsPage.label(id)])
                    default: break
                    }
                }
            }
            .id(store.connection.id)
            .onChange(of: store.connection.id) { _, _ in
                projectsPath = NavigationPath()
                // the task open in the column is one of the other list
                if open?.store !== store { show(nil, in: store) }
            }
            .modifier(TaskActionsHost(store: store))
            .environment(\.openTask, OpenTaskAction { show($0, in: store) })
            .environment(\.quickAdd, QuickAddAction { quick = DefaultsBox(store: store, defaults: $0) })
            .environment(\.signInAgain, SignInAgainAction { signingIn = true })
            .sheet(item: $quick) { box in
                QuickAddView(store: box.store, defaults: box.defaults, keeper: typed)
            }
            // a task: a sheet on the phone; on a wide screen the column at the right of DoSplitView
            .sheet(item: Binding(get: { wide ? nil : open }, set: { if $0 == nil && !wide { show(nil, in: store) } })) { draft in
                TaskDetailView(draft: draft)
                    .modifier(UntoldAlert())
                    .environment(\.openTask, OpenTaskAction { show($0, in: store) })
                    .environment(\.quickAdd, QuickAddAction { defaults in
                        show(nil, in: store)
                        quick = DefaultsBox(store: store, defaults: defaults)
                    })
            }
            .sheet(isPresented: $settings) {
                SettingsView()
            }
            .sheet(isPresented: $signingIn) {
                SignInView(target: store.isCloud ? .cloud(listID: store.connection.id) : .matdo(listID: store.connection.id), server: store.connection.signInServer) {
                    signingIn = false
                }
            }
            // over the sheet of a task the sheet says it
            .modifier(UntoldAlert(isHere: wide || open == nil))
            .alert(String(localized: "The data of “\(store.connection.name)” could not be read"),
                   isPresented: Binding(get: { store.isPutAside }, set: { if !$0 { store.toldOfPutAside() } })) {
                Button("OK", role: .cancel) { store.toldOfPutAside() }
            } message: {
                Text(store.isUnsynced
                     ? String(localized: "MatDo put the file aside and starts with a new one. It is kept as long as you delete neither the app nor the list: contact support, perhaps the tasks can still be rescued.")
                     : String(localized: "MatDo put the file aside and loads the list again. Changes that had not been sent yet may be missing."))
            }
            .onChange(of: model.route) { _, route in
                follow(route)
            }
            .onAppear { follow(model.route) }
            .task {
                #if DEBUG
                // the screenshots: no question of the system over the list
                if ProcessInfo.processInfo.environment["MATDO_NO_ASK"] == "1" { return }
                #endif
                await Reminders.requestPermission()
                Reminders.shared.scheduleSoon()
            }
        }
    }

    /// What a new task gets on the page shown (⌘N, the "+" of a widget).
    private var pageDefaults: QuickDefaults {
        (wide ? widePage : DoPage(tab: tab)).quickDefaults(today: model.day)
    }

    /// Opens the page of a task, or closes it (nil). What was changed on the page before is saved (`TaskDraft.open`).
    private func show(_ id: String?, in store: ListStore) {
        open = TaskDraft.open(id, after: open, in: store)
    }

    /// The tabs of the phone (and of a narrow window on the iPad).
    private func tabs(_ store: ListStore, dueCount: Int, inboxCount: Int) -> some View {
            TabView(selection: $tab) {
                page { TodayView(store: store) }
                    .tabItem { Label("Today", systemImage: "star") }
                    .badge(dueCount)
                    .tag("today")
                page { UpcomingView(store: store) }
                    .tabItem { Label("Upcoming", systemImage: "calendar") }
                    .tag("upcoming")
                page { InboxView(store: store) }
                    .tabItem { Label("Inbox", systemImage: "tray") }
                    .badge(inboxCount)
                    .tag("inbox")
                page(path: $projectsPath) {
                    ProjectsView(store: store)
                        .navigationDestination(for: ProjectsPage.self) { page in
                            switch page {
                            case .project(let id): ProjectTasksView(store: store, projectID: id)
                            case .label(let id): LabelTasksView(store: store, labelID: id)
                            }
                        }
                }
                    .tabItem { Label("Projects", systemImage: "folder") }
                    .tag("projects")
                page { SearchView(store: store) }
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag("search")
            }
    }

    /// Where a widget, a reminder, a control or Siri sent the app: a tab, the quick add, a task. A sheet that is open is closed first – the pages close theirs
    /// (`closedByRoute`) –: iOS shows one at a time. What was typed in the quick add is there again in the next one (`QuickKeeper`).
    private func follow(_ route: AppModel.Route?) {
        guard let route, let store = model.current else { return }
        model.route = nil
        // the quick add is there already, perhaps with a text
        if route == .add && quick != nil { return }
        let covered = settings || signingIn || open != nil || quick != nil || Self.isCovered
        settings = false
        signingIn = false
        show(nil, in: store)
        quick = nil
        Task {
            if covered {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            switch route {
            case .tab(let name):
                tab = name
                widePage = DoPage(tab: name)
            case .add:
                quick = DefaultsBox(store: store, defaults: pageDefaults)
            case .task(let id):
                show(id, in: store)
            // one that is gone (an old widget, a link): the page Projekte
            case .project(let id):
                tab = "projects"
                projectsPath = NavigationPath(store.project(id) == nil ? [] : [ProjectsPage.project(id)])
                widePage = .project(id)
            case .label(let id):
                tab = "projects"
                projectsPath = NavigationPath(store.label(id) == nil ? [] : [ProjectsPage.label(id)])
                widePage = .label(id)
            }
        }
    }

    /// A sheet or a question is on the screen, whichever page shows it.
    private static var isCovered: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    /// A tab: its own navigation (the tab Projekte with a path a shortcut can set), with the switch of the lists, the gear and "+".
    @ViewBuilder
    private func page<Content: View>(path: Binding<NavigationPath>? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        if let path {
            NavigationStack(path: path) {
                bar(content())
            }
        } else {
            NavigationStack {
                bar(content())
            }
        }
    }

    private func bar<Content: View>(_ content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ListSwitcher()
                }
                // at the right end on every tab, whatever buttons a page has beside it
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        settings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(String(localized: "Settings"))
                    .accessibilityIdentifier("settings")
                }
            }
    }
}

/// A page of the tab Projekte that a link or a shortcut opens.
enum ProjectsPage: Hashable {
    case project(String)
    case label(String)
}

private struct DefaultsBox: Identifiable {
    let id = UUID()
    /// The list the sheet was opened in: a route may show another one before the sheet is gone.
    let store: ListStore
    let defaults: QuickDefaults
}

/// Signs a list in again, from the banner that says it is signed out: the list shown, or in the settings the one whose page it is. None in another sheet: a second
/// one of the main view could not open over it.
struct SignInAgainAction {
    var action: (() -> Void)?
}

private struct SignInAgainKey: EnvironmentKey {
    static let defaultValue = SignInAgainAction()
}

extension EnvironmentValues {
    var signInAgain: SignInAgainAction {
        get { self[SignInAgainKey.self] }
        set { self[SignInAgainKey.self] = newValue }
    }
}

/// The lists of the person (this iPhone, MatCloud, MatDo servers): only with two or more.
struct ListSwitcher: View {
    @Environment(AppModel.self) private var model
    /// At the top of the iPad's sidebar, where nothing but its own button stands beside it.
    var isInSidebar = false

    var body: some View {
        if model.connections.count > 1, let current = model.current {
            Menu {
                ForEach(model.connections) { connection in
                    Button {
                        model.show(connection.id)
                    } label: {
                        if connection.id == current.connection.id {
                            Label(connection.name, systemImage: "checkmark")
                        } else {
                            Text(connection.name)
                        }
                    }
                }
            } label: {
                // what is wider than the bar's room costs its other buttons: iOS put "Ansicht" and the gear away into a "…" beside "matdo.example.com".
                // On the phone the name alone, small and at most as wide as "Mein iPhone": beside three buttons the title of the scrolled page needs its room, too
                HStack(spacing: isInSidebar ? 4 : 3) {
                    if isInSidebar {
                        Image(systemName: current.connection.symbol)
                    }
                    AtMost(width: isInSidebar ? 130 : 72) {
                        Text(current.connection.name)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: isInSidebar ? 11 : 9, weight: .medium))
                }
                .font(isInSidebar ? .body : .footnote)
                .dynamicTypeSize(...DynamicTypeSize.large)
            }
            .accessibilityLabel(current.connection.name)
            .accessibilityIdentifier("listSwitcher")
        }
    }
}

/// As wide as what is in it wants to be, up to a width: `frame(maxWidth:)` would take all of that width for a short name, too.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: min(size.width, width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// The bar of a page or a sheet on a ground of its own. Since iOS 26 its buttons are glass that floats over the rows: scrolled, the switch of a deadline or
    /// the menu of a priority lay right under "Abbrechen" and "Speichern" (user 26.12.2026: "buttons … übereinander").
    func solidBar(_ ground: Color = Color(.systemGroupedBackground)) -> some View {
        toolbarBackground(ground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// The same for a page with a large title (`PageBar`).
    func pageBar() -> some View { modifier(PageBar()) }
}

/// On the phone a ground that is always there would cover the large title: iOS's own edge there, a hard one – what scrolls ends at the bar. On a wide screen the title
/// is in the bar, so the bar has its ground – but in the column of a task that stays white whatever colour it is given.
private struct PageBar: ViewModifier {
    @WideLayout private var wide
    @Environment(\.isTaskColumn) private var isTaskColumn

    // one view for both: another one would begin the page anew when the window changes
    func body(content: Content) -> some View {
        let hasGround = wide && !isTaskColumn
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(hasGround ? .automatic : .hard, for: .top)
                .toolbarBackground(hasGround ? Color(.systemGroupedBackground) : .clear, for: .navigationBar)
                .toolbarBackground(hasGround ? .visible : .automatic, for: .navigationBar)
        } else {
            content
        }
    }
}

/// The "+" at the bottom right of every list: the quick add with the defaults of the page.
struct AddButton: View {
    /// What a page that scrolls under it leaves free at its end: nothing stays below the button for good.
    static let room: CGFloat = 88
    @Environment(\.quickAdd) private var quickAdd
    let defaults: QuickDefaults

    var body: some View {
        Button {
            quickAdd(defaults)
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(MatTheme.doRed))
                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        }
        .padding(20)
        .accessibilityLabel(String(localized: "Add task"))
        .accessibilityIdentifier("add")
    }
}

/// The list could not be written on this iPhone: what was changed since is gone when the app ends. On the pages of all tabs until it works again.
struct SaveProblemBanner: View {
    let store: ListStore

    var body: some View {
        if let problem = store.saveProblem {
            MatBanner(problem.text, symbol: "exclamationmark.triangle.fill", kind: .problem, button: String(localized: "Try again")) {
                store.saveAgain()
            }
            .accessibilityIdentifier("saveProblem")
        }
    }
}

/// What a list says above its tasks – not saved, loading, offline, signed out – as its first sections.
struct StatusSections: View {
    let store: ListStore

    var body: some View {
        SaveProblemSection(store: store)

        if store.isLoading {
            Section { LoadingRow() }
        }

        if SyncBanner.isShown(store) {
            Section {
                SyncBanner(store: store)
                    .bannerRow()
            }
        }
    }
}

/// The banner of what could not be saved as a section of a list.
struct SaveProblemSection: View {
    let store: ListStore

    var body: some View {
        if store.saveProblem != nil {
            Section {
                SaveProblemBanner(store: store)
                    .bannerRow()
            }
        }
    }
}

private struct BannerRow: ViewModifier {
    @WideLayout private var wide

    func body(content: Content) -> some View {
        content
            // on a wide screen it is one line: that low, the round corners of a row would cut off the banner's own
            .listRowInsets(wide ? EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4) : EdgeInsets())
            .listRowBackground(Color.clear)
    }
}

extension View {
    /// A `MatBanner` as a row of a list: it has a ground of its own.
    func bannerRow() -> some View { modifier(BannerRow()) }
}

extension SaveProblem {
    var text: String {
        switch self {
        case .noSpace: return String(localized: "Not saved: there is no space left on this iPhone. Please free some.")
        case .other: return String(localized: "Not saved: the list could not be written on this iPhone. Please leave the app open.")
        }
    }
}

/// A list that is read for the first time.
struct LoadingRow: View {
    var body: some View {
        HStack {
            ProgressView()
            Text("Loading the list …")
                .foregroundStyle(.secondary)
        }
    }
}

/// What a server did not take of a change, and files that were not attached: told once, by the binding and not by the button – a second call would take the message
/// of another list along unread. `isHere`: nothing lies over this view.
struct UntoldAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    var isHere = true

    func body(content: Content) -> some View {
        let untold = model.untold
        content.alert(String(localized: "Not everything was saved"),
                      isPresented: Binding(get: { isHere && untold != nil }, set: { if !$0, isHere { untold?.store.toldOfMessage() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(untold?.text ?? "")
        }
    }
}

/// Where the sync stands: offline, signed out (with the way back in), a server without the API, an error. Nothing while all is well.
struct SyncBanner: View {
    @Environment(\.signInAgain) private var signInAgain
    let store: ListStore

    static func isShown(_ store: ListStore) -> Bool { store.state != .ok && store.state != .idle }

    var body: some View {
        if let text {
            MatBanner(text, symbol: icon, kind: kind, button: store.state == .signedOut && signInAgain.action != nil ? String(localized: "Connect again") : nil) {
                signInAgain.action?()
            }
            .accessibilityIdentifier("syncBanner")
        }
    }

    private var kind: MatBanner.Kind {
        switch store.state {
        case .signedOut, .needsUpdate: return .warning
        case .failed: return .problem
        default: return .note
        }
    }

    private var icon: String {
        switch store.state {
        case .offline: return "wifi.slash"
        case .signedOut: return "person.crop.circle.badge.exclamationmark"
        default: return "exclamationmark.triangle"
        }
    }

    private var text: String? {
        switch store.state {
        case .offline:
            if store.pending > 0 { return String(localized: "Offline – \(store.pending) changes waiting.") }
            return store.lastSync.map { String(localized: "Offline – as of \(DayText.moment($0))") } ?? String(localized: "Offline")
        case .signedOut:
            return String(localized: "Signed out.")
        case .needsUpdate:
            return store.isCloud ? String(localized: "This MatCloud does not know MatDo yet. It needs an update.")
                : String(localized: "This MatDo needs an update for the app.")
        case .failed(let message):
            return message
        case .idle, .ok:
            return nil
        }
    }
}
