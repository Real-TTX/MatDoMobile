import MatKit
import XCTest
@testable import MatDo

/// What the pages decide for themselves: whether the project shown is still there, what an empty page says, how much room the month has, the names of the
/// colours – and the demo list the tours are made with.
@MainActor
final class PageTests: XCTestCase {
    private func local() -> ListStore {
        ListStore(connection: Connection(id: "page-local", kind: .local, name: "Mein iPhone", server: "", accountName: nil), folder: nil, token: { nil })
    }

    func testThePageOfADeletedProjectOrLabelIsGone() throws {
        let store = local()
        let project = store.addProject(name: "Garten", color: "#299438")
        let label = store.addLabel(name: "draußen", color: "#808080")
        XCTAssertFalse(DoPage.project(project).isGone(from: store))
        XCTAssertFalse(DoPage.label(label).isGone(from: store))
        store.deleteProject(project)
        store.deleteLabel(label)
        XCTAssertTrue(DoPage.project(project).isGone(from: store))
        XCTAssertTrue(DoPage.label(label).isGone(from: store))
        XCTAssertFalse(DoPage.today.isGone(from: store))
        XCTAssertFalse(DoPage.projects.isGone(from: store))
    }

    func testOnlyAListWithoutAnyTaskOffersTheFirstOne() throws {
        let store = local()
        XCTAssertEqual(store.emptyText("Hier stehen Aufgaben mit Datum."), store.emptyText(nil), "how a task is made")
        XCTAssertNotNil(store.emptyText(nil))
        store.quickAdd("Müll")
        XCTAssertEqual(store.emptyText("Hier stehen Aufgaben mit Datum."), "Hier stehen Aufgaben mit Datum.")
        XCTAssertNil(store.emptyText(nil))
    }

    /// The list of a server that did not answer yet is not empty, it is not known.
    func testAListThatWasNeverReadDoesNotCountAsEmpty() async throws {
        let matdo = FakeMatDo()
        FakeServerProtocol.register(matdo, host: "page-matdo.test")
        defer { FakeServerProtocol.unregister(host: "page-matdo.test") }
        let store = ListStore(connection: Connection(id: "page-matdo", kind: .matdo, name: "Firma", server: "https://page-matdo.test", accountName: "Admin"),
                              session: FakeServerProtocol.session(), folder: nil, token: { "mdo_test" })
        matdo.offline = true
        await store.sync()
        XCTAssertTrue(store.isUnread)
        matdo.offline = false
        await store.sync()
        XCTAssertFalse(store.isUnread)
        matdo.offline = true
        await store.sync()
        XCTAssertFalse(store.isUnread, "it was read and has no tasks")
        XCTAssertFalse(local().isUnread)
    }

    /// The widths beside the sidebar: an iPad Pro 11" upright and across, there with a task open, a small window.
    func testTheMonthFitsTheRoomItHas() {
        func month(_ wide: Bool, _ width: CGFloat) -> [Bool] {
            let layout = ProjectCalendarView.MonthLayout(wide: wide, width: width)
            return [layout.isBeside, layout.hasTitles]
        }

        XCTAssertEqual(month(true, 510), [false, true], "upright: the day below the month, seven columns of 66 points")
        XCTAssertEqual(month(true, 890), [true, true])
        XCTAssertEqual(month(true, 720), [true, false])
        XCTAssertEqual(month(true, 400), [false, false])
        XCTAssertEqual(month(false, 440), [false, false], "the phone")
        XCTAssertEqual(month(true, 0), [false, false], "before it is measured")
    }

    /// The quick add marks what it read with the ground behind the words, as MatDo's web: the words themselves stay black on white.
    func testWhatWasReadStaysReadable() throws {
        let text = "Mama anrufen morgen"
        let styled = MarkedTextView.styled(text, marks: [ParsePreview.Mark(start: 13, length: 6, kind: .date)])
        XCTAssertEqual(styled.string, text)
        XCTAssertNotNil(styled.attribute(.backgroundColor, at: 13, effectiveRange: nil))
        XCTAssertNil(styled.attribute(.backgroundColor, at: 12, effectiveRange: nil))
        for place in [0, 13, 18] {
            XCTAssertEqual(styled.attribute(.foregroundColor, at: place, effectiveRange: nil) as? UIColor, .label)
        }
    }

    func testEveryColourOfThePaletteHasANameOfItsOwn() {
        let names = Format.colors.map(ColorChoice.name)
        XCTAssertFalse(names.contains { $0.hasPrefix("#") })
        XCTAssertEqual(Set(names).count, Format.colors.count)
        XCTAssertEqual(ColorChoice.name(of: "#D03D33"), ColorChoice.name(of: "#d03d33"))
        XCTAssertEqual(ColorChoice.name(of: "#123456"), "#123456", "one of another client")
    }

    /// The tours look for a task that was done today, whatever the time is.
    func testTheDemoListHasATaskOfTodayWheneverItStarts() throws {
        for minute in [1, 9 * 60, 23 * 60 + 59] {
            let today = LocalDate(2026, 12, 22)!
            let now = today.date().addingTimeInterval(Double(minute) * 60)
            let cloud = FakeCloud()
            DemoCloud.seed(cloud, today: today, now: now)
            let done = cloud.all("tasks").compactMap { DoTask(json: $0) }.filter(\.isCompleted)
            let days = Dictionary(uniqueKeysWithValues: done.map { ($0.content, $0.completions.first?.at.map { LocalDate($0) }) })
            XCTAssertEqual(days["Rechnung bezahlt"], today, "at minute \(minute)")
            XCTAssertEqual(days["Geschenk besorgt"], today.adding(days: -1), "at minute \(minute)")
            XCTAssertLessThanOrEqual(try XCTUnwrap(done.first { $0.content == "Rechnung bezahlt" }?.completedAt), now)
        }
    }
}
