import AppKit
import EventKit

/// Reads today's calendar events and due reminders for the clock popup.
/// Nothing is requested until the user asks for it in the popup.
public final class AgendaStore: ObservableObject {
    public static let shared = AgendaStore()

    public enum Access: String {
        case notAsked, granted, denied
    }

    @Published public private(set) var events: [AgendaEvent] = []
    @Published public private(set) var tasks: [AgendaTask] = []
    @Published public private(set) var eventAccess: Access = .notAsked
    @Published public private(set) var taskAccess: Access = .notAsked

    private var store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var reminders: [String: EKReminder] = [:]

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    private static func access(for type: EKEntityType) -> Access {
        switch EKEventStore.authorizationStatus(for: type) {
        case .notDetermined: return .notAsked
        case .fullAccess: return .granted
        case .restricted, .denied, .writeOnly: return .denied
        default: return .granted // the older "authorized" value
        }
    }

    /// Re-reads permissions and, where allowed, today's events and tasks.
    public func refresh() {
        eventAccess = Self.access(for: .event)
        taskAccess = Self.access(for: .reminder)
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }

        if eventAccess == .granted {
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let found = store.events(matching: predicate).map { event in
                AgendaEvent(id: event.calendarItemIdentifier + "\(event.startDate.timeIntervalSince1970)",
                            title: event.title ?? "Untitled",
                            start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                            calendarColor: Self.components(event.calendar?.cgColor),
                            location: event.location?.isEmpty == false ? event.location : nil)
            }
            events = AgendaLogic.sorted(found)
        } else {
            events = []
        }

        if taskAccess == .granted {
            // Incomplete reminders due by the end of today, which includes overdue ones.
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
            store.fetchReminders(matching: predicate) { [weak self] found in
                let items = found ?? []
                var byID: [String: EKReminder] = [:]
                let mapped = items.map { reminder -> AgendaTask in
                    byID[reminder.calendarItemIdentifier] = reminder
                    let components = reminder.dueDateComponents
                    return AgendaTask(id: reminder.calendarItemIdentifier,
                                      title: reminder.title ?? "Untitled",
                                      due: components.flatMap { Calendar.current.date(from: $0) },
                                      hasDueTime: components?.hour != nil,
                                      listName: reminder.calendar?.title ?? "")
                }
                DispatchQueue.main.async {
                    self?.reminders = byID
                    self?.tasks = AgendaLogic.sorted(mapped)
                }
            }
        } else {
            tasks = []
        }
    }

    public func requestEventAccess() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { self?.accessChanged() }
        }
    }

    public func requestTaskAccess() {
        store.requestFullAccessToReminders { [weak self] _, _ in
            DispatchQueue.main.async { self?.accessChanged() }
        }
    }

    private func accessChanged() {
        // A store created before access was granted keeps reporting nothing.
        store = EKEventStore()
        refresh()
    }

    /// Marks a reminder as done.
    public func complete(_ task: AgendaTask) {
        guard let reminder = reminders[task.id] else { return }
        reminder.isCompleted = true
        try? store.save(reminder, commit: true)
        tasks.removeAll { $0.id == task.id }
    }

    public static func openCalendar() {
        open(bundleID: "com.apple.iCal")
    }

    public static func openReminders() {
        open(bundleID: "com.apple.reminders")
    }

    private static func open(bundleID: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func components(_ color: CGColor?) -> [Double] {
        guard let color, let rgb = color.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil),
              let parts = rgb.components, parts.count >= 3 else { return [0.5, 0.5, 0.5] }
        return [Double(parts[0]), Double(parts[1]), Double(parts[2])]
    }
}
