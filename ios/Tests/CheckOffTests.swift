import XCTest
@testable import MatDo

/// The check on the circle: a repeating task is open again at once, on its next day – a second tap must not take that one, too.
@MainActor
final class CheckOffTests: XCTestCase {
    /// Monday 19 Oct 2026
    private let today = LocalDate(2026, 10, 19)!
    private var now = Date()

    override func setUp() async throws {
        now = today.date(time: LocalTime(9, 0))
    }

    private func local() -> ListStore {
        let store = ListStore(connection: Connection.local(name: "Mein iPhone"), session: FakeServerProtocol.session(), folder: nil, token: { nil })
        store.today = { self.today }
        store.now = { self.now }
        return store
    }

    func testADoubleTapIsOneCheckOff() throws {
        let store = local()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        store.complete(pills)
        now += 0.3
        store.complete(pills)
        XCTAssertEqual(store.task(pills)?.dueDate, today.adding(days: 1))
        XCTAssertEqual(store.task(pills)?.completions.count, 1)

        // two seconds later it is meant
        now += 2
        store.complete(pills)
        XCTAssertEqual(store.task(pills)?.dueDate, today.adding(days: 2))
        XCTAssertEqual(store.task(pills)?.completions.count, 2)
    }

    func testOnlyTheSecondTapOnTheSameTaskIsIgnored() throws {
        let store = local()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        let plants = try XCTUnwrap(store.quickAdd("Blumen gießen jeden Tag"))
        store.complete(pills)
        store.complete(plants)
        XCTAssertEqual(store.task(plants)?.completions.count, 1, "one after the other, quickly")
        store.reopen(plants)
        XCTAssertEqual(store.task(plants)?.dueDate, today)
        store.complete(plants)
        XCTAssertEqual(store.task(plants)?.dueDate, today.adding(days: 1), "taken back and done again")
    }

    func testADoubleTapSendsMatDoOneCheckOff() async throws {
        let matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: "checks.matdo.test")
        defer { FakeServerProtocol.unregister(host: "checks.matdo.test") }
        let pills = matdo.addTask("Tabletten nehmen", due: today, repeats: "d:1")
        let connection = Connection(id: "checks", kind: .matdo, name: "Firma", server: "https://checks.matdo.test", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        store.now = { self.now }
        await store.sync()
        store.complete(pills)
        store.complete(pills)
        XCTAssertEqual(store.pending, 1)
        await store.sync()
        XCTAssertEqual(matdo.count("/complete"), 1)
        XCTAssertEqual(matdo.task(pills)?.dueDate, today.adding(days: 1))
    }

    /// The page still shows today, and somebody else was faster: the next day is not the one that was tapped.
    func testOnlyTheDayThatIsShownIsCheckedOff() async throws {
        let store = local()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        let shown = store.task(pills)?.dueDate
        store.complete(pills)
        now += 5
        await TaskCheck().complete(pills, shown: shown, in: store)?.value
        XCTAssertEqual(store.task(pills)?.dueDate, today.adding(days: 1))
        XCTAssertEqual(store.task(pills)?.completions.count, 1)

        await TaskCheck().complete(pills, shown: today.adding(days: 1), in: store)?.value
        XCTAssertEqual(store.task(pills)?.completions.count, 2)
        // a task without a date is checked off as ever
        let milk = try XCTUnwrap(store.quickAdd("Milch kaufen"))
        await TaskCheck().complete(milk, shown: nil, in: store)?.value
        XCTAssertEqual(store.task(milk)?.isCompleted, true)
    }

    /// "Reschedule" of the overdue tasks: one was checked off while its sheet was open, one is done for good, one was planned elsewhere – only the other goes.
    func testReschedulingLeavesWhatWentOnMeanwhile() throws {
        let store = local()
        let yesterday = today.adding(days: -1)
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jede Woche"))
        let ids = try [pills] + ["Bericht", "Milch kaufen", "Anna anrufen"].map { try XCTUnwrap(store.quickAdd($0)) }
        for id in ids { store.update(id, ["dueDate": .string(yesterday.iso)]) }
        let shown = ids.compactMap(store.task)
        XCTAssertEqual(shown.count, 4)

        store.complete(ids[0])
        store.complete(ids[2])
        store.setDue(ids[3], today.adding(days: 3))
        let next = store.task(pills)?.dueDate
        XCTAssertGreaterThan(try XCTUnwrap(next), today)
        store.reschedule(shown, to: today)
        XCTAssertEqual(store.task(pills)?.dueDate, next)
        XCTAssertEqual(store.task(ids[1])?.dueDate, today)
        XCTAssertEqual(store.task(ids[2])?.dueDate, yesterday)
        XCTAssertEqual(store.task(ids[3])?.dueDate, today.adding(days: 3))
    }

    /// The cleaning plan is as old as its last answer; the list knows what was checked off since.
    func testATurnOfTheCleaningPlanIsDoneOnce() async throws {
        let matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: "plan.matdo.test")
        defer { FakeServerProtocol.unregister(host: "plan.matdo.test") }
        let bath = matdo.addTask("Bad putzen", due: today, repeats: "w:1:1")
        let connection = Connection(id: "plan", kind: .matdo, name: "Firma", server: "https://plan.matdo.test", accountName: "Admin")
        let store = ListStore(connection: connection, session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        store.today = { self.today }
        store.now = { self.now }
        await store.sync()
        matdo.offline = true

        func entry(_ date: LocalDate, isNext: Bool = true, done: Bool = false, task: String? = nil) -> TeamPlan.Entry {
            TeamPlan.Entry(taskId: task ?? bath, content: "Bad putzen", projectName: "Haushalt", date: date, isNext: isNext, done: done)
        }

        XCTAssertEqual(entry(today).turn(in: store), .open)
        XCTAssertEqual(entry(today.adding(days: 7), isNext: false).turn(in: store), .other)
        XCTAssertEqual(entry(today, done: true).turn(in: store), .done)
        XCTAssertEqual(entry(today, task: "999").turn(in: store), .other)
        await TaskCheck().complete(bath, shown: today, in: store)?.value
        XCTAssertEqual(entry(today).turn(in: store), .done)
        now += 2
        await TaskCheck().complete(bath, shown: today, in: store)?.value
        XCTAssertEqual(store.pending, 1)
        XCTAssertEqual(store.task(bath)?.dueDate, today.adding(days: 7))
    }

    /// "Done" in a schedule sheet that was open while the task went on: nothing was changed there, and the old day does not come back.
    func testAScheduleSheetWithoutAChangeSendsNothing() throws {
        let store = local()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        let opened = try XCTUnwrap(store.task(pills))
        store.complete(pills)
        let current = try XCTUnwrap(store.task(pills))
        XCTAssertEqual(Schedule.changes(current, to: DueValue(opened)), ["dueDate": .string(today.iso)], "why the sheet keeps the task it was opened with")
        store.update(pills, Schedule.changes(opened, to: DueValue(opened)))
        XCTAssertEqual(store.task(pills)?.dueDate, today.adding(days: 1))
    }

    /// The circle fills, and the store has it a moment later: every place that shows a task uses this one check.
    func testWhileTheCircleFillsNothingElseIsChecked() async throws {
        let store = local()
        let pills = try XCTUnwrap(store.quickAdd("Tabletten nehmen jeden Tag"))
        let check = TaskCheck()
        var closed = 0
        let first = check.complete(pills, in: store) { closed += 1 }
        XCTAssertTrue(check.isRunning)
        // long enough for the store's own guard to be over
        now += 5
        XCTAssertNil(check.complete(pills, in: store) { closed += 1 })
        check.toggle(try XCTUnwrap(store.task(pills)), in: store)
        await first?.value
        XCTAssertFalse(check.isRunning)
        XCTAssertEqual(store.task(pills)?.completions.count, 1)
        XCTAssertEqual(closed, 1)
        now += 5
        await check.complete(pills, in: store)?.value
        XCTAssertEqual(store.task(pills)?.completions.count, 2)
    }
}
