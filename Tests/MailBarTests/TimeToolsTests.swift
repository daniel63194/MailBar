import XCTest
@testable import MailBar

final class TimeToolsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testQuietHoursAcrossMidnight() {
        let start = 22 * 60, end = 7 * 60
        XCTAssertTrue(QuietHours.contains(minuteOfDay: 22 * 60, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(minuteOfDay: 23 * 60 + 30, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(minuteOfDay: 6 * 60 + 59, start: start, end: end))
        XCTAssertFalse(QuietHours.contains(minuteOfDay: 7 * 60, start: start, end: end))
        XCTAssertFalse(QuietHours.contains(minuteOfDay: 12 * 60, start: start, end: end))
        XCTAssertTrue(QuietHours.contains(date(2026, 12, 9, 2, 15), start: start, end: end, calendar: calendar))
    }

    func testQuietHoursWithinOneDay() {
        XCTAssertTrue(QuietHours.contains(minuteOfDay: 12 * 60, start: 9 * 60, end: 17 * 60))
        XCTAssertFalse(QuietHours.contains(minuteOfDay: 17 * 60, start: 9 * 60, end: 17 * 60))
        XCTAssertFalse(QuietHours.contains(minuteOfDay: 8 * 60, start: 9 * 60, end: 17 * 60))
        XCTAssertFalse(QuietHours.contains(minuteOfDay: 9 * 60, start: 9 * 60, end: 9 * 60), "equal times mean no window")
    }

    func testRemindMeTimes() {
        let now = date(2026, 12, 9, 10)  // a Wednesday morning
        XCTAssertEqual(SnoozeOption.oneHour.date(from: now, calendar: calendar), date(2026, 12, 9, 11))
        XCTAssertEqual(SnoozeOption.threeHours.date(from: now, calendar: calendar), date(2026, 12, 9, 13))
        XCTAssertEqual(SnoozeOption.thisEvening.date(from: now, calendar: calendar), date(2026, 12, 9, 18))
        XCTAssertEqual(SnoozeOption.tomorrowMorning.date(from: now, calendar: calendar), date(2026, 12, 10, 9))
        XCTAssertEqual(SnoozeOption.nextWeek.date(from: now, calendar: calendar), date(2026, 12, 14, 9))
    }

    func testThisEveningIsOnlyOfferedWhileItIsUseful() {
        XCTAssertNil(SnoozeOption.thisEvening.date(from: date(2026, 12, 9, 17, 30), calendar: calendar))
        XCTAssertNil(SnoozeOption.thisEvening.date(from: date(2026, 12, 9, 21), calendar: calendar))
        let late = SnoozeOption.available(at: date(2026, 12, 9, 21), calendar: calendar).map(\.option)
        XCTAssertEqual(late, [.oneHour, .threeHours, .tomorrowMorning, .nextWeek])
    }

    func testNextWeekFromAMondayIsTheFollowingMonday() {
        XCTAssertEqual(SnoozeOption.nextWeek.date(from: date(2026, 12, 14, 8), calendar: calendar), date(2026, 12, 21, 9))
        XCTAssertEqual(SnoozeOption.nextWeek.date(from: date(2026, 12, 13, 23, 59), calendar: calendar), date(2026, 12, 14, 9))
    }

    func testEveryReminderIsInTheFuture() {
        var now = date(2026, 12, 1, 0)
        for _ in 0..<(24 * 14) {  // every hour for two weeks
            for entry in SnoozeOption.available(at: now, calendar: calendar) {
                XCTAssertGreaterThan(entry.date, now, "\(entry.option) at \(now)")
            }
            now.addTimeInterval(3600)
        }
    }

    func testShortTimes() {
        let now = date(2026, 12, 9, 10)
        XCTAssertEqual(TimeText.short(.distantPast, now: now, calendar: calendar), "")
        XCTAssertEqual(TimeText.short(date(2026, 12, 8, 23), now: now, calendar: calendar), "Yesterday")
        XCTAssertFalse(TimeText.short(date(2026, 12, 9, 8, 5), now: now, calendar: calendar).isEmpty)
        XCTAssertTrue(TimeText.due(date(2026, 12, 9, 18), now: now, calendar: calendar).hasPrefix("today at "))
        XCTAssertTrue(TimeText.due(date(2026, 12, 10, 9), now: now, calendar: calendar).hasPrefix("tomorrow at "))
        XCTAssertTrue(TimeText.due(date(2026, 12, 14, 9), now: now, calendar: calendar).contains(" at "))
        XCTAssertTrue(TimeText.until(date(2026, 12, 9, 18), now: now, calendar: calendar).hasPrefix("Until today at "))
        XCTAssertTrue(TimeText.until(date(2026, 12, 10, 9), now: now, calendar: calendar).hasPrefix("Until tomorrow at "))
        let later = TimeText.until(date(2026, 12, 14, 9), now: now, calendar: calendar)
        XCTAssertTrue(later.hasPrefix("Until ") && later.contains(" at ") && !later.contains("today") && !later.contains("tomorrow"), later)
    }

    func testWhatGetsANotification() {
        func notify(_ mode: NotifyMode, vip: Bool = false, code: Bool = false, muted: Bool = false,
                    quiet: Bool = false, paused: Bool = false) -> Bool {
            NotificationPolicy.shouldNotify(mode: mode, isVIP: vip, hasCode: code, isMuted: muted, isQuiet: quiet, isPaused: paused)
        }
        XCTAssertFalse(notify(.off, vip: true, code: true))
        XCTAssertTrue(notify(.all))
        XCTAssertFalse(notify(.all, muted: true))
        XCTAssertFalse(notify(.all, code: true, muted: true))
        XCTAssertFalse(notify(.all, quiet: true))
        XCTAssertFalse(notify(.all, paused: true))
        XCTAssertTrue(notify(.all, code: true, quiet: true, paused: true), "codes come through quiet hours")
        XCTAssertTrue(notify(.important, vip: true))
        XCTAssertTrue(notify(.important, code: true))
        XCTAssertFalse(notify(.important))
        XCTAssertFalse(notify(.important, vip: true, quiet: true))
    }
}
