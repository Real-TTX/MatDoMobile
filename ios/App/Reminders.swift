import Foundation
import UserNotifications

/// The local notifications: the tasks with a time – at that time or 10/30/60 minutes before (as MatDo's Einstellungen › Benachrichtigungen), with the actions
/// Erledigt and Morgen –, the daily overview at a time of the person's and the number on the icon: the tasks due today and overdue (only when the person
/// switched it on). What they say and when is `ReminderPlan`; here iOS gets it. The settings are this iPhone's (MatDo keeps those of its web push for itself).
@MainActor
final class Reminders {
    static let shared = Reminders()

    static let category = "task"
    static let doneAction = "done"
    static let tomorrowAction = "tomorrow"

    /// Minutes before the time of a task (0 = at the time).
    static let leadChoices = [0, 10, 30, 60]

    private let center: ReminderCenter
    private let stores: @MainActor () -> [ListStore]?
    private let settings: @MainActor () -> ReminderPlan.Settings
    private let now: () -> Date
    private let defaults: UserDefaults
    private var pending: Task<Void, Never>?
    private var running: Task<Void, Never>?
    private var isDue = false

    /// The app's; the tests bring their own of everything.
    /// - Parameter stores: the lists; nil before they are read: the reminders of a list that is not there yet would go.
    init(center: ReminderCenter? = nil,
         stores: @escaping @MainActor () -> [ListStore]? = { AppModel.shared.isLoaded ? Array(AppModel.shared.stores.values) : nil },
         settings: @escaping @MainActor () -> ReminderPlan.Settings = { Reminders.chosen },
         now: @escaping () -> Date = { Date() }, defaults: UserDefaults = AppGroup.defaults) {
        self.center = center ?? SystemReminderCenter()
        self.stores = stores
        self.settings = settings
        self.now = now
        self.defaults = defaults
    }

    // MARK: settings

    static var enabled: Bool {
        get { AppGroup.defaults.object(forKey: "reminders.enabled") as? Bool ?? true }
        set { AppGroup.defaults.set(newValue, forKey: "reminders.enabled") }
    }

    static var minutesBefore: Int {
        get { AppGroup.defaults.integer(forKey: "reminders.minutesBefore") }
        set { AppGroup.defaults.set(newValue, forKey: "reminders.minutesBefore") }
    }

    /// The daily overview (MatDo's "Tagesübersicht").
    static var digest: Bool {
        get { AppGroup.defaults.bool(forKey: "reminders.digest") }
        set { AppGroup.defaults.set(newValue, forKey: "reminders.digest") }
    }

    /// Its time, minutes after midnight (8:00 as MatDo).
    static var digestTime: LocalTime {
        get {
            let minutes = (AppGroup.defaults.object(forKey: "reminders.digestTime") as? Int ?? 8 * 60).clamped(0, 24 * 60 - 1)
            return LocalTime(minutes / 60, minutes % 60) ?? LocalTime(8, 0)!
        }
        set { AppGroup.defaults.set(newValue.minutes, forKey: "reminders.digestTime") }
    }

    static var badge: Bool {
        get { AppGroup.defaults.bool(forKey: "reminders.iconNumber") }
        set { AppGroup.defaults.set(newValue, forKey: "reminders.iconNumber") }
    }

    static var chosen: ReminderPlan.Settings {
        ReminderPlan.Settings(enabled: enabled, minutesBefore: minutesBefore, digest: digest ? digestTime : nil, badge: badge)
    }

    // MARK: iOS

    static func registerCategories() {
        let done = UNNotificationAction(identifier: doneAction, title: String(localized: "Mark done"), options: [])
        let tomorrow = UNNotificationAction(identifier: tomorrowAction, title: String(localized: "Tomorrow"), options: [])
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: category, actions: [done, tomorrow], intentIdentifiers: [])])
    }

    /// Asks once whether MatDo may remind (the question of the system).
    @discardableResult
    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }

        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    /// The person does not let MatDo notify: only iOS's settings change that.
    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    // MARK: planning

    /// Plans again a moment after the last change (a check-off, a sync).
    func scheduleSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            pending = nil
            await plan()
        }
    }

    /// Plans everything again and returns when iOS has it. One run after the other: an older one that is still at it would put back the reminder of a task that was
    /// checked off meanwhile.
    func plan() async {
        pending?.cancel()
        pending = nil
        isDue = true
        if running == nil {
            running = Task {
                while isDue {
                    isDue = false
                    await handOver()
                }

                running = nil
            }
        }

        await running?.value
    }

    private func handOver() async {
        guard let stores = self.stores() else { return }
        let now = self.now()
        let said = told(now, stores)
        let plan = ReminderPlan(stores.map(\.reminders), settings: settings(), now: now, said: Set(said.keys))
        let wanted = Set(plan.items.map(\.identifier))
        let waiting = Set(await center.pending().filter(ReminderPlan.isOurs))
        center.removePending(Array(waiting.subtracting(wanted)))
        var planned = said
        for item in plan.items {
            if !waiting.contains(item.identifier) {
                do {
                    try await center.add(item)
                } catch {
                    // not allowed: nothing was said then
                    continue
                }
            }

            if let subject = item.subject { planned[subject] = item.moment }
        }

        remember(planned)
        let outdated = await center.delivered().filter { entry in
            guard let subject = entry.subject else { return false }
            return !subject.isStill(stores.first { $0.connection.id == subject.list }?.task(subject.task))
        }
        center.removeDelivered(outdated.map(\.identifier))
        await center.setBadge(plan.badge)
    }

    // MARK: what was said

    private struct Told: Codable {
        let subject: ReminderSubject
        let moment: Date
    }

    /// The tasks iOS has reminded of whose time is still to come: with the minutes before they must not be said once more at that time.
    private func told(_ now: Date, _ stores: [ListStore]) -> [ReminderSubject: Date] {
        let kept = defaults.data(forKey: "reminders.planned").flatMap { try? JSONDecoder().decode([Told].self, from: $0) } ?? []
        var told: [ReminderSubject: Date] = [:]
        for entry in kept where entry.moment <= now && entry.subject.due.date(time: entry.subject.time) > now {
            var subject = entry.subject
            // MatDo gave the task its number meanwhile
            if let store = stores.first(where: { $0.connection.id == subject.list }) { subject.task = store.currentID(subject.task) }
            told[subject] = entry.moment
        }

        return told
    }

    private func remember(_ planned: [ReminderSubject: Date]) {
        defaults.set(try? JSONEncoder().encode(planned.map { Told(subject: $0.key, moment: $0.value) }), forKey: "reminders.planned")
    }
}

/// What the reminders need of iOS's notifications.
@MainActor
protocol ReminderCenter {
    /// The identifiers of the notifications that wait for their time.
    func pending() async -> [String]
    /// Those that lie in the notification centre.
    func delivered() async -> [(identifier: String, subject: ReminderSubject?)]
    func add(_ item: ReminderPlan.Item) async throws
    func removePending(_ identifiers: [String])
    func removeDelivered(_ identifiers: [String])
    func setBadge(_ number: Int) async
}

struct SystemReminderCenter: ReminderCenter {
    private var center: UNUserNotificationCenter { .current() }

    func pending() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func delivered() async -> [(identifier: String, subject: ReminderSubject?)] {
        await center.deliveredNotifications().map(\.request).map { ($0.identifier, ReminderSubject(identifier: $0.identifier, userInfo: $0.content.userInfo)) }
    }

    func add(_ item: ReminderPlan.Item) async throws {
        let content = UNMutableNotificationContent()
        if let badge = item.badge {
            content.badge = NSNumber(value: badge)
        } else {
            content.title = item.title
            content.body = item.body
            content.sound = .default
            content.threadIdentifier = item.subject?.list ?? "digest"
        }

        if let subject = item.subject {
            content.categoryIdentifier = Reminders.category
            content.userInfo = ["connection": subject.list, "task": subject.task]
        }

        let trigger = UNCalendarNotificationTrigger(dateMatching: ReminderPlan.trigger(item.moment), repeats: false)
        try await center.add(UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger))
    }

    func removePending(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(_ identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func setBadge(_ number: Int) async {
        try? await center.setBadgeCount(number)
    }
}
