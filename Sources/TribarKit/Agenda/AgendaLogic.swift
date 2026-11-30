import Foundation

public struct AgendaEvent: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarColor: [Double] // red, green, blue in 0...1
    public var location: String?
}

public struct AgendaTask: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var due: Date?
    public var hasDueTime: Bool
    public var listName: String
}

/// Pure calendar rules for the clock popup, kept free of EventKit so they can be unit tested.
public enum AgendaLogic {
    /// The month as rows of seven cells, with nil for days outside it.
    public static func monthGrid(containing date: Date, calendar: Calendar) -> [[Int?]] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let dayCount = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let firstWeekday = calendar.component(.weekday, from: month.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        var cells: [Int?] = Array(repeating: nil, count: leading) + (1...dayCount).map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// Weekday initials in the calendar's own order, starting on its first weekday.
    public static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    /// Today's events in reading order: all-day first, then by start time.
    public static func sorted(_ events: [AgendaEvent]) -> [AgendaEvent] {
        events.sorted { left, right in
            if left.isAllDay != right.isAllDay { return left.isAllDay }
            if left.start != right.start { return left.start < right.start }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }
    }

    /// Tasks in reading order: overdue and timed first by due time, then the undated ones.
    public static func sorted(_ tasks: [AgendaTask]) -> [AgendaTask] {
        tasks.sorted { left, right in
            switch (left.due, right.due) {
            case let (a?, b?): return a != b ? a < b : left.title < right.title
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
            }
        }
    }

    public static func isOverdue(_ task: AgendaTask, now: Date, calendar: Calendar) -> Bool {
        guard let due = task.due else { return false }
        return task.hasDueTime ? due < now : due < calendar.startOfDay(for: now)
    }

    public struct WorldClock: Equatable {
        public var city: String
        public var time: String
        /// How far ahead or behind home it is, and the day when that differs: "+9h, tomorrow".
        public var offset: String
    }

    /// One row of the world clock list, or nil for an unknown time zone.
    public static func worldClock(identifier: String, now: Date, home: TimeZone, uses24Hour: Bool) -> WorldClock? {
        guard let zone = TimeZone(identifier: identifier) else { return nil }
        let city = (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
        let minutes = (zone.secondsFromGMT(for: now) - home.secondsFromGMT(for: now)) / 60
        var offset: String
        if minutes == 0 {
            offset = "same time"
        } else {
            let sign = minutes > 0 ? "+" : "−"
            let hours = abs(minutes) / 60, remainder = abs(minutes) % 60
            offset = remainder == 0 ? "\(sign)\(hours)h" : "\(sign)\(hours)h \(remainder)m"
        }
        var homeCalendar = Calendar(identifier: .gregorian)
        homeCalendar.timeZone = home
        var zoneCalendar = Calendar(identifier: .gregorian)
        zoneCalendar.timeZone = zone
        let homeDay = homeCalendar.dateComponents([.year, .month, .day], from: now)
        let zoneDay = zoneCalendar.dateComponents([.year, .month, .day], from: now)
        if homeDay != zoneDay {
            let zoneAsHome = homeCalendar.date(from: zoneDay) ?? now
            let homeStart = homeCalendar.date(from: homeDay) ?? now
            offset += zoneAsHome > homeStart ? ", tomorrow" : ", yesterday"
        }
        return WorldClock(city: city, time: clockText(now, uses24Hour: uses24Hour, timeZone: zone), offset: offset)
    }

    /// Time zones grouped by region for the "add a clock" menu, cities in alphabetical order.
    public static func timeZoneRegions(_ identifiers: [String]) -> [(region: String, zones: [String])] {
        var groups: [String: [String]] = [:]
        for identifier in identifiers {
            let parts = identifier.split(separator: "/")
            guard parts.count >= 2 else { continue }
            groups[String(parts[0]), default: []].append(identifier)
        }
        return groups.keys.sorted().map { ($0, groups[$0]!.sorted()) }
    }

    /// A clock time such as "9:05 AM" or "09:05".
    public static func clockText(_ date: Date, uses24Hour: Bool, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = uses24Hour ? "HH:mm" : "h:mm a"
        return formatter.string(from: date)
    }

    /// "9:30 AM – 10:00 AM", "All day", or a single time for an event with no length.
    public static func timeText(for event: AgendaEvent, uses24Hour: Bool, calendar: Calendar) -> String {
        if event.isAllDay { return "All day" }
        let start = clockText(event.start, uses24Hour: uses24Hour, timeZone: calendar.timeZone)
        guard event.end > event.start else { return start }
        return "\(start) – \(clockText(event.end, uses24Hour: uses24Hour, timeZone: calendar.timeZone))"
    }
}
