import Foundation

/// A daily window, such as 22:00–07:00, during which notifications stay silent.
enum QuietHours {
    /// `start` and `end` are minutes after midnight. A window whose end is before its start
    /// runs past midnight; equal values mean no window at all.
    static func contains(minuteOfDay: Int, start: Int, end: Int) -> Bool {
        if start == end { return false }
        if start < end { return minuteOfDay >= start && minuteOfDay < end }
        return minuteOfDay >= start || minuteOfDay < end
    }

    static func contains(_ date: Date, start: Int, end: Int, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return contains(minuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), start: start, end: end)
    }
}

/// The choices in the "Remind Me" menu.
enum SnoozeOption: String, CaseIterable, Identifiable {
    case oneHour, threeHours, thisEvening, tomorrowMorning, nextWeek

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneHour: return L("In 1 Hour")
        case .threeHours: return L("In 3 Hours")
        case .thisEvening: return L("This Evening")
        case .tomorrowMorning: return L("Tomorrow Morning")
        case .nextWeek: return L("Next Week")
        }
    }

    /// When the reminder is due, or nil when the option makes no sense right now
    /// ("this evening" at 9 pm).
    func date(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3600)
        case .threeHours:
            return now.addingTimeInterval(3 * 3600)
        case .thisEvening:
            guard let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now),
                  evening.timeIntervalSince(now) >= 3600 else { return nil }
            return evening
        case .tomorrowMorning:
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
        case .nextWeek:
            // The first working day of next week, at 9.
            var next = calendar.startOfDay(for: now)
            repeat {
                guard let following = calendar.date(byAdding: .day, value: 1, to: next) else { return nil }
                next = following
            } while calendar.component(.weekday, from: next) != 2
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next)
        }
    }

    static func available(at now: Date, calendar: Calendar = .current) -> [(option: SnoozeOption, date: Date)] {
        allCases.compactMap { option in
            option.date(from: now, calendar: calendar).map { (option, $0) }
        }
    }
}

enum TimeText {
    /// "10:42" today, "Yesterday", a weekday within the last week, otherwise a short date.
    static func short(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if date == .distantPast { return "" }
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return L("Yesterday")
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days >= 0, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    /// "today at 18:00", "tomorrow at 09:00", "Mon 14 Dec at 09:00"
    static func due(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) {
            return L("today at %@", time)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return L("tomorrow at %@", time)
        }
        return L("%@ at %@", date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), time)
    }

    /// How long a message stays out of the way: "Until today at 15:00", "Until tomorrow at
    /// 9:00", "Until Mon 14 Dec at 9:00". Its own sentences, because languages do not
    /// put "until" in front of "today at" the same way.
    static func until(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return L("Until today at %@", time) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return L("Until tomorrow at %@", time)
        }
        return L("Until %@", due(date, now: now, calendar: calendar))
    }
}

/// Decides whether a newly arrived message deserves a notification.
enum NotificationPolicy {
    static func shouldNotify(
        mode: NotifyMode, isVIP: Bool, hasCode: Bool, isMuted: Bool, isQuiet: Bool, isPaused: Bool
    ) -> Bool {
        if mode == .off || isMuted { return false }
        // A code you just asked for is useless later, so it comes through quiet hours and pauses.
        if hasCode { return true }
        if isQuiet || isPaused { return false }
        return mode == .all || isVIP
    }
}
