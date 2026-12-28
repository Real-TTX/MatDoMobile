import MatKit
import XCTest
@testable import MatDo

/// The timeline of the day and how long a task takes: what the store sends for a move, what the text, the buttons and the sheet make of a length. (The layout
/// itself: `DomainFixtureTests`, the cases of MatDo.)
@MainActor
final class DayTimelineTests: XCTestCase {
    private var matdo: FakeMatDo!
    private let host = "day.matdo.test"
    private let today = LocalDate(2026, 10, 19)!
    private let nine = LocalTime(9, 0)!
    private let two = LocalTime(14, 0)!
    /// The clock of the lists: "15 Uhr" is today whenever the tests run.
    private var ten: Date { today.date(time: LocalTime(10, 0)!) }

    override func setUp() async throws {
        matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: host)
    }

    override func tearDown() async throws {
        FakeServerProtocol.unregister(host: host)
    }

    private func store() -> ListStore {
        let connection = Connection(id: "day", kind: .matdo, name: "Firma", server: "https://\(host)", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        store.now = { self.ten }
        return store
    }

    private func local() -> ListStore {
        let store = ListStore(connection: .local(name: "Mein iPhone"), folder: nil, token: { nil })
        store.today = { self.today }
        store.now = { self.ten }
        return store
    }

    private func task(_ content: String = "Bericht", due: LocalDate? = nil, time: LocalTime? = nil, minutes: Int? = nil, rule: String? = nil) -> DoTask {
        var task = DoTask.new(content: content, projectId: "p", by: "test")
        task.dueDate = due ?? today
        task.dueTime = time
        task.durationMinutes = minutes
        task.recurrence = rule
        return task
    }

    // MARK: the fields

    func testAMovedOccurrenceCountsOnlyOnItsDay() {
        var pills = task("Tabletten", time: nine, rule: "d:1")
        XCTAssertEqual(pills.time, nine)
        let moved = pills.planned(on: today, at: two)
        XCTAssertEqual(moved.dueTime, nine, "its own time stays")
        XCTAssertEqual(moved.plannedAt?.text, "2026-10-19T14:00")
        XCTAssertEqual(moved.time, two)
        XCTAssertTrue(moved.isPlannedOnce)
        XCTAssertNil(moved.planned(on: today, at: nine).plannedAt, "back at its own time")
        XCTAssertEqual(moved.planned(on: today, at: nil).time, nine, "out of the timeline: its own time again")

        pills = moved
        pills.dueDate = today.adding(days: 1)
        XCTAssertEqual(pills.time, nine, "the next occurrence is at its own time")
        pills.dueDate = today
        pills.recurrence = nil
        XCTAssertEqual(pills.time, nine, "a task that does not repeat has one time")
    }

    func testALengthOutsideOfADayIsNone() {
        var t = task()
        for (value, expect) in [(0, nil), (1, 1), (1440, 1440), (1441, nil), (-5, nil)] as [(Int, Int?)] {
            t.fields["durationMinutes"] = .int(Int64(value))
            XCTAssertEqual(t.durationMinutes, expect, "\(value)")
        }
    }

    func testTheSheetKeepsTheLengthAndEndsTheMoveOfOneOccurrence() {
        let moved = task(time: nine, minutes: 45, rule: "d:1").planned(on: today, at: two)
        XCTAssertEqual(Schedule.changes(moved, to: DueValue(moved)), [:], "nothing changed")
        XCTAssertEqual(Schedule.changes(moved, to: DueValue(date: today, time: nine, rule: "d:1", minutes: 60)), ["durationMinutes": 60], "only its length")
        let later = Schedule.changes(moved, to: DueValue(date: today, time: LocalTime(10, 0), rule: "d:1", minutes: 45))
        XCTAssertEqual(later["dueTime"], "10:00")
        XCTAssertEqual(later["plannedAt"], .null)
        XCTAssertNil(later["durationMinutes"])
        XCTAssertEqual(Schedule.moved(moved, to: nil), DueValue(minutes: 45), "without a date it still takes that long")
    }

    func testARepeatingTaskMovedOnTheCalendarLeavesItsMoveBehind() {
        var data = ListData()
        let moved = task(time: nine, rule: "d:1").planned(on: today, at: two)
        data.tasks[moved.id] = moved
        _ = data.complete(moved.id, today: today, by: "Anna", device: "test")
        XCTAssertEqual(data.tasks[moved.id]?.dueDate, today.adding(days: 1))
        XCTAssertEqual(data.tasks[moved.id]?.time, nine)
    }

    // MARK: the store

    func testPlanningSendsTheTimeOrOnlyThisOccurrence() async throws {
        let store = store()
        let report = matdo.addTask("Bericht", project: "2")
        await store.sync()
        XCTAssertEqual(store.plan(report, on: today, at: nine), ListStore.Planned())
        XCTAssertNil(store.plan(report, on: today, at: nine), "nothing changed")
        await store.sync()
        XCTAssertEqual(matdo.task(report)?.dueDate, today)
        XCTAssertEqual(matdo.task(report)?.dueTime, nine)

        store.update(report, ["recurrence": "d:1"])
        XCTAssertEqual(store.plan(report, on: today, at: two), ListStore.Planned(once: true))
        await store.sync()
        XCTAssertEqual(matdo.task(report)?.dueTime, nine)
        XCTAssertEqual(matdo.task(report)?.plannedAt?.text, "2026-10-19T14:00")
    }

    func testATaskOfATeamNobodyHasBecomesTheOneOfWhoPlansIt() async throws {
        let store = store()
        let team = matdo.addProject("Putzplan", team: true)
        let free = matdo.addTask("Küche", project: team)
        await store.sync()
        XCTAssertEqual(store.plan(free, on: today, at: nil), ListStore.Planned(), "a date alone takes nothing")
        XCTAssertNil(store.task(free)?.assigneeId)
        XCTAssertEqual(store.plan(free, on: today, at: nine), ListStore.Planned(taken: true))
        XCTAssertEqual(store.task(free)?.assigneeId, store.me?.id)
        XCTAssertNotNil(store.me?.id)
    }

    // MARK: the quick add

    func testAMatDoThatKeepsNoLengthLeavesTheWordsInTheTitle() async throws {
        let store = store()
        await store.sync()
        XCTAssertTrue(store.plansDays)
        XCTAssertEqual(store.localParse("Bericht 30 Min.").durationMinutes, 30)

        matdo.keepsDurations = false
        let old = self.store()
        await old.sync()
        XCTAssertFalse(old.plansDays)
        XCTAssertEqual(old.localParse("Bericht 30 Min.").title, "Bericht 30 Min.")
        XCTAssertNil(old.localParse("Bericht 30 Min.").durationMinutes)
        XCTAssertTrue(local().plansDays, "a list on this iPhone keeps every field")
    }

    func testAFreeTimeOfTheTimelineLosesAgainstTheText() async throws {
        let store = store()
        await store.sync()
        let free = QuickDefaults(dueDate: today, dueTime: two)
        for (text, date, time) in [("Lesen", today, two), ("Lesen um 15 Uhr", today, LocalTime(15, 0)!), ("Lesen morgen", today.adding(days: 1), nil)] as [(String, LocalDate, LocalTime?)] {
            let id = try XCTUnwrap(store.quickAdd(text, defaults: free))
            XCTAssertEqual(store.task(id)?.dueDate, date, text)
            XCTAssertEqual(store.task(id)?.dueTime, time, text)
            await store.sync()
            let sent = try XCTUnwrap(store.task(store.currentID(id)), text)
            XCTAssertEqual(sent.dueDate, date, text)
            XCTAssertEqual(sent.dueTime, time, text)
        }
    }

    func testTheButtonsKeepTheLengthOfTheText() {
        let read = task(due: today, time: nine, minutes: 90)
        var choices = QuickChoices(due: DueValue(date: today.adding(days: 1), time: two))
        XCTAssertEqual(choices.disabled, [.date, .time, .recurrence], "what the text says of the length still counts")
        XCTAssertNil(choices.changes(read)["durationMinutes"])
        choices.due?.minutes = 30
        choices.minutesChosen = true
        XCTAssertEqual(choices.disabled, [.date, .time, .recurrence, .duration])
        XCTAssertEqual(choices.changes(read)["durationMinutes"], 30)
    }

    // MARK: reminders

    func testAReminderIsAtTheTimeOfThisOccurrence() throws {
        let pills = task("Tabletten", time: nine, rule: "d:1").planned(on: today, at: two)
        let plan = ReminderPlan([ReminderPlan.List(id: "l", tasks: [pills], projects: [:])], settings: .init(), now: today.date(time: LocalTime(8, 0)))
        XCTAssertEqual(plan.items.first?.moment, today.date(time: two))
    }

    // MARK: the words

    func testASpanSaysTheHalfOfTheDayOnce() {
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(DayText.span(nine, 90, locale: german), "09:00–10:30")
        XCTAssertEqual(DayText.span(nine, nil, locale: german), "09:00")
        XCTAssertEqual(DayText.span(LocalTime(23, 30)!, 60, locale: german), "23:30–00:30")
        // the space before AM/PM is a narrow one
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(plain(DayText.span(two, 90, locale: english)), "2:00–3:30 PM")
        XCTAssertEqual(plain(DayText.span(LocalTime(11, 30)!, 60, locale: english)), "11:30 AM–12:30 PM")
        XCTAssertEqual(plain(DayText.hour(two, locale: english)), "2 PM")
        XCTAssertEqual(DayText.hour(two, locale: german), "14:00")
    }
}
