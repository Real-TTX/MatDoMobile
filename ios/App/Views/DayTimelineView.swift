import MatKit
import SwiftUI
import UniformTypeIdentifiers

/// How Heute is shown: the list, or the timeline of the day – this iPhone's choice (`today.layout`), as MatDo's web keeps it per browser.
enum DayLook: String, CaseIterable {
    case list, timeline

    var title: String { self == .list ? String(localized: "List") : String(localized: "Timeline") }
    var icon: String { self == .list ? "list.bullet" : "calendar.day.timeline.left" }
}

/// The way to the other one, a button of the bar like those beside it. It was a segmented control until 26.12.2026: since iOS 26 that has a glass of its own, which
/// lay on the glass of the bar and stood out of it, and with a long name of the list there was no room for it on a small iPhone.
struct DayLookButton: View {
    @Binding var look: DayLook

    var body: some View {
        let other: DayLook = look == .list ? .timeline : .list
        Button {
            look = other
        } label: {
            Image(systemName: other.icon)
        }
        .accessibilityLabel(other.title)
        .accessibilityIdentifier("dayLook")
    }
}

/// The timeline of a day, as MatDo's (`_Timeline`, `day.js`): the tasks at their time, as high as they take, and beside them what still has no time (overdue
/// ones too). A task dragged into the day gets that time (`ListStore.plan`: a repeating one just this once, one of a team nobody has becomes the person's), one
/// dragged back out loses it; the lower edge of a task changes how long it takes; a tap on free time adds a task there. The scale is `DayPlan`'s: an hour in
/// which something is planned is higher than a free one. Wide what has no time stands at the left of the day, else above it.
struct DayTimelineView: View {
    let store: ListStore
    /// The day (today).
    let day: LocalDate
    let overdue: [DoTask]
    let tasks: [DoTask]
    /// The sheet for all overdue tasks.
    let reschedule: () -> Void
    @WideLayout private var wide
    @Environment(\.quickAdd) private var quickAdd
    /// Larger letters make the hours higher.
    @ScaledMetric(relativeTo: .subheadline) private var letters = 1.0
    @State private var width: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var now = LocalTime.now()
    @State private var place: DaySpan?
    @State private var note: Note?
    @State private var scroller = EdgeScroller()

    /// What a move did besides, said for a moment.
    private struct Note: Equatable {
        let id = UUID()
        let text: String
    }

    private static let space = "dayTimeline"
    private static let trayWidth: CGFloat = 280
    static let trayKey = "day.tray"
    static let trackKey = "day.track"

    var body: some View {
        let timed = tasks.filter { $0.time != nil }
        let open = tasks.filter { $0.time == nil }
        let layout = DayPlan.layout(timed, now: now.minutes, scale: .standard.scaled(by: max(1, letters))) { DaySpan(start: $0.time!.minutes, minutes: $0.durationMinutes) }
        let isBeside = wide && width >= 720
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageStatus(store: store)
                    if isBeside {
                        HStack(alignment: .top, spacing: 20) {
                            tray(open, isBeside: true)
                                .frame(width: Self.trayWidth)
                            track(layout)
                        }
                    } else {
                        tray(open, isBeside: false)
                        track(layout)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, AddButton.room)
            }
            .coordinateSpace(.named(Self.space))
            .onChange(of: scroller.hour) { _, hour in
                guard let hour else { return }
                withAnimation(.linear(duration: EdgeScroller.beat)) { proxy.scrollTo(hour.id, anchor: hour.anchor) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            width = size.width
            viewport = size.height
            scroller.viewport = size.height
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottom) { noteView }
        .accessibilityIdentifier("timeline")
        .task {
            // the line of the time it is moves on with every minute
            while !Task.isCancelled {
                now = LocalTime.now()
                let second = Calendar.current.component(.second, from: Date())
                try? await Task.sleep(nanoseconds: UInt64(max(1, 60 - second)) * 1_000_000_000)
            }
        }
        .onChange(of: TaskDrag.shared.id) { _, id in
            // the drag is over, wherever it ended
            if id == nil {
                place = nil
                scroller.stop()
            }
        }
    }

    // MARK: what has no time

    private func tray(_ open: [DoTask], isBeside: Bool) -> some View {
        let targeted = TaskDrag.shared.isTargeted(Self.trayKey)
        return VStack(alignment: .leading, spacing: 14) {
            if !overdue.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        heading("Overdue", overdue.count, tint: MatTheme.errorText)
                        Spacer()
                        Button(action: reschedule) {
                            Text("Reschedule")
                                .hitArea(height: 20)
                        }
                        .font(.footnote)
                        .accessibilityIdentifier("rescheduleOverdue")
                    }
                    cards(overdue, isBeside: isBeside)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                // large letters: the heading in one line, without the hint
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        heading("No time", open.count, tint: .primary)
                        if !open.isEmpty {
                            Text("drag into the day")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    heading("No time", open.count, tint: .primary)
                }
                if open.isEmpty {
                    Text("No tasks without a time.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    cards(open, isBeside: isBeside)
                }
            }
        }
        .contentShape(Rectangle())
        .background {
            if targeted {
                DropLook.highlight(cornerRadius: 14).padding(-8)
            }
        }
        .taskDrop(Self.trayKey) { id in
            // only what stands in the day can be taken out of it
            guard let task = store.task(id), store.canEdit(id), !task.isCompleted, task.dueDate == day else { return false }
            return !Schedule.plan(task, on: day, at: nil).isEmpty
        } perform: { id in
            plan(id, at: nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dayTray")
    }

    private func heading(_ title: LocalizedStringKey, _ count: Int, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(tint)
            Text("\(count)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func cards(_ list: [DoTask], isBeside: Bool) -> some View {
        if isBeside {
            VStack(spacing: 8) {
                ForEach(list) { DayCard(store: store, task: $0, day: day) }
            }
        } else {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(list) { task in
                        DayCard(store: store, task: task, day: day)
                            .frame(maxWidth: 240)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            // the cards leave the screen at its edges
            .padding(.horizontal, -16)
        }
    }

    // MARK: the day

    private func track(_ layout: DayLayout<DoTask>) -> some View {
        HStack(alignment: .top, spacing: 8) {
            hours(layout)
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    ForEach(layout.hours, id: \.self) { hour in
                        Rectangle()
                            .fill(Color(.separator).opacity(0.6))
                            .frame(height: 0.5)
                            .offset(y: layout.top(of: hour))
                    }
                    .accessibilityHidden(true)

                    ForEach(layout.gaps, id: \.self) { gap in
                        gapButton(gap)
                            .frame(width: geometry.size.width, height: gap.height)
                            .offset(y: gap.top)
                    }

                    ForEach(layout.blocks, id: \.row.id) { block in
                        let share = geometry.size.width / Double(block.columns)
                        DayBlockView(store: store, block: block, layout: layout, move: { plan(block.row.id, at: $0) }, setLength: { setLength(block.row.id, $0) })
                            .frame(width: share - (block.column < block.columns - 1 ? 4 : 0))
                            .offset(x: share * Double(block.column), y: block.top)
                    }

                    if let place {
                        frame(of: place, in: layout)
                    }

                    nowLine
                        .offset(y: layout.top(of: now.minutes) - 4)
                }
                .frame(width: geometry.size.width, height: layout.height, alignment: .topLeading)
            }
            .frame(height: layout.height)
        }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { scroller.trackTop = $0 }
        .onDrop(of: [.plainText], delegate: DayDrop(target: { target($0, minute: layout.minute(at: $1 - Self.grip)) }, hover: { task, y in
            show(task, at: y.map { layout.minute(at: $0 - Self.grip) })
            scroller.follow(y, in: layout)
        }, perform: { task, y in
            plan(task.id, at: DayPlan.time(at: latest(layout.minute(at: y - Self.grip))))
        }))
        // half of the first and of the last hour's number stand above and below
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dayTrack")
    }

    /// The finger holds a task a little below its upper edge.
    private static let grip = 16.0

    private func hours(_ layout: DayLayout<DoTask>) -> some View {
        ZStack(alignment: .topTrailing) {
            // the widest one makes the column
            Text(DayText.hour(LocalTime(22, 0)!))
                .hidden()
            ForEach(layout.hours, id: \.self) { hour in
                Text(DayText.hour(DayPlan.time(at: hour % DayPlan.dayMinutes)))
                    .frame(height: 16)
                    .id(DayHour(minute: hour))
                    .padding(.top, max(0, layout.top(of: hour)))
                    .offset(y: -8)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: layout.height + 8, alignment: .top)
        .accessibilityHidden(true)
    }

    private func gapButton(_ gap: DayGap) -> some View {
        let start = DayPlan.time(at: (gap.start + DayPlan.step - 1) / DayPlan.step * DayPlan.step)
        return Button {
            quickAdd(QuickDefaults(dueDate: day, dueTime: start))
        } label: {
            Label("\(DayText.duration(gap.minutes / 5 * 5)) free", systemImage: "plus")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Add a task at \(DayText.time(start))"))
        .accessibilityIdentifier("dayGap")
    }

    private var nowLine: some View {
        HStack(spacing: 0) {
            Circle()
                .frame(width: 8, height: 8)
                .padding(.leading, -4)
            Rectangle()
                .frame(height: 1.5)
        }
        .foregroundStyle(MatTheme.doRed)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .id("now")
    }

    /// Where the task in the hand would stand.
    private func frame(of place: DaySpan, in layout: DayLayout<DoTask>) -> some View {
        let top = layout.top(of: place.start)
        return Text(DayText.span(DayPlan.time(at: place.start), place.minutes))
            .font(.footnote.weight(.semibold))
            .foregroundStyle(MatTheme.doRedText)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: max(26, layout.top(of: min(place.end, layout.to)) - top), alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.systemGroupedBackground))
                    .overlay(DropLook.highlight())
            }
            .offset(y: top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: moving

    private func latest(_ minute: Int) -> Int { min(minute, DayPlan.dayMinutes - DayPlan.step) }

    /// The task a drop on that minute would move (nil: it would change nothing).
    private func target(_ id: String, minute: Int) -> DoTask? {
        guard let task = store.task(id), store.canEdit(id), !task.isCompleted else { return nil }
        return Schedule.plan(task, on: day, at: DayPlan.time(at: latest(minute))).isEmpty ? nil : task
    }

    private func show(_ task: DoTask?, at minute: Int?) {
        let new = task.flatMap { task in minute.map { DaySpan(start: latest($0), minutes: task.durationMinutes) } }
        if new != place { place = new }
    }

    @discardableResult
    private func plan(_ id: String, at time: LocalTime?) -> Bool {
        guard let task = store.task(id), let planned = withAnimation(.snappy, { store.plan(id, on: day, at: time) }) else { return false }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if planned.taken {
            say(String(localized: "Now yours: “\(task.content)”"))
        } else if planned.once, let time {
            say(String(localized: "Only this time at \(DayText.time(time))"))
        }

        return true
    }

    private func setLength(_ id: String, _ minutes: Int) {
        guard store.canEdit(id) else { return }
        withAnimation(.snappy) { store.update(id, ["durationMinutes": .int(Int64(minutes))]) }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func say(_ text: String) {
        let new = Note(text: text)
        withAnimation { note = new }
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if note == new {
                withAnimation { note = nil }
            }
        }
    }

    @ViewBuilder
    private var noteView: some View {
        if let note {
            Text(note.text)
                .font(.subheadline)
                .lineLimit(2)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                .overlay(Capsule().strokeBorder(.quaternary))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                // beside the round "+"
                .padding(.leading, 16)
                .padding(.trailing, 92)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("dayNote")
        }
    }
}

extension DayLayout {
    /// The full hours of the timeline.
    var hours: [Int] { Array(stride(from: from, through: to, by: 60)) }
}

/// An hour's number, to scroll to.
private struct DayHour: Hashable {
    let minute: Int
}

// MARK: - a task

/// The colours of a task in the timeline: the ground and the outline of its priority.
private struct DayGround: View {
    let priority: Int

    var body: some View {
        let color = PriorityColor.of(priority)
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay(RoundedRectangle(cornerRadius: 10).fill(priority < 4 ? color.opacity(0.1) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(priority < 4 ? color.opacity(0.45) : Color(.separator), lineWidth: 1))
    }
}

/// A task that has no time yet: dragged into the day it gets one. A tap opens it, a long press is its menu.
private struct DayCard: View {
    @Environment(\.openTask) private var openTask
    @Environment(\.taskActions) private var actions
    let store: ListStore
    let task: DoTask
    let day: LocalDate
    @State private var check = TaskCheck()

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TaskCheckButton(store: store, task: task, check: check)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.content)
                    .font(.subheadline)
                    .lineLimit(2)
                meta
            }
            .frame(minHeight: 22)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DayGround(priority: task.priority))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { openTask(task.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openTask(task.id) }
        .accessibilityValue(task.spokenPriority)
        .accessibilityAction(named: Text("Complete")) { check.toggle(task, in: store) }
        .accessibilityAction(named: Text("Schedule")) { actions.schedule(task.id) }
        .accessibilityIdentifier("dayCard")
        .contextMenu {
            TaskMenu(store: store, task: task)
        }
        .modifier(TaskDragSource(store: store, task: task, enabled: store.canEdit(task.id)))
    }

    @ViewBuilder
    private var meta: some View {
        let late = task.dueDate.flatMap { $0 < day ? DayText.short($0, today: day) : nil }
        if late != nil || task.durationMinutes != nil || task.isRepeating {
            HStack(spacing: 6) {
                if let late {
                    Text(late).foregroundStyle(MatTheme.errorText)
                }
                if let minutes = task.durationMinutes {
                    Text(DayText.duration(minutes))
                }
                if task.isRepeating {
                    Image(systemName: "repeat")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// A task at its time, as high as it takes. The bar at its lower edge changes how long that is; VoiceOver has both as actions.
private struct DayBlockView: View {
    @Environment(\.openTask) private var openTask
    @Environment(\.taskActions) private var actions
    let store: ListStore
    let block: DayBlock<DoTask>
    let layout: DayLayout<DoTask>
    let move: (LocalTime?) -> Void
    let setLength: (Int) -> Void
    @State private var check = TaskCheck()
    /// The length while its edge is held.
    @State private var length: Int?

    private var task: DoTask { block.row }

    var body: some View {
        let height = length.map { layout.top(of: min(block.span.start + $0, layout.to)) - block.top } ?? block.height
        // a pixel or two between one task and the next
        content(height: max(24, height - 2))
            .frame(height: max(24, height - 2), alignment: .top)
            .background(DayGround(priority: task.priority))
            .overlay {
                if length != nil {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(MatTheme.doRed, lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture { openTask(task.id) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openTask(task.id) }
            .accessibilityValue(task.spokenPriority)
            .accessibilityAction(named: Text("Complete")) { check.toggle(task, in: store) }
            .accessibilityAction(named: Text("Schedule")) { actions.schedule(task.id) }
            .accessibilityActions {
                if store.canEdit(task.id) {
                    Button("15 minutes earlier") { shift(-1) }
                    Button("15 minutes later") { shift(1) }
                    Button("15 minutes shorter") { stretch(-1) }
                    Button("15 minutes longer") { stretch(1) }
                }
            }
            .accessibilityIdentifier("dayBlock")
            .contextMenu {
                TaskMenu(store: store, task: task)
            }
            .modifier(TaskDragSource(store: store, task: task, enabled: store.canEdit(task.id) && length == nil))
            // beside the block and not in it: a finger on the edge must not lift the task
            .overlay(alignment: block.height >= 64 ? .bottom : .bottomTrailing) {
                if store.canEdit(task.id) {
                    edge
                }
            }
            .zIndex(length == nil ? 0 : 1)
    }

    private func content(height: CGFloat) -> some View {
        // the line of the time is the last one that goes
        ViewThatFits(in: .vertical) {
            words(lines: 4, height: height)
            words(lines: 3, height: height)
            words(lines: 2, height: height)
            words(lines: 1, height: height)
            words(lines: 1, height: height, compact: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    private func words(lines: Int, height: CGFloat, compact: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            TaskCheckButton(store: store, task: task, check: check)
                .padding(.top, compact ? 0 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(task.content)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(lines)
                    .fixedSize(horizontal: false, vertical: lines > 1)
                if !compact {
                    // beside another task or with large letters the project gives way, then the sign of a repetition, then the end (the block shows it),
                    // never the time
                    ViewThatFits(in: .horizontal) {
                        detail(project: true)
                        detail()
                        detail(repeating: false)
                        detail(repeating: false, end: false)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, compact ? 1 : 3)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func detail(project: Bool = false, repeating: Bool = true, end: Bool = true) -> some View {
        let start = DayPlan.time(at: block.span.start)
        let span = DayText.span(start, length ?? task.durationMinutes)
        return HStack(spacing: 5) {
            Text(end ? span : DayText.time(start))
                .monospacedDigit()
                .accessibilityLabel(span)
            if repeating, task.isRepeating {
                Image(systemName: "repeat")
            }
            if project, let project = store.index.projectsByID[task.projectId ?? ""], !project.isInbox {
                Circle().fill(Color(hexText: project.color)).frame(width: 7, height: 7)
                Text(project.name)
            }
        }
    }

    // MARK: the length

    private var edge: some View {
        Capsule()
            .fill(task.priority < 4 ? PriorityColor.of(task.priority).opacity(0.7) : Color(.systemGray2))
            .frame(width: block.height >= 64 ? 32 : 20, height: 3)
            .padding(.bottom, 4)
            .frame(width: 60, height: 24, alignment: .bottom)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("dayTimeline"))
                    .onChanged { value in
                        guard length != nil || abs(value.translation.height) >= 4 else { return }
                        let end = layout.minute(at: block.top + block.height + value.translation.height)
                        let new = max(DayPlan.step, end - block.span.start)
                        if new != length {
                            length = new
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                    .onEnded { _ in
                        if let length, length != task.durationMinutes { setLength(length) }
                        length = nil
                    }
            )
            .accessibilityHidden(true)
            .accessibilityIdentifier("dayEdge")
    }

    private func shift(_ by: Int) {
        move(DayPlan.time(at: min(DayPlan.next(block.span.start, by: by), DayPlan.dayMinutes - DayPlan.step)))
    }

    private func stretch(_ by: Int) {
        let new = DayPlan.next(task.durationMinutes ?? DayPlan.defaultMinutes, by: by)
        setLength(new.clamped(DayPlan.step, DayPlan.dayMinutes - block.span.start))
    }
}

// MARK: - dropping into the day

/// The day as a drop target: the frame follows the finger in quarters of an hour, the drop gives the task that time.
private struct DayDrop: DropDelegate {
    /// The task the drop would move at a height (nil: it would change nothing).
    let target: (String, Double) -> DoTask?
    /// The task over the day and the height of the finger in it; nil: none.
    let hover: (DoTask?, Double?) -> Void
    let perform: (DoTask, Double) -> Bool

    private func task(_ info: DropInfo) -> DoTask? {
        TaskDrag.shared.heard()
        return TaskDrag.shared.task(in: info).flatMap { target($0, info.location.y) }
    }

    func validateDrop(info: DropInfo) -> Bool {
        TaskDrag.shared.heard()
        return info.hasItemsConforming(to: [.plainText]) && TaskDrag.shared.task(in: info) != nil
    }

    func dropEntered(info: DropInfo) {
        TaskDrag.shared.enter(DayTimelineView.trackKey, spot: nil)
        hover(task(info), info.location.y)
    }

    func dropExited(info: DropInfo) {
        TaskDrag.shared.exit(DayTimelineView.trackKey, spot: nil)
        hover(nil, nil)
    }

    /// `.copy`: as `TaskDropDelegate`.
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let task = task(info)
        hover(task, info.location.y)
        return DropProposal(operation: task == nil ? .forbidden : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let found = task(info)
        hover(nil, nil)
        TaskDrag.shared.dropped()
        guard let found else { return false }
        return perform(found, info.location.y)
    }
}

/// Scrolls the day on while a task is held near the upper or the lower edge of the page (iOS does that for its lists only): hour by hour.
@MainActor @Observable
private final class EdgeScroller {
    struct Hour: Equatable {
        let id: AnyHashable
        let anchor: UnitPoint
        /// Each step is a new one, also to the same hour.
        let step: Int
    }

    static let beat = 0.25
    private static let margin = 90.0

    /// The hour to scroll to now.
    private(set) var hour: Hour?
    @ObservationIgnored var trackTop: CGFloat = 0
    @ObservationIgnored var viewport: CGFloat = 0
    /// Where the finger is on the page.
    @ObservationIgnored private var finger: Double?
    @ObservationIgnored private var hours: [(minute: Int, top: Double)] = []
    @ObservationIgnored private var running: Task<Void, Never>?

    /// The finger is at that height of the day (nil: not over it).
    func follow(_ y: Double?, in layout: DayLayout<DoTask>) {
        finger = y.map { $0 + trackTop }
        hours = layout.hours.map { ($0, layout.top(of: $0)) }
        guard let finger, viewport > 0, finger < Self.margin || finger > viewport - Self.margin else {
            stop()
            return
        }

        if running == nil {
            running = Task { [weak self] in
                var steps = 0
                while let self, !Task.isCancelled, let finger = self.finger, steps < 200 {
                    self.step(up: finger < Self.margin, steps)
                    steps += 1
                    try? await Task.sleep(nanoseconds: UInt64(Self.beat * 1_000_000_000))
                }
            }
        }
    }

    func stop() {
        running?.cancel()
        running = nil
        finger = nil
        hour = nil
    }

    private func step(up: Bool, _ number: Int) {
        // the next hour that is not on the page yet
        let next = up ? hours.last { $0.top + trackTop < 8 } : hours.first { $0.top + trackTop > viewport - 24 }
        guard let next else { return }
        hour = Hour(id: DayHour(minute: next.minute), anchor: up ? .top : .bottom, step: number)
    }
}
