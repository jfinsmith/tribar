import SwiftUI

/// The popup that opens from the taskbar clock: the date, a month calendar, today's events
/// and the tasks due today.
struct AgendaView: View {
    static let width: CGFloat = 320
    @ObservedObject var store: AgendaStore
    var uses24Hour: Bool
    var worldClocks: [String] = []
    var onDismiss: () -> Void

    private let calendar = Calendar.current

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .padding(16)
        .frame(width: Self.width)
        .onExitCommand(perform: onDismiss)
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AgendaLogic.clockText(now, uses24Hour: uses24Hour))
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                Text(now, format: .dateTime.weekday(.wide).month(.wide).day().year())
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            MonthGridView(date: now, calendar: calendar)

            if !worldClocks.isEmpty {
                Divider()
                VStack(spacing: 5) {
                    ForEach(worldClocks, id: \.self) { identifier in
                        if let clock = AgendaLogic.worldClock(identifier: identifier, now: now, home: calendar.timeZone,
                                                              uses24Hour: uses24Hour) {
                            HStack {
                                Text(clock.city).font(.system(size: 13))
                                Text(clock.offset).font(.system(size: 11)).foregroundStyle(.secondary)
                                Spacer()
                                Text(clock.time).font(.system(size: 13, weight: .medium)).monospacedDigit()
                            }
                        }
                    }
                }
            }

            Divider()
            section(title: "Today", actionTitle: "Open Calendar", action: AgendaStore.openCalendar) {
                switch store.eventAccess {
                case .notAsked:
                    accessRow("Show today's events here.", button: "Allow Calendar…", action: store.requestEventAccess)
                case .denied:
                    note("Calendar access is off. Turn it on for Tribar in System Settings › Privacy & Security › Calendars.")
                case .granted:
                    if store.events.isEmpty {
                        note("No events today.")
                    } else {
                        ForEach(store.events.prefix(8)) { event in
                            EventRow(event: event, text: AgendaLogic.timeText(for: event, uses24Hour: uses24Hour, calendar: calendar))
                        }
                        if store.events.count > 8 { note("and \(store.events.count - 8) more") }
                    }
                }
            }

            Divider()
            section(title: "Tasks", actionTitle: "Open Reminders", action: AgendaStore.openReminders) {
                switch store.taskAccess {
                case .notAsked:
                    accessRow("Show tasks due today here.", button: "Allow Reminders…", action: store.requestTaskAccess)
                case .denied:
                    note("Reminders access is off. Turn it on for Tribar in System Settings › Privacy & Security › Reminders.")
                case .granted:
                    if store.tasks.isEmpty {
                        note("Nothing due today.")
                    } else {
                        ForEach(store.tasks.prefix(8)) { task in
                            TaskRow(task: task, overdue: AgendaLogic.isOverdue(task, now: now, calendar: calendar),
                                    uses24Hour: uses24Hour) { store.complete(task) }
                        }
                        if store.tasks.count > 8 { note("and \(store.tasks.count - 8) more") }
                    }
                }
            }
        }
    }

    private func section<Content: View>(title: String, actionTitle: String, action: @escaping () -> Void,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(actionTitle) {
                    action()
                    onDismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func accessRow(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            note(text)
            Spacer()
            Button(button, action: action).controlSize(.small)
        }
    }
}

private struct MonthGridView: View {
    let date: Date
    let calendar: Calendar

    var body: some View {
        let today = calendar.component(.day, from: date)
        VStack(spacing: 3) {
            HStack(spacing: 0) {
                ForEach(Array(AgendaLogic.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(Array(AgendaLogic.monthGrid(containing: date, calendar: calendar).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        ZStack {
                            if day == today {
                                Circle().fill(Color.accentColor).frame(width: 24, height: 24)
                            }
                            Text(day.map(String.init) ?? "")
                                .font(.system(size: 12, weight: day == today ? .semibold : .regular))
                                .foregroundStyle(day == today ? Color.white : Color.primary)
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, minHeight: 26)
                    }
                }
            }
        }
    }
}

private struct EventRow: View {
    let event: AgendaEvent
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(red: event.calendarColor[0], green: event.calendarColor[1], blue: event.calendarColor[2]))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 13)).lineLimit(1)
                Text(event.location.map { "\(text) · \($0)" } ?? text)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TaskRow: View {
    let task: AgendaTask
    let overdue: Bool
    let uses24Hour: Bool
    let complete: () -> Void
    @State private var done = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                done = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: complete)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(done ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Mark as done")
            VStack(alignment: .leading, spacing: 1) {
                Text(task.title).font(.system(size: 13)).lineLimit(1).strikethrough(done)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(overdue ? Color.red : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var detail: String? {
        var parts: [String] = []
        if overdue {
            parts.append("Overdue")
        } else if let due = task.due, task.hasDueTime {
            parts.append(AgendaLogic.clockText(due, uses24Hour: uses24Hour))
        }
        if !task.listName.isEmpty { parts.append(task.listName) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
