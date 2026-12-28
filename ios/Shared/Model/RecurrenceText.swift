import Foundation

/// A rule of a repeating task in words, as MatDo says it (`Recurrence.Describe`, its texts `Recurrence.*`).
enum RecurrenceText {
    static func describe(_ rule: String?, locale: Locale = AppLanguage.locale) -> String {
        guard let r = Recurrence.parse(rule) else {
            return rule ?? ""
        }

        let n = r.every
        var text: String
        switch r.kind {
        case "x":
            text = String(localized: "Every weekday")
        case "d":
            text = n == 1 ? String(localized: "Every day") : String(localized: "Every \(n) days")
        case "w" where !r.days.isEmpty:
            let days = dayList(r.days, locale: locale)
            text = n == 1 ? String(localized: "Every \(days)") : String(localized: "Every \(n) weeks on \(days)")
        case "w":
            text = n == 1 ? String(localized: "Every week") : String(localized: "Every \(n) weeks")
        case "m" where r.lastDay:
            text = n == 1 ? String(localized: "Every month on the last day") : String(localized: "Every \(n) months on the last day")
        case "m" where r.nth != nil:
            let ordinal = ordinalWord(r.nth!)
            let day = weekdayName(r.nthDay ?? 1, locale: locale)
            text = n == 1 ? String(localized: "Every \(ordinal) \(day) of the month") : String(localized: "Every \(n) months on the \(ordinal) \(day)")
        case "m" where r.monthDay != nil:
            let day = r.monthDay!
            text = n == 1 ? String(localized: "Every month on the \(day).") : String(localized: "Every \(n) months on the \(day).")
        case "m":
            text = n == 1 ? String(localized: "Every month") : String(localized: "Every \(n) months")
        default:
            text = n == 1 ? String(localized: "Every year") : String(localized: "Every \(n) years")
        }

        if r.fromDone {
            text = String(localized: "\(text) after completion")
        }

        if let until = r.until {
            text = String(localized: "\(text) until \(DayText.withYear(until, locale: locale))")
        }

        return text
    }

    private static func ordinalWord(_ nth: Int) -> String {
        switch nth {
        case 1: return String(localized: "first")
        case 2: return String(localized: "second")
        case 3: return String(localized: "third")
        case 4: return String(localized: "fourth")
        default: return String(localized: "last")
        }
    }

    /// 1 = Monday … 7 = Sunday, in the language of the app.
    static func weekdayName(_ iso: Int, locale: Locale = AppLanguage.locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.standaloneWeekdaySymbols[iso % 7].capitalized(with: locale)
    }

    static func weekdayShort(_ iso: Int, locale: Locale = AppLanguage.locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.shortStandaloneWeekdaySymbols[iso % 7]
    }

    private static func dayList(_ days: [Int], locale: Locale) -> String {
        let names = days.map { weekdayName($0, locale: locale) }
        guard names.count > 1 else {
            return names.first ?? ""
        }

        let head = names.dropLast().joined(separator: ", ")
        let last = names.last!
        return String(localized: "\(head) and \(last)")
    }
}

/// Dates in words: "Heute", "Morgen", "Mittwoch", "24. Dez." – as MatDo writes them.
extension DayText {
    static func short(_ date: LocalDate, today: LocalDate = .today(), locale: Locale = AppLanguage.locale) -> String {
        let days = date.dayNumber - today.dayNumber
        switch days {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case -1: return String(localized: "Yesterday")
        case 2...6: return RecurrenceText.weekdayName(date.isoWeekday, locale: locale)
        default:
            return date.year == today.year ? format(date, "d MMM", locale: locale) : withYear(date, locale: locale)
        }
    }

    /// "09:00–10:30", "2:00–3:30 PM"; without a length "09:00".
    static func span(_ start: LocalTime, _ minutes: Int?, locale: Locale = AppLanguage.locale) -> String {
        guard let minutes, (1..<DayPlan.dayMinutes).contains(minutes) else { return time(start, locale: locale) }
        var from = time(start, locale: locale)
        let to = time(DayPlan.time(at: (start.minutes + minutes) % DayPlan.dayMinutes), locale: locale)
        // the half of the day once, when it is the same
        let formatter = DateFormatter()
        formatter.locale = locale
        for half in [formatter.amSymbol, formatter.pmSymbol].compactMap({ $0 }) where from.hasSuffix(half) && to.hasSuffix(half) {
            from = from.dropLast(half.count).trimmingCharacters(in: .whitespaces)
        }

        return from + "–" + to
    }

    /// An hour of the timeline: "09:00", "9 AM".
    static func hour(_ time: LocalTime, locale: Locale = AppLanguage.locale) -> String {
        let text = Self.time(time, locale: locale)
        // the minutes say nothing where the half of the day stands behind them
        let formatter = DateFormatter()
        formatter.locale = locale
        let half = [formatter.amSymbol, formatter.pmSymbol].compactMap { $0 }.contains { text.hasSuffix($0) }
        return half ? text.replacingOccurrences(of: ":00", with: "") : text
    }

    /// "45 Min.", "2 Std.", "1 Std. 30 Min."
    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(minutes) min") : minutes % 60 == 0 ? String(localized: "\(minutes / 60) h")
            : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    /// Date, time and length of a task: "Heute 09:00–10:30", "Heute · 45 Min.".
    static func due(_ task: DoTask, today: LocalDate) -> String? {
        due(task.dueDate, task.time, task.durationMinutes, today: today)
    }

    static func due(_ date: LocalDate?, _ time: LocalTime?, _ minutes: Int?, today: LocalDate) -> String? {
        guard let date else { return minutes.map(duration) }
        let day = short(date, today: today)
        return time.map { day + " " + span($0, minutes) } ?? minutes.map { day + " · " + duration($0) } ?? day
    }

    static func withYear(_ date: LocalDate, locale: Locale = AppLanguage.locale) -> String {
        format(date, "d MMM yyyy", locale: locale)
    }

    /// The heading of a day of the list Upcoming: "Mittwoch, 10. Dez." / "Wednesday, 10 Dec".
    static func heading(_ date: LocalDate, locale: Locale = AppLanguage.locale) -> String {
        format(date, "EEEE d MMM", locale: locale)
    }
}
