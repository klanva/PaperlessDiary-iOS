import Foundation

/// Value type representing a calendar day (`yyyy-MM-dd`) independent of wall-clock timezones.
public struct CalendarDay: Hashable, Comparable, Codable, Sendable, Identifiable {
    public let year: Int
    public let month: Int
    public let day: Int

    public var id: String { isoString }

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: Calendar = DiaryDates.moscowCalendar) {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = comps.year ?? 1970
        self.month = comps.month ?? 1
        self.day = comps.day ?? 1
    }

    public static var today: CalendarDay {
        CalendarDay(date: Date())
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var ruShortString: String {
        String(format: "%02d.%02d.%04d", day, month, year)
    }

    public func toDate(hour: Int = 12, minute: Int = 0, calendar: Calendar = DiaryDates.moscowCalendar) -> Date {
        var comps = DateComponents()
        comps.timeZone = calendar.timeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps) ?? Date()
    }

    public func addingDays(_ offset: Int, calendar: Calendar = DiaryDates.moscowCalendar) -> CalendarDay {
        let base = toDate(calendar: calendar)
        let moved = calendar.date(byAdding: .day, value: offset, to: base) ?? base
        return CalendarDay(date: moved, calendar: calendar)
    }

    /// 1 = Monday ... 7 = Sunday (ISO-8601 weekday).
    public var isoWeekday: Int {
        let wd = DiaryDates.moscowCalendar.component(.weekday, from: toDate())
        return wd == 1 ? 7 : (wd - 1)
    }

    public var ruWeekdayName: String {
        switch isoWeekday {
        case 1: return "Понедельник"
        case 2: return "Вторник"
        case 3: return "Среда"
        case 4: return "Четверг"
        case 5: return "Пятница"
        case 6: return "Суббота"
        default: return "Воскресенье"
        }
    }

    public var ruWeekdayShort: String {
        switch isoWeekday {
        case 1: return "Пн"
        case 2: return "Вт"
        case 3: return "Ср"
        case 4: return "Чт"
        case 5: return "Пт"
        case 6: return "Сб"
        default: return "Вс"
        }
    }

    public var weekStart: CalendarDay { addingDays(1 - isoWeekday) }

    public var week: [CalendarDay] {
        let monday = weekStart
        return (0..<7).map { monday.addingDays($0) }
    }

    public var ruShortDateTitle: String {
        let months = [
            "января", "февраля", "марта", "апреля", "мая", "июня",
            "июля", "августа", "сентября", "октября", "ноября", "декабря"
        ]
        let mName = (1...12).contains(month) ? months[month - 1] : "\(month)"
        return "\(day)\u{00A0}\(mName)"
    }

    public static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    public static func parse(_ raw: String?) -> CalendarDay? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let part = trimmed.prefix { $0 != " " && $0 != "T" }
        let ru = part.contains(".")
        let fields = part.split(separator: ru ? "." : "-", omittingEmptySubsequences: false)
        guard fields.count == 3, let year = Int(fields[ru ? 2 : 0]), (1900...9999).contains(year),
              let month = Int(fields[1]), (1...12).contains(month), let day = Int(fields[ru ? 0 : 2]), day > 0 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[month - 1] else { return nil }
        return CalendarDay(year: year, month: month, day: day)
    }
}

/// Moscow-timezone date utilities matching St. Petersburg Electronic Diary server formats.
public enum DiaryDates {
    public static let moscowTimeZone: TimeZone = TimeZone(identifier: "Europe/Moscow") ?? TimeZone(secondsFromGMT: 3 * 3600)!

    public static let moscowCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = moscowTimeZone
        cal.firstWeekday = 2 // Monday
        cal.locale = Locale(identifier: "ru_RU")
        return cal
    }()

    // Immutable once configured. Foundation date formatters support concurrent reads on iOS.
    private static let formatters: [DateFormatter] = [
        "dd.MM.yyyy HH:mm:ss", "dd.MM.yyyy HH:mm", "dd.MM.yyyy",
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = moscowCalendar
        formatter.timeZone = moscowTimeZone
        formatter.dateFormat = format
        return formatter
    }

    public static func parseServerDateTime(_ raw: String?) -> Date? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        for df in formatters {
            if let d = df.date(from: s) {
                return d
            }
        }
        return nil
    }

    public static func timeString(_ raw: String?) -> String? {
        minutesOfDay(raw).map(timeLabel)
    }

    /// Local portal dates already use Moscow time. Convert timestamps with
    /// an explicit zone before taking the date, just as we do for the clock.
    public static func schoolDay(_ raw: String?) -> CalendarDay? {
        guard let raw, let localDay = CalendarDay.parse(raw) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let time = trimmed.drop(while: { $0 != "T" && $0 != " " }).dropFirst()
        guard time.last == "Z" || time.contains("+") || time.contains("-") else { return localDay }
        return parseServerDateTime(trimmed).map { CalendarDay(date: $0) }
    }

    public static func timeLabel(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    public static func minutesOfDay(_ raw: String?) -> Int? {
        guard let date = parseServerDateTime(raw) else {
            return nil
        }
        let comps = moscowCalendar.dateComponents([.hour, .minute], from: date)
        guard let h = comps.hour, let m = comps.minute else { return nil }
        return h * 60 + m
    }

    public static func academicYearBounds(for today: CalendarDay = .today) -> (from: String, to: String) {
        let startYear = today.month >= 9 ? today.year : (today.year - 1)
        let endYear = startYear + 1
        return ("01.09.\(startYear)", "01.06.\(endYear)")
    }
}
