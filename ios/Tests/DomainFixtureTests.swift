import MatDoFixtures
import MatKit
import XCTest
@testable import MatDo

/// The shared fixtures of MatDo's domain (MatDo `src/MatDo.Domain/Fixtures`, the package `MatDoFixtures` taken by its commit in `project.yml`): the
/// Swift port of the parser, the repetitions, the calendar and the rules of tasks must give exactly the answers of the C# package MatDo.Domain, which
/// passes the same files. A failing case here means the port has drifted from MatDo – change the port (or, for a deliberate change, MatDo.Domain
/// first, then raise the commit here).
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
            XCTAssertEqual(r.durationMinutes, expect["durationMinutes"] as? Int, label)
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
        // the words follow the language the tests run in (that of the simulator), as MatDo's texts; the region is fixed, "en" alone is the USA (Jan 31, 2027)
        let german = Bundle.main.preferredLocalizations.first == "de"
        for item in try XCTUnwrap(file["rules"] as? [[String: Any]]) {
            let rule = try XCTUnwrap(item["rule"] as? String)
            let valid = try XCTUnwrap(item["valid"] as? Bool)
            XCTAssertEqual(Recurrence.isValid(rule), valid, "valid \(rule)")
            XCTAssertEqual(Recurrence.parse(rule).map { "\($0)" }, item["text"] as? String, "text \(rule)")
            if valid, let words = item[german ? "de" : "en"] as? String {
                XCTAssertEqual(RecurrenceText.describe(rule, locale: Locale(identifier: german ? "de_DE" : "en_GB")), words, "describe \(rule)")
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

    // MARK: the timeline of a day (MatDo.Domain 1.4)

    func testDayPlanFixtures() throws {
        let file = try JSONDecoder().decode(JSONValue.self, from: MatDoFixtures.data("dayplan"))
        let today = try XCTUnwrap(file["today"]?.string.flatMap { LocalDate(iso: $0) })
        func day(_ value: JSONValue?) throws -> LocalDate { try XCTUnwrap(value?.string.flatMap { LocalDate(iso: $0) }) }
        func task(_ item: JSONValue) -> DoTask {
            var fields: [String: JSONValue] = [:]
            for key in ["recurrence", "dueDate", "dueTime", "plannedAt"] {
                fields[key] = item[key]
            }

            return DoTask(fields: fields)
        }

        for item in try XCTUnwrap(file["places"]?.array) {
            let name = "place: \(item["name"]?.string ?? "")"
            let t = task(item)
            XCTAssertEqual(DayPlan.place(of: t, on: try day(item["day"]), today: today).rawValue, item["place"]?.string, name)
            XCTAssertEqual(t.time?.text, item["time"]?.string, name)
        }

        for item in try XCTUnwrap(file["moves"]?.array) {
            let name = "move: \(item["name"]?.string ?? "")"
            let moved = task(item).planned(on: try day(item["day"]), at: item["to"]?.string.flatMap { LocalTime(text: $0) })
            XCTAssertEqual(moved.dueDate?.iso, item["expect"]?["dueDate"]?.string, name)
            XCTAssertEqual(moved.dueTime?.text, item["expect"]?["dueTime"]?.string, name)
            XCTAssertEqual(moved.plannedAt?.text, item["expect"]?["plannedAt"]?.string, name)
        }

        for item in try XCTUnwrap(file["layouts"]?.array) {
            let name = "layout: \(item["name"]?.string ?? "")"
            let rows = (item["rows"]?.array ?? []).enumerated().map { (index: $0.offset, span: DaySpan(start: Int($0.element["start"]?.int ?? -1), minutes: $0.element["minutes"]?.int.map(Int.init))) }
            let layout = DayPlan.layout(rows, now: item["now"]?.int.map(Int.init)) { $0.span }
            let expect = try XCTUnwrap(item["expect"])
            func number(_ value: JSONValue?) -> Double { value?.double ?? -1 }
            XCTAssertEqual(layout.from, expect["from"]?.int.map(Int.init), name)
            XCTAssertEqual(layout.to, expect["to"]?.int.map(Int.init), name)
            XCTAssertEqual(layout.height, number(expect["height"]), accuracy: 0.001, name)
            let blocks = expect["blocks"]?.array ?? []
            XCTAssertEqual(layout.blocks.count, blocks.count, name)
            for (got, want) in zip(layout.blocks, blocks) {
                XCTAssertEqual([got.row.index, got.span.start, got.span.end, got.column, got.columns].map(Int64.init),
                               ["row", "start", "end", "column", "columns"].map { want[$0]?.int ?? -1 }, name)
                XCTAssertEqual(got.top, number(want["top"]), accuracy: 0.001, name)
                XCTAssertEqual(got.height, number(want["height"]), accuracy: 0.001, name)
            }

            let gaps = expect["gaps"]?.array ?? []
            XCTAssertEqual(layout.gaps.count, gaps.count, name)
            for (got, want) in zip(layout.gaps, gaps) {
                XCTAssertEqual([got.start, got.end].map(Int64.init), ["start", "end"].map { want[$0]?.int ?? -1 }, name)
                XCTAssertEqual(got.top, number(want["top"]), accuracy: 0.001, name)
                XCTAssertEqual(got.height, number(want["height"]), accuracy: 0.001, name)
            }

            for at in expect["at"]?.array ?? [] {
                XCTAssertEqual(layout.minute(at: number(at["top"])), at["minute"]?.int.map(Int.init), "\(name) at \(number(at["top"]))")
            }
        }

        // the words follow the language the tests run in
        let german = Bundle.main.preferredLocalizations.first == "de"
        for item in try XCTUnwrap(file["lengths"]?.array) {
            XCTAssertEqual(DayText.duration(Int(try XCTUnwrap(item["minutes"]?.int))), item[german ? "de" : "en"]?.string)
        }
    }

    // MARK: the rules of tasks (MatDo.Domain 1.2)

    /// Checking off and taking back (`ListData.complete`/`reopen`, as MatDo's server) and the merge per field (`Merge.merge`).
    func testTaskRuleFixtures() throws {
        let file = try JSONDecoder().decode(JSONValue.self, from: MatDoFixtures.data("taskrules"))
        let now = try XCTUnwrap(file["now"]?.string.flatMap(ISODate.parse))
        let by = try XCTUnwrap(file["by"]?.string)
        func task(_ value: JSONValue?) throws -> DoTask { DoTask(fields: try XCTUnwrap(value?.object)) }

        let complete = try XCTUnwrap(file["complete"]?.array)
        XCTAssertFalse(complete.isEmpty)
        for item in complete {
            let name = "complete: \(item["name"]?.string ?? "")"
            var list = ListData()
            for record in item["tasks"]?.array ?? [] {
                let t = try task(record)
                list.tasks[t.id] = t
            }
            let before = list
            let today = try XCTUnwrap(item["today"]?.string.flatMap { LocalDate(iso: $0) })
            let changed = list.complete(try XCTUnwrap(item["taskId"]?.string), today: today, now: now, by: by, device: "fixtures")
            let expect = item["changed"]?.array ?? []
            XCTAssertEqual(changed.sorted(), expect.compactMap { $0["id"]?.string }, name)
            for want in expect {
                let id = want["id"]?.string ?? ""
                check(try XCTUnwrap(list.tasks[id], name), want, known: Set(before.tasks[id]?.completions.map(\.id) ?? []), "\(name) › \(id)")
            }
        }

        let reopen = try XCTUnwrap(file["reopen"]?.array)
        XCTAssertFalse(reopen.isEmpty)
        for item in reopen {
            let name = "reopen: \(item["name"]?.string ?? "")"
            let t = try task(item["task"])
            var list = ListData()
            list.tasks[t.id] = t
            let changed = list.reopen(t.id, now: now, device: "fixtures")
            if let want = item["expect"], !want.isNull {
                XCTAssertEqual(changed, [t.id], name)
                check(try XCTUnwrap(list.tasks[t.id], name), want, known: Set(t.completions.map(\.id)), name)
            } else {
                XCTAssertEqual(changed, [], name)
            }
        }

        let merge = try XCTUnwrap(file["merge"]?.array)
        XCTAssertFalse(merge.isEmpty)
        for item in merge {
            let merged = Merge.merge(base: item["original"]?.object, mine: try XCTUnwrap(item["mine"]?.object), theirs: try XCTUnwrap(item["theirs"]?.object))
            // a missing value and null are the same
            XCTAssertEqual(merged.filter { !$0.value.isNull }, try XCTUnwrap(item["expect"]?.object).filter { !$0.value.isNull }, "merge: \(item["name"]?.string ?? "")")
        }
    }

    /// The fields a check-off or a reopen changes; a check-off made here has a new id (the file leaves it out).
    private func check(_ task: DoTask, _ want: JSONValue, known: Set<String>, _ label: String) {
        XCTAssertEqual(task.dueDate?.iso, want["dueDate"]?.string, label)
        XCTAssertEqual(task.deadlineDate?.iso, want["deadlineDate"]?.string, label)
        XCTAssertEqual(task.isCompleted, want["isCompleted"]?.bool, label)
        XCTAssertEqual(task.completedAt, want["completedAt"]?.string.flatMap(ISODate.parse), label)
        let completions = want["completions"]?.array ?? []
        XCTAssertEqual(task.completions.count, completions.count, label)
        for (got, entry) in zip(task.completions, completions) {
            if let id = entry["id"]?.string {
                XCTAssertEqual(got.id, id, label)
            } else {
                XCTAssertFalse(got.id.isEmpty || known.contains(got.id), label)
            }
            XCTAssertEqual(got.at, entry["at"]?.string.flatMap(ISODate.parse), label)
            XCTAssertEqual(got.by, entry["by"]?.string, label)
            XCTAssertEqual(got.dueDate?.iso, entry["dueDate"]?.string, label)
            XCTAssertEqual(got.nextDue?.iso, entry["nextDue"]?.string, label)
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
