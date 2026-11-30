import SwiftUI
import AppKit

final class TaskbarModel: ObservableObject {
    /// Buttons split into rows, top row first.
    @Published var rows: [[TaskbarButton]] = []
    @Published var pins: [PinnedApp] = []
    @Published var appearance = TaskbarAppearance()
    @Published var metrics = TaskbarMetrics(height: 46, rows: 1, showsLabels: true)
    /// How many menu bar icons are hidden, or nil when the tray button should not show.
    @Published var trayCount: Int?

    /// Button frames in the bar's own coordinates (origin top left), for middle-click hit testing.
    var frames: [String: CGRect] = [:]
    var trayFrame: CGRect = .zero
    var clockFrame: CGRect = .zero

    var onActivate: ((TaskbarButton) -> Void)?
    var onFocusWindow: ((TaskbarItem) -> Void)?
    var onClose: ((TaskbarItem) -> Void)?
    var onToggleMinimize: ((TaskbarItem) -> Void)?
    var onQuit: ((TaskbarButton) -> Void)?
    var onTogglePin: ((String) -> Void)?
    var onLaunchPin: ((PinnedApp) -> Void)?
    var onHover: ((TaskbarButton?, CGRect) -> Void)?
    var onClockClick: ((CGRect) -> Void)?
    var onTrayClick: ((CGRect) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onQuitTribar: (() -> Void)?
    var isPinned: ((String) -> Bool)?

    var buttons: [TaskbarButton] { rows.flatMap { $0 } }

    func button(at point: CGPoint) -> TaskbarButton? {
        guard let id = frames.first(where: { $0.value.contains(point) })?.key else { return nil }
        return buttons.first { $0.id == id }
    }
}

private struct ButtonFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct TaskbarView: View {
    @ObservedObject var model: TaskbarModel
    private static let space = "taskbar"

    var body: some View {
        let appearance = model.appearance
        let metrics = model.metrics
        HStack(spacing: 6) {
            if appearance.alignment == .center { Spacer(minLength: 0) }
            if appearance.showsPins, !model.pins.isEmpty {
                HStack(spacing: 2) {
                    ForEach(model.pins) { pin in
                        PinButton(pin: pin, metrics: metrics) { model.onLaunchPin?(pin) }
                            .contextMenu {
                                Button("Unpin \(pin.name)") { model.onTogglePin?(pin.bundleID) }
                            }
                    }
                }
                if !model.buttons.isEmpty {
                    Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: metrics.totalHeight * 0.5)
                }
            }
            VStack(alignment: .leading, spacing: TaskbarMetrics.rowGap) {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 4) {
                        ForEach(row) { button in
                            WindowButton(button: button, metrics: metrics, showsLabel: appearance.showsLabels) {
                                model.onActivate?(button)
                            }
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ButtonFrameKey.self,
                                                       value: [button.id: proxy.frame(in: .named(Self.space))])
                            })
                            .onHover { inside in
                                model.onHover?(inside ? button : nil, model.frames[button.id] ?? .zero)
                            }
                            .contextMenu { menu(for: button) }
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            if let count = model.trayCount, appearance.showsTray {
                TrayButton(count: count, metrics: metrics) { model.onTrayClick?(model.trayFrame) }
                    .background(GeometryReader { proxy in
                        Color.clear.onAppear { model.trayFrame = proxy.frame(in: .named(Self.space)) }
                            .onChange(of: proxy.frame(in: .named(Self.space))) { _, frame in model.trayFrame = frame }
                    })
            }
            if appearance.showsClock {
                ClockButton(appearance: appearance, metrics: metrics) { model.onClockClick?(model.clockFrame) }
                    .background(GeometryReader { proxy in
                        Color.clear.onAppear { model.clockFrame = proxy.frame(in: .named(Self.space)) }
                            .onChange(of: proxy.frame(in: .named(Self.space))) { _, frame in model.clockFrame = frame }
                    })
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: metrics.totalHeight)
        .background(tint)
        .environment(\.colorScheme, scheme)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(ButtonFrameKey.self) { model.frames = $0 }
        .contextMenu {
            Button("Tribar Settings…") { model.onOpenSettings?() }
            Button("Check for Updates…") { UpdateController.shared.check(userInitiated: true) }
            Button("What's New") { UpdateController.shared.showWhatsNew() }
            Divider()
            Button("Quit Tribar") { model.onQuitTribar?() }
        }
    }

    @Environment(\.colorScheme) private var systemScheme

    /// Text and icons follow the tint, so a dark bar gets light text whatever the system theme.
    private var scheme: ColorScheme {
        switch model.appearance.tint {
        case .dark: return .dark
        case .light: return .light
        case .none, .accent: return systemScheme
        }
    }

    /// A wash of colour over the glass. The glass itself stays underneath.
    @ViewBuilder
    private var tint: some View {
        let shape = RoundedRectangle(cornerRadius: model.appearance.cornerRadius, style: .continuous)
        switch model.appearance.tint {
        case .none: Color.clear
        case .accent: shape.fill(Color.accentColor.opacity(0.28))
        case .dark: shape.fill(Color.black.opacity(0.45))
        case .light: shape.fill(Color.white.opacity(0.45))
        }
    }

    @ViewBuilder
    private func menu(for button: TaskbarButton) -> some View {
        if button.windows.count > 1 {
            ForEach(button.windows) { window in
                Button(window.title) { model.onFocusWindow?(window) }
            }
            Divider()
        }
        let window = button.primary
        Button(window.isMinimized ? "Restore" : "Minimize") { model.onToggleMinimize?(window) }
        Button("Close Window") { model.onClose?(window) }
        Divider()
        if let bundleID = button.bundleID {
            Button((model.isPinned?(bundleID) ?? false) ? "Unpin from Taskbar" : "Pin to Taskbar") {
                model.onTogglePin?(bundleID)
            }
        }
        Button("Quit \(button.appName)") { model.onQuit?(button) }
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
    let metrics: TaskbarMetrics
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                AppIcon(bundleID: pin.bundleID)
                    .frame(width: metrics.pinIconSize, height: metrics.pinIconSize)
                    .overlay(alignment: .topTrailing) {
                        if let badge = pin.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                    }
                Circle()
                    .fill(Color.primary.opacity(pin.isRunning ? 0.7 : 0))
                    .frame(width: 4, height: 4)
            }
            .frame(width: metrics.pinIconSize + 12, height: metrics.totalHeight - 6)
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
    let button: TaskbarButton
    let metrics: TaskbarMetrics
    let showsLabel: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(9, metrics.buttonHeight * 0.26), style: .continuous)
        Button(action: action) {
            HStack(spacing: 7) {
                AppIcon(pid: button.pid)
                    .frame(width: metrics.iconSize, height: metrics.iconSize)
                    .overlay(alignment: .topTrailing) {
                        if let badge = button.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                    }
                if showsLabel {
                    Text(button.title)
                        .font(.system(size: metrics.fontSize, weight: button.isFocused ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if button.windows.count > 1 {
                        Text("\(button.windows.count)")
                            .font(.system(size: max(9, metrics.fontSize - 2), weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.12)))
                    }
                }
            }
            .padding(.horizontal, showsLabel ? 9 : 0)
            .frame(minWidth: showsLabel ? 40 : metrics.buttonHeight + 6,
                   idealWidth: showsLabel ? metrics.labelledWidth : metrics.buttonHeight + 6,
                   maxWidth: showsLabel ? metrics.labelledWidth : metrics.buttonHeight + 6)
            .frame(height: metrics.buttonHeight)
            .background(shape.fill(Color.primary.opacity(button.isFocused ? 0.20 : (hovering ? 0.11 : 0.05))))
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(button.isFocused ? Color.accentColor : Color.primary.opacity(button.isMinimized ? 0 : 0.35))
                    .frame(width: button.isFocused ? 22 : 8, height: 3)
                    .padding(.bottom, 2)
            }
            .opacity(button.isMinimized ? 0.6 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(showsLabel ? "" : button.title)
    }
}

/// The tray: how many menu bar icons are hidden. Opens the same list as the count button.
private struct TrayButton: View {
    let count: Int
    let metrics: TaskbarMetrics
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.up").font(.system(size: metrics.fontSize - 2, weight: .semibold))
                Text("\(count)").font(.system(size: metrics.fontSize, weight: .medium)).monospacedDigit()
            }
            .padding(.horizontal, 7)
            .frame(height: min(metrics.totalHeight - 10, 36))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Hidden menu bar icons")
    }
}

private struct ClockButton: View {
    let appearance: TaskbarAppearance
    let metrics: TaskbarMetrics
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                VStack(alignment: .trailing, spacing: 1) {
                    Text(AgendaLogic.clockText(context.date, uses24Hour: appearance.clock24Hour))
                        .font(.system(size: metrics.fontSize, weight: .medium))
                    if appearance.clockShowsDate, metrics.totalHeight >= 38 {
                        Text(context.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .font(.system(size: max(9, metrics.fontSize - 2)))
                            .foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
            .padding(.horizontal, 7)
            .frame(height: metrics.totalHeight - 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Today's events and tasks")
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
                AppIcon(pid: pid).frame(width: 16, height: 16)
                Text(title).font(.system(size: 12)).lineLimit(1)
            }
            .frame(maxWidth: 240)
        }
        .padding(12)
    }
}
