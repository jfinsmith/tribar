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
