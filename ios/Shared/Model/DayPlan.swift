import Foundation
import MatKit

// The timeline of a day – a PORT of MatDo.Domain's `Calendar/DayPlan.cs` and of the plan in its `Records/TaskRules.cs` (MatDo's server, MatDo Desktop and
// MatCloud take that package; `Tests/DomainFixtureTests.swift` holds this port to its fixtures `dayplan.json`).

/// What stands in the timeline: a start (minutes since midnight) and a length (nil: not said, it is drawn as `DayPlan.defaultMinutes`).
struct DaySpan: Hashable, Sendable {
    let start: Int
    var minutes: Int?

    var end: Int { min(start + max(minutes ?? DayPlan.defaultMinutes, 1), DayPlan.dayMinutes) }
}

/// An entry with its place: from `top`, `height` high, in column `column` of `columns` (entries at the same time stand side by side).
struct DayBlock<Row> {
    let row: Row
    let span: DaySpan
    let top: Double
    let height: Double
    let column: Int
    let columns: Int
}

/// Free time between two entries (at least `DayPlan.shownGap` minutes).
struct DayGap: Hashable, Sendable {
    let start: Int
    let end: Int
    let top: Double
    let height: Double

    var minutes: Int { end - start }
}

/// How high an hour is, in points: where something is planned, where the day is free, and the least height of an entry (a finger).
struct DayScale: Equatable, Sendable {
    var hour: Double
    var freeHour: Double
    var entry: Double

    static let standard = DayScale(hour: 64, freeHour: 32, entry: 44)

    /// Larger letters need higher entries.
    func scaled(by factor: Double) -> DayScale {
        DayScale(hour: hour * factor, freeHour: freeHour * factor, entry: entry * factor)
    }
}

/// The timeline of a day, laid out.
struct DayLayout<Row> {
    /// A point of the scale: this minute of the day stands at this height.
    struct Point: Equatable, Sendable {
        let minute: Int
        let top: Double
    }

    let from: Int
    let to: Int
    let height: Double
    let points: [Point]
    let blocks: [DayBlock<Row>]
    let gaps: [DayGap]

    /// Where a minute of the day stands (outside of the timeline: its edge).
    func top(of minute: Int) -> Double {
        for (a, b) in zip(points, points.dropFirst()) where minute <= b.minute {
            return a.top + (b.top - a.top) * Double((minute - a.minute).clamped(0, b.minute - a.minute)) / Double(b.minute - a.minute)
        }

        return height
    }

    /// The minute of the day at a height, on the nearest `step` (a drop: 15).
    func minute(at top: Double, step: Int = DayPlan.step) -> Int {
        var minute = Double(to)
        for (a, b) in zip(points, points.dropFirst()) where top <= b.top {
            minute = Double(a.minute) + Double(b.minute - a.minute) * (top - a.top).clamped(0, b.top - a.top) / (b.top - a.top)
            break
        }

        return (Int((minute / Double(step) + 0.5).rounded(.down)) * step).clamped(from, to)
    }
}

/// Where a task stands on a day.
enum DayPlace: String, Sendable {
    /// Not on this day.
    case none
    /// In the timeline, at its time.
    case timed
    /// Due without a time (on today: overdue too): beside the timeline, to be dragged into it.
    case open
}

/// The timeline of a day (the view of Heute beside the list): the tasks of the day by their time, as long as they take. The scale is not even: an hour in
/// which something is planned is higher than a free one, so a day fits a phone and every entry is high enough to hold – and it never moves while a task is
/// dragged.
enum DayPlan {
    static let dayMinutes = 1440
    /// What a task without a length takes in the timeline.
    static let defaultMinutes = 30
    /// A drop and a new length stand on quarters of an hour.
    static let step = 15
    /// The least free time that is named ("2 Std. frei").
    static let shownGap = 60
    /// An empty day goes from 6 to 23; entries (and the time it is now) before or after widen it to their full hour.
    static let firstMinute = 6 * 60
    static let lastMinute = 23 * 60

    /// Is this open task on the day, and where? On its date by its time; without a time (and overdue, on today) it is still to be planned.
    static func place(of task: DoTask, on day: LocalDate, today: LocalDate) -> DayPlace {
        guard let due = task.dueDate else { return .none }
        if due == day {
            return task.time == nil ? .open : .timed
        }

        // overdue: to be planned anew
        return due < day && day == today ? .open : .none
    }

    static func time(at minute: Int) -> LocalTime {
        let minute = minute.clamped(0, dayMinutes - 1)
        return LocalTime(minute / 60, minute % 60)!
    }

    /// The next quarter of an hour in a direction (`by` below 0: earlier).
    static func next(_ minute: Int, by: Int) -> Int {
        by < 0 ? ((minute + step - 1) / step - 1) * step : (minute / step + 1) * step
    }

    /// Lays the entries out, in the order of their start. `now` (the minute it is, only on today): the timeline holds it, and free time that is over is not
    /// named.
    static func layout<Row>(_ rows: [Row], now: Int?, scale: DayScale = .standard, span: (Row) -> DaySpan) -> DayLayout<Row> {
        let entries = rows.enumerated().map { (row: $0.element, span: span($0.element), index: $0.offset) }
            .sorted { ($0.span.start, -$0.span.end, $0.index) < ($1.span.start, -$1.span.end, $1.index) }
        let from = min(firstMinute, fullHour(min(entries.first?.span.start ?? firstMinute, now ?? firstMinute), up: false))
        let to = max(lastMinute, fullHour(max(entries.map(\.span.end).max() ?? lastMinute, (now ?? 0) + 1), up: true))

        // the scale: between two edges an hour is high where an entry stands and low where the day is free; a short entry stretches its part
        let edges = Set(entries.flatMap { [$0.span.start, $0.span.end] } + [from, to]).sorted()
        let place = Dictionary(uniqueKeysWithValues: edges.enumerated().map { ($0.element, $0.offset) })
        var heights = zip(edges, edges.dropFirst()).map { a, b in
            let taken = entries.contains { $0.span.start < b && a < $0.span.end }
            return Double(b - a) / 60 * (taken ? scale.hour : scale.freeHour)
        }

        for entry in entries.sorted(by: { ($0.span.end - $0.span.start, $0.span.start, $0.index) < ($1.span.end - $1.span.start, $1.span.start, $1.index) }) {
            let part = place[entry.span.start]!..<place[entry.span.end]!
            let height = heights[part].reduce(0, +)
            if height < scale.entry {
                for i in part {
                    heights[i] *= scale.entry / height
                }
            }
        }

        var points = [DayLayout<Row>.Point(minute: from, top: 0)]
        for (i, height) in heights.enumerated() {
            points.append(.init(minute: edges[i + 1], top: cents(points[i].top + height)))
        }

        func at(_ minute: Int) -> Double { points[place[minute]!].top }

        // side by side: entries that touch each other in time share the width, each in the first column that is free
        var blocks: [DayBlock<Row>] = []
        var group: [(row: Row, span: DaySpan, column: Int)] = []
        var ends: [Int] = []
        func close() {
            blocks += group.map { g in
                DayBlock(row: g.row, span: g.span, top: at(g.span.start), height: cents(at(g.span.end) - at(g.span.start)), column: g.column, columns: ends.count)
            }
            group = []
            ends = []
        }

        var gaps: [DayGap] = []
        var busyUntil = -1
        for entry in entries {
            if entry.span.start >= busyUntil {
                close()
                let free = max(busyUntil, now ?? 0)
                if busyUntil >= 0 && entry.span.start - free >= shownGap {
                    gaps.append(DayGap(start: free, end: entry.span.start, top: at(busyUntil), height: cents(at(entry.span.start) - at(busyUntil))))
                }
            }

            let column = ends.firstIndex { $0 <= entry.span.start } ?? ends.count
            if column == ends.count {
                ends.append(0)
            }

            ends[column] = entry.span.end
            group.append((entry.row, entry.span, column))
            busyUntil = max(busyUntil, entry.span.end)
        }

        close()
        return DayLayout(from: from, to: to, height: points.last!.top, points: points, blocks: blocks, gaps: gaps)
    }

    private static func fullHour(_ minute: Int, up: Bool) -> Int {
        ((up ? (minute + 59) / 60 : minute / 60) * 60).clamped(0, dayMinutes)
    }

    /// As .NET's `Math.Round(value, 2)`.
    private static func cents(_ value: Double) -> Double {
        (value * 100).rounded(.toNearestOrEven) / 100
    }
}

/// A day and a time without a zone (`yyyy-MM-ddTHH:mm`, FORMAT.md).
struct LocalMoment: Hashable, Sendable {
    let date: LocalDate
    let time: LocalTime

    var text: String { "\(date.iso)T\(time.text)" }

    init(_ date: LocalDate, _ time: LocalTime) {
        self.date = date
        self.time = time
    }

    init?(text: String) {
        let parts = text.split(separator: "T")
        guard parts.count == 2, let date = LocalDate(iso: String(parts[0])), let time = LocalTime(text: String(parts[1])) else { return nil }
        self.init(date, time)
    }
}

extension DoTask {
    /// The longest length of a task: a day.
    static let maxDuration = 1440

    /// How long the task takes, in minutes; nil: not said. It stands without a time too (a task still to be planned).
    var durationMinutes: Int? {
        get { fields["durationMinutes"]?.int.map(Int.init).flatMap { (1...Self.maxDuration).contains($0) ? $0 : nil } }
        set { fields["durationMinutes"] = newValue.map { .int(Int64($0)) } ?? .null }
    }

    /// Only for a repeating task: the time of this one occurrence, when it was moved in the timeline of the day. It counts while its day is the `dueDate` – the
    /// check-off moves that on, so the next occurrence is at `dueTime` again. Read `time`.
    var plannedAt: LocalMoment? {
        get { fields["plannedAt"]?.string.flatMap(LocalMoment.init(text:)) }
        set { fields["plannedAt"] = .optional(newValue?.text) }
    }

    /// The time of the task on its date: its own (`dueTime`), or the one this occurrence was moved to (`plannedAt`).
    var time: LocalTime? {
        isPlannedOnce ? plannedAt?.time : dueTime
    }

    /// This occurrence of a repeating task was moved to another time, just this once.
    var isPlannedOnce: Bool {
        guard recurrence?.isEmpty == false, let at = plannedAt else { return false }
        return dueDate == at.date
    }

    /// Where the task goes in the timeline of a day: its date is `date`, its time `time` (nil: none). A repeating task keeps its own time and is moved only this
    /// once (`plannedAt`); without a time it goes back to its own. The deadline stays.
    func planned(on date: LocalDate, at time: LocalTime?) -> DoTask {
        var next = self
        next.dueDate = date
        if recurrence?.isEmpty == false {
            next.plannedAt = time.flatMap { $0 == dueTime ? nil : LocalMoment(date, $0) }
        } else {
            next.dueTime = time
            next.plannedAt = nil
        }

        return next
    }
}
