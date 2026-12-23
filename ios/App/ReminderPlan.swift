import Foundation

/// The occurrence of a task that a notification speaks of. A repeating task is on its next day as soon as it is checked off: what is said of one day and
/// answered to it must never count for another.
struct ReminderSubject: Hashable, Codable, Sendable {
    let list: String
    var task: String
    let due: LocalDate
    let time: LocalTime
}

extension ReminderSubject {
    /// Read back from a notification: the list and the task are in its `userInfo`, the day and the time in its identifier – in one of an older version of the app
    /// at the same place.
    init?(identifier: String, userInfo: [AnyHashable: Any]) {
        let parts = identifier.split(separator: ".")
        guard let list = userInfo["connection"] as? String, let task = userInfo["task"] as? String, parts.count > 3 else { return nil }
        let moment = parts[parts.count - 2].split(separator: "T")
        guard moment.count == 2, let due = LocalDate(iso: String(moment[0])), let time = LocalTime(text: String(moment[1])) else { return nil }
        self.init(list: list, task: task, due: due, time: time)
    }

    /// The task is still open on that day and at that time.
    func isStill(_ task: DoTask?) -> Bool {
        guard let task, !task.isCompleted else { return false }
        return task.dueDate == due && task.dueTime == time
    }
}

/// What iOS is to remind of, worked out from the lists alone: the tasks with a time, the daily overview, the number on the icon. `Reminders` hands it over.
struct ReminderPlan {
    /// As the person wants it (Settings › Notifications).
    struct Settings {
        var enabled = true
        /// Minutes before the time of a task.
        var minutesBefore = 0
        /// The time of the daily overview (nil: none).
        var digest: LocalTime?
        /// The number on the icon.
        var badge = false
    }

    struct List {
        let id: String
        /// The open tasks this iPhone reminds of.
        let tasks: [DoTask]
        /// The names of the projects, by their ids.
        let projects: [String: String]
    }

    struct Item: Equatable {
        let identifier: String
        let moment: Date
        var title = ""
        var body = ""
        /// The task to answer to (none: the overview).
        var subject: ReminderSubject?
        /// Only a new number on the icon: no words, no sound.
        var badge: Int?
    }

    static let taskPrefix = "task."
    static let digestPrefix = "digest."
    static let badgePrefix = "badge."
    /// iOS keeps 64 notifications of an app that wait for their time, of all kinds together, and drops the rest.
    static let limit = 60
    /// How far ahead the overview and the number are worked out.
    private static let days = 7

    /// The nearest first.
    let items: [Item]
    /// The number on the icon now.
    let badge: Int

    /// - Parameter said: what iOS has reminded of already.
    init(_ lists: [List], settings: Settings, now: Date, said: Set<ReminderSubject> = [], limit: Int = ReminderPlan.limit) {
        let today = LocalDate.today(now)
        var items = settings.enabled ? lists.flatMap { list in list.tasks.compactMap { Self.reminder($0, of: list, settings.minutesBefore, now, said) } } : []

        let dated = ListIndex.inDueOrder(lists.flatMap(\.tasks).filter { $0.dueDate != nil })
        // what is due on a day, the overdue tasks too
        func due(_ day: LocalDate) -> ArraySlice<DoTask> { dated.prefix { task in task.dueDate.map { $0 <= day } ?? false } }
        if let time = settings.digest {
            // one for each day, none for an empty one
            items += (0..<Self.days).compactMap { offset in
                let day = today.adding(days: offset)
                return Self.overview(due(day), day, day.date(time: time), now)
            }
        }

        badge = settings.badge ? due(today).count : 0
        if settings.badge {
            // the app does not run at midnight: iOS changes the number, on each day that has another one than the day before
            var shown = badge
            for offset in 1...Self.days {
                let day = today.adding(days: offset)
                let number = due(day).count
                guard number != shown else { continue }
                shown = number
                items.append(Item(identifier: "\(Self.badgePrefix)\(day.iso).\(number)", moment: day.date(), badge: number))
            }
        }

        self.items = Array(items.sorted { ($0.moment, $0.identifier) < ($1.moment, $1.identifier) }.prefix(limit))
    }

    private static func reminder(_ task: DoTask, of list: List, _ minutesBefore: Int, _ now: Date, _ said: Set<ReminderSubject>) -> Item? {
        guard let due = task.dueDate, let time = task.dueTime else { return nil }
        let subject = ReminderSubject(list: list.id, task: task.id, due: due, time: time)
        let moment = due.date(time: time)
        var at = moment.addingTimeInterval(-Double(minutesBefore) * 60)
        if at <= now {
            // too late for the minutes before: "call at 6 pm", written at a quarter to six – then when it is due, unless iOS has said it already
            guard moment > now, !said.contains(subject) else { return nil }
            at = moment
        }

        let body = [list.projects[task.projectId ?? ""], DayText.time(time)].compactMap { $0 }.joined(separator: " · ")
        return Item(identifier: "\(taskPrefix)\(list.id).\(task.id).\(due.iso)T\(time.text).\(mark(at, task.content, body))", moment: at,
                    title: task.content, body: body, subject: subject)
    }

    private static func overview(_ due: ArraySlice<DoTask>, _ day: LocalDate, _ at: Date, _ now: Date) -> Item? {
        guard at > now, !due.isEmpty else { return nil }
        let title = String(localized: "Today in MatDo")
        let body = String(localized: "\(due.count) tasks") + ": " + due.prefix(4).map(\.content).joined(separator: ", ") + (due.count > 4 ? " …" : "")
        return Item(identifier: "\(digestPrefix)\(day.iso).\(mark(at, title, body))", moment: at, title: title, body: body)
    }

    /// When a notification comes and what it says, as the end of its identifier: another time or another text is another notification, and the one that waits goes
    /// (`Reminders` adds only those iOS does not have). Swift's own hash is another one after each start.
    private static func mark(_ moment: Date, _ text: String...) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in ([String(Int(moment.timeIntervalSince1970))] + text).joined(separator: "\n").utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }

        return String(hash, radix: 36)
    }

    /// The moment as iOS waits for it: the clock on the wall, whatever the time zone is by then.
    /// - Parameter calendar: the device's.
    static func trigger(_ moment: Date, calendar: Calendar = .current) -> DateComponents {
        var parts = calendar.gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        parts.second = 0
        if calendar.identifier != .gregorian {
            // iOS reads the parts with the device's calendar unless they name one: 2026 is long over in the Buddhist one
            parts.calendar = calendar.gregorian
        }

        return parts
    }

    static func isOurs(_ identifier: String) -> Bool {
        [taskPrefix, digestPrefix, badgePrefix].contains { identifier.hasPrefix($0) }
    }
}

extension ListStore {
    /// What this iPhone reminds of and counts on its icon: the person's own open tasks (`isMine`), none of an archived project – as MatDo's notifications.
    var reminders: ReminderPlan.List {
        ReminderPlan.List(id: connection.id,
                          tasks: index.open.filter { task in isMine(task) && index.projectsByID[task.projectId ?? ""]?.isArchived != true },
                          projects: index.projectsByID.mapValues { $0.isInbox ? String(localized: "Inbox") : $0.name })
    }
}
