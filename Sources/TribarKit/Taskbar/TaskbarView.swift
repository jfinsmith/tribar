import SwiftUI
import AppKit

final class TaskbarModel: ObservableObject {
    @Published var items: [TaskbarItem] = []
    @Published var pins: [PinnedApp] = []
    /// Button frames in the bar's own coordinates (origin top left), for middle-click hit testing.
    var frames: [UInt32: CGRect] = [:]

    var onActivate: ((TaskbarItem) -> Void)?
    var onClose: ((TaskbarItem) -> Void)?
    var onToggleMinimize: ((TaskbarItem) -> Void)?
    var onQuit: ((TaskbarItem) -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onLaunchPin: ((PinnedApp) -> Void)?
    var onHover: ((TaskbarItem?, CGRect) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onQuitTribar: (() -> Void)?
    var isPinned: ((String) -> Bool)?

    func item(at point: CGPoint) -> TaskbarItem? {
        guard let id = frames.first(where: { $0.value.contains(point) })?.key else { return nil }
        return items.first { $0.id == id }
    }
}

private struct ButtonFrameKey: PreferenceKey {
    static var defaultValue: [UInt32: CGRect] = [:]
    static func reduce(value: inout [UInt32: CGRect], nextValue: () -> [UInt32: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct TaskbarView: View {
    static let height: CGFloat = 46
    @ObservedObject var model: TaskbarModel

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(model.pins) { pin in
                    PinButton(pin: pin) { model.onLaunchPin?(pin) }
                        .contextMenu {
                            Button("Unpin \(pin.name)") { model.onTogglePin?(pin.bundleID) }
                        }
                }
            }
            if !model.pins.isEmpty && !model.items.isEmpty {
                Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 24)
            }
            HStack(spacing: 4) {
                ForEach(model.items) { item in
                    WindowButton(item: item) { model.onActivate?(item) }
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ButtonFrameKey.self,
                                                   value: [item.id: proxy.frame(in: .named("taskbar"))])
                        })
                        .onHover { inside in
                            model.onHover?(inside ? item : nil, model.frames[item.id] ?? .zero)
                        }
                        .contextMenu { menu(for: item) }
                }
            }
            Spacer(minLength: 4)
            ClockView()
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .tribarGlass(cornerRadius: 0)
        .coordinateSpace(name: "taskbar")
        .onPreferenceChange(ButtonFrameKey.self) { model.frames = $0 }
        .contextMenu {
            Button("Tribar Settings…") { model.onOpenSettings?() }
            Divider()
            Button("Quit Tribar") { model.onQuitTribar?() }
        }
    }

    @ViewBuilder
    private func menu(for item: TaskbarItem) -> some View {
        Button(item.isMinimized ? "Restore" : "Minimize") { model.onToggleMinimize?(item) }
        Button("Close Window") { model.onClose?(item) }
        Divider()
        if let bundleID = item.bundleID {
            Button((model.isPinned?(bundleID) ?? false) ? "Unpin from Taskbar" : "Pin to Taskbar") {
                model.onTogglePin?(bundleID)
            }
        }
        Button("Quit \(item.appName)") { model.onQuit?(item) }
        Divider()
        Button("Tribar Settings…") { model.onOpenSettings?() }
    }
}

private struct BadgeView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 14, minHeight: 14)
            .background(Capsule().fill(Color.red))
    }
}

private struct PinButton: View {
    let pin: PinnedApp
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(nsImage: IconCache.shared.icon(bundleID: pin.bundleID))
                    .resizable()
                    .frame(width: 28, height: 28)
                    .overlay(alignment: .topTrailing) {
                        if let badge = pin.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                    }
                Circle()
                    .fill(Color.primary.opacity(pin.isRunning ? 0.7 : 0))
                    .frame(width: 4, height: 4)
            }
            .frame(width: 40, height: TaskbarView.height - 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(pin.name)
    }
}

private struct WindowButton: View {
    let item: TaskbarItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 7) {
                Image(nsImage: IconCache.shared.icon(pid: item.pid))
                    .resizable()
                    .frame(width: 22, height: 22)
                    .overlay(alignment: .topTrailing) {
                        if let badge = item.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                    }
                Text(item.title)
                    .font(.system(size: 12, weight: item.isFocused ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 9)
            .frame(minWidth: 40, idealWidth: 176, maxWidth: 176)
            .frame(height: TaskbarView.height - 10)
            .background(shape.fill(Color.primary.opacity(item.isFocused ? 0.20 : (hovering ? 0.11 : 0.05))))
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(item.isFocused ? Color.accentColor : Color.primary.opacity(item.isMinimized ? 0 : 0.35))
                    .frame(width: item.isFocused ? 22 : 8, height: 3)
                    .padding(.bottom, 2)
            }
            .opacity(item.isMinimized ? 0.6 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ClockView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .trailing, spacing: 1) {
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 12, weight: .medium))
                Text(context.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .padding(.horizontal, 4)
        }
    }
}

/// The hover preview shown above a taskbar button.
struct TaskbarPreviewView: View {
    let title: String
    let image: CGImage?
    let pid: Int32

    var body: some View {
        VStack(spacing: 8) {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .frame(maxWidth: 240, maxHeight: 150)
            }
            HStack(spacing: 6) {
                Image(nsImage: IconCache.shared.icon(pid: pid)).resizable().frame(width: 16, height: 16)
                Text(title).font(.system(size: 12)).lineLimit(1)
            }
            .frame(maxWidth: 240)
        }
        .padding(12)
        .tribarGlass(cornerRadius: 16)
    }
}
