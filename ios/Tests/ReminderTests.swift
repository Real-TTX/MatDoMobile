import UserNotifications
import XCTest
@testable import MatDo

/// What iOS is to remind of (`ReminderPlan`): the tasks, the settings and the time in, the notifications out.
final class ReminderPlanTests: XCTestCase {
    /// Monday 19 Oct 2026
    private let today = LocalDate(2026, 10, 19)!
    private let six = LocalTime(18, 0)!

    private func at(_ hour: Int, _ minute: Int = 0, on day: LocalDate? = nil) -> Date {
        (day ?? today).date(time: LocalTime(hour, minute))
    }

    private func task(_ content: String, _ due: LocalDate?, _ time: LocalTime? = nil) -> DoTask {
        var task = DoTask.new(content: content, projectId: "p", by: "test")
        task.dueDate = due
        task.dueTime = time
        return task
    }

    private func plan(_ tasks: [DoTask], _ settings: ReminderPlan.Settings = .init(), project: String = "Arbeit", now: Date,
                      said: Set<ReminderSubject> = []) -> ReminderPlan {
        ReminderPlan([ReminderPlan.List(id: "l", tasks: tasks, projects: ["p": project])], settings: settings, now: now, said: said)
    }

    func testATaskWithATimeIsSaidAtThatTime() throws {
        let call = task("Anna anrufen", today, six)
        let items = plan([call, task("Ohne Uhrzeit", today), task("Vorbei", today, LocalTime(8, 0))], now: at(17)).items
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.moment, at(18))
        XCTAssertEqual(item.title, "Anna anrufen")
        XCTAssertEqual(item.body, "Arbeit · " + DayText.time(six))
        XCTAssertEqual(item.subject, ReminderSubject(list: "l", task: call.id, due: today, time: six))
        XCTAssertNil(item.badge)
        XCTAssertTrue(plan([call], .init(enabled: false), now: at(17)).items.isEmpty)
    }

    /// iOS keeps a notification it already has: whatever changes about one must change its identifier.
    func testAnotherMomentOrAnotherTextIsAnotherNotification() throws {
        var call = task("Anna anrufen", today, six)
        func id(_ settings: ReminderPlan.Settings = .init(), project: String = "Arbeit", now: Date? = nil) throws -> String {
            try XCTUnwrap(plan([call], settings, project: project, now: now ?? at(9)).items.first?.identifier)
        }

        let first = try id()
        XCTAssertEqual(try id(now: at(12)), first, "nothing changed: the one that waits stays")
        var seen: Set<String> = [first]
        XCTAssertTrue(seen.insert(try id(.init(minutesBefore: 30))).inserted, "the minutes before")
        XCTAssertTrue(seen.insert(try id(.init(minutesBefore: 60))).inserted)
        XCTAssertTrue(seen.insert(try id(project: "Büro")).inserted, "the project it names")
        call.dueTime = LocalTime(19, 0)
        XCTAssertTrue(seen.insert(try id()).inserted, "the time")
        call.dueTime = six
        call.content = "Ben anrufen"
        XCTAssertTrue(seen.insert(try id()).inserted, "the title")
        call.content = "Anna anrufen"
        XCTAssertEqual(try id(), first)
    }

    func testTooLateForTheMinutesBeforeItIsSaidWhenItIsDue() throws {
        let call = task("Anna anrufen", today, six)
        let settings = ReminderPlan.Settings(minutesBefore: 30)
        XCTAssertEqual(plan([call], settings, now: at(17)).items.map(\.moment), [at(17, 30)])
        // written at a quarter to six
        let late = try XCTUnwrap(plan([call], settings, now: at(17, 45)).items.first)
        XCTAssertEqual(late.moment, at(18))
        // but not a second time after iOS said it at half past five
        let subject = try XCTUnwrap(late.subject)
        XCTAssertTrue(plan([call], settings, now: at(17, 45), said: [subject]).items.isEmpty)
        XCTAssertTrue(plan([call], settings, now: at(18)).items.isEmpty, "over")
    }

    func testTheOverviewSaysWhatIsDueOnEachDay() throws {
        let tasks = [task("Steuer", today.adding(days: -2)), task("Zahnarzt", today, LocalTime(9, 0)), task("Reifen", today.adding(days: 2))]
        func overviews(_ time: LocalTime, _ tasks: [DoTask], now: Date) -> [ReminderPlan.Item] {
            plan(tasks, .init(enabled: false, digest: time), now: now).items
        }

        let eight = LocalTime(8, 0)!
        let items = overviews(eight, tasks, now: at(7))
        XCTAssertEqual(items.map(\.moment), (0..<7).map { at(8, on: today.adding(days: $0)) })
        XCTAssertTrue(try XCTUnwrap(items.first).body.hasSuffix(": Steuer, Zahnarzt"))
        XCTAssertTrue(items[2].body.hasSuffix(": Steuer, Zahnarzt, Reifen"), "what is still open by then is overdue")
        XCTAssertNil(items[0].subject)
        XCTAssertEqual(overviews(eight, tasks, now: at(8)).first?.moment, at(8, on: today.adding(days: 1)), "today's is over")
        XCTAssertEqual(overviews(eight, [task("Reifen", today.adding(days: 2))], now: at(7)).first?.moment, at(8, on: today.adding(days: 2)), "no empty one")

        // another time or another text: another one
        let seven = overviews(LocalTime(7, 0)!, tasks, now: at(6))
        XCTAssertTrue(Set(seven.map(\.identifier)).isDisjoint(with: items.map(\.identifier)))
        var renamed = tasks
        renamed[1].content = "Kieferorthopäde"
        XCTAssertTrue(Set(overviews(eight, renamed, now: at(7)).map(\.identifier)).isDisjoint(with: items.map(\.identifier)))
    }

    /// The app does not run at midnight: iOS puts the number of the new day on the icon, without a word.
    func testTheNumberOnTheIconGoesOnAtMidnight() {
        let tasks = [task("Steuer", today.adding(days: -2)), task("Zahnarzt", today), task("Reifen", today.adding(days: 2)), task("Öl", today.adding(days: 2)),
                     task("Ohne Tag", nil)]
        let number = plan(tasks, .init(enabled: false, badge: true), now: at(12))
        XCTAssertEqual(number.badge, 2)
        XCTAssertEqual(number.items.map(\.moment), [today.adding(days: 2).date()], "only on a day that has another number")
        XCTAssertEqual(number.items.map(\.badge), [4])
        XCTAssertEqual(number.items.map(\.title), [""])
        let off = plan(tasks, .init(enabled: false), now: at(12))
        XCTAssertEqual(off.badge, 0)
        XCTAssertTrue(off.items.isEmpty)
    }

    /// iOS keeps 64 that wait and drops the rest without a word: the nearest of all kinds are the ones that count.
    func testTheNearestSixtyOfAllKindsWait() {
        let tasks = (0..<80).map { task("Aufgabe \($0)", today.adding(days: $0 / 10), LocalTime(10 + $0 % 10, 0)) }
        let items = plan(tasks, .init(digest: LocalTime(8, 0), badge: true), now: at(7)).items
        XCTAssertEqual(items.count, ReminderPlan.limit)
        XCTAssertLessThan(ReminderPlan.limit, 64)
        XCTAssertEqual(items.map(\.moment), items.map(\.moment).sorted())
        XCTAssertTrue(items.contains { $0.identifier.hasPrefix(ReminderPlan.digestPrefix) })
        XCTAssertTrue(items.contains { $0.identifier.hasPrefix(ReminderPlan.badgePrefix) })
        XCTAssertTrue(items.allSatisfy { ReminderPlan.isOurs($0.identifier) })
        XCTAssertEqual(Set(items.map(\.identifier)).count, items.count)
    }

    /// iOS reads the moment with the calendar of the iPhone: 2030 is 2573 in the Buddhist one.
    func testAnotherCalendarOfTheIPhoneWaitsForTheSameMoment() throws {
        let moment = LocalDate(2030, 5, 17)!.date(time: LocalTime(7, 30))
        for calendar in [Calendar(identifier: .gregorian), Calendar(identifier: .buddhist), Calendar(identifier: .japanese)] {
            let parts = ReminderPlan.trigger(moment, calendar: calendar)
            XCTAssertEqual(parts.year, 2030, "\(calendar.identifier)")
            XCTAssertEqual(parts.calendar?.identifier, calendar.identifier == .gregorian ? nil : .gregorian)
            XCTAssertEqual(UNCalendarNotificationTrigger(dateMatching: parts, repeats: false).nextTriggerDate(), moment, "\(calendar.identifier)")
        }
    }

    /// The day is in every notification, also in one that a version before put there and that still lies in the notification centre.
    func testANotificationSaysWhichDayItIsAbout() throws {
        let call = task("Anna anrufen", today, six)
        let item = try XCTUnwrap(plan([call], now: at(9)).items.first)
        let info: [AnyHashable: Any] = ["connection": "l", "task": call.id]
        let subject = ReminderSubject(identifier: item.identifier, userInfo: info)
        XCTAssertEqual(subject, item.subject)
        XCTAssertEqual(ReminderSubject(identifier: "task.l.\(call.id).2026-10-19T18:00.7", userInfo: info), item.subject)
        XCTAssertNil(ReminderSubject(identifier: "digest.2026-10-19.3.a,b,c", userInfo: [:]))

        XCTAssertEqual(subject?.isStill(call), true)
        XCTAssertEqual(subject?.isStill(task("Anna anrufen", today.adding(days: 1), six)), false, "it moved on")
        XCTAssertEqual(subject?.isStill(nil), false)
        var done = call
        done.isCompleted = true
        XCTAssertEqual(subject?.isStill(done), false)
    }
}

/// The plan handed over to iOS (`Reminders`), with a notification centre in memory.
@MainActor
final class RemindersTests: XCTestCase {
    private final class Center: ReminderCenter {
        var waiting: [String: ReminderPlan.Item] = [:]
        var shown: [(identifier: String, subject: ReminderSubject?)] = []
        var number: Int?
        var added: [ReminderPlan.Item] = []
        /// The person has not allowed notifications.
        var refuses = false
        /// Runs once while a plan waits for the answer of iOS.
        var meanwhile: (() async -> Void)?

        func pending() async -> [String] {
            let hook = meanwhile
            meanwhile = nil
            await hook?()
            return Array(waiting.keys)
        }

        func delivered() async -> [(identifier: String, subject: ReminderSubject?)] { shown }

        func add(_ item: ReminderPlan.Item) async throws {
            if refuses { throw UNError(.notificationsNotAllowed) }
            waiting[item.identifier] = item
            added.append(item)
        }

        func removePending(_ identifiers: [String]) { identifiers.forEach { waiting.removeValue(forKey: $0) } }
        func removeDelivered(_ identifiers: [String]) { shown.removeAll { identifiers.contains($0.identifier) } }
        func setBadge(_ number: Int) async { self.number = number }

        /// Time goes by: what was due lies in the notification centre.
        func deliver(until now: Date) {
            for item in waiting.values where item.moment <= now {
                waiting.removeValue(forKey: item.identifier)
                shown.append((item.identifier, item.subject))
            }
        }
    }

    /// Monday 19 Oct 2026
    private let today = LocalDate(2026, 10, 19)!
    private var folder: URL!
    private var suite: String!
    private var center: Center!
    private var settings = ReminderPlan.Settings()
    private var now = Date()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RemindersTests-\(UUID().uuidString)", isDirectory: true)
        suite = "RemindersTests-\(UUID().uuidString)"
        center = Center()
        settings = ReminderPlan.Settings()
        now = at(17)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date { today.date(time: LocalTime(hour, minute)) }

    private func store() -> ListStore {
        let store = ListStore(connection: Connection.local(name: "Mein iPhone"), session: FakeServerProtocol.session(), folder: folder, token: { nil })
        store.today = { self.today }
        store.now = { self.now }
        return store
    }

    private func reminders(_ store: ListStore?) -> Reminders {
        Reminders(center: center, stores: { store.map { [$0] } }, settings: { self.settings }, now: { self.now }, defaults: UserDefaults(suiteName: suite)!)
    }

    func testBeforeTheListsAreReadNothingIsTouched() async throws {
        let store = store()
        _ = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        await reminders(store).plan()
        XCTAssertEqual(center.waiting.count, 1)
        await reminders(nil).plan()
        XCTAssertEqual(center.waiting.count, 1, "iOS started the app before the iPhone was unlocked")
    }

    func testANewSettingReplacesWhatWaits() async throws {
        let store = store()
        _ = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        let reminders = reminders(store)
        await reminders.plan()
        XCTAssertEqual(center.waiting.values.map(\.moment), [at(18)])
        settings.minutesBefore = 30
        await reminders.plan()
        XCTAssertEqual(center.waiting.values.map(\.moment), [at(17, 30)])
        await reminders.plan()
        XCTAssertEqual(center.added.count, 2, "the same again adds nothing")
        settings.enabled = false
        settings.badge = true
        await reminders.plan()
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertEqual(center.number, 1)
    }

    /// A run that waits for iOS while the task is checked off must not put its reminder back.
    func testARunThatIsOverlappedDoesNotRemindOfWhatIsDone() async throws {
        let store = store()
        let call = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        let reminders = reminders(store)
        var second: Task<Void, Never>?
        center.meanwhile = {
            store.complete(call)
            second = Task { await reminders.plan() }
            for _ in 0..<20 { await Task.yield() }
        }
        await reminders.plan()
        await second?.value
        XCTAssertTrue(center.waiting.isEmpty)
    }

    func testWhatIsDoneOrMovedOnLeavesTheNotificationCentre() async throws {
        let store = store()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag um 17:30"))
        let call = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 17:40"))
        _ = try XCTUnwrap(store.quickAdd("Müll rausbringen heute um 17:50"))
        let reminders = reminders(store)
        await reminders.plan()
        now = at(18)
        center.deliver(until: now)
        center.shown.append(("digest.2026-10-19.x", nil))
        XCTAssertEqual(center.shown.count, 4)

        store.complete(pills)
        store.complete(call)
        await reminders.plan()
        XCTAssertEqual(Set(center.shown.map { $0.subject.flatMap { store.task($0.task)?.content } }), ["Müll rausbringen", nil], "the overview stays")
        XCTAssertEqual(center.waiting.values.map(\.subject?.due), [today.adding(days: 1)], "and the next day of the repeating one waits")
    }

    /// With 30 minutes before, half past five has said it: a change of the task or a new start of the app must not say it again at six.
    func testATaskIsNotSaidTwice() async throws {
        settings.minutesBefore = 30
        let store = store()
        let call = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        await reminders(store).plan()
        XCTAssertEqual(center.waiting.values.map(\.moment), [at(17, 30)])
        now = at(17, 40)
        center.deliver(until: now)

        store.update(call, ["content": "Anna zurückrufen"])
        await reminders(store).plan()
        XCTAssertTrue(center.waiting.isEmpty)
        // at another time it is another matter
        store.update(call, ["dueTime": "19:00"])
        await reminders(store).plan()
        XCTAssertEqual(center.waiting.values.map(\.moment), [at(18, 30)])
        // and what is written too late for the minutes before comes when it is due
        _ = try XCTUnwrap(store.quickAdd("Ofen ausschalten heute um 18 Uhr"))
        await reminders(store).plan()
        XCTAssertEqual(Set(center.waiting.values.map(\.moment)), [at(18), at(18, 30)])
    }

    func testWhatIOSRefusedWasNotSaid() async throws {
        settings.minutesBefore = 30
        let store = store()
        _ = try XCTUnwrap(store.quickAdd("Anna anrufen heute um 18 Uhr"))
        center.refuses = true
        await reminders(store).plan()
        center.refuses = false
        now = at(17, 45)
        await reminders(store).plan()
        XCTAssertEqual(center.waiting.values.map(\.moment), [at(18)])
    }
}
