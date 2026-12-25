import Foundation
import MatKit

/// The date of a task as the schedule sheet edits it: the day, the time of day, how long it takes and the repetition (MatDo's rule).
struct DueValue: Equatable {
    var date: LocalDate?
    var time: LocalTime?
    var rule: String?
    /// How long it takes; it stands without a date too.
    var minutes: Int?

    init(date: LocalDate? = nil, time: LocalTime? = nil, rule: String? = nil, minutes: Int? = nil) {
        self.date = date
        self.time = time
        self.rule = rule
        self.minutes = minutes
    }

    init(_ task: DoTask) {
        self.init(date: task.dueDate, time: task.dueTime, rule: task.recurrence, minutes: task.durationMinutes)
    }
}

/// Scheduling a task, as MatDo's panel of a date (`_DuePop` + `pick.js`) and Todoist: the quick days, what a choice changes.
enum Schedule {
    enum Quick: String, CaseIterable {
        case today, tomorrow, laterThisWeek, weekend, nextWeek

        var icon: String {
            switch self {
            case .today: return "star"
            case .tomorrow: return "sun.max"
            case .laterThisWeek: return "calendar.day.timeline.right"
            case .weekend: return "sofa"
            case .nextWeek: return "arrow.right.circle"
            }
        }
    }

    struct QuickDay: Hashable {
        let quick: Quick
        let date: LocalDate
    }

    /// The quick days with the day each one means today: today, tomorrow, later this week (two days on, Monday to Wednesday), the weekend (Saturday;
    /// on Saturday and Sunday today, as MatDo), next week (the next Monday). Later this week and the weekend are left out when they fall on a day
    /// already offered above them.
    static func quickDays(today: LocalDate) -> [QuickDay] {
        var out = [QuickDay(quick: .today, date: today), QuickDay(quick: .tomorrow, date: today.adding(days: 1))]
        if today.isoWeekday <= 3 {
            out.append(QuickDay(quick: .laterThisWeek, date: today.adding(days: 2)))
        }

        let weekend = today.isoWeekday >= 6 ? today : today.adding(days: 6 - today.isoWeekday)
        if !out.contains(where: { $0.date == weekend }) {
            out.append(QuickDay(quick: .weekend, date: weekend))
        }

        out.append(QuickDay(quick: .nextWeek, date: today.adding(days: 8 - today.isoWeekday)))
        return out
    }

    /// The value after a choice of the sheet. A new day keeps the time and the repetition (a repeating task moves only this occurrence); no day
    /// clears the time and the repetition (MatDo's `SetDueAsync`), how long the task takes stays. A repetition chosen anew starts on its first day on or after the day (today
    /// without one); one left as it was never moves the day.
    static func resolve(_ chosen: DueValue, was original: DueValue, today: LocalDate) -> DueValue {
        guard chosen.date != nil || chosen.rule != nil else {
            return DueValue(minutes: chosen.minutes)
        }

        var value = chosen
        if let rule = chosen.rule, rule != original.rule {
            value.date = Recurrence.firstOnOrAfter(rule, chosen.date ?? today)
        } else if value.date == nil {
            value.date = today
        }

        return value
    }

    /// Several tasks moved at once (Heute › Überfällig › "Verschieben"): each takes the chosen day and keeps its own time and repetition (a repeating
    /// task moves only this occurrence); no day clears the date, the time and the repetition – as the sheet does for one task.
    static func moved(_ task: DoTask, to date: LocalDate?) -> DueValue {
        guard let date else {
            return DueValue(minutes: task.durationMinutes)
        }

        return DueValue(date: date, time: task.dueTime, rule: task.recurrence, minutes: task.durationMinutes)
    }

    /// The fields of the task that change (`null` clears) – for `ListStore.update`, a `PATCH` of MatDo: `dueDate`, `dueTime`, `recurrence`,
    /// `recurrenceText` (the words of a new rule; MatDo's name of it), `durationMinutes`. The time of just this occurrence (`plannedAt`) ends with another date,
    /// time or repetition.
    static func changes(_ task: DoTask, to value: DueValue) -> [String: JSONValue] {
        var next = task
        next.dueDate = value.date
        next.dueTime = value.date == nil ? nil : value.time
        next.recurrence = value.date == nil ? nil : value.rule
        if next.recurrence != task.recurrence {
            next.recurrenceText = next.recurrence.map { RecurrenceText.describe($0) }
        }

        if (next.dueDate, next.dueTime) != (task.dueDate, task.dueTime) || next.recurrence != task.recurrence {
            next.plannedAt = nil
        }

        next.durationMinutes = value.minutes
        return changed(task, next)
    }

    /// The fields of a task dragged to a time of the day (nil: out of the timeline), `DoTask.planned`.
    static func plan(_ task: DoTask, on day: LocalDate, at time: LocalTime?) -> [String: JSONValue] {
        changed(task, task.planned(on: day, at: time))
    }

    private static func changed(_ task: DoTask, _ next: DoTask) -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        for key in ["dueDate", "dueTime", "recurrence", "recurrenceText", "plannedAt", "durationMinutes"] {
            let new = next.fields[key] ?? .null
            if new != (task.fields[key] ?? .null) {
                changes[key] = new
            }
        }

        return changes
    }
}

/// The repetition as the page "Repeat" edits it: never, one of MatDo's presets for the date, or a rule of one's own in its parts. What is read from a task
/// stays as it is until the person changes something – the same rule written another way would count as chosen anew and move the date (`Schedule.resolve`).
struct RepeatChoice: Equatable {
    /// The parts of a rule of one's own.
    struct Parts: Equatable {
        var every = 1
        /// `d`, `w`, `m` or `y`.
        var unit: Character = "w"
        /// The weekdays of a weekly rule (1 = Monday); none: the one of the date.
        var days: Set<Int> = []
        /// The day of a monthly rule as MatDo writes it (`15`, `L`, `1x1`); empty: the one of the date.
        var monthPart = ""
        var fromDone = false
        var until: LocalDate?

        init() {}

        init?(_ rule: String?) {
            guard let r = Recurrence.parse(rule) else { return nil }
            every = r.every
            unit = r.kind == "x" ? "w" : r.kind
            days = r.kind == "x" ? [1, 2, 3, 4, 5] : Set(r.days)
            if r.kind == "m" {
                monthPart = r.lastDay ? "L" : r.nth.map { "\($0 == -1 ? "L" : String($0))x\(r.nthDay ?? 1)" } ?? r.monthDay.map(String.init) ?? ""
            }

            fromDone = r.fromDone
            until = r.until
        }

        /// The rule they make.
        var rule: String? {
            var r = Recurrence.Rule(kind: unit, every: every)
            if unit == "w" {
                r.days = days.sorted()
            }

            if unit == "m" && !monthPart.isEmpty {
                guard let parsed = Recurrence.parse("m:\(every):\(monthPart)") else { return nil }
                r = parsed
            }

            r.fromDone = fromDone
            r.until = until
            return Recurrence.isValid(r.description) ? r.description : nil
        }
    }

    let presets: [String]
    /// The rule chosen; nil: never.
    private(set) var rule: String?
    private(set) var isOwn: Bool
    private(set) var parts: Parts

    init(_ rule: String?, due: LocalDate) {
        presets = Recurrence.presets(due)
        self.rule = rule
        let parts = Parts(rule)
        self.parts = parts ?? Parts()
        isOwn = parts != nil && !presets.contains(rule ?? "")
    }

    /// Never, or a preset.
    mutating func choose(_ preset: String?) {
        isOwn = false
        rule = preset
    }

    /// The switch "Own rule": what stands below it counts at once. Switched off, a rule that is none of the presets goes – nothing on the page would show it
    /// any more.
    mutating func setOwn(_ on: Bool) {
        isOwn = on
        if on {
            rule = parts.rule ?? rule
        } else if let own = rule, !presets.contains(own) {
            rule = nil
        }
    }

    mutating func change(_ parts: Parts) {
        self.parts = parts
        rule = parts.rule ?? rule
    }
}
