import MatKit
import SwiftUI
import UniformTypeIdentifiers

// Drag and drop of tasks (as MatDo Desktop's "a task in the hand", as far as iOS lets a drag be shown: the preview of a drag cannot change while it moves, so
// the targets show themselves instead). Wide (an iPad) a row of a list, a card of the board and a task of the calendar are lifted as `TaskInHand`; the
// place it left stays faded; every target that would take it is lit while it is over it (the accent's soft fill and its outline: sidebar rows, the
// groups of a list, a column, a day), where the order counts a line shows where it lands; a target that would change nothing takes no drop. On a
// phone a row is not dragged – a long press is its menu, the swipes stay as they are (the board and the calendar drag there too).

/// The task being dragged and the target under it – one for the app (a drag lives in one window; a second window of the iPad reads the same).
@MainActor @Observable
final class TaskDrag {
    static let shared = TaskDrag()

    /// The task in the hand: set when it lifts, nil once it is dropped or the system let go of it (its item provider is released). SwiftUI may ask
    /// for the item more than once (and a list even for a row it passes); what a drop does reads the task from the drag itself (`task(in:)`).
    private(set) var id: String?
    /// The target under it (a key of `TaskDropDelegate`) …
    private(set) var target: String?
    /// … and the spot of it (a row, a card) – where the order counts, the line before it.
    private(set) var spot: String?
    private var session = 0
    /// The item of the drag (the first one asked for).
    private var item = 0
    /// The drag moves: SwiftUI asked for the item again (it does so when the finger starts to move – a long press that only opens the menu of a row
    /// asks once) or a target heard of it. Without this sign the lifted task would lie over the list until its item is released, which may be only at
    /// the next drag; a lift that does not move within `stillLimit` is the menu (`ListDropZone` lets the list take taps again).
    private var moving = false
    private static let stillLimit: UInt64 = 1_500_000_000

    /// A drag begins: the item of the system, which says when the drag is over. SwiftUI asks again while the drag starts – once more for the same
    /// task, in a list even for another row (an item released at once): only the first one counts.
    func lift(_ id: String) -> NSItemProvider {
        session += 1
        let session = session
        if self.id == nil {
            self.id = id
            item = session
            moving = false
            target = nil
            spot = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.stillLimit)
                if item == session && !moving {
                    dropped()
                }
            }
        } else if session != item {
            // asked again while the same drag starts: the finger moves
            moving = true
        }
        let provider = TaskItemProvider(id: id) {
            Task { @MainActor in TaskDrag.shared.end(session) }
        }
        provider.suggestedName = id
        return provider
    }

    /// The task a drop carries (the name of its item: readable before the item is loaded), else the one lifted here.
    func task(in info: DropInfo) -> String? {
        info.itemProviders(for: [.plainText]).lazy.compactMap(\.suggestedName).first ?? id
    }

    /// A target heard of the drag.
    func heard() {
        if id != nil {
            moving = true
        }
    }

    func enter(_ key: String, spot: String?) {
        target = key
        self.spot = spot
    }

    func exit(_ key: String, spot: String?) {
        // the next target may have been entered first
        if target == key && self.spot == spot {
            target = nil
            self.spot = nil
        }
    }

    func dropped() {
        item = 0
        id = nil
        target = nil
        spot = nil
    }

    /// Whether a target of this key is lit; with a spot: whether the drop goes to it (the line).
    func isTargeted(_ key: String, spot: String? = nil) -> Bool {
        target == key && (spot == nil || self.spot == spot)
    }

    /// The item of the drag was released: the drag is over.
    private func end(_ session: Int) {
        if session == item {
            dropped()
        }
    }
}

/// The id of the task as plain text; released by the system when the drag is over (dropped or let go) – the only sign of its end SwiftUI gives.
private final class TaskItemProvider: NSItemProvider {
    private let ended: () -> Void

    init(id: String, ended: @escaping () -> Void) {
        self.ended = ended
        super.init()
        registerObject(id as NSString, visibility: .all)
    }

    deinit {
        ended()
    }
}

/// The task in the hand: a straight card – the circle of its priority, the title, how many sub-tasks go along – in the surface's colour with the accent's
/// outline (as a card of the board).
struct TaskInHand: View {
    let task: DoTask
    let subTasks: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CheckCircle(priority: task.priority, done: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.content)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                if subTasks > 0 {
                    Text("with \(subTasks) sub-tasks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MatTheme.doRed, lineWidth: 1.5))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12))
    }
}

/// A task that can be lifted (a row on a wide screen, a card, a task of the calendar): `TaskInHand` follows the finger or the pointer, the place it left
/// stays faded.
struct TaskDragSource: ViewModifier {
    let store: ListStore
    let task: DoTask
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            let id = task.id
            content
                .opacity(TaskDrag.shared.id == id ? 0.35 : 1)
                .onDrag {
                    TaskDrag.shared.lift(id)
                } preview: {
                    TaskInHand(task: task, subTasks: store.index.children[id]?.count ?? 0)
                }
        } else {
            content
        }
    }
}

/// A place a task is dropped on: lit while a task it would take is over it (`TaskDrag.target`); a task it would not change is refused.
struct TaskDropDelegate: DropDelegate {
    let key: String
    var spot: String?
    let accepts: (String) -> Bool
    let perform: (String) -> Bool

    private func valid(_ info: DropInfo) -> Bool {
        TaskDrag.shared.heard()
        guard info.hasItemsConforming(to: [.plainText]), let id = TaskDrag.shared.task(in: info) else { return false }
        return accepts(id)
    }

    func validateDrop(info: DropInfo) -> Bool {
        valid(info)
    }

    func dropEntered(info: DropInfo) {
        if valid(info) {
            TaskDrag.shared.enter(key, spot: spot)
        }
    }

    func dropExited(info: DropInfo) {
        TaskDrag.shared.exit(key, spot: spot)
    }

    /// `.copy`, not `.move`: the system takes no move of a drag SwiftUI began (the drop never came) – the task moves all the same.
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: valid(info) ? .copy : .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        let drag = TaskDrag.shared
        guard let id = drag.task(in: info), accepts(id) else {
            drag.dropped()
            return false
        }

        drag.dropped()
        return perform(id)
    }
}

extension View {
    /// A drop target for tasks (`TaskDropDelegate`).
    func taskDrop(_ key: String, spot: String? = nil, accepts: @escaping (String) -> Bool, perform: @escaping (String) -> Bool) -> some View {
        onDrop(of: [.plainText], delegate: TaskDropDelegate(key: key, spot: spot, accepts: accepts, perform: perform))
    }
}

/// How a target looks while a task is over it: the accent's soft fill and its outline (a column of the board, a row of the sidebar), the line where it
/// lands.
enum DropLook {
    static let fill = MatTheme.doRed.opacity(0.12)

    static func highlight(cornerRadius: CGFloat = 10) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(MatTheme.doRed, lineWidth: 1.5))
    }

    /// The line before the spot where a task lands (the order counts).
    static var line: some View {
        Capsule()
            .fill(MatTheme.doRed)
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}

// MARK: - the sidebar

/// What a task dropped on the sidebar gets: another project (without its section and parent; its sub-tasks go along), a label more, today as its day
/// (its time and repetition stay, `Schedule.moved`). A drop that would change nothing (its own project, a label it has, a task due today on Heute) is
/// refused – and the row is not lit.
enum SidebarDrop {
    @MainActor
    static func accepts(_ task: DoTask, onto page: DoPage, in store: ListStore) -> Bool {
        guard store.canEdit(task.id), !task.isCompleted else { return false }
        switch page {
        case .project, .inbox:
            guard let target = project(of: page, in: store) else { return false }
            return task.projectId != target
        case .label(let label):
            return !task.labels.contains(label)
        case .today:
            return task.dueDate != store.today()
        default:
            return false
        }
    }

    @MainActor
    @discardableResult
    static func take(_ ids: [String], onto page: DoPage, in store: ListStore) -> Bool {
        var done = false
        for id in ids {
            guard let task = store.task(id), accepts(task, onto: page, in: store) else { continue }
            switch page {
            case .project, .inbox:
                guard let target = project(of: page, in: store) else { continue }
                store.update(id, ["projectId": .string(target), "sectionId": .null, "parentId": .null])
            case .label(let label):
                store.update(id, ["labels": .array((task.labels + [label]).map { .string($0) })])
            case .today:
                store.schedule(id, Schedule.moved(task, to: store.today()))
            default:
                continue
            }
            done = true
        }
        if done {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        return done
    }

    @MainActor
    private static func project(of page: DoPage, in store: ListStore) -> String? {
        switch page {
        case .project(let id): return id
        case .inbox: return store.data.inbox?.id
        default: return nil
        }
    }

    /// The key of a row of the sidebar as a drop target.
    static func key(_ page: DoPage) -> String {
        switch page {
        case .today: return "sidebar.today"
        case .inbox: return "sidebar.inbox"
        case .project(let id): return "sidebar.project." + id
        case .label(let id): return "sidebar.label." + id
        default: return "sidebar.other"
        }
    }
}

/// A row of the sidebar that takes a task: lit (`DropLook`) while one it would take is over it.
struct SidebarDropTarget: ViewModifier {
    let page: DoPage
    let store: ListStore

    func body(content: Content) -> some View {
        let key = SidebarDrop.key(page)
        content
            .listRowBackground(TaskDrag.shared.isTargeted(key) ? DropLook.highlight().padding(.horizontal, 8) : nil)
            .taskDrop(key) { id in
                store.task(id).map { SidebarDrop.accepts($0, onto: page, in: store) } ?? false
            } perform: { id in
                SidebarDrop.take([id], onto: page, in: store)
            }
    }
}

// MARK: - the groups of a list

/// A group of a list (and a column of the board) that takes a task dropped on it: a part of a project (its tasks without a section, or a section) or a
/// day (Heute, a day of Demnächst).
struct DropGroup: Equatable {
    enum Kind: Equatable {
        case section(project: String, section: String?)
        case day(LocalDate)
        /// A column of the board of all tasks: a project, its order is the sort's.
        case project(String)
    }

    let kind: Kind
    /// The tasks of the group at its top level, as shown.
    var members: [String] = []
    /// The list is in its manual order: a task dropped onto a row goes before it (the line), else the order is the sort's.
    var manual = false

    var key: String {
        switch kind {
        case .section(let project, let section): return "group.\(project).\(section ?? "-")"
        case .day(let day): return "group.day.\(day.iso)"
        case .project(let project): return "group.project.\(project)"
        }
    }
}

/// What a task dropped into a group does (MatDo Desktop: within its group = the order, under another section's heading = that section, under another day = that
/// day). Pure, so the tests read it.
enum ListDrop {
    enum Plan: Equatable {
        /// Into that section (a sub-task leaves its parent; its own sub-tasks go along), then that order of the group (nil: the sort's).
        case intoSection(String?, order: [String]?)
        /// The new order of its own group.
        case reorder([String])
        /// That day; its time and repetition stay (`Schedule.moved`: a repeating task moves only this date).
        case onDay(LocalDate)
        /// Into that project (without a section; a sub-task leaves its parent, its own sub-tasks go along).
        case intoProject(String)
    }

    /// nil: the drop would change nothing (or is not allowed) – the group is not lit and takes no drop.
    static func plan(_ task: DoTask, into group: DropGroup, before: String?) -> Plan? {
        guard !task.isCompleted, before != task.id else { return nil }
        switch group.kind {
        case .section(let project, let section):
            guard task.projectId == project else { return nil }
            let moves = !group.members.contains(task.id)
            var order: [String]?
            if group.manual {
                var ids = group.members.filter { $0 != task.id }
                ids.insert(task.id, at: before.flatMap { ids.firstIndex(of: $0) } ?? ids.count)
                order = ids == group.members ? nil : ids
            }

            if moves {
                return .intoSection(section, order: order)
            }

            return order.map { .reorder($0) }
        case .day(let day):
            return task.dueDate == day ? nil : .onDay(day)
        case .project(let project):
            return task.projectId == project || group.members.contains(task.id) ? nil : .intoProject(project)
        }
    }

    @MainActor
    static func accepts(_ id: String, into group: DropGroup, before: String?, in store: ListStore) -> Bool {
        guard let task = store.task(id), store.canEdit(id) else { return false }
        return plan(task, into: group, before: before) != nil
    }

    @MainActor
    @discardableResult
    static func take(_ id: String, into group: DropGroup, before: String?, in store: ListStore) -> Bool {
        guard let task = store.task(id), store.canEdit(id), let plan = plan(task, into: group, before: before) else { return false }
        switch plan {
        case .intoSection(let section, let order):
            store.update(id, ["sectionId": .optional(section), "parentId": .null])
            if let order {
                store.reorder(order)
            }
        case .reorder(let order):
            store.reorder(order)
        case .onDay(let day):
            store.schedule(id, Schedule.moved(task, to: day))
        case .intoProject(let project):
            store.update(id, ["projectId": .string(project), "sectionId": .null, "parentId": .null])
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
    }
}

/// A row (or the heading) of a group of a list on a wide screen, where the rows are dragged: while a task is in the hand it says where it is
/// (`DropSpots`, the list takes the drop: `ListDropZone`); the group is lit while a task it would take is over any of its rows, with the manual order
/// the line shows before the row the task would land before. A phone's list takes no drop (nothing is dragged there).
struct ListDropTarget: ViewModifier {
    let store: ListStore
    let group: DropGroup?
    /// The task a drop here goes before (nil: to the end).
    let before: String?
    /// This row (the spot); nil for a heading.
    var spot: String?
    /// The line shows above this row (a task of the group's top level with the manual order).
    var showsLine = false
    @WideLayout private var wide

    func body(content: Content) -> some View {
        if wide, let group {
            let drag = TaskDrag.shared
            content
                .overlay(alignment: .top) {
                    if showsLine, group.manual, let spot, drag.isTargeted(group.key, spot: spot) {
                        DropLook.line
                            .offset(y: -9)
                    }
                }
                .listRowBackground(drag.isTargeted(group.key) ? DropLook.fill : nil)
                .background {
                    // where it is while a task is in the hand: the list itself takes a drop of its own rows (`ListDropZone`)
                    if drag.id != nil {
                        GeometryReader { geometry in
                            Color.clear.preference(key: DropSpots.self, value: [
                                DropSpot(group: group, before: before, spot: spot ?? "heading", frame: geometry.frame(in: .global)),
                            ])
                        }
                    }
                }
        } else {
            content
        }
    }
}

/// A row or heading of a group where it is in its list (`ListDropZone`).
struct DropSpot: Equatable {
    let group: DropGroup
    let before: String?
    let spot: String
    let frame: CGRect
}

struct DropSpots: PreferenceKey {
    static let defaultValue: [DropSpot] = []

    static func reduce(value: inout [DropSpot], nextValue: () -> [DropSpot]) {
        value.append(contentsOf: nextValue())
    }
}

/// A list whose groups take a task: SwiftUI's list gives a drag of one of its own rows to none of its rows' drop targets (nor `onInsert`), so the list
/// takes it itself and finds the row under it by the places the rows report while a task is in the hand (`DropSpots`).
struct ListDropZone: ViewModifier {
    let store: ListStore
    @State private var spots: [DropSpot] = []

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(DropSpots.self) { spots = $0 }
            .overlay {
                // only while a task is in the hand: it lies over the list, which then takes no touch (`TaskDrag.moving`; a tap clears a drag the
                // system forgot to end)
                if TaskDrag.shared.id != nil {
                    // the point of a drop is the overlay's, the places of the rows the screen's
                    GeometryReader { geometry in
                        Color.clear
                            .contentShape(Rectangle())
                            .onDrop(of: [.plainText], delegate: ListZoneDelegate(spots: spots, origin: geometry.frame(in: .global).origin, store: store))
                            .onTapGesture { TaskDrag.shared.dropped() }
                    }
                }
            }
    }
}

struct ListZoneDelegate: DropDelegate {
    let spots: [DropSpot]
    /// Where the overlay is on the screen.
    let origin: CGPoint
    let store: ListStore

    /// The row or heading under the point – between two rows (the insets of the list) the nearer one.
    private func spot(at point: CGPoint) -> DropSpot? {
        spots.filter { $0.frame.insetBy(dx: -24, dy: -14).contains(point) }.min { abs($0.frame.midY - point.y) < abs($1.frame.midY - point.y) }
    }

    private func target(_ info: DropInfo) -> (spot: DropSpot, id: String)? {
        guard let id = TaskDrag.shared.task(in: info), let spot = spot(at: CGPoint(x: info.location.x + origin.x, y: info.location.y + origin.y)),
              ListDrop.accepts(id, into: spot.group, before: spot.before, in: store) else { return nil }
        return (spot, id)
    }

    func validateDrop(info: DropInfo) -> Bool {
        TaskDrag.shared.heard()
        return info.hasItemsConforming(to: [.plainText]) && TaskDrag.shared.task(in: info) != nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let drag = TaskDrag.shared
        drag.heard()
        guard let spot = target(info)?.spot else {
            if let current = drag.target, current.hasPrefix("group.") {
                drag.exit(current, spot: drag.spot)
            }
            return DropProposal(operation: .forbidden)
        }

        if !drag.isTargeted(spot.group.key, spot: spot.spot) {
            drag.enter(spot.group.key, spot: spot.spot)
        }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        let drag = TaskDrag.shared
        if let current = drag.target, current.hasPrefix("group.") {
            drag.exit(current, spot: drag.spot)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let found = target(info)
        TaskDrag.shared.dropped()
        guard let found else { return false }
        return ListDrop.take(found.id, into: found.spot.group, before: found.spot.before, in: store)
    }
}
