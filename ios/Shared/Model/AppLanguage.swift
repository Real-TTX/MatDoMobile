import Foundation

/// How the app writes days and times: in the language it speaks (German or English) and the way the iPhone is set.
enum AppLanguage {
    static var locale: Locale {
        locale(language: Bundle.main.preferredLocalizations.first ?? "en", device: .current)
    }

    /// The language of the app with the region and the clock of the device: "en" alone is always the USA (Dec 22, 6:00 PM), an iPhone in English that is used in
    /// Germany says 22 Dec and 18:00.
    static func locale(language: String, device: Locale) -> Locale {
        var parts = Locale.Components(identifier: language)
        parts.languageComponents.region = device.region
        parts.hourCycle = device.hourCycle
        return Locale(components: parts)
    }
}

/// Days and times written out, everywhere alike: the app, its notifications and the widgets (whose extension has only this file of the texts – the words of the
/// days, "Today" and "Tomorrow", are in `RecurrenceText.swift`).
enum DayText {
    static func format(_ date: LocalDate, _ template: String, locale: Locale = AppLanguage.locale) -> String {
        text(date.date(), template, locale)
    }

    static func time(_ time: LocalTime, locale: Locale = AppLanguage.locale) -> String {
        // on New Year's Day: today could be the day on which the clocks go forward, and then there is no 02:30
        text((LocalDate(2001, 1, 1) ?? .today()).date(time: time), "jm", locale)
    }

    /// The time of a moment: when something was done.
    static func time(_ moment: Date, locale: Locale = AppLanguage.locale) -> String {
        text(moment, "jm", locale)
    }

    /// Day and time of a moment.
    static func moment(_ moment: Date, locale: Locale = AppLanguage.locale) -> String {
        text(moment, "d MMM yyyy jm", locale)
    }

    private static func text(_ moment: Date, _ template: String, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = Calendar.current.gregorian
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: moment)
    }
}
