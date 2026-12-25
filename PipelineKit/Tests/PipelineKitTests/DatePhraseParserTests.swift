import Foundation
import Testing
@testable import PipelineKit

struct DatePhraseParserTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 1
        return calendar
    }()

    /// Wednesday 2 December 2026, 16:05.
    private var now: Date { date(2026, 12, 2, hour: 16, minute: 5) }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func days(_ text: String, _ direction: DatePhraseParser.Direction = .upcoming, dayFirst: Bool? = nil) -> [Date?] {
        DatePhraseParser.matches(for: text, now: now, calendar: calendar, direction: direction, dayFirst: dayFirst).map(\.day)
    }

    @Test func namedDays() {
        #expect(days("today") == [date(2026, 12, 2)])
        #expect(days("Tomorrow") == [date(2026, 12, 3)])
        #expect(days("tom") == [date(2026, 12, 3)])
        #expect(days("yesterday") == [date(2026, 12, 1)])
    }

    @Test func weekdaysLeanWithTheDirection() {
        #expect(days("fri") == [date(2026, 12, 4)])
        #expect(days("friday", .past) == [date(2026, 11, 27)])
        #expect(days("wed") == [date(2026, 12, 9)])
        #expect(days("this wed") == [date(2026, 12, 2)])
        #expect(days("last tue") == [date(2026, 12, 1)])
        #expect(days("thurs") == [date(2026, 12, 3)])
    }

    @Test func nextWeekdayOffersBothReadings() {
        #expect(days("next fri") == [date(2026, 12, 11), date(2026, 12, 4)])
        #expect(days("next mon") == [date(2026, 12, 7)])
    }

    @Test func offsets() {
        #expect(days("in 2 weeks") == [date(2026, 12, 16)])
        #expect(days("2w") == [date(2026, 12, 16)])
        #expect(days("3 days") == [date(2026, 12, 5)])
        #expect(days("3 days", .past) == [date(2026, 11, 29)])
        #expect(days("a week ago") == [date(2026, 11, 25)])
        #expect(days("in a month") == [date(2027, 1, 2)])
        #expect(days("next week") == [date(2026, 12, 9)])
        #expect(days("last month") == [date(2026, 11, 2)])
    }

    @Test func monthNames() {
        #expect(days("30 dec") == [date(2026, 12, 30)])
        #expect(days("Dec 30") == [date(2026, 12, 30)])
        #expect(days("30th december, 2027") == [date(2027, 12, 30)])
        #expect(days("1 dec") == [date(2027, 12, 1)])
        #expect(days("1 dec", .past) == [date(2026, 12, 1)])
        #expect(days("jan") == [date(2027, 1, 1)])
        #expect(days("31 feb") == [])
    }

    @Test func numericDates() {
        #expect(days("30/12") == [date(2026, 12, 30)])
        #expect(days("30/12/2026") == [date(2026, 12, 30)])
        #expect(days("30-12-27") == [date(2027, 12, 30)])
        #expect(days("12/30") == [date(2026, 12, 30)])
        #expect(days("3/4") == [date(2027, 4, 3)])
        #expect(days("3/4", dayFirst: false) == [date(2027, 3, 4)])
        #expect(days("2026-12-30") == [date(2026, 12, 30)])
    }

    @Test func bareDayOfMonth() {
        #expect(days("30") == [date(2026, 12, 30)])
        #expect(days("1") == [date(2027, 1, 1)])
        #expect(days("30", .past) == [date(2026, 11, 30)])
    }

    @Test func times() {
        let tomorrow = DatePhraseParser.matches(for: "tomorrow 3pm", now: now, calendar: calendar)
        #expect(tomorrow == [.init(day: date(2026, 12, 3), hour: 15, minute: 0)])

        let dated = DatePhraseParser.matches(for: "30 dec at 10:30", now: now, calendar: calendar)
        #expect(dated == [.init(day: date(2026, 12, 30), hour: 10, minute: 30)])

        #expect(DatePhraseParser.matches(for: "1030", now: now, calendar: calendar) == [.init(day: nil, hour: 10, minute: 30)])
        #expect(DatePhraseParser.matches(for: "3:30 pm", now: now, calendar: calendar) == [.init(day: nil, hour: 15, minute: 30)])
        #expect(DatePhraseParser.matches(for: "12am", now: now, calendar: calendar) == [.init(day: nil, hour: 0, minute: 0)])
        #expect(DatePhraseParser.matches(for: "fri noon", now: now, calendar: calendar) == [.init(day: date(2026, 12, 4), hour: 12, minute: 0)])
        #expect(DatePhraseParser.matches(for: "now", now: now, calendar: calendar) == [.init(day: date(2026, 12, 2), hour: 16, minute: 5)])
    }

    @Test func aYearIsNotATime() {
        #expect(DatePhraseParser.matches(for: "30 dec 2027", now: now, calendar: calendar) == [.init(day: date(2027, 12, 30))])
    }

    @Test func nonsenseMatchesNothing() {
        #expect(days("") == [])
        #expect(days("soon") == [])
        #expect(days("45/45") == [])
    }

    @Test func relativeLabels() {
        func label(_ year: Int, _ month: Int, _ day: Int) -> String? {
            DatePhraseParser.relativeLabel(for: date(year, month, day), now: now, calendar: calendar)
        }
        #expect(label(2026, 12, 2) == "today")
        #expect(label(2026, 12, 3) == "tomorrow")
        #expect(label(2026, 12, 1) == "yesterday")
        #expect(label(2026, 12, 5) == "in 3 days")
        #expect(label(2026, 12, 9) == "in a week")
        #expect(label(2026, 12, 16) == "in 2 weeks")
        #expect(label(2027, 1, 2) == "in a month")
        #expect(label(2026, 11, 23) == "9 days ago")
        #expect(label(2026, 11, 25) == "a week ago")
        #expect(label(2027, 6, 17) == nil)
    }
}
