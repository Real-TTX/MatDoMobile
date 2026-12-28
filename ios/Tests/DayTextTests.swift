import XCTest
@testable import MatDo

/// Days and times: whatever calendar the iPhone shows, and written the same way everywhere.
final class DayTextTests: XCTestCase {
    private let german = Locale(identifier: "de_DE")

    /// The dates of tasks are Gregorian on every device: "today" of an iPhone set to the Buddhist calendar was in the year 2569.
    func testTheDayIsTheGregorianOneOnEveryIPhone() {
        let moment = LocalDate(2026, 12, 22)!.date(time: LocalTime(14, 30))
        for identifier in [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura] {
            let device = Calendar(identifier: identifier)
            let day = LocalDate.today(moment, calendar: device)
            XCTAssertEqual(day.iso, "2026-12-22", "\(identifier)")
            XCTAssertEqual(LocalTime.now(moment, calendar: device), LocalTime(14, 30), "\(identifier)")
            XCTAssertEqual(day.date(calendar: device, time: LocalTime(14, 30)), moment, "\(identifier)")
            XCTAssertEqual(LocalDate(day.date(calendar: device), calendar: device), day, "\(identifier)")
        }
    }

    /// The language is the app's, the region and the clock are the iPhone's.
    func testAnIPhoneInEnglishIsNotAlwaysInAmerica() {
        let evening = LocalTime(18, 0)!
        func time(_ language: String, on device: String) -> String {
            let text = DayText.time(evening, locale: AppLanguage.locale(language: language, device: Locale(identifier: device)))
            // the space before PM is a narrow one on newer systems
            return text.replacingOccurrences(of: "\u{202F}", with: " ")
        }

        XCTAssertEqual(time("en", on: "en_DE"), "18:00")
        XCTAssertEqual(time("en", on: "en_GB"), "18:00")
        XCTAssertEqual(time("en", on: "en_US"), "6:00 PM")
        XCTAssertEqual(time("en", on: "en_US@hours=h23"), "18:00", "the 24-hour clock is switched on")
        XCTAssertEqual(time("de", on: "de_DE"), "18:00")
        func day(_ device: String) -> String {
            DayText.format(LocalDate(2026, 12, 22)!, "d MMM", locale: AppLanguage.locale(language: "en", device: Locale(identifier: device)))
        }

        XCTAssertEqual(day("en_GB"), "22 Dec")
        XCTAssertTrue(day("en_DE").hasPrefix("22"), "the day first, as iOS writes it there: \(day("en_DE"))")
        XCTAssertEqual(day("en_US"), "Dec 22")
    }

    /// "Erledigt" said 7:59 and the lists 08:00.
    func testATimeHasOneSpelling() {
        let time = LocalTime(7, 59)!
        let moment = LocalDate(2026, 12, 22)!.date(time: time)
        XCTAssertEqual(DayText.time(time, locale: german), "07:59")
        XCTAssertEqual(DayText.time(moment, locale: german), "07:59")
        XCTAssertTrue(DayText.moment(moment, locale: german).hasSuffix("07:59"), DayText.moment(moment, locale: german))
        XCTAssertTrue(DayText.moment(moment, locale: german).hasPrefix("22. Dez"), DayText.moment(moment, locale: german))
        // there is no 02:30 on the day on which the clocks go forward, but a task may have it
        XCTAssertEqual(DayText.time(LocalTime(2, 30)!, locale: german), "02:30")
    }
}
