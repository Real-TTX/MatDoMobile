import Foundation

/// What the parser finds in a text: the kind and where it stands (for the marks in the quick add).
enum TokenKind: String, CaseIterable, Codable, Sendable {
    case date, time, recurrence, project, section, label, priority, deadline, description
    /// How long the task takes ("30 Min.", "1,5 Std."); a span of time ("9–10:30 Uhr") is a `time` that carries its length.
    case duration

    /// MatDo's `parse` answers the kinds as names (`Date`, `Time` …); either case is read.
    init?(name: String) {
        self.init(rawValue: name.prefix(1).lowercased() + name.dropFirst())
    }
}

/// The kinds of keywords of a person (MatDo's `KeywordKind`): "Projekt EIMER", "Priorität 1", "Frist Freitag" …
enum KeywordKind: String, CaseIterable, Codable, Sendable {
    case project, label, priority, section, deadline, description
}

struct ParsedToken: Equatable, Sendable {
    let kind: TokenKind
    /// UTF-16 offset and length (as MatDo's C#).
    let start: Int
    let length: Int
    let text: String
}

/// What the parser knows about the person: today in their zone, their projects, labels, sections and keywords.
struct ParseContext: Sendable {
    var today: LocalDate
    var now: LocalTime
    var projects: [String] = []
    var labels: [String] = []
    /// The sections per project name (lower case); the key "" holds those of the inbox.
    var sections: [String: [String]] = [:]
    var keywords: [KeywordKind: [String]] = [:]
    /// A project that does not exist is taken as a new one (otherwise the words stay in the title).
    var allowNewProjects = false
    /// A label that does not exist is taken as a new one.
    var allowNewLabels = true
    /// The kinds the person switched off (a date that is really part of the title).
    var disabled: Set<TokenKind> = []
}

struct ParseResult: Equatable, Sendable {
    var title = ""
    var project: String?
    var projectIsNew = false
    var section: String?
    var labels: [String] = []
    var priority: Int?
    var dueDate: LocalDate?
    var dueTime: LocalTime?
    /// How long the task takes, in minutes: said ("30 Min.") or the length of a span ("9–10:30 Uhr").
    var durationMinutes: Int?
    var recurrence: String?
    var recurrenceText: String?
    var deadline: LocalDate?
    var description: String?
    var tokens: [ParsedToken] = []
}

/// The quick add: reads a task from one line of text, like Todoist does, in German and English – a port of MatDo's
/// `Services/Parsing/QuickAddParser.cs` (change both; `QuickAddParserTests` carries MatDo's cases).
/// `Milch kaufen morgen um 17 Uhr #Einkauf @laden p2`, `Projekt EIMER Angebot schreiben übermorgen 9:30 Priorität 1` (keywords from the settings),
/// `Bericht morgen 9–10:30`, `Wohnung putzen 45 Min.`, `Zahnarzt mo 9 Uhr`, `Müll mor` (days in short, as in Todoist).
/// Every finding claims a part of the text; the parts are found from left to right, a longer one wins at the same place, and of each kind only the first
/// counts (labels: all). What is not claimed is the title. Pure: everything it needs is in the `ParseContext`.
enum QuickAddParser {
    // A word starts and ends where no letter or digit touches it.
    private static let B = #"(?<![\p{L}\p{N}_])"#
    private static let E = #"(?![\p{L}\p{N}_])"#

    private static let number = "(?<n>\\d{1,3}|eine[nmr]?|ein|zwei|drei|vier|fünf|fuenf|sechs|sieben|acht|neun|zehn|elf|zwölf|zwoelf|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"
    private static let weekdays = "montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag|monday|tuesday|wednesday|thursday|friday|saturday|sunday"
    private static let months = "januar|jänner|jan|februar|feb|märz|maerz|mär|mrz|april|apr|mai|may|juni|june|jun|juli|july|jul|august|aug|september|sept|sep|oktober|october|okt|oct|november|nov|dezember|december|dez|dec|january|february|march|mar"
    private static let dayParts = "früh|frueh|morgens|vormittags?|mittags?|nachmittags?|abends?|nachts?|morning|noon|afternoon|evening|night|tonight"

    private enum Slot: Hashable {
        case date, time, project, section, priority, deadline, description, recurrence, until, fromDone, duration
    }

    private final class Candidate {
        let kind: TokenKind
        let start: Int
        let length: Int
        var slots: Set<Slot> = []
        var date: LocalDate?
        var time: LocalTime?
        var rule: String?
        var name: String?
        var isNew = false
        var priority: Int?
        var minutes: Int?
        /// The day of a yearly repeat that names it ("jeden 27. Januar").
        var yearDay: (month: Int, day: Int)?
        /// A day in two or three letters ("mo", "fri"): it counts only when the text names no other day ("Mo anrufen 24.12.").
        var isShortDay = false

        var end: Int { start + length }

        init(kind: TokenKind, start: Int, length: Int, slot: Slot? = nil, name: String? = nil, isNew: Bool = false, priority: Int? = nil,
             date: LocalDate? = nil, time: LocalTime? = nil, rule: String? = nil) {
            self.kind = kind
            self.start = start
            self.length = length
            if let slot {
                slots.insert(slot)
            }

            self.name = name
            self.isNew = isNew
            self.priority = priority
            self.date = date
            self.time = time
            self.rule = rule
        }
    }

    static func parse(_ input: String?, _ ctx: ParseContext) -> ParseResult {
        var result = ParseResult()
        var text = input ?? ""
        if (text as NSString).length > 2000 {
            text = (text as NSString).substring(to: 2000)
        }

        var candidates: [Candidate] = []
        description(text, ctx, &candidates)
        projects(text, ctx, &candidates)
        labels(text, ctx, &candidates)
        priorities(text, ctx, &candidates)
        recurrences(text, ctx, &candidates)
        recurrenceOptions(text, ctx, &candidates)
        dates(text, ctx, &candidates)
        times(text, ctx, &candidates)
        durations(text, &candidates)
        deadlines(text, ctx, &candidates)

        // the end date and "after completion" belong to a repeat: without one they are not taken (the date is then the due date)
        var accepted = acceptDays(candidates, ctx) { _ in true }
        if !accepted.contains(where: { $0.slots.contains(.recurrence) }) && accepted.contains(where: { $0.slots.contains(.until) || $0.slots.contains(.fromDone) }) {
            accepted = acceptDays(candidates, ctx) { !$0.slots.contains(.until) && !$0.slots.contains(.fromDone) }
        }

        // the section is looked for in the project that was found (or the inbox)
        sections(text, ctx, accepted.first { $0.kind == .project }?.name, &accepted)

        let ns = text as NSString
        var until: LocalDate?
        var fromDone = false
        var ruleWords: [String] = []
        for c in accepted.sorted(by: { $0.start < $1.start }) {
            let words = ns.substring(with: NSRange(location: c.start, length: c.length))
            if c.slots.contains(.until) {
                until = c.date
            } else if c.slots.contains(.fromDone) {
                fromDone = true
            } else {
                apply(&result, c)
            }

            if c.kind == .recurrence {
                ruleWords.append(words)
            }

            result.tokens.append(ParsedToken(kind: c.kind, start: c.start, length: c.length, text: words))
        }

        // a repeat: with its end date and "after completion"; a date that was given too is where it starts (the first day of the rule on or after it)
        if let rec = accepted.first(where: { $0.slots.contains(.recurrence) }), var rule = Recurrence.parse(rec.rule) {
            rule.fromDone = rule.fromDone || fromDone
            rule.until = until
            result.recurrence = rule.description
            result.recurrenceText = ruleWords.joined(separator: " ")
            result.dueDate = result.dueDate.map { firstOf(rule.description, rec.yearDay, $0) } ?? rec.date
        }

        // a time without a day: today, or tomorrow when the time has passed already
        if let time = result.dueTime, result.dueDate == nil {
            result.dueDate = time > ctx.now || result.recurrence != nil ? ctx.today : ctx.today.adding(days: 1)
        }

        if let rule = result.recurrence, let first = result.dueDate, let at = result.dueTime, first == ctx.today, at <= ctx.now {
            result.dueDate = Recurrence.next(rule, from: first, notBefore: ctx.today)
        }

        result.title = title(text, accepted)
        return result
    }

    /// A day in two or three letters is only looked at when nothing else in the text says the day.
    private static func acceptDays(_ candidates: [Candidate], _ ctx: ParseContext, _ filter: (Candidate) -> Bool) -> [Candidate] {
        let clear = accept(candidates, ctx) { !$0.isShortDay && filter($0) }
        return clear.contains { $0.slots.contains(.date) } || !candidates.contains { $0.isShortDay } ? clear : accept(candidates, ctx, filter)
    }

    /// Left to right, the longer one first at the same place (the end date of a repeat before a plain date); a kind that is taken does not take a second one.
    private static func accept(_ candidates: [Candidate], _ ctx: ParseContext, _ filter: (Candidate) -> Bool) -> [Candidate] {
        let ordered = candidates.enumerated()
            .filter { !ctx.disabled.contains($0.element.kind) && filter($0.element) }
            .sorted { a, b in
                if a.element.start != b.element.start { return a.element.start < b.element.start }
                if a.element.length != b.element.length { return a.element.length > b.element.length }
                let ua = a.element.slots.contains(.until) ? 0 : 1
                let ub = b.element.slots.contains(.until) ? 0 : 1
                if ua != ub { return ua < ub }
                return a.offset < b.offset
            }
            .map(\.element)

        var accepted: [Candidate] = []
        var taken = Set<Slot>()
        for c in ordered {
            if accepted.contains(where: { c.start < $0.end && $0.start < c.end }) || !c.slots.isDisjoint(with: taken) {
                continue
            }

            if c.kind == .label && accepted.contains(where: { $0.kind == .label && ($0.name ?? "").caseInsensitiveCompare(c.name ?? "") == .orderedSame }) {
                continue
            }

            accepted.append(c)
            taken.formUnion(c.slots)
        }

        return accepted
    }

    private static func apply(_ r: inout ParseResult, _ c: Candidate) {
        switch c.kind {
        case .project:
            r.project = c.name
            r.projectIsNew = c.isNew
        case .section:
            r.section = c.name
        case .label:
            if let name = c.name {
                r.labels.append(name)
            }
        case .priority:
            r.priority = c.priority
        case .deadline:
            r.deadline = c.date
        case .description:
            r.description = c.name
        case .recurrence:
            // the rule and its first date are put together after all the parts are known
            break
        default:
            if let date = c.date {
                r.dueDate = date
            }

            if let time = c.time {
                r.dueTime = time
            }

            if let minutes = c.minutes {
                r.durationMinutes = minutes
            }
        }
    }

    // MARK: - the title: what is left

    private static let spaces = NetRegex(#"\s{2,}"#, ignoreCase: false)
    // the words that only say "remind me" at the start of a dictation, with the word that joins them to the task
    private static let reminderLead = NetRegex(#"^(?:erinnerung|erinnere\s+mich|erinner\s+mich|erinnere|reminder|remind\s+me)(?:\s*[:,]\s*|\s+)(?:(?:daran|an|dass|ans|to|about|that|of)(?:\s*,\s*|\s+))?"#)
    private static let spaceBeforePunctuation = NetRegex(#"\s+([,.;:!?])"#, ignoreCase: false)
    private static let doublePunctuation = NetRegex(#"([,;:])\s*([,;:.!?])"#, ignoreCase: false)
    // full stops that met where parts were taken out ("kaufen. Projekt EIMER. Priorität 2." -> "kaufen...") become one
    private static let doubleStop = NetRegex(#"\.(?:\s*\.)+"#, ignoreCase: false)

    private static func title(_ text: String, _ claims: [Candidate]) -> String {
        var units = Array(text.utf16)
        for c in claims {
            for i in c.start..<min(c.end, units.count) {
                units[i] = 0x20
            }
        }

        var title = String(decoding: units, as: UTF16.self)
        title = title.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\t", with: " ")
        title = spaces.replace(title, with: " ")
        title = spaceBeforePunctuation.replace(title, with: "$1")
        title = doublePunctuation.replace(title, with: "$2")
        title = doubleStop.replace(title, with: ".")
        title = trim(trim(title, CharacterSet.whitespacesAndNewlines), CharacterSet(charactersIn: ",;:-–"))
        title = trim(title, .whitespacesAndNewlines)
        if let lead = reminderLead.match(title, at: 0), lead.length < (title as NSString).length {
            title = trim((title as NSString).substring(from: lead.length), .whitespacesAndNewlines)
        }

        // the full stop that a dictation puts at the end of the sentence (but not the one of an abbreviation such as "Dr.")
        if title.hasSuffix("."), !title.hasSuffix("..") {
            let head = String(title.dropLast())
            let lastWord = head.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            if lastWord.utf16.count > 3 {
                title = trim(head, .whitespacesAndNewlines, start: false)
            }
        }

        return title
    }

    private static func trim(_ text: String, _ set: CharacterSet, start trimStart: Bool = true) -> String {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while trimStart, start < end, set.contains(scalars[start]) {
            start = scalars.index(after: start)
        }

        while end > start, set.contains(scalars[scalars.index(before: end)]) {
            end = scalars.index(before: end)
        }

        return String(scalars[start..<end])
    }

    // MARK: - description: "Beschreibung ..." takes the rest of the text

    private static func description(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        guard let words = keywordRegex(ctx, .description, then: E + #"\s*:?\s*(?<rest>\S.*)$"#, dotAll: true) else {
            return
        }

        for m in words.matches(text) {
            let rest = m.group("rest").trimmingCharacters(in: .whitespacesAndNewlines)
            list.append(Candidate(kind: .description, start: m.index, length: m.length, slot: .description, name: rest))
        }
    }

    // MARK: - projects: #Name, or the keyword ("Projekt EIMER")

    private static let hashProject = NetRegex(#"(?<!\S)#(?<name>[^\s#@,;!?]+)"#)

    private static func projects(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        // #Name: the longest project that starts there (names may have spaces), else the word
        for i in positions(of: "#", in: text) {
            if let known = longestName(text, i + 1, ctx.projects) {
                list.append(Candidate(kind: .project, start: i, length: known.length + 1, slot: .project, name: known.name))
                continue
            }

            if let m = hashProject.match(text, from: i), m.index == i, ctx.allowNewProjects {
                let name = trimWord(m.group("name"))
                list.append(Candidate(kind: .project, start: i, length: name.utf16.count + 1, slot: .project, name: name, isNew: true))
            }
        }

        guard let words = keywordRegex(ctx, .project) else {
            return
        }

        for m in words.matches(text) {
            let at = m.end
            if let known = longestName(text, at, ctx.projects) {
                list.append(Candidate(kind: .project, start: m.index, length: m.length + known.length, slot: .project, name: known.name))
            } else if ctx.allowNewProjects, let word = nextWord(text, at) {
                list.append(Candidate(kind: .project, start: m.index, length: m.length + word.utf16.count, slot: .project, name: word, isNew: true))
            }
        }
    }

    /// The positions of `#`, `@` or `/` that stand at the start of the text or after a space.
    private static func positions(of mark: Character, in text: String) -> [Int] {
        let units = Array(text.utf16)
        let target = mark.utf16.first!
        var out: [Int] = []
        for (i, unit) in units.enumerated() where unit == target {
            if i == 0 || NetChar.isWhiteSpace(units[i - 1]) {
                out.append(i)
            }
        }

        return out
    }

    // MARK: - sections: /Name, or the keyword ("Abschnitt Planung")

    private static func sections(_ text: String, _ ctx: ParseContext, _ project: String?, _ accepted: inout [Candidate]) {
        guard !ctx.disabled.contains(.section), let sections = ctx.sections[(project ?? "").lowercased()], !sections.isEmpty else {
            return
        }

        var found: [Candidate] = []
        for i in positions(of: "/", in: text) {
            if let known = longestName(text, i + 1, sections) {
                found.append(Candidate(kind: .section, start: i, length: known.length + 1, slot: .section, name: known.name))
            }
        }

        if let words = keywordRegex(ctx, .section) {
            for m in words.matches(text) {
                if let known = longestName(text, m.end, sections) {
                    found.append(Candidate(kind: .section, start: m.index, length: m.length + known.length, slot: .section, name: known.name))
                }
            }
        }

        let first = found.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
            .first { c in !accepted.contains { c.start < $0.end && $0.start < c.end } }
        if let first {
            accepted.append(first)
        }
    }

    // MARK: - labels: @name, or the keyword ("Label Einkauf")

    private static let atLabel = NetRegex(#"(?<!\S)@(?<name>[^\s#@,;!?]+)"#)

    private static func labels(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        for i in positions(of: "@", in: text) {
            if let known = longestName(text, i + 1, ctx.labels) {
                list.append(Candidate(kind: .label, start: i, length: known.length + 1, name: known.name))
                continue
            }

            if let m = atLabel.match(text, from: i), m.index == i, ctx.allowNewLabels {
                let name = trimWord(m.group("name"))
                if !name.isEmpty {
                    list.append(Candidate(kind: .label, start: i, length: name.utf16.count + 1, name: name, isNew: true))
                }
            }
        }

        guard let words = keywordRegex(ctx, .label) else {
            return
        }

        for m in words.matches(text) {
            let at = m.end
            if let known = longestName(text, at, ctx.labels) {
                list.append(Candidate(kind: .label, start: m.index, length: m.length + known.length, name: known.name))
            } else if ctx.allowNewLabels, let word = nextWord(text, at) {
                list.append(Candidate(kind: .label, start: m.index, length: m.length + word.utf16.count, name: word, isNew: true))
            }
        }
    }

    // MARK: - priority: p1 … p4, !!1 … !!4, the keyword ("Priorität 1", "Priorität hoch")

    private static let priorityShort = NetRegex(#"(?<!\S)(?:p|!!)(?<n>[1-4])(?=$|[\s,.;:!?)])"#)

    private static func priorities(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        for m in priorityShort.matches(text) {
            list.append(Candidate(kind: .priority, start: m.index, length: m.length, slot: .priority, priority: Int(m.group("n")) ?? 4))
        }

        let levels = "(?<p>[1-4]|eins|zwei|drei|vier|one|two|three|four|hoch|high|mittel|medium|niedrig|low|dringend|urgent)"
        guard let words = keywordRegex(ctx, .priority, then: #"\s*:?\s*"# + levels + E) else {
            return
        }

        for m in words.matches(text) {
            let p: Int
            switch m.group("p").lowercased() {
            case "1", "eins", "one", "hoch", "high", "dringend", "urgent": p = 1
            case "2", "zwei", "two", "mittel", "medium": p = 2
            case "3", "drei", "three", "niedrig", "low": p = 3
            default: p = 4
            }

            list.append(Candidate(kind: .priority, start: m.index, length: m.length, slot: .priority, priority: p))
        }
    }

    // MARK: - deadline: "Deadline Freitag", "Frist 24.12.", {date}

    private static func deadlines(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        if let words = keywordRegex(ctx, .deadline) {
            for m in words.matches(text) {
                let at = m.end
                let date = list.enumerated().filter { $0.element.kind == .date && $0.element.start == at && $0.element.date != nil }
                    .sorted { ($0.element.length, -$0.offset) > ($1.element.length, -$1.offset) }.first?.element
                if let date {
                    list.append(Candidate(kind: .deadline, start: m.index, length: date.end - m.index, slot: .deadline, date: date.date))
                }
            }
        }

        let ns = text as NSString
        var i = ns.range(of: "{").location
        while i != NSNotFound {
            let close = ns.range(of: "}", range: NSRange(location: i, length: ns.length - i)).location
            if close == NSNotFound {
                break
            }

            let inner = ns.substring(with: NSRange(location: i + 1, length: close - i - 1))
            var found: [Candidate] = []
            dates(inner, ctx, &found)
            let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
            let date = found.first { $0.start == 0 && $0.length == trimmed && $0.date != nil } ?? found.first { $0.date != nil && trimmed == $0.length }
            // "{do}": nothing else can be meant there
            let only = date == nil ? onlyDay.matches(inner).first.map { nextWeekday(ctx.today, weekday($0.group("dow")), strictlyAfter: false) } : nil
            if let day = date?.date ?? only {
                list.append(Candidate(kind: .deadline, start: i, length: close - i + 1, slot: .deadline, date: day))
            }

            let next = i + 1
            i = next < ns.length ? ns.range(of: "{", range: NSRange(location: next, length: ns.length - next)).location : NSNotFound
        }
    }

    // MARK: - recurrence: "jeden Tag", "jeden Montag", "alle 2 Wochen", "every weekday"

    // a weekday, also short ("Mo", "Do.", "thu"), and a list of them ("Montag und Donnerstag", "Mo, Mi, Fr", "mon & thu")
    private static let dayShort = "mo|di|mi|do|fr|sa|so|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun"
    private static let day = "(?:(?:" + weekdays + ")|(?:" + dayShort + #")\.?)(?!\p{L})"#
    private static let listJoin = #"(?:\s*[,&+/]\s*|\s+(?:und|and)\s+)"#
    private static let dayList = day + "(?:" + listJoin + day + ")*"
    // "montags und donnerstags", "mondays"
    private static let plurals = "montags|dienstags|mittwochs|donnerstags|freitags|samstags|sonnabends|sonntags|mondays|tuesdays|wednesdays|thursdays|fridays|saturdays|sundays"
    private static let pluralList = "(?:" + plurals + ")(?:" + listJoin + "(?:" + plurals + "))*"
    private static let ordinals = #"ersten|zweiten|dritten|vierten|letzten|first|second|third|fourth|last|[1-4](?:\.|st|nd|rd|th)"#
    // the weekday after an ordinal, also short ("3rd fri", "1. Mo"); "do" and "so" are other words, too: with a capital, at the end, before a time or "im Monat"
    private static let ordinalDay = "(?:" + weekdays + "|" + sureDay + "|(?:sat|sun|tue|(?-i:Do|So))" + wEnd
        + #"|(?:do|so)\.?(?=\s*$|"# + inTheMonth + #"|\s+(?:"# + clockAfter + #"|(?:um|at)\s+\d)))"#
    // a number that is a day of the month: not "5th friday" – there is no rule for a fifth weekday, and the 5th would be wrong
    private static let noWeekdayNumber = #"(?!5(?:\.|st|nd|rd|th)\s+"# + ordinalDay + #"(?![\p{L}\p{N}_]))"#
    private static let inTheMonth = #"\s+(?:im\s+monat|des\s+monats|eines\s+monats|jeden\s+monats|of\s+(?:the|each|every)\s+month|in\s+the\s+month)"#
    // the day in a month: "am 15.", "on the 15th", "am letzten Tag", "am ersten Montag", "on the 3rd friday"
    private static let monthDetail = #"\s+(?:am|an|on\s+the|on)\s+(?:(?<mord>"# + ordinals + #")\s+(?<modow>"# + ordinalDay + ")|" + noWeekdayNumber
        + #"(?<mday>\d{1,2})(?:\.|st|nd|rd|th)?|(?<mlast>letzten\s+tag|last\s+day))"#

    // "jeden" / "every" with "!" counts from the check-off (as in Todoist: "every! 3 months"). Before a unit or a number any ending is read ("jedes Monat",
    // "jede 3 Monate"): people write it that way, and Todoist takes it.
    private static let recurrenceRegex = NetRegex(
        B + #"(?:(?<daily>täglich|taeglich|daily|(?:jede[ns]?|every)(?<bang>!)?\s+(?:tag|day))"#
        + #"|(?<weekdays>werktags|(?:jeden|every)(?<bang>!)?\s+(?:werktag|weekday|workday))"#
        + #"|(?<weekly>wöchentlich|woechentlich|weekly|(?:jede[ns]?|every)(?<bang>!)?\s+(?:woche|week))(?:\s+(?:(?:am|an|on)\s+)?(?<wdows>"# + dayList + "))?"
        + #"|(?<monthly>monatlich|monthly|(?:jede[ns]?|every)(?<bang>!)?\s+(?:monat|month))(?:"# + monthDetail + ")?"
        // not "every quarter of an hour"
        + #"|(?<quarterly>vierteljährlich|vierteljaehrlich|quartalsweise|quarterly|(?:jede[ns]?|every)(?<bang>!)?\s+(?:quartal|vierteljahr|quarter))(?!\s+(?:of|hour|past|to)(?!\p{L}))(?:"# + monthDetail + ")?"
        + #"|(?<yearly>jährlich|jaehrlich|yearly|annually|(?:jede[ns]?|every)(?<bang>!)?\s+(?:jahr|year))"#
        // a day of the year: "jeden 27. Januar", "every 27th of january", "every jan 27", "jeden 24.12."
        + #"|(?:jeden|every)(?<bang>!)?\s+(?:(?<yday>\d{1,2})(?:\.|st|nd|rd|th)?\s*(?:of\s+)?(?<ymon>"# + months + #")\.?|(?<ymon>"# + months
        + #")\.?\s+(?<yday>\d{1,2})(?:st|nd|rd|th)?(?![:.]\d|\s*(?:uhr|am|pm|o'clock)(?!\p{L}))|(?<yday>\d{1,2})\.(?<ymonth>\d{1,2})\.)"#
        + #"|(?:jedes|every)(?<bang>!)?\s+(?:(?<other>zweite|andere|2\.|other|second|2nd)\s+)?(?<weekend>wochenende|weekend)"#
        + #"|(?:jeden|jedes|every)(?<bang>!)?\s+(?<mlast>monatsletzten|monatsende|letzten\s+(?:tag\s+)?(?:des|im)\s+monats?|last\s+day\s+of\s+(?:the|each|every)\s+month|end\s+of\s+(?:the\s+)?month"#
        // "every last day of school" is something else
        + #"|(?:letzten\s+tag|last\s+day)(?!\s+(?:of|in|before|des|der|im|vom|vor)(?!\p{L})))"#
        // "every 15th day of the month" is the 15th, "every 15th day" every 15 days
        + #"|(?:jeden|every)(?<bang>!)?\s+(?<mday>\d{1,2})(?:\.|st|nd|rd|th)\s+(?:tag|day)"# + inTheMonth
        + #"|(?:jeden|jede|jedes|every)(?<bang>!)?\s+(?<nth>zweite[ns]?|dritte[ns]?|vierte[ns]?|other|second|third|fourth|(?:[2-9]|[1-9]\d)(?:\.|st|nd|rd|th))\s+(?<nunit>tag|woche|monat|jahr|day|week|month|year)(?:\s+(?:(?:am|an|on)\s+)?(?<wdows>"# + dayList + "))?"
        + #"|(?:jeden|every)(?<bang>!)?\s+(?<mord>"# + ordinals + #")\s+(?<modow>"# + ordinalDay + ")(?<inmonth>" + inTheMonth + ")?"
        + #"|(?:jeden|jede|every)(?<bang>!)?\s+(?:(?<other>anderen|other)\s+)?(?<dows>"# + dayList + ")"
        + "|(?<pdows>" + pluralList + ")"
        + #"|(?:alle|jede[ns]?|every)(?<bang>!)?\s+"# + number + #"\s+(?<unit>tage?n?|wochen?|monate?n?|jahre?n?|days?|weeks?|months?|years?)(?:\s+(?:(?:am|an|on)\s+)?(?<wdows>"# + dayList + ")|" + monthDetail + ")?"
        + #"|(?:jeden|every)(?<bang>!)?\s+"# + noWeekdayNumber + #"(?<mday>\d{1,2})(?:\.|st|nd|rd|th)?(?:\s+(?:des\s+monats|of\s+the\s+month))?"#
        + #")(?![\p{L}\p{N}_])"#)

    private static func recurrences(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        for m in recurrenceRegex.matches(text) {
            guard var rule = ruleOf(m), Recurrence.isValid(rule) else {
                continue
            }

            if m.has("bang") {
                rule += ";c"
            }

            let yearDay = m.has("yday") ? (month: monthOf(m), day: Int(m.group("yday")) ?? 0) : nil
            let c = Candidate(kind: .recurrence, start: m.index, length: m.length, slot: .recurrence, name: m.value,
                              date: firstOf(rule, yearDay, ctx.today), rule: rule)
            c.yearDay = yearDay
            list.append(c)
        }
    }

    private static func monthOf(_ m: NetMatch) -> Int {
        m.has("ymonth") ? Int(m.group("ymonth")) ?? 0 : month(m.group("ymon"))
    }

    /// The first day of a repeat on or after a start; a yearly one that names its day begins there (29 February: in the next leap year).
    private static func firstOf(_ rule: String, _ yearDay: (month: Int, day: Int)?, _ start: LocalDate) -> LocalDate {
        guard let yearDay else {
            return Recurrence.firstOnOrAfter(rule, start)
        }

        // two leap years are at most eight years apart
        for year in start.year...(start.year + 8) {
            if let date = makeDate(year, yearDay.month, yearDay.day), date >= start {
                return date
            }
        }

        return start
    }

    private static func ruleOf(_ m: NetMatch) -> String? {
        if m.has("yday") {
            // a day that no year has ("31 february") is none; 2028 is a leap year
            return makeDate(2028, monthOf(m), Int(m.group("yday")) ?? 0) == nil ? nil : "y:1"
        }

        if m.has("weekend") {
            return m.has("other") ? "w:2:6" : "w:1:6"
        }

        if m.has("quarterly") {
            return "m:3" + monthPart(m)
        }

        if m.has("daily") {
            return "d:1"
        }

        if m.has("weekdays") {
            return "wd"
        }

        if m.has("weekly") {
            return m.has("wdows") ? "w:1:\(daysOf(m.group("wdows")))" : "w:1"
        }

        if m.has("monthly") {
            return "m:1" + monthPart(m)
        }

        if m.has("yearly") {
            return "y:1"
        }

        if m.has("unit") {
            guard let n = numberValue(m.group("n")), (1...365).contains(n) else {
                return nil
            }

            let unit = m.group("unit").lowercased()
            let letter: Character = unit.hasPrefix("t") || unit.hasPrefix("d") ? "d" : unit.hasPrefix("w") ? "w" : unit.hasPrefix("m") ? "m" : "y"
            if letter == "w" && m.has("wdows") {
                return "w:\(n):\(daysOf(m.group("wdows")))"
            }

            if letter == "m" {
                return "m:\(n)" + monthPart(m)
            }

            if m.has("wdows") || m.has("mday") || m.has("mlast") || m.has("mord") {
                return nil
            }

            return "\(letter):\(n)"
        }

        if m.has("nunit") {
            // "jeden zweiten Tag", "jede dritte Woche am Montag", "every other month", "every 10th day"
            let w = m.group("nth").lowercased()
            let n = leadingNumber(w) ?? (w.hasPrefix("zw") || w == "other" || w == "second" ? 2 : w.hasPrefix("dr") || w == "third" ? 3 : 4)
            let unit = m.group("nunit").lowercased()
            let first = unit.first ?? "t"
            let letter: Character = first == "t" || first == "d" ? "d" : first == "w" ? "w" : first == "m" ? "m" : "y"
            if letter == "w" && m.has("wdows") {
                return "w:\(n):\(daysOf(m.group("wdows")))"
            }

            return m.has("wdows") ? nil : "\(letter):\(n)"
        }

        if m.has("mlast") {
            return "m:1:L"
        }

        if m.has("mord") {
            let dow = iso(weekday(m.group("modow")))
            let ord = ordinal(m.group("mord"))
            // "jeden zweiten Montag" and "jeden 2. Montag" are every other week; "jeden zweiten Montag im Monat" and "every 2nd monday" the second one of the month
            let fortnight = ["zweiten", "second", "2."].contains(m.group("mord").lowercased())
            return fortnight && !m.has("inmonth") ? "w:2:\(dow)" : "m:1:\(ord)x\(dow)"
        }

        if m.has("dows") {
            return "w:\(m.has("other") ? 2 : 1):\(daysOf(m.group("dows")))"
        }

        if m.has("pdows") {
            return "w:1:\(daysOf(m.group("pdows")))"
        }

        if m.has("mday") {
            return "m:1:\(m.group("mday"))"
        }

        return nil
    }

    // the part of a monthly rule after the interval: ":15", ":L", ":1x1", or nothing
    private static func monthPart(_ m: NetMatch) -> String {
        if m.has("mday") {
            return ":" + String(Int(m.group("mday")) ?? 1)
        }

        if m.has("mlast") {
            return ":L"
        }

        return m.has("mord") ? ":\(ordinal(m.group("mord")))x\(iso(weekday(m.group("modow"))))" : ""
    }

    // "2nd", "3." -> 2, 3; nil for a word
    private static func leadingNumber(_ word: String) -> Int? {
        Int(word.prefix { $0.isASCII && $0.isNumber })
    }

    private static func ordinal(_ word: String) -> String {
        if let number = leadingNumber(word) {
            return String(number)
        }

        switch word.lowercased() {
        case "ersten", "first": return "1"
        case "zweiten", "second": return "2"
        case "dritten", "third": return "3"
        case "vierten", "fourth": return "4"
        default: return "L"
        }
    }

    private static let listSplit = NetRegex(#"\s*[,&+/]\s*|\s+(?:und|and)\s+"#)

    // "Mo, Do und Sa" -> "1,4,6"
    private static func daysOf(_ list: String) -> String {
        let marker = "\u{1}"
        let parts = listSplit.replace(list, with: marker).components(separatedBy: marker)
        let days = Set(parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { iso(weekday($0)) })
        return days.sorted().map(String.init).joined(separator: ",")
    }

    // MARK: - options of a repeat: the end ("bis 31.12.", "until friday") and "ab Erledigung" / "after completion"

    private static let untilLead = NetRegex(B + #"(?:bis(?:\s+(?:zum|zur|einschließlich|einschliesslich))?|until|till|through|thru|endet\s+am|ends?\s+on|ending\s+on)\s+"#)
    private static let fromDoneRegex = NetRegex(B + #"(?:(?:ab|nach|seit)\s+(?:der\s+)?(?:erledigung|abschluss|fertigstellung)|after\s+(?:completion|completing(?:\s+it)?|it\s+is\s+done|done)|from\s+(?:the\s+)?completion)"# + E)

    private static func recurrenceOptions(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        guard list.contains(where: { $0.slots.contains(.recurrence) }) else {
            return
        }

        let ns = text as NSString
        let days = shortDays(text, ctx.today)
        for m in untilLead.matches(text) {
            let at = m.end
            var found: [Candidate] = []
            dates(ns.substring(from: at), ctx, &found)
            let date = found.enumerated().filter { $0.element.start == 0 && $0.element.date != nil && $0.element.time == nil }
                .sorted { ($0.element.length, -$0.offset) > ($1.element.length, -$1.offset) }.first?.element
            if let date {
                list.append(Candidate(kind: .recurrence, start: m.index, length: m.length + date.length, slot: .until, date: date.date))
            } else if let day = days.first(where: { $0.day == at }) {
                // "bis so" at the end: only the whole text says that it is one
                list.append(Candidate(kind: .recurrence, start: m.index, length: day.end - m.index, slot: .until, date: day.date))
            }
        }

        for m in fromDoneRegex.matches(text) {
            list.append(Candidate(kind: .recurrence, start: m.index, length: m.length, slot: .fromDone))
        }
    }

    // MARK: - dates

    private static let lead = #"(?:(?:am|on|bis(?:\s+zum)?|by|für|fuer|for|ab|due)\s+)?"#
    private static let isoDate = NetRegex(B + lead + #"(?<y>\d{4})-(?<m>\d{1,2})-(?<d>\d{1,2})"# + E)
    // 24.12. / 24.12.2026 / 24.12.26 (the full stop after the month is needed without a year: "15.30" is a time)
    private static let numericDate = NetRegex(B + lead + #"(?<d>\d{1,2})\.(?<m>\d{1,2})\.(?:(?<y>\d{4}|\d{2})"# + E + ")?")
    // 24/12, 24/12/2026 (the day first, as in Germany and the UK)
    private static let slashDate = NetRegex(B + lead + #"(?<d>\d{1,2})/(?<m>\d{1,2})(?:/(?<y>\d{4}|\d{2}))?"# + E)
    // 24. Dezember (2026) / 24 Dec / 3rd of March
    private static let dayMonth = NetRegex(B + lead + #"(?:(?:den|the)\s+)?(?<d>\d{1,2})(?:\.|st|nd|rd|th)?\s*(?:of\s+)?(?<mon>"# + months + #")\.?(?:\s+(?<y>\d{4}))?"# + E)
    // December 24(th)(, 2026)
    private static let monthDay = NetRegex(B + lead + "(?<mon>" + months + #")\.?\s+(?<d>\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(?<y>\d{4}))?"# + E)
    // am 15. (this month, or the next when the day has passed); MatDo's `{E}?` after it is an optional assertion, which asks nothing
    private static let dayOnly = NetRegex(B + #"(?:am|on\s+the)\s+(?<d>\d{1,2})(?:\.|st|nd|rd|th)"#)
    private static let relative = NetRegex(B + lead + #"(?:(?<w>übermorgen|uebermorgen|day\s+after\s+tomorrow|heute?|today|tonight|morgen|mor|tomorrow|tmrw?)(?:\s+(?<part>"# + dayParts + "))?)" + E)
    private static let inSpan = NetRegex(B + #"(?:in|innerhalb\s+von)\s+"# + number + #"\s+(?<unit>tage?n?|wochen?|monate?n?|jahre?n?|days?|weeks?|months?|years?)"# + E)
    private static let weekdayRegex = NetRegex(B + lead + #"(?<next>übernächste[nrs]?|uebernaechste[nrs]?|nächste[nrs]?|naechste[nrs]?|kommende[nrs]?|diese[nrs]?|next|this|coming)?\s*(?<dow>"# + weekdays + ")" + E)
    // a week that is named: next week, the week after next
    private static let weekWords = #"(?<after>übernächste[nrs]?|uebernaechste[nrs]?)\s+woche|(?:nächste[nrs]?|naechste[nrs]?|kommende[nrs]?)\s+woche|next\s+week|(?<after2>week\s+after\s+next)"#
    // a weekday in that week, in either order: "nächste Woche Mittwoch", "Mittwoch nächste Woche", "am Mittwoch der nächsten Woche", "next week friday"
    private static let weekThenDay = NetRegex(B + lead + "(?:" + weekWords + #")\s+(?:am\s+|on\s+)?(?<dow>"# + weekdays + "|" + sureDay + ")" + E)
    private static let dayThenWeek = NetRegex(B + lead + "(?<dow>" + weekdays + "|" + sureDay + #")\s+(?:in\s+der\s+|der\s+|in\s+)?(?:"# + weekWords + ")" + E)

    // MARK: days in short: "mo", "Di.", "am do", "fri"

    // A word of its own: no part of "Mo-Fr", "#mo" or "di@example.com".
    private static let W = #"(?<![^\s(])"#
    private static let wEnd = #"\.?(?=$|[\s,;:!?)])"#
    // These are days wherever they stand – but "5 mo" and "5 mi" are months and miles, and "Fr. Müller" is a person.
    private static let sureDay = #"(?:(?<!(?:^|\s)\d{1,3}\s)(?:mon?|mi)|di|fri|fr(?!\.\s+(?-i:\p{Lu}))|sa|tues|wed|thurs|thur|thu)"# + wEnd
    // These are other words, too ("so schnell wie möglich", "do the dishes", "the sun", "ich tue"): the text around them has to say that a day is meant.
    private static let noDayAfter = #"(?<!(?:^|\s)(?:to|the|i|we|you|they|ich|wir)\s)"#
    private static let clockAfter = #"(?:\d{1,2}(?:[:.]\d{2})?(?:\s*[-–]\s*\d{1,2}(?:[:.]\d{2})?)?\s*(?:uhr|am|pm|o'clock)(?![\p{L}\p{N}_])|\d{1,2}:\d{2})"#
    private static let nextWords = "übernächste[nrs]?|uebernaechste[nrs]?|nächste[nrs]?|naechste[nrs]?|kommende[nrs]?|diese[nrs]?|next|this|coming"
    private static let nextOne = "übernächsten|uebernaechsten|nächsten|naechsten|kommenden"

    private static let shortDay: NetRegex = {
        // "mo", "am Di.", "nächsten fr", "by fri"
        let sure = lead + "(?:(?<next>" + nextWords + #")\s+)?(?<dow>"# + sureDay + ")"
        // "am so", "am nächsten do", "kommenden so" – not "I am so happy"
        let german = #"(?:(?<!(?:^|\s)i\s)am\s+(?:(?<next>"# + nextOne + #")\s+)?|(?<next>"# + nextOne + #"|diesen)\s+)(?<dow>so|do)"# + wEnd
        // "on sat", "next sun"
        let english = #"(?:on\s+(?:(?<next>next|this|coming)\s+)?|(?<next>next|this|coming)\s+)(?<dow>sat|sun|tue)"# + wEnd
        // with a time behind it: "do 9:30", "so 15 Uhr" ("so um 15 Uhr" is about three)
        let withTime = lead + noDayAfter + #"(?:(?<dow>so)(?=\.?\s+"# + clockAfter + #")|(?<dow>do|sat|sun|tue)(?=\.?\s+(?:"# + clockAfter
            + #"|(?:um|at)\s+\d))|(?<today>(?-i:heu))(?=\s+(?:"# + clockAfter + #"|um\s+\d)))"# + wEnd
        // the last word, or before the marks behind it: "Oma anrufen so #Familie p2"
        let last = "(?!^)" + lead + noDayAfter
            + #"(?:(?<dow>so|do|sat|sun|tue)|(?<today>(?-i:heu)))(?=\.?(?:\s*$|\s+(?:[#@/\{]|(?:p|!!)[1-4](?![\p{L}\p{N}_]))))"# + wEnd
        // with a capital in the middle of a sentence: "Zahnarzt Do mit Anna"
        let capital = #"(?:(?<=[^\s.!?:;(]\s)"# + lead + #"|(?:bis(?:\s+zum)?|by|für|fuer|for|ab|due)\s+)"# + noDayAfter + "(?<dow>(?-i:So|Do|Sat|Sun|Tue))" + wEnd
        return NetRegex(W + "(?:" + [sure, german, english, withTime, last, capital].joined(separator: "|") + ")")
    }()

    // "Mo-Fr", "Mo, Mi und Fr", "Sa & So": several days are no date
    private static let dayRun = NetRegex(B + day + #"(?:\s*(?:[-–—/&+,]|(?<![\p{L}])(?:bis|und|oder|and|or|to|till|until)(?![\p{L}]))\s*"# + day + ")+")
    // "Do, 24.12.", "Freitag den 24. Dezember": the day of the week that stands before a date belongs to it
    private static let dayBeforeDate = NetRegex(W + lead + "(?:" + weekdays + "|(?:" + dayShort + #")\.?)(?:\s*,)?\s+(?:(?:den|the)\s+)?$"#)
    private static let onlyDay = NetRegex(#"^\s*(?<dow>"# + dayShort + #")\.?\s*$"#)

    /// The days in two or three letters: where the words begin (with "am", "bis"), where the day itself does, and its date.
    private static func shortDays(_ text: String, _ today: LocalDate) -> [(start: Int, day: Int, end: Int, date: LocalDate)] {
        shortDay.matches(text).compactMap { m in
            if let at = m.groupIndex("today") {
                return (m.index, at, m.end, today)
            }

            guard let at = m.groupIndex("dow"), !isInRun(text, at, m.group("dow")) else {
                return nil
            }

            return (m.index, at, m.end, namedDay(today, m))
        }
    }

    private static func isInRun(_ text: String, _ start: Int, _ day: String) -> Bool {
        dayRun.matches(text).contains { start < $0.end && $0.index < start + day.utf16.count }
    }

    /// The day of the week of a match, with "next" and "the one after" before it.
    private static func namedDay(_ today: LocalDate, _ m: NetMatch) -> LocalDate {
        let word = m.group("next").lowercased()
        let strictly = !word.isEmpty && !word.hasPrefix("dies") && word != "this"
        let date = nextWeekday(today, weekday(m.group("dow")), strictlyAfter: strictly)
        // "übernächsten Freitag": the one after the next one
        return word.hasPrefix("über") || word.hasPrefix("ueber") ? date.adding(days: 7) : date
    }

    // a moment from now: "in 10 min", "in 2 Stunden", "in einer halben Stunde", "in 15 minutes", "in an hour"
    private static let inTime = NetRegex(B + #"(?:in|innerhalb\s+von)\s+(?:(?<half>einer\s+halben\s+stunde|half\s+an\s+hour|a\s+half\s+hour)|"# + number
        + #"\s*(?<unit>minuten|minute|minutes|mins?|stunden|stunde|std|hours?|hrs?|h))"# + E)
    private static let named = NetRegex(B + lead + #"(?:(?<nextweek>nächste\s+woche|naechste\s+woche|kommende\s+woche|next\s+week)"#
        + #"|(?<nextmonth>nächsten\s+monat|naechsten\s+monat|kommenden\s+monat|next\s+month)"#
        + #"|(?<nextyear>nächstes\s+jahr|naechstes\s+jahr|next\s+year)"#
        + #"|(?<weekafter>übernächste[nrs]?\s+woche|uebernaechste[nrs]?\s+woche|week\s+after\s+next)"#
        + #"|(?<weekend>(?:am\s+|this\s+|dieses\s+)?wochenende|(?:this\s+)?weekend)"#
        + #"|(?<endweek>ende\s+der\s+woche|end\s+of\s+(?:the\s+)?week)"#
        + #"|(?<endmonth>monatsende|ende\s+des\s+monats|end\s+of\s+(?:the\s+)?month))"# + E)

    private static func dates(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        let today = ctx.today
        let before = list.count

        for m in isoDate.matches(text) {
            addDate(&list, m, makeDate(int(m, "y"), int(m, "m"), int(m, "d")))
        }

        for m in numericDate.matches(text) {
            addDate(&list, m, resolve(today, m.has("y") ? year(int(m, "y")) : nil, int(m, "m"), int(m, "d")))
        }

        for m in slashDate.matches(text) {
            addDate(&list, m, resolve(today, m.has("y") ? year(int(m, "y")) : nil, int(m, "m"), int(m, "d")))
        }

        for m in dayMonth.matches(text) {
            addDate(&list, m, resolve(today, m.has("y") ? int(m, "y") : nil, month(m.group("mon")), int(m, "d")))
        }

        for m in monthDay.matches(text) {
            addDate(&list, m, resolve(today, m.has("y") ? int(m, "y") : nil, month(m.group("mon")), int(m, "d")))
        }

        // "Do, 24.12.": the day of the week goes along
        let ns = text as NSString
        for c in Array(list[before...]) {
            if let m = dayBeforeDate.matches(ns.substring(to: c.start)).first {
                list.append(Candidate(kind: .date, start: m.index, length: c.end - m.index, slot: .date, date: c.date))
            }
        }

        for m in dayOnly.matches(text) {
            let d = int(m, "d")
            var date = makeDate(today.year, today.month, d)
            if date == nil || date! < today {
                let next = today.adding(months: 1)
                date = makeDate(next.year, next.month, d)
            }

            addDate(&list, m, date)
        }

        for m in relative.matches(text) {
            let w = m.group("w").lowercased()
            let date: LocalDate
            switch w {
            case "heute", "heut", "today", "tonight": date = today
            case "morgen", "mor", "tomorrow", "tmr", "tmrw": date = today.adding(days: 1)
            default: date = today.adding(days: 2)
            }

            var time: LocalTime? = w == "tonight" ? LocalTime(19, 0) : nil
            if m.has("part") {
                time = dayPart(m.group("part"))
            }

            let c = Candidate(kind: .date, start: m.index, length: m.length, slot: .date, date: date, time: time)
            if time != nil {
                c.slots.insert(.time)
            }

            list.append(c)
        }

        for m in inSpan.matches(text) {
            guard let n = numberValue(m.group("n")), n <= 3650 else {
                continue
            }

            let unit = m.group("unit").lowercased()
            let date: LocalDate
            switch unit.first {
            case "t", "d": date = today.adding(days: n)
            case "w": date = today.adding(days: 7 * n)
            case "m": date = today.adding(months: n)
            default: date = today.adding(years: n)
            }

            addDate(&list, m, date)
        }

        for m in weekdayRegex.matches(text) {
            addDate(&list, m, namedDay(today, m))
        }

        for day in shortDays(text, today) {
            let c = Candidate(kind: .date, start: day.start, length: day.end - day.start, slot: .date, date: day.date)
            c.isShortDay = true
            list.append(c)
        }

        // a weekday of a named week (the weeks start on Monday): longer than the week or the weekday alone, so it wins over both
        for regex in [weekThenDay, dayThenWeek] {
            for m in regex.matches(text) {
                // "nächste Woche Mo-Fr" is no Monday
                if let at = m.groupIndex("dow"), m.group("dow").utf16.count < 6, isInRun(text, at, m.group("dow")) {
                    continue
                }

                let weeks = m.has("after") || m.has("after2") ? 2 : 1
                let dow = weekday(m.group("dow"))
                addDate(&list, m, today.monday.adding(days: 7 * weeks + (dow + 6) % 7))
            }
        }

        // a moment from now: a day and a time (over midnight too)
        for m in inTime.matches(text) {
            var minutes: Int
            if m.has("half") {
                minutes = 30
            } else {
                let unit = m.group("unit").lowercased()
                let hours = unit.hasPrefix("s") || unit.hasPrefix("h")
                guard let n = numberValue(m.group("n")), n != 0, hours ? n <= 72 : n <= 600 else {
                    continue
                }

                minutes = hours ? n * 60 : n
            }

            let total = ctx.now.minutes + minutes
            let date = today.adding(days: total / 1440)
            let c = Candidate(kind: .date, start: m.index, length: m.length, slot: .date, date: date, time: LocalTime((total % 1440) / 60, total % 60))
            c.slots.insert(.time)
            list.append(c)
        }

        for m in named.matches(text) {
            let date: LocalDate
            if m.has("nextweek") {
                date = nextWeekday(today, 1, strictlyAfter: true)
            } else if m.has("nextmonth") {
                date = today.firstOfMonth.adding(months: 1)
            } else if m.has("nextyear") {
                date = LocalDate(today.year + 1, 1, 1)!
            } else if m.has("weekafter") {
                date = today.monday.adding(days: 14)
            } else if m.has("weekend") {
                date = today.isWeekend ? today : nextWeekday(today, 6, strictlyAfter: false)
            } else if m.has("endweek") {
                date = today.isWeekend ? today : nextWeekday(today, 5, strictlyAfter: false)
            } else {
                date = today.adding(days: today.daysInMonth - today.day)
            }

            addDate(&list, m, date)
        }
    }

    // MARK: - times

    private static let timeLead = #"(?:(?:um|gegen|ab|at|@|by)\s*)?"#
    private static let suffix = #"(?:\s*(?<ampm>am|pm|a\.m\.|p\.m\.))?(?:\s*(?<uhr>uhr|h|o'clock|oclock)(?![\p{L}\p{N}_]))?(?:\s+(?<part>morgens|vormittags|nachmittags|abends|nachts|in\s+the\s+(?:morning|afternoon|evening)|am\s+(?:morgen|vormittag|nachmittag|abend)))?"#
    // 15:30, 9.30 Uhr, um 15 Uhr, 3pm, 3:30 pm, um 7 abends
    private static let clockTime = NetRegex(B + timeLead + #"(?<h>\d{1,2})(?:[:.](?<min>\d{2}))?"# + suffix + E)
    // um drei (Uhr), at five pm
    private static let wordTime = NetRegex(B + #"(?:um|at)\s+(?<w>eins|ein|zwei|drei|vier|fünf|fuenf|sechs|sieben|acht|neun|zehn|elf|zwölf|zwoelf|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"# + suffix + E)
    // halb vier (= 3:30)
    private static let halfTime = NetRegex(B + #"(?:um\s+)?halb\s+(?<h>\d{1,2}|eins|zwei|drei|vier|fünf|fuenf|sechs|sieben|acht|neun|zehn|elf|zwölf|zwoelf)"# + suffix + E)

    // 9-10:30, 9–10 Uhr, von 9 bis 10:30 Uhr, 2-3pm, from 9 to 11 am
    private static let timeSpan = NetRegex(
        B + #"(?:(?<from>von|from)\s+|(?<lead>um|gegen|ab|at|@)\s*)?(?<h1>\d{1,2})(?:[:.](?<min1>\d{2}))?(?:\s*(?<ampm1>am|pm|a\.m\.|p\.m\.))?(?:\s*(?<uhr1>uhr|h)(?![\p{L}\p{N}_]))?"#
            + #"(?:\s*[-–—]\s*|\s+(?:bis|to|till|until)\s+)(?:um\s+)?(?<h2>\d{1,2})(?:[:.](?<min2>\d{2}))?"# + suffix + E)

    /// A bare "2h" is a length, a bare "15h" a time of day ("um 2h" is one too).
    private static let longestBareHours = 6

    /// A span of time: the task starts at its first time and takes until the second. Two bare numbers are none ("3-4 Äpfel"): one side needs a colon, "Uhr" or
    /// am/pm, or the span starts with "um" – or says "von 9 bis 11" in a text that names a day too.
    private static func timeSpans(_ text: String, _ list: inout [Candidate]) {
        let units = Array(text.utf16)
        let hasDay = list.contains { $0.slots.contains(.date) || $0.slots.contains(.recurrence) }
        for m in timeSpan.matches(text) {
            let h1 = int(m, "h1")
            let h2 = int(m, "h2")
            func colon(_ group: String) -> Bool { m.groupIndex(group).map { $0 > 0 && units[$0 - 1] == 0x3A } ?? false }
            var clock = colon("min1") || colon("min2") || m.has("lead") || m.has("ampm1") || m.has("ampm")
            clock = clock || says(m, "uhr1", "uhr") || says(m, "uhr", "uhr") || says(m, "uhr", "o'clock") || says(m, "uhr", "oclock")
            // "1-2h" is a guess of the length
            clock = clock || ((m.has("uhr1") || m.has("uhr")) && (h1 > longestBareHours || h2 > longestBareHours))
            if !clock && !(m.has("from") && hasDay) {
                continue
            }

            let min1 = m.has("min1") ? int(m, "min1") : 0
            // "2-3pm", "7 bis 9 abends": the half of the day counts for both, unless the start is then after the end ("11-1pm")
            var start = makeTime(h1, min1, m.has("ampm1") ? m.group("ampm1") : m.group("ampm"), m.group("part"))
            guard let end = makeTime(h2, m.has("min2") ? int(m, "min2") : 0, m.group("ampm"), m.group("part")) else {
                continue
            }

            if let first = start, first > end, !m.has("ampm1"), m.has("ampm") || m.has("part") {
                start = makeTime(h1, min1, "", "")
            }

            guard let start, start != end else {
                continue
            }

            // over midnight too: 22–1 Uhr is three hours
            let minutes = (end.minutes - start.minutes + 1440) % 1440
            let c = Candidate(kind: .time, start: m.index, length: m.length, slot: .time, time: start)
            c.minutes = minutes
            c.slots.insert(.duration)
            list.append(c)
        }
    }

    private static func says(_ m: NetMatch, _ group: String, _ word: String) -> Bool {
        m.has(group) && m.group(group).caseInsensitiveCompare(word) == .orderedSame
    }

    private static func times(_ text: String, _ ctx: ParseContext, _ list: inout [Candidate]) {
        timeSpans(text, &list)
        let units = Array(text.utf16)
        for m in clockTime.matches(text) {
            let leadText = m.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let hasLead = ["um", "gegen", "at", "@", "ab", "by"].contains { leadText.hasPrefix($0) }
            let hasMinutes = m.has("min")
            let colon = hasMinutes && (m.groupIndex("min").map { $0 > 0 && units[$0 - 1] == 0x3A } ?? false)

            // a bare number is not a time ("3 Äpfel"); "15.30" only with "um" or "Uhr" (it could be a date or an amount)
            if !(colon || hasLead || m.has("uhr") || m.has("ampm")) {
                continue
            }

            // "2h" is how long it takes, not two in the morning
            if !hasLead && !hasMinutes && says(m, "uhr", "h") && !m.has("part") && int(m, "h") <= longestBareHours {
                continue
            }

            if let time = makeTime(int(m, "h"), hasMinutes ? int(m, "min") : 0, m.group("ampm"), m.group("part")) {
                list.append(Candidate(kind: .time, start: m.index, length: m.length, slot: .time, time: time))
            }
        }

        for m in wordTime.matches(text) {
            if let time = makeTime(numberValue(m.group("w")) ?? -1, 0, m.group("ampm"), m.group("part")) {
                list.append(Candidate(kind: .time, start: m.index, length: m.length, slot: .time, time: time))
            }
        }

        for m in halfTime.matches(text) {
            let h = numberValue(m.group("h")) ?? -1
            if let time = makeTime(h == 0 ? 23 : h - 1, 30, m.group("ampm"), m.group("part")) {
                list.append(Candidate(kind: .time, start: m.index, length: m.length, slot: .time, time: time))
            }
        }
    }

    // MARK: - how long it takes

    private static let minuteWords = "(?:minuten|minutes|minute|mins?)"
    private static let hourWords = "(?:stunden|stunde|std|hours?|hrs?|h)"

    /// The longest length a text can say, in minutes ("24h Service" is a name, not a length).
    private static let longestSaid = 720

    // 30 Min., 45min, 2 Stunden, 1,5 Std., 1 Std. 30 Min., 1h30, eine halbe Stunde, anderthalb Stunden, für 20 Minuten, 2 hours long
    private static let durationRegex: NetRegex = {
        let lead = #"(?:(?:für|fuer|for|dauer|duration)\s*:?\s+)?(?:(?:ca\.|ca|circa|etwa|ungefähr|about)\s+)?"#
        let ways = [
            #"(?<h>\d{1,2})\s*"# + hourWords + #"\.?\s*(?:(?:und|and)\s+)?(?<m>\d{1,2})\s*(?:"# + minuteWords + "|m)",
            #"(?<h>\d{1,2})h(?<m>\d{2})"#,
            #"(?<whole>\d{1,2})[.,](?<part>25|5|50|75)\s*"# + hourWords,
            #"(?<quarter>(?:eine\s+)?viertelstunde|(?:a\s+)?quarter\s+of\s+an\s+hour)"#,
            #"(?<half>(?:eine\s+)?halbe\s+stunde|half\s+an\s+hour|(?:a\s+)?half\s+hour)"#,
            #"(?<three>(?:eine\s+)?dreiviertelstunde)"#,
            #"(?<onehalf>(?:anderthalb|eineinhalb)\s+stunden|(?:an|one)\s+hour\s+and\s+a\s+half|one\s+and\s+a\s+half\s+hours)"#,
            number + #"\s*(?:(?<minutes>"# + minuteWords + ")|(?<hours>" + hourWords + "))",
        ]
        return NetRegex(B + lead + "(?:" + ways.joined(separator: "|") + ")" + E + #"(?:(?<=min|mins|std|hr|hrs)\.)?(?:\s+(?:lang|long)"# + E + ")?")
    }()

    // "in 10 Minuten" is a moment, "alle 2 Stunden" a repeat, "nach 30 Minuten" a part of the sentence
    private static let notLongBefore = NetRegex(
        B + #"(?:in|innerhalb\s+von|binnen|alle|jede[nrs]?|every|each|vor|nach|within|after|before|ab|seit|since|bis|until|per|pro)\s+$"#)
    private static let notLongAfter = NetRegex(
        #"^(?:-[\p{L}\p{N}]|\s+(?:vor|nach|vorher|nachher|danach|davor|später|spaeter|before|after|ago|earlier|later)"# + E + ")")

    private static func durations(_ text: String, _ list: inout [Candidate]) {
        let ns = text as NSString
        for m in durationRegex.matches(text) {
            let minutes: Int
            if m.has("m") {
                minutes = int(m, "h") * 60 + int(m, "m")
            } else if m.has("whole") {
                minutes = int(m, "whole") * 60 + (m.group("part") == "25" ? 15 : m.group("part") == "75" ? 45 : 30)
            } else if m.has("quarter") {
                minutes = 15
            } else if m.has("half") {
                minutes = 30
            } else if m.has("three") {
                minutes = 45
            } else if m.has("onehalf") {
                minutes = 90
            } else {
                minutes = (numberValue(m.group("n")) ?? 0) * (m.has("hours") ? 60 : 1)
            }

            if !(1...longestSaid).contains(minutes) || !notLongBefore.matches(ns.substring(to: m.index)).isEmpty || !notLongAfter.matches(ns.substring(from: m.end)).isEmpty {
                continue
            }

            let c = Candidate(kind: .duration, start: m.index, length: m.length, slot: .duration)
            c.minutes = minutes
            list.append(c)
        }
    }

    private static func makeTime(_ hour: Int, _ minute: Int, _ ampm: String, _ part: String) -> LocalTime? {
        var hour = hour
        guard (0...24).contains(hour), (0...59).contains(minute) else {
            return nil
        }

        let a = ampm.replacingOccurrences(of: ".", with: "").lowercased()
        let p = part.lowercased()
        if a == "pm" || p.contains("nachmittag") || p.contains("abend") || p.contains("afternoon") || p.contains("evening") {
            if hour < 12 {
                hour += 12
            }
        } else if a == "am" && hour == 12 {
            hour = 0
        } else if p.contains("nacht") && (8..<12).contains(hour) {
            hour += 12
        }

        if hour == 24 {
            hour = 0
        }

        return hour > 23 ? nil : LocalTime(hour, minute)
    }

    private static func dayPart(_ part: String) -> LocalTime {
        let p = part.lowercased()
        switch p {
        case "früh", "frueh", "morgens", "morning": return LocalTime(8, 0)!
        case _ where p.hasPrefix("vormittag"): return LocalTime(10, 0)!
        case _ where p.hasPrefix("mittag") || p == "noon": return LocalTime(12, 0)!
        case _ where p.hasPrefix("nachmittag") || p == "afternoon": return LocalTime(15, 0)!
        case _ where p.hasPrefix("nacht") || p == "night": return LocalTime(21, 0)!
        default: return LocalTime(19, 0)!
        }
    }

    // MARK: - helpers

    /// The keywords of a kind, the longest first, and what follows them; nil when the person has none. The words are anybody's: one that makes no pattern is left out
    /// (it is kept with the list and synced, and the quick add would end the app with every letter typed).
    private static func keywordRegex(_ ctx: ParseContext, _ kind: KeywordKind, then rest: String = #"\s*:?\s+"#, dotAll: Bool = false) -> NetRegex? {
        guard let words = ctx.keywords[kind], !words.isEmpty else {
            return nil
        }

        var seen = Set<String>()
        var parts: [String] = []
        for word in words where !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let escaped = NetRegex.escape(word.trimmingCharacters(in: .whitespacesAndNewlines))
            if seen.insert(escaped.lowercased()).inserted, (try? NetRegex(checked: escaped)) != nil {
                parts.append(escaped)
            }
        }

        let sorted = parts.enumerated().sorted { ($0.element.utf16.count, -$0.offset) > ($1.element.utf16.count, -$1.offset) }.map(\.element)
        return sorted.isEmpty ? nil : try? NetRegex(checked: B + "(?:" + sorted.joined(separator: "|") + ")" + rest, dotAll: dotAll)
    }

    /// The longest of `names` that stands at `at` and ends at the end of a word (any case).
    private static func longestName(_ text: String, _ at: Int, _ names: [String]) -> (name: String, length: Int)? {
        let ns = text as NSString
        let units = Array(text.utf16)
        var best: (name: String, length: Int)?
        for name in names {
            let length = name.utf16.count
            if length == 0 || at + length > ns.length || (best != nil && length <= best!.length) {
                continue
            }

            if ns.substring(with: NSRange(location: at, length: length)).compare(name, options: [.caseInsensitive, .literal]) != .orderedSame {
                continue
            }

            let end = at + length
            if end < units.count && (NetChar.isLetterOrDigit(units[end]) || units[end] == 0x5F) {
                continue
            }

            best = (name, length)
        }

        return best
    }

    private static let wordRegex = NetRegex(#"[\p{L}\p{N}_\-\.&+]+"#, ignoreCase: false)

    private static func nextWord(_ text: String, _ at: Int) -> String? {
        guard let m = wordRegex.match(text, at: at) else {
            return nil
        }

        let word = trimWord(m.value)
        return word.isEmpty ? nil : word
    }

    private static func trimWord(_ word: String) -> String {
        var word = word
        while let last = word.last, ".,;:!?)-".contains(last) {
            word.removeLast()
        }

        return word
    }

    private static func addDate(_ list: inout [Candidate], _ m: NetMatch, _ date: LocalDate?) {
        guard let date else {
            return
        }

        list.append(Candidate(kind: .date, start: m.index, length: m.length, slot: .date, date: date))
    }

    private static func int(_ m: NetMatch, _ group: String) -> Int {
        Int(m.group(group)) ?? 0
    }

    private static func year(_ y: Int) -> Int {
        y < 100 ? 2000 + y : y
    }

    private static func makeDate(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? {
        (1900...2200).contains(y) ? LocalDate(y, m, d) : nil
    }

    /// A day and month without a year: this year, or the next when it has passed.
    private static func resolve(_ today: LocalDate, _ year: Int?, _ month: Int, _ day: Int) -> LocalDate? {
        if let year {
            return makeDate(year, month, day)
        }

        var date = makeDate(today.year, month, day)
        if let found = date, found < today {
            date = makeDate(today.year + 1, month, day)
        }

        return date
    }

    /// `dow` as .NET's DayOfWeek (0 = Sunday).
    static func nextWeekday(_ from: LocalDate, _ dow: Int, strictlyAfter: Bool) -> LocalDate {
        var diff = (dow - from.weekday + 7) % 7
        if diff == 0 && strictlyAfter {
            diff = 7
        }

        return from.adding(days: diff)
    }

    private static func iso(_ dow: Int) -> Int {
        dow == 0 ? 7 : dow
    }

    // a weekday by its first letters: full ("Montag", "monday"), short ("Mo.", "thu") or plural ("montags", "mondays"); as .NET's DayOfWeek
    private static func weekday(_ word: String) -> Int {
        var w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        while w.hasSuffix(".") {
            w.removeLast()
        }

        w = w.lowercased()
        if w.hasPrefix("mo") { return 1 }
        if w.hasPrefix("di") || w.hasPrefix("tu") { return 2 }
        if w.hasPrefix("mi") || w.hasPrefix("we") { return 3 }
        if w.hasPrefix("do") || w.hasPrefix("th") { return 4 }
        if w.hasPrefix("fr") { return 5 }
        if w.hasPrefix("sa") || w.hasPrefix("sonna") { return 6 }
        return 0
    }

    private static func month(_ word: String) -> Int {
        let w = word.lowercased()
        if w.hasPrefix("jan") || w.hasPrefix("jän") { return 1 }
        if w.hasPrefix("feb") { return 2 }
        if w.hasPrefix("mär") || w.hasPrefix("mae") || w == "mrz" || w.hasPrefix("mar") { return 3 }
        if w.hasPrefix("apr") { return 4 }
        if w == "mai" || w == "may" { return 5 }
        if w.hasPrefix("jun") { return 6 }
        if w.hasPrefix("jul") { return 7 }
        if w.hasPrefix("aug") { return 8 }
        if w.hasPrefix("sep") { return 9 }
        if w.hasPrefix("okt") || w.hasPrefix("oct") { return 10 }
        if w.hasPrefix("nov") { return 11 }
        return 12
    }

    private static func numberValue(_ word: String) -> Int? {
        if !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return Int(word)
        }

        switch word.lowercased() {
        case "ein", "eine", "einen", "einem", "einer", "eins", "a", "an", "one": return 1
        case "zwei", "two": return 2
        case "drei", "three": return 3
        case "vier", "four": return 4
        case "fünf", "fuenf", "five": return 5
        case "sechs", "six": return 6
        case "sieben", "seven": return 7
        case "acht", "eight": return 8
        case "neun", "nine": return 9
        case "zehn", "ten": return 10
        case "elf", "eleven": return 11
        case "zwölf", "zwoelf", "twelve": return 12
        default: return nil
        }
    }
}
