import MatDoFixtures
import XCTest
@testable import MatDo

/// The shared fixtures of MatDo's domain (MatDo `src/MatDo.Domain/Fixtures`, the package `MatDoFixtures` taken by its commit in `project.yml`): the
/// Swift port of the parser and the repetitions must give exactly the answers of the C# package MatDo.Domain, which passes the same files. A failing case
/// here means the port has drifted from MatDo – change the port (or, for a deliberate change, MatDo.Domain first, then raise the commit here).
final class DomainFixtureTests: XCTestCase {
    // MARK: quick add

    func testQuickAddFixtures() throws {
        let file = try json("quickadd")
        let base = try XCTUnwrap(file["context"] as? [String: Any])
        let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 100)
        for (index, item) in cases.enumerated() {
            let text = try XCTUnwrap(item["text"] as? String)
            var context = base
            for (key, value) in item["context"] as? [String: Any] ?? [:] {
                context[key] = value
            }
            let expect = try XCTUnwrap(item["expect"] as? [String: Any])
            let r = QuickAddParser.parse(text, try parseContext(context))
            let label = "quickadd[\(index)] \"\(text)\""
            XCTAssertEqual(r.title, expect["title"] as? String, label)
            XCTAssertEqual(r.project, expect["project"] as? String, label)
            XCTAssertEqual(r.projectIsNew, expect["projectIsNew"] as? Bool ?? false, label)
            XCTAssertEqual(r.section, expect["section"] as? String, label)
            XCTAssertEqual(r.labels, expect["labels"] as? [String] ?? [], label)
            XCTAssertEqual(r.priority, expect["priority"] as? Int, label)
            XCTAssertEqual(r.dueDate?.iso, expect["dueDate"] as? String, label)
            XCTAssertEqual(r.dueTime?.text, expect["dueTime"] as? String, label)
            XCTAssertEqual(r.recurrence, expect["recurrence"] as? String, label)
            XCTAssertEqual(r.recurrenceText, expect["recurrenceText"] as? String, label)
            XCTAssertEqual(r.deadline?.iso, expect["deadline"] as? String, label)
            XCTAssertEqual(r.description, expect["description"] as? String, label)
            let tokens = (expect["tokens"] as? [[String: Any]] ?? []).map {
                "\($0["kind"] as? String ?? "")@\($0["start"] as? Int ?? -1)+\($0["length"] as? Int ?? -1) \($0["text"] as? String ?? "")"
            }
            XCTAssertEqual(r.tokens.map { "\($0.kind.rawValue)@\($0.start)+\($0.length) \($0.text)" }, tokens, label)
        }
    }

    // MARK: repetitions

    func testRecurrenceFixtures() throws {
        let file = try json("recurrence")
        for item in try XCTUnwrap(file["nextDue"] as? [[String: Any]]) {
            let rule = try XCTUnwrap(item["rule"] as? String)
            let due = (item["due"] as? String).flatMap { LocalDate(iso: $0) }
            let today = try XCTUnwrap((item["today"] as? String).flatMap { LocalDate(iso: $0) })
            XCTAssertEqual(Recurrence.nextDue(rule, due: due, today: today)?.iso, item["expect"] as? String, "nextDue \(rule) \(due?.iso ?? "-") \(today.iso)")
        }
        for item in try XCTUnwrap(file["firstOnOrAfter"] as? [[String: Any]]) {
            let rule = try XCTUnwrap(item["rule"] as? String)
            let start = try XCTUnwrap((item["start"] as? String).flatMap { LocalDate(iso: $0) })
            XCTAssertEqual(Recurrence.firstOnOrAfter(rule, start).iso, item["expect"] as? String, "firstOnOrAfter \(rule) \(start.iso)")
        }
        // the words follow the language the tests run in (that of the simulator), as MatDo's texts
        let german = Bundle.main.preferredLocalizations.first == "de"
        for item in try XCTUnwrap(file["rules"] as? [[String: Any]]) {
            let rule = try XCTUnwrap(item["rule"] as? String)
            let valid = try XCTUnwrap(item["valid"] as? Bool)
            XCTAssertEqual(Recurrence.isValid(rule), valid, "valid \(rule)")
            XCTAssertEqual(Recurrence.parse(rule).map { "\($0)" }, item["text"] as? String, "text \(rule)")
            if valid, let words = item[german ? "de" : "en"] as? String {
                XCTAssertEqual(RecurrenceText.describe(rule, locale: Locale(identifier: german ? "de" : "en")), words, "describe \(rule)")
            }
        }
        for item in try XCTUnwrap(file["monthParts"] as? [[String: Any]]) {
            let due = try XCTUnwrap((item["due"] as? String).flatMap { LocalDate(iso: $0) })
            XCTAssertEqual(Recurrence.monthParts(due), item["parts"] as? [String], "monthParts \(due.iso)")
        }
    }

    // MARK: the calendar of a project (MatDo.Domain 1.1)

    func testCalendarFixtures() throws {
        let file = try json("calendar")
        func day(_ value: Any?) throws -> LocalDate { try XCTUnwrap((value as? String).flatMap { LocalDate(iso: $0) }) }
        func mode(_ value: Any?) -> ProjectCalendar.Mode { ProjectCalendar.Mode(rawValue: value as? String ?? "") ?? .month }

        for item in try XCTUnwrap(file["periods"] as? [[String: Any]]) {
            let range = ProjectCalendar.range(mode(item["mode"]), try day(item["anchor"]))
            XCTAssertEqual(range.from.iso, item["from"] as? String, "range \(item)")
            XCTAssertEqual(range.to.iso, item["to"] as? String, "range \(item)")
        }
        for item in try XCTUnwrap(file["steps"] as? [[String: Any]]) {
            let by = try XCTUnwrap(item["by"] as? Int)
            XCTAssertEqual(ProjectCalendar.step(mode(item["modeOf"]), try day(item["anchor"]), by: by).iso, item["expect"] as? String, "step \(item)")
        }
        for item in try XCTUnwrap(file["weekNumbers"] as? [[String: Any]]) {
            XCTAssertEqual(ProjectCalendar.weekNumber(try day(item["day"])), item["week"] as? Int, "week \(item)")
        }
        for item in try XCTUnwrap(file["occurrences"] as? [[String: Any]]) {
            let due = (item["due"] as? String).flatMap { LocalDate(iso: $0) }
            let dates = ProjectCalendar.occurrences(item["rule"] as? String, due: due, from: try day(item["from"]), to: try day(item["to"]))
            XCTAssertEqual(dates.map(\.iso), item["expect"] as? [String], "occurrences \(item)")
        }

        let taskData = try JSONSerialization.data(withJSONObject: try XCTUnwrap(file["tasks"]))
        let tasks = try JSONDecoder().decode([DoTask].self, from: taskData)
        for item in try XCTUnwrap(file["days"] as? [[String: Any]]) {
            let days = ProjectCalendar.days(mode(item["mode"]), anchor: try day(item["anchor"]), today: try day(item["today"]), tasks: tasks)
            let expect = try XCTUnwrap(item["expect"] as? [[String: Any]])
            XCTAssertEqual(days.count, expect.count, "days \(item["mode"] ?? "") \(item["anchor"] ?? "")")
            for (got, want) in zip(days, expect) {
                let label = "day \(want["date"] ?? "") of \(item["anchor"] ?? "")"
                XCTAssertEqual(got.date.iso, want["date"] as? String, label)
                XCTAssertEqual(got.inPeriod, want["inPeriod"] as? Bool, label)
                XCTAssertEqual(got.isToday, want["isToday"] as? Bool, label)
                let items = (want["items"] as? [[String: Any]] ?? []).map { "\($0["id"] as? String ?? "")\(($0["occurrence"] as? Bool) == true ? "*" : "")" }
                XCTAssertEqual(got.items.map { "\($0.task.id)\($0.occurrence ? "*" : "")" }, items, label)
            }
        }
    }

    // MARK: reading the files

    private func json(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: MatDoFixtures.data(name)) as? [String: Any])
    }

    private func parseContext(_ c: [String: Any]) throws -> ParseContext {
        var keywords: [KeywordKind: [String]] = [:]
        for (key, words) in c["keywords"] as? [String: [String]] ?? [:] {
            keywords[try XCTUnwrap(KeywordKind(rawValue: key), key)] = words
        }
        return ParseContext(
            today: try XCTUnwrap((c["today"] as? String).flatMap { LocalDate(iso: $0) }),
            now: try XCTUnwrap((c["now"] as? String).flatMap { LocalTime(text: $0) }),
            projects: c["projects"] as? [String] ?? [],
            labels: c["labels"] as? [String] ?? [],
            sections: c["sections"] as? [String: [String]] ?? [:],
            keywords: keywords,
            allowNewProjects: c["allowNewProjects"] as? Bool ?? false,
            allowNewLabels: c["allowNewLabels"] as? Bool ?? true,
            disabled: Set((c["disabled"] as? [String] ?? []).compactMap { TokenKind(rawValue: $0) }))
    }
}
