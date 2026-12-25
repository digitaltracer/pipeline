import Foundation

/// Turns typed text such as "fri", "30 dec", "in 2 weeks" or "tomorrow 3pm" into dates.
public enum DatePhraseParser {
    /// Which way an ambiguous phrase leans: "fri" is the coming Friday or the last one.
    public enum Direction: Sendable {
        case upcoming, past
    }

    public struct Match: Equatable, Sendable {
        /// Start of the matched day; nil when only a time was typed.
        public let day: Date?
        public let hour: Int?
        public let minute: Int?

        public init(day: Date?, hour: Int? = nil, minute: Int? = nil) {
            self.day = day
            self.hour = hour
            self.minute = minute
        }
    }

    /// The readings of `text`, most likely first; empty when nothing matches.
    public static func matches(
        for text: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        direction: Direction = .upcoming,
        dayFirst: Bool? = nil
    ) -> [Match] {
        var phrase = normalize(text)
        guard !phrase.isEmpty else { return [] }
        let today = calendar.startOfDay(for: now)

        if phrase == "now" {
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            return [Match(day: today, hour: parts.hour, minute: parts.minute)]
        }

        let time = extractTime(from: &phrase)
        if phrase.isEmpty {
            return time.map { [Match(day: nil, hour: $0.hour, minute: $0.minute)] } ?? []
        }

        let context = Context(today: today, calendar: calendar, direction: direction,
                              dayFirst: dayFirst ?? localeIsDayFirst(calendar.locale ?? .current))
        var seen = Set<Date>()
        return days(for: phrase, in: context)
            .filter { seen.insert($0).inserted }
            .map { Match(day: $0, hour: time?.hour, minute: time?.minute) }
    }

    /// "tomorrow", "in a week", "3 days ago": how far `day` is from today, or nil when a plain date reads better.
    public static func relativeLabel(for day: Date, now: Date = Date(), calendar: Calendar = .current) -> String? {
        let today = calendar.startOfDay(for: now)
        let target = calendar.startOfDay(for: day)
        guard let count = calendar.dateComponents([.day], from: today, to: target).day else { return nil }
        switch count {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        default: break
        }
        let size = abs(count)
        let amount: String
        if size % 7 == 0, size <= 56 {
            amount = size == 7 ? "a week" : "\(size / 7) weeks"
        } else if let months = wholeMonths(from: today, to: target, calendar: calendar) {
            amount = months == 1 ? "a month" : "\(months) months"
        } else if size <= 45 {
            amount = "\(size) days"
        } else {
            return nil
        }
        return count > 0 ? "in \(amount)" : "\(amount) ago"
    }

    // MARK: - Text

    private static func normalize(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: ",", with: " ")
        let dropped: Set<String> = ["at", "on", "the", "of"]
        return lowered.split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !dropped.contains($0) }
            .joined(separator: " ")
    }

    private static func firstMatch(_ pattern: String, in text: String) -> (range: Range<String.Index>, groups: [String?])? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(result.range, in: text)
        else { return nil }
        let groups = (0..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
        return (range, groups)
    }

    private static func localeIsDayFirst(_ locale: Locale) -> Bool {
        guard let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale),
              let day = format.firstIndex(of: "d"),
              let month = format.firstIndex(of: "M")
        else { return true }
        return day < month
    }

    // MARK: - Time

    /// Removes a time such as "3pm", "15:30" or "1030" from the phrase and returns it.
    private static func extractTime(from phrase: inout String) -> (hour: Int, minute: Int)? {
        for (word, hour) in [("noon", 12), ("midday", 12), ("midnight", 0)] {
            if let found = firstMatch("\\b\(word)\\b", in: phrase) {
                remove(found.range, from: &phrase)
                return (hour, 0)
            }
        }

        let patterns = [
            "\\b(\\d{1,2})[:.](\\d{2})\\s*(am|pm)\\b",
            "\\b(\\d{1,2}):(\\d{2})\\b()",
            "\\b(\\d{1,2})()\\s*(am|pm)\\b",
        ]
        for pattern in patterns {
            guard let found = firstMatch(pattern, in: phrase),
                  var hour = found.groups[1].flatMap({ Int($0) })
            else { continue }
            let minute = found.groups[2].flatMap { Int($0) } ?? 0
            let meridiem = found.groups[3] ?? ""
            if !meridiem.isEmpty {
                guard (1...12).contains(hour) else { continue }
                hour = hour % 12 + (meridiem == "pm" ? 12 : 0)
            }
            guard (0...23).contains(hour), (0...59).contains(minute) else { continue }
            remove(found.range, from: &phrase)
            return (hour, minute)
        }

        // "1030" is a time; "2026" stays a year.
        if let found = firstMatch("\\b(\\d{3,4})\\b", in: phrase), let digits = found.groups[1], let value = Int(digits),
           !(1900...2099).contains(value), value / 100 <= 23, value % 100 <= 59 {
            remove(found.range, from: &phrase)
            return (value / 100, value % 100)
        }
        return nil
    }

    private static func remove(_ range: Range<String.Index>, from phrase: inout String) {
        phrase.removeSubrange(range)
        phrase = phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Days

    private struct Context {
        let today: Date
        let calendar: Calendar
        let direction: Direction
        let dayFirst: Bool

        var sign: Int { direction == .upcoming ? 1 : -1 }

        func adding(_ component: Calendar.Component, _ value: Int) -> Date? {
            calendar.date(byAdding: component, value: value, to: today)
        }

        func date(year: Int, month: Int, day: Int) -> Date? {
            let parts = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: parts) else { return nil }
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            return back.year == year && back.month == month && back.day == day ? calendar.startOfDay(for: date) : nil
        }

        /// The nearest date with this month and day on the side the direction leans to.
        func nearest(month: Int, day: Int) -> Date? {
            let year = calendar.component(.year, from: today)
            guard let thisYear = date(year: year, month: month, day: day) else {
                return date(year: year + sign, month: month, day: day)
            }
            let isOnLeaningSide = direction == .upcoming ? thisYear >= today : thisYear <= today
            return isOnLeaningSide ? thisYear : date(year: year + sign, month: month, day: day)
        }
    }

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                                 "september", "october", "november", "december"]
    private static let numberWords = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                      "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]

    private static func days(for phrase: String, in context: Context) -> [Date] {
        switch phrase {
        case "today", "tod": return [context.today]
        case "tomorrow", "tom", "tmr", "tmrw": return [context.adding(.day, 1)].compactMap { $0 }
        case "yesterday", "yest": return [context.adding(.day, -1)].compactMap { $0 }
        default: break
        }
        if let day = offsetDay(phrase, in: context) { return [day] }
        if let days = weekdayDays(phrase, in: context) { return days }
        if let day = numericDay(phrase, in: context) { return [day] }
        if let day = namedMonthDay(phrase, in: context) { return [day] }
        return []
    }

    private static func unit(_ word: String) -> Calendar.Component? {
        switch word {
        case "d", "day", "days": .day
        case "w", "wk", "wks", "week", "weeks": .weekOfYear
        case "m", "mo", "mos", "month", "months": .month
        case "y", "yr", "yrs", "year", "years": .year
        default: nil
        }
    }

    /// "in 2 weeks", "3d", "a week ago", "next month".
    private static func offsetDay(_ phrase: String, in context: Context) -> Date? {
        var words = phrase.split(separator: " ").map(String.init)
        if words.count == 2, let component = unit(words[1]), words[1].count > 2 {
            if words[0] == "next" { return context.adding(component, 1) }
            if words[0] == "last" { return context.adding(component, -1) }
        }

        var sign = context.sign
        if words.first == "in" {
            sign = 1
            words.removeFirst()
        }
        if words.last == "ago" {
            sign = -1
            words.removeLast()
        } else if words.suffix(2) == ["from", "now"] {
            sign = 1
            words.removeLast(2)
        }

        if words.count == 1, let found = firstMatch("^(\\d+)([a-z]+)$", in: words[0]) {
            words = [found.groups[1] ?? "", found.groups[2] ?? ""]
        }
        guard words.count == 2, let component = unit(words[1]),
              let count = Int(words[0]) ?? numberWords[words[0]], count <= 1000
        else { return nil }
        return context.adding(component, sign * count)
    }

    /// "fri", "next fri", "this monday", "last tue".
    private static func weekdayDays(_ phrase: String, in context: Context) -> [Date]? {
        var words = phrase.split(separator: " ").map(String.init)
        var qualifier: String?
        if words.count == 2, ["next", "this", "last", "coming"].contains(words[0]) {
            qualifier = words.removeFirst()
        }
        guard words.count == 1, words[0].count >= 3,
              let index = weekdays.firstIndex(where: { $0.hasPrefix(words[0]) || words[0] == String($0.prefix(4)) + "s" })
        else { return nil }

        let calendar = context.calendar
        let todayIndex = calendar.component(.weekday, from: context.today) - 1
        let ahead = (index - todayIndex + 7) % 7
        let coming = context.adding(.day, ahead == 0 ? 7 : ahead)
        let previous = context.adding(.day, ahead == 0 ? -7 : ahead - 7)

        switch qualifier {
        case "last":
            return [previous].compactMap { $0 }
        case "this", "coming":
            return [context.adding(.day, ahead)].compactMap { $0 }
        case "next":
            let untilNextWeek = 7 - (todayIndex - (calendar.firstWeekday - 1) + 7) % 7
            let offsetInWeek = (index - (calendar.firstWeekday - 1) + 7) % 7
            return [context.adding(.day, untilNextWeek + offsetInWeek), coming].compactMap { $0 }
        default:
            return [context.direction == .upcoming ? coming : previous].compactMap { $0 }
        }
    }

    /// "30/12", "30-12-2026", "2026-12-30", or a bare day of the month such as "30".
    private static func numericDay(_ phrase: String, in context: Context) -> Date? {
        let calendar = context.calendar
        if let found = firstMatch("^(\\d{1,2})(?:st|nd|rd|th)?$", in: phrase), let day = found.groups[1].flatMap({ Int($0) }) {
            let parts = calendar.dateComponents([.year, .month], from: context.today)
            guard let year = parts.year, let month = parts.month else { return nil }
            for step in [0, context.sign, context.sign * 2] {
                var shifted = DateComponents(year: year, month: month + step, day: 1)
                shifted = calendar.dateComponents([.year, .month], from: calendar.date(from: shifted) ?? context.today)
                guard let candidate = context.date(year: shifted.year ?? year, month: shifted.month ?? month, day: day) else { continue }
                if context.direction == .upcoming ? candidate >= context.today : candidate <= context.today { return candidate }
            }
            return nil
        }

        if let found = firstMatch("^(\\d{4})[-/.](\\d{1,2})[-/.](\\d{1,2})$", in: phrase) {
            let values = found.groups.dropFirst().compactMap { $0.flatMap { Int($0) } }
            return values.count == 3 ? context.date(year: values[0], month: values[1], day: values[2]) : nil
        }

        guard let found = firstMatch("^(\\d{1,2})[-/.](\\d{1,2})(?:[-/.](\\d{2}|\\d{4}))?$", in: phrase),
              let first = found.groups[1].flatMap({ Int($0) }),
              let second = found.groups[2].flatMap({ Int($0) })
        else { return nil }
        let year = found.groups[3].flatMap { Int($0) }.map { $0 < 100 ? 2000 + $0 : $0 }
        let orders = context.dayFirst ? [(first, second), (second, first)] : [(second, first), (first, second)]
        for (day, month) in orders where (1...12).contains(month) {
            let date = year.map { context.date(year: $0, month: month, day: day) } ?? context.nearest(month: month, day: day)
            if let date { return date }
        }
        return nil
    }

    /// "30 dec", "dec 30", "30th december 2027", or a month on its own.
    private static func namedMonthDay(_ phrase: String, in context: Context) -> Date? {
        var month: Int?
        var day: Int?
        var year: Int?
        for word in phrase.split(separator: " ").map(String.init) {
            if word.count >= 3, month == nil,
               let index = months.firstIndex(where: { $0.hasPrefix(word) || (word == "sept" && $0 == "september") }) {
                month = index + 1
            } else if let found = firstMatch("^(\\d{1,2})(?:st|nd|rd|th)?$", in: word), day == nil {
                day = found.groups[1].flatMap { Int($0) }
            } else if word.count == 4, let value = Int(word), year == nil {
                year = value
            } else {
                return nil
            }
        }
        guard let month else { return nil }
        if let year { return context.date(year: year, month: month, day: day ?? 1) }
        return context.nearest(month: month, day: day ?? 1)
    }

    private static func wholeMonths(from start: Date, to end: Date, calendar: Calendar) -> Int? {
        let parts = calendar.dateComponents([.month, .day], from: start, to: end)
        guard let months = parts.month, parts.day == 0, months != 0, abs(months) <= 12 else { return nil }
        return abs(months)
    }
}
