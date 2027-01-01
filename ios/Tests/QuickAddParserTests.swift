import XCTest
@testable import MatDo

/// MatDo's `tests/MatDo.Tests/QuickAddParserTests.cs` and `RecurrenceTests.cs` with the same expected results: the Swift port reads as the C# does.
final class QuickAddParserTests: XCTestCase {
    // Monday, 19 October 2026, 10:00
    static let today = LocalDate(2026, 10, 19)!

    static func ctx(newProjects: Bool = false, now: LocalTime = LocalTime(10, 0)!) -> ParseContext {
        ParseContext(today: today, now: now,
                     projects: ["EIMER", "Haus und Garten", "Arbeit", "Eingang"],
                     labels: ["einkauf", "telefon", "wichtig"],
                     sections: ["arbeit": ["Planung", "In Arbeit"], "": []],
                     keywords: [.project: ["Projekt", "Project"], .label: ["Label", "Etikett"], .priority: ["Priorität", "Priority"],
                                .section: ["Abschnitt"], .deadline: ["Deadline", "Frist"], .description: ["Beschreibung", "Notiz"]],
                     allowNewProjects: newProjects)
    }

    private func p(_ text: String, _ ctx: ParseContext = ctx()) -> ParseResult {
        QuickAddParser.parse(text, ctx)
    }

    private var today: LocalDate { Self.today }

    private func d(_ y: Int, _ m: Int, _ day: Int) -> LocalDate { LocalDate(y, m, day)! }

    /// Only here, not a case of MatDo's: a character of a keyword can be several scalars of which one means something to a pattern – "*" and what makes it a key
    /// cap, "(" with an accent. The keyword is stored and synced, so a crash would come back with every quick add.
    func testAKeywordMayBeAnyCharacter() {
        let star = "*\u{FE0F}\u{20E3}"
        for word in [star, "(\u{0301}", "+\u{0301}", "[\u{0301}", "\\\u{0301}", "a.b(c", "[", "*", "\u{1F4C1}"] {
            var context = Self.ctx()
            for kind in KeywordKind.allCases { context.keywords[kind] = nil }
            context.keywords[.project] = [word]
            let result = p("Angebot schreiben \(word) Arbeit", context)
            XCTAssertEqual(result.project, "Arbeit", word)
            XCTAssertEqual(result.title, "Angebot schreiben", word)
            // the other kinds have patterns of their own
            for kind in KeywordKind.allCases {
                context.keywords = [kind: [word]]
                XCTAssertFalse(p("Angebot schreiben \(word) wichtig", context).title.isEmpty, "\(word) \(kind)")
            }
        }
    }

    func testPlainTextIsTheTitle() {
        let r = p("Milch kaufen")
        XCTAssertEqual(r.title, "Milch kaufen")
        XCTAssertNil(r.dueDate)
        XCTAssertNil(r.project)
        XCTAssertTrue(r.tokens.isEmpty)
    }

    func testRelativeDates() {
        let cases: [(String, Int)] = [
            ("Milch kaufen heute", 0), ("Milch kaufen morgen", 1), ("Milch kaufen übermorgen", 2), ("Milch kaufen today", 0),
            ("Milch kaufen tomorrow", 1), ("Morgen Milch kaufen", 1), ("Milch kaufen in 3 Tagen", 3), ("Milch kaufen in drei Tagen", 3),
            ("Milch kaufen in 2 Wochen", 14), ("Milch kaufen in einer Woche", 7), ("Milch kaufen in 5 days", 5),
        ]
        for (text, days) in cases {
            let r = p(text)
            XCTAssertEqual(r.dueDate, today.adding(days: days), text)
            XCTAssertEqual(r.title, "Milch kaufen", text)
        }
    }

    func testAbsoluteDates() {
        let cases: [(String, Int, Int, Int)] = [
            ("Bericht am Freitag", 2026, 10, 23), ("Bericht Freitag", 2026, 10, 23), ("Bericht am Montag", 2026, 10, 19),
            ("Bericht nächsten Montag", 2026, 10, 26), ("Bericht next friday", 2026, 10, 23), ("Bericht am 24.12.", 2026, 12, 24),
            ("Bericht am 24.12.2027", 2027, 12, 24), ("Bericht am 1.3.", 2027, 3, 1), ("Bericht 2026-11-05", 2026, 11, 5),
            ("Bericht am 24. Dezember", 2026, 12, 24), ("Bericht 3. März", 2027, 3, 3), ("Bericht on Dec 24", 2026, 12, 24),
            ("Bericht December 24th", 2026, 12, 24), ("Bericht nächste Woche", 2026, 10, 26), ("Bericht am Wochenende", 2026, 10, 24),
            ("Bericht Monatsende", 2026, 10, 31), ("Bericht bis Freitag", 2026, 10, 23), ("Bericht am 25.", 2026, 10, 25),
        ]
        for (text, y, m, day) in cases {
            let r = p(text)
            XCTAssertEqual(r.dueDate, d(y, m, day), text)
            XCTAssertEqual(r.title, "Bericht", text)
        }
    }

    func testTimes() {
        let cases: [(String, Int, Int)] = [
            ("Anrufen morgen um 15 Uhr", 15, 0), ("Anrufen morgen 15:30", 15, 30), ("Anrufen morgen um 9.30 Uhr", 9, 30),
            ("Anrufen morgen at 3pm", 15, 0), ("Anrufen morgen 3:15 pm", 15, 15), ("Anrufen morgen um 7 abends", 19, 0),
            ("Anrufen morgen um halb 4", 3, 30), ("Anrufen morgen um halb 5 nachmittags", 16, 30),
            ("Anrufen morgen um drei Uhr nachmittags", 15, 0), ("Anrufen morgen früh", 8, 0), ("Anrufen morgen Abend", 19, 0),
        ]
        for (text, h, min) in cases {
            let r = p(text)
            XCTAssertEqual(r.dueDate, today.adding(days: 1), text)
            XCTAssertEqual(r.dueTime, LocalTime(h, min), text)
            XCTAssertEqual(r.title, "Anrufen", text)
        }
    }

    func testATimeAloneIsTodayOrTomorrowWhenItHasPassed() {
        XCTAssertEqual(p("Anrufen um 15 Uhr").dueDate, today)
        XCTAssertEqual(p("Anrufen um 8 Uhr").dueDate, today.adding(days: 1))
    }

    func testABareNumberIsNoTime() {
        let r = p("3 Äpfel kaufen")
        XCTAssertNil(r.dueTime)
        XCTAssertEqual(r.title, "3 Äpfel kaufen")
    }

    func testProjectByHashAndByKeyword() {
        XCTAssertEqual(p("Angebot schreiben #eimer").project, "EIMER")
        XCTAssertEqual(p("Rasen mähen #Haus und Garten morgen").project, "Haus und Garten")

        let r = p("Projekt EIMER Angebot schreiben übermorgen 9:30")
        XCTAssertEqual(r.project, "EIMER")
        XCTAssertEqual(r.title, "Angebot schreiben")
        XCTAssertEqual(r.dueDate, today.adding(days: 2))
        XCTAssertEqual(r.dueTime, LocalTime(9, 30))
    }

    func testAnUnknownProjectStaysInTheTitleUnlessNewOnesAreAllowed() {
        let r = p("Projekt Neubau planen")
        XCTAssertNil(r.project)
        XCTAssertEqual(r.title, "Projekt Neubau planen")

        let n = p("Projekt Neubau planen", Self.ctx(newProjects: true))
        XCTAssertEqual(n.project, "Neubau")
        XCTAssertTrue(n.projectIsNew)
        XCTAssertEqual(n.title, "planen")
    }

    func testLabelsPriorityAndSection() {
        let r = p("Mama anrufen @telefon @neu p1 #Arbeit /Planung")
        XCTAssertEqual(r.labels, ["telefon", "neu"])
        XCTAssertEqual(r.priority, 1)
        XCTAssertEqual(r.project, "Arbeit")
        XCTAssertEqual(r.section, "Planung")
        XCTAssertEqual(r.title, "Mama anrufen")

        let k = p("Mama anrufen Label wichtig Priorität 2 Projekt Arbeit Abschnitt In Arbeit")
        XCTAssertEqual(k.labels, ["wichtig"])
        XCTAssertEqual(k.priority, 2)
        XCTAssertEqual(k.section, "In Arbeit")
        XCTAssertEqual(k.title, "Mama anrufen")

        XCTAssertEqual(p("Steuer Priorität hoch").priority, 1)
    }

    func testAnAddressIsNoLabel() {
        let r = p("Mail an max@example.com schreiben")
        XCTAssertTrue(r.labels.isEmpty)
        XCTAssertEqual(r.title, "Mail an max@example.com schreiben")
    }

    func testRecurrence() {
        let cases: [(String, String, Int, Int, Int)] = [
            ("Müll rausbringen jeden Montag", "w:1:1", 2026, 10, 19),
            ("Müll rausbringen jeden Dienstag", "w:1:2", 2026, 10, 20),
            ("Müll rausbringen täglich", "d:1", 2026, 10, 19),
            ("Müll rausbringen jeden Tag", "d:1", 2026, 10, 19),
            ("Müll rausbringen every day", "d:1", 2026, 10, 19),
            ("Müll rausbringen alle 2 Wochen", "w:2", 2026, 10, 19),
            ("Müll rausbringen werktags", "wd", 2026, 10, 19),
            ("Müll rausbringen jeden Monat", "m:1", 2026, 10, 19),
            ("Müll rausbringen jeden 15.", "m:1:15", 2026, 11, 15),
            ("Müll rausbringen jeden Montag und Donnerstag", "w:1:1,4", 2026, 10, 19),
            ("Müll rausbringen jeden Mo, Mi und Fr", "w:1:1,3,5", 2026, 10, 19),
            ("Müll rausbringen montags und donnerstags", "w:1:1,4", 2026, 10, 19),
            ("Müll rausbringen every tuesday and thursday", "w:1:2,4", 2026, 10, 20),
            ("Müll rausbringen jede Woche am Di und Fr", "w:1:2,5", 2026, 10, 20),
            ("Müll rausbringen alle 2 Wochen am Montag", "w:2:1", 2026, 10, 19),
            ("Müll rausbringen every 2 weeks on friday", "w:2:5", 2026, 10, 23),
            ("Müll rausbringen every 3 days", "d:3", 2026, 10, 19),
            ("Müll rausbringen every 15th", "m:1:15", 2026, 11, 15),
            ("Müll rausbringen jeden zweiten Mittwoch", "w:2:3", 2026, 10, 21),
            ("Müll rausbringen every other friday", "w:2:5", 2026, 10, 23),
            ("Müll rausbringen jeden zweiten Tag", "d:2", 2026, 10, 19),
            ("Müll rausbringen jede zweite Woche am Donnerstag", "w:2:4", 2026, 10, 22),
            ("Müll rausbringen jeden dritten Monat", "m:3", 2026, 10, 19),
            ("Müll rausbringen every other week", "w:2", 2026, 10, 19),
            ("Müll rausbringen jeden letzten Freitag", "m:1:Lx5", 2026, 10, 30),
            ("Müll rausbringen jeden ersten Montag im Monat", "m:1:1x1", 2026, 11, 2),
            ("Müll rausbringen every last friday of the month", "m:1:Lx5", 2026, 10, 30),
            ("Müll rausbringen jeden Monatsletzten", "m:1:L", 2026, 10, 31),
            ("Müll rausbringen jeden Monat am 1.", "m:1:1", 2026, 11, 1),
            ("Müll rausbringen alle 3 Monate am letzten Tag", "m:3:L", 2026, 10, 31),
            ("Müll rausbringen alle 3 Monate ab Erledigung", "m:3;c", 2026, 10, 19),
            ("Müll rausbringen every! 3 months", "m:3;c", 2026, 10, 19),
            ("Müll rausbringen every 3 months after completion", "m:3;c", 2026, 10, 19),
            ("Müll rausbringen jeden Montag bis 31.12.", "w:1:1;u=2026-12-31", 2026, 10, 19),
            ("Müll rausbringen täglich until friday", "d:1;u=2026-10-23", 2026, 10, 19),
            ("Müll rausbringen jährlich am 24.12.", "y:1", 2026, 12, 24),
            ("Müll rausbringen alle 2 Wochen ab 2.11.", "w:2", 2026, 11, 2),
            ("Müll rausbringen jeden Freitag ab 1.12.", "w:1:5", 2026, 12, 4),
            ("Müll rausbringen every 1st monday", "m:1:1x1", 2026, 11, 2),
            ("Müll rausbringen every 3rd friday", "m:1:3x5", 2026, 11, 20),
            ("Müll rausbringen every 2nd monday", "m:1:2x1", 2026, 11, 9),
            ("Müll rausbringen every 4th tuesday of the month", "m:1:4x2", 2026, 10, 27),
            ("Müll rausbringen every 3rd fri", "m:1:3x5", 2026, 11, 20),
            ("Müll rausbringen every last sat", "m:1:Lx6", 2026, 10, 31),
            ("Müll rausbringen every! 1st monday", "m:1:1x1;c", 2026, 11, 2),
            ("Müll rausbringen jeden 1. Montag", "m:1:1x1", 2026, 11, 2),
            ("Müll rausbringen jeden 3. Freitag", "m:1:3x5", 2026, 11, 20),
            ("Müll rausbringen jeden 3. Fr", "m:1:3x5", 2026, 11, 20),
            ("Müll rausbringen jeden 1. Do", "m:1:1x4", 2026, 11, 5),
            ("Müll rausbringen jeden 1. so im monat", "m:1:1x7", 2026, 11, 1),
            ("Müll rausbringen jeden 2. Montag", "w:2:1", 2026, 10, 19),
            ("Müll rausbringen jeden 2. Montag im Monat", "m:1:2x1", 2026, 11, 9),
            ("Müll rausbringen jeden Monat am 1. Montag", "m:1:1x1", 2026, 11, 2),
            ("Müll rausbringen every month on the 3rd friday", "m:1:3x5", 2026, 11, 20),
            ("Müll rausbringen alle 2 Monate am 2. Dienstag", "m:2:2x2", 2026, 11, 10),
            ("Müll rausbringen every 15th day of the month", "m:1:15", 2026, 11, 15),
            ("Müll rausbringen every 2nd day", "d:2", 2026, 10, 19),
            ("Müll rausbringen jeden 2. Tag", "d:2", 2026, 10, 19),
            ("Müll rausbringen every 10th day", "d:10", 2026, 10, 19),
            ("Müll rausbringen jede 2. Woche am Donnerstag", "w:2:4", 2026, 10, 22),
            ("Müll rausbringen every 3rd month", "m:3", 2026, 10, 19),
            ("Müll rausbringen every jan 27", "y:1", 2027, 1, 27),
            ("Müll rausbringen every 27 january", "y:1", 2027, 1, 27),
            ("Müll rausbringen every 27th of january", "y:1", 2027, 1, 27),
            ("Müll rausbringen every october 19th", "y:1", 2026, 10, 19),
            ("Müll rausbringen jeden 27. Januar", "y:1", 2027, 1, 27),
            ("Müll rausbringen jeden 24.12.", "y:1", 2026, 12, 24),
            ("Müll rausbringen jeden 29. Februar", "y:1", 2028, 2, 29),
            ("Müll rausbringen jeden 27. Januar ab 1.3.2027", "y:1", 2028, 1, 27),
            ("Müll rausbringen every last day", "m:1:L", 2026, 10, 31),
            ("Müll rausbringen jeden letzten Tag", "m:1:L", 2026, 10, 31),
            ("Müll rausbringen every quarter", "m:3", 2026, 10, 19),
            ("Müll rausbringen jedes Quartal am 1.", "m:3:1", 2026, 11, 1),
            ("Müll rausbringen every weekend", "w:1:6", 2026, 10, 24),
            ("Müll rausbringen jedes Wochenende", "w:1:6", 2026, 10, 24),
            ("Müll rausbringen every other weekend", "w:2:6", 2026, 10, 24),
            ("Müll rausbringen jedes zweite Wochenende", "w:2:6", 2026, 10, 24),
            ("Müll rausbringen every! day", "d:1;c", 2026, 10, 19),
            ("Müll rausbringen every! month", "m:1;c", 2026, 10, 19),
            ("Müll rausbringen every! weekday", "wd;c", 2026, 10, 19),
            ("Müll rausbringen jede! Woche", "w:1;c", 2026, 10, 19),
            ("Müll rausbringen jede 3 Monate", "m:3", 2026, 10, 19),
            ("Müll rausbringen jedes 3 Monate", "m:3", 2026, 10, 19),
            ("Müll rausbringen jeden 3 Monate", "m:3", 2026, 10, 19),
            ("Müll rausbringen jede! 3 Monate", "m:3;c", 2026, 10, 19),
            ("Müll rausbringen jede 2 Wochen am Montag", "w:2:1", 2026, 10, 19),
            ("Müll rausbringen jeden 10 Tage", "d:10", 2026, 10, 19),
            ("Müll rausbringen jedes Quartal", "m:3", 2026, 10, 19),
            ("Müll rausbringen jedes Vierteljahr", "m:3", 2026, 10, 19),
            ("Müll rausbringen vierteljährlich", "m:3", 2026, 10, 19),
            ("Müll rausbringen jedes Monat", "m:1", 2026, 10, 19),
            ("Müll rausbringen jede 3 Monate am 20.", "m:3:20", 2026, 10, 20),
        ]
        for (text, rule, y, m, day) in cases {
            let r = p(text)
            XCTAssertEqual(r.recurrence, rule, text)
            XCTAssertEqual(r.dueDate, d(y, m, day), text)
            XCTAssertEqual(r.title, "Müll rausbringen", text)
        }
    }

    func testUntilWithoutARepeatIsTheDueDate() {
        let r = p("Bericht schreiben bis Freitag")
        XCTAssertNil(r.recurrence)
        XCTAssertEqual(r.dueDate, d(2026, 10, 23))
        XCTAssertEqual(r.title, "Bericht schreiben")
    }

    func testARepeatWithItsOptionsIsOneHighlightKind() {
        let r = p("Filter wechseln alle 3 Monate ab Erledigung bis 31.12.2027 um 9 Uhr")
        XCTAssertEqual(r.recurrence, "m:3;c;u=2027-12-31")
        XCTAssertEqual(r.dueTime, LocalTime(9, 0))
        XCTAssertEqual(r.title, "Filter wechseln")
        XCTAssertEqual(r.tokens.filter { $0.kind == .recurrence }.count, 3)
    }

    func testNoRepeatInsteadOfAWrongOne() {
        // there is no rule for a fifth weekday
        for text in ["Report every 5th friday", "Party every last day of school", "Trinken every quarter of an hour", "Bericht every 31 february"] {
            XCTAssertNil(p(text).recurrence, text)
        }

        // a day of the month before a word that is no weekday
        XCTAssertEqual(p("every 1st do the dishes").recurrence, "m:1:1")
        XCTAssertEqual(p("jeden 3. Fr. Müller anrufen").title, "Fr. Müller anrufen")
    }

    func testRecurrenceWithATimeThatHasPassedStartsTomorrow() {
        let r = p("Tabletten jeden Tag um 8 Uhr")
        XCTAssertEqual(r.recurrence, "d:1")
        XCTAssertEqual(r.dueTime, LocalTime(8, 0))
        XCTAssertEqual(r.dueDate, today.adding(days: 1))
    }

    func testDeadlineAndDescription() {
        let r = p("Steuererklärung morgen Deadline 31.12. Beschreibung Belege von 2025 sammeln")
        XCTAssertEqual(r.dueDate, today.adding(days: 1))
        XCTAssertEqual(r.deadline, d(2026, 12, 31))
        XCTAssertEqual(r.description, "Belege von 2025 sammeln")
        XCTAssertEqual(r.title, "Steuererklärung")

        XCTAssertEqual(p("Antrag {Freitag}").deadline, d(2026, 10, 23))
    }

    func testDictationWithPunctuation() {
        let r = p("Morgen um 17 Uhr Milch kaufen. Projekt EIMER.")
        XCTAssertEqual(r.title, "Milch kaufen")
        XCTAssertEqual(r.project, "EIMER")
        XCTAssertEqual(r.dueDate, today.adding(days: 1))
        XCTAssertEqual(r.dueTime, LocalTime(17, 0))
    }

    func testDictationWithSeveralSentences() {
        let r = p("Morgen um 17 Uhr Milch kaufen. Projekt EIMER. Priorität 2.")
        XCTAssertEqual(r.title, "Milch kaufen")
        XCTAssertEqual(r.priority, 2)
        XCTAssertEqual(r.project, "EIMER")
    }

    func testOnlyTheFirstDateCounts() {
        let r = p("Termin am Montag verschieben auf Freitag")
        XCTAssertEqual(r.dueDate, today)
        XCTAssertEqual(r.title, "Termin verschieben auf Freitag")
    }

    func testAKindThatIsSwitchedOffIsNotRead() {
        var ctx = ParseContext(today: today, now: LocalTime(10, 0)!)
        ctx.disabled = [.date, .time]
        let r = QuickAddParser.parse("Buch Morgen lesen", ctx)
        XCTAssertNil(r.dueDate)
        XCTAssertEqual(r.title, "Buch Morgen lesen")
    }

    func testTokensPointAtTheText() {
        let text = "Milch kaufen morgen #EIMER p2"
        let r = p(text)
        let ns = text as NSString
        func at(_ t: ParsedToken) -> String { ns.substring(with: NSRange(location: t.start, length: t.length)) }
        XCTAssertTrue(r.tokens.contains { $0.kind == .date && at($0) == "morgen" })
        XCTAssertTrue(r.tokens.contains { $0.kind == .project && at($0) == "#EIMER" })
        XCTAssertTrue(r.tokens.contains { $0.kind == .priority && at($0) == "p2" })
    }

    func testAbbreviationKeepsItsFullStop() {
        XCTAssertEqual(p("Termin bei Dr.").title, "Termin bei Dr.")
        XCTAssertEqual(p("Rechnung schreiben.").title, "Rechnung schreiben")
    }

    // more of the grammar, read as MatDo's C# reads it

    func testMoreOfTheGrammar() {
        XCTAssertEqual(p("Anrufen in 10 min").dueTime, LocalTime(10, 10))
        XCTAssertEqual(p("Anrufen in 2 Stunden").dueTime, LocalTime(12, 0))
        XCTAssertEqual(p("Bericht nächste Woche Mittwoch").dueDate, d(2026, 10, 28))
        XCTAssertEqual(p("Bericht Freitag nächste Woche").dueDate, d(2026, 10, 30))
        XCTAssertEqual(p("Bericht übernächsten Freitag").dueDate, d(2026, 10, 30))
        XCTAssertEqual(p("Bericht nächsten Monat").dueDate, d(2026, 11, 1))
        XCTAssertEqual(p("Erinnere mich daran, Milch zu kaufen morgen").title, "Milch zu kaufen")
        XCTAssertEqual(p("Bericht 24/12").dueDate, d(2026, 12, 24))
        XCTAssertEqual(p("Wichtig !!1").priority, 1)
        let both = p("Zahnarzt morgen um 14 Uhr @telefon @Telefon")
        XCTAssertEqual(both.labels, ["telefon"])
        XCTAssertEqual(both.dueTime, LocalTime(14, 0))
    }
}

final class RecurrenceTests: XCTestCase {
    private func day(_ text: String) -> LocalDate { LocalDate(iso: text)! }

    func testNext() {
        let cases: [(String, String, String, String)] = [
            ("d:1", "2026-10-19", "2026-10-19", "2026-10-20"),
            ("d:3", "2026-10-19", "2026-10-19", "2026-10-22"),
            ("d:1", "2026-10-10", "2026-10-19", "2026-10-20"),
            ("wd", "2026-10-23", "2026-10-23", "2026-10-26"),
            ("w:1", "2026-10-19", "2026-10-19", "2026-10-26"),
            ("w:1:3", "2026-10-19", "2026-10-19", "2026-10-21"),
            ("w:1:1", "2026-10-19", "2026-10-19", "2026-10-26"),
            ("w:2:1", "2026-10-19", "2026-10-19", "2026-11-02"),
            ("m:1", "2026-01-31", "2026-01-31", "2026-02-28"),
            ("m:1", "2026-01-31", "2026-02-28", "2026-03-31"),
            ("m:1:15", "2026-10-19", "2026-10-19", "2026-11-15"),
            ("m:1:31", "2026-10-31", "2026-10-31", "2026-11-30"),
            ("y:1", "2026-02-28", "2026-02-28", "2027-02-28"),
            ("w:1:1,4", "2026-10-19", "2026-10-19", "2026-10-22"),
            ("w:1:1,4", "2026-10-22", "2026-10-22", "2026-10-26"),
            ("w:2:1,4", "2026-10-22", "2026-10-22", "2026-11-02"),
            ("w:2:3", "2026-10-19", "2026-10-19", "2026-10-21"),
            ("m:1:L", "2026-10-31", "2026-10-31", "2026-11-30"),
            ("m:1:L", "2027-01-31", "2027-01-31", "2027-02-28"),
            ("m:1:Lx5", "2026-10-30", "2026-10-30", "2026-11-27"),
            ("m:1:1x1", "2026-11-02", "2026-11-02", "2026-12-07"),
            ("m:1:3x3", "2026-10-21", "2026-10-21", "2026-11-18"),
        ]
        for (rule, due, today, expected) in cases {
            XCTAssertEqual(Recurrence.next(rule, from: day(due), notBefore: day(today)), day(expected), "\(rule) \(due) \(today)")
        }
    }

    func testValid() {
        let cases: [(String, Bool)] = [("d:1", true), ("wd", true), ("x:1", false), ("d:0", false), ("", false), ("w:1:1,4", true), ("w:1:1,8", false),
                                       ("m:1:L", true), ("m:1:Lx5", true), ("m:1:5x1", false), ("m:3;c;u=2026-12-31", true), ("d:1;z", false)]
        for (rule, valid) in cases {
            XCTAssertEqual(Recurrence.isValid(rule), valid, rule)
        }
    }

    func testARuleReadsBackToItsText() {
        for rule in ["wd", "w:2:1,3,5", "m:1:L;c", "m:1:Lx5;u=2027-01-31", "m:3;c;u=2026-12-31"] {
            XCTAssertEqual(Recurrence.parse(rule)?.description, rule)
        }
    }

    func testNextDue() {
        XCTAssertEqual(Recurrence.nextDue("m:3;c", due: day("2026-01-10"), today: day("2026-01-20")), day("2026-04-20"))
        XCTAssertEqual(Recurrence.nextDue("m:3", due: day("2026-01-10"), today: day("2026-01-20")), day("2026-04-10"))
        XCTAssertEqual(Recurrence.nextDue("w:1:1;u=2026-10-26", due: day("2026-10-19"), today: day("2026-10-19")), day("2026-10-26"))
        XCTAssertNil(Recurrence.nextDue("w:1:1;u=2026-10-25", due: day("2026-10-19"), today: day("2026-10-19")))
    }

    func testMonthParts() {
        XCTAssertEqual(Recurrence.monthParts(day("2026-11-27")).joined(separator: ","), "27,4x5,Lx5,L")
        XCTAssertEqual(Recurrence.monthParts(day("2026-11-03")).joined(separator: ","), "3,1x2,L")
        XCTAssertEqual(Recurrence.monthParts(day("2026-10-31")).joined(separator: ","), "31,Lx6,L")
    }

    func testDescribe() {
        // the words follow the language the tests run in (that of the simulator), the days the locale given – MatDo's texts
        if Bundle.main.preferredLocalizations.first == "de" {
            let de = Locale(identifier: "de")
            XCTAssertEqual(RecurrenceText.describe("w:1:1", locale: de), "Jeden Montag")
            XCTAssertEqual(RecurrenceText.describe("w:1:1,3,5", locale: de), "Jeden Montag, Mittwoch und Freitag")
            XCTAssertEqual(RecurrenceText.describe("m:1:Lx5", locale: de), "Jeden letzten Freitag im Monat")
            XCTAssertEqual(RecurrenceText.describe("m:1:L", locale: de), "Jeden Monat am letzten Tag")
        } else {
            let en = Locale(identifier: "en")
            XCTAssertEqual(RecurrenceText.describe("w:1:1", locale: en), "Every Monday")
            XCTAssertEqual(RecurrenceText.describe("w:1:1,4", locale: en), "Every Monday and Thursday")
            XCTAssertEqual(RecurrenceText.describe("m:1:1x1", locale: en), "Every first Monday of the month")
        }
    }

    func testDaysAreCountedLikeDotNet() {
        XCTAssertEqual(LocalDate(1, 1, 1)!.dayNumber, 0)
        XCTAssertEqual(LocalDate(2026, 10, 19)!.dayNumber, 739_907)
        XCTAssertEqual(LocalDate(dayNumber: 739_907), LocalDate(2026, 10, 19))
        XCTAssertEqual(LocalDate(2026, 10, 19)!.isoWeekday, 1)
        XCTAssertEqual(LocalDate(2026, 10, 25)!.weekday, 0)
        XCTAssertEqual(LocalDate(2024, 1, 31)!.adding(months: 1), LocalDate(2024, 2, 29))
        XCTAssertEqual(LocalDate(2000, 3, 1)!.adding(days: -1), LocalDate(2000, 2, 29))
    }
}
