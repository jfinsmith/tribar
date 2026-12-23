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
    /// Whether window titles are drawn at all: the user's setting. Each button then shows as
    /// much of its title as its width allows.
    @Published var showsLabels = true

    /// Button frames in the bar's own coordinates (origin top left), for middle-click hit testing.
    var frames: [String: CGRect] = [:]
    var trayFrame: CGRect = .zero
    var clockFrame: CGRect = .zero
    var startFrame: CGRect = .zero
    var clipboardFrame: CGRect = .zero
    /// The empty stretch between the window buttons and the right-hand parts.
    var slackFrame: CGRect = .zero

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
    var onStartClick: ((CGRect) -> Void)?
    var onClipboardClick: ((CGRect) -> Void)?
    var onShowDesktop: (() -> Void)?
    /// Removes one of the bar's optional parts, named by its settings key.
    var onHidePart: ((String) -> Void)?
    /// A button or pin is being dragged: its id and where the pointer is, in the bar's coordinates.
    var onDrag: ((String, CGPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    /// The id of the button or pin being dragged, for the lifted look.
    @Published var draggingID: String?
    /// When the last drag moved, so the click that ends a drag is not taken as a press.
    var lastDragActivity = Date.distantPast

    var isDragRecent: Bool { draggingID != nil || Date().timeIntervalSince(lastDragActivity) < 0.3 }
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
        HStack(spacing: 3) {
            if appearance.showsStart {
                BarButton(height: metrics.totalHeight, help: "Start") { model.onStartClick?(model.startFrame) } label: {
                    StartIconView(icon: appearance.startIcon, size: min(metrics.totalHeight - 12, 26))
                        .frame(width: min(metrics.totalHeight - 10, 26))
                }
                .background(frameReader { model.startFrame = $0 })
                .contextMenu { hideMenu("start") }
            }
            if appearance.alignment == .center { Spacer(minLength: 0) }
            if appearance.showsPins, !model.pins.isEmpty {
                HStack(spacing: 0) {
                    ForEach(model.pins) { pin in
                        PinButton(pin: pin, metrics: metrics) {
                            if !model.isDragRecent { model.onLaunchPin?(pin) }
                        }
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ButtonFrameKey.self,
                                                   value: [Self.pinID(pin): proxy.frame(in: .named(Self.space))])
                        })
                        .modifier(Draggable(id: Self.pinID(pin), model: model, space: Self.space))
                        .contextMenu {
                            Button("Unpin \(pin.name)") { model.onTogglePin?(pin.bundleID) }
                        }
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: model.pins.map(\.bundleID))
                if !model.buttons.isEmpty {
                    Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: metrics.totalHeight * 0.5)
                }
            }
            VStack(alignment: .leading, spacing: TaskbarMetrics.rowGap) {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 4) {
                        ForEach(row) { button in
                            WindowButton(button: button, metrics: metrics, showsLabel: model.showsLabels) {
                                if !model.isDragRecent { model.onActivate?(button) }
                            }
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ButtonFrameKey.self,
                                                       value: [button.id: proxy.frame(in: .named(Self.space))])
                            })
                            .modifier(Draggable(id: button.id, model: model, space: Self.space))
                            .onHover { inside in
                                model.onHover?(inside && model.draggingID == nil ? button : nil, model.frames[button.id] ?? .zero)
                            }
                            .contextMenu { menu(for: button) }
                        }
                    }
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: model.buttons.map(\.id))
            Spacer(minLength: 4)
                .background(frameReader { model.slackFrame = $0 })
            WidgetsView(widgets: appearance.widgets, metrics: metrics, onHide: { model.onHidePart?($0.rawValue) }) {
                model.onClipboardClick?(model.clipboardFrame)
            }
                .background(frameReader { model.clipboardFrame = $0 })
            if let count = model.trayCount, appearance.showsTray {
                TrayButton(count: count, metrics: metrics) { model.onTrayClick?(model.trayFrame) }
                    .background(frameReader { model.trayFrame = $0 })
                    .contextMenu { hideMenu("tray") }
            }
            if appearance.showsShowDesktop {
                BarButton(height: metrics.totalHeight, help: "Show the desktop") { model.onShowDesktop?() } label: {
                    Image(systemName: "macwindow.on.rectangle").font(.system(size: metrics.fontSize + 1))
                        .frame(width: metrics.fontSize + 8)
                }
                .contextMenu { hideMenu("showDesktop") }
            }
            if appearance.showsClock {
                ClockButton(appearance: appearance, metrics: metrics) { model.onClockClick?(model.clockFrame) }
                    .background(frameReader { model.clockFrame = $0 })
                    .contextMenu { hideMenu("clock") }
            }
        }
        .padding(.horizontal, 6)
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

    static func pinID(_ pin: PinnedApp) -> String { "pin-\(pin.bundleID)" }

    /// The right-click menu on an optional part of the bar.
    @ViewBuilder
    private func hideMenu(_ part: String) -> some View {
        Button("Hide from Taskbar") { model.onHidePart?(part) }
        Button("Taskbar Settings…") { model.onOpenSettings?() }
    }

    /// Reports a view's frame in the bar's coordinates, now and whenever it changes.
    private func frameReader(_ store: @escaping (CGRect) -> Void) -> some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { store(proxy.frame(in: .named(Self.space))) }
                .onChange(of: proxy.frame(in: .named(Self.space))) { _, frame in store(frame) }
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

/// Lets a button or pin be dragged along the bar to reorder it. A plain click still presses it.
private struct Draggable: ViewModifier {
    let id: String
    @ObservedObject var model: TaskbarModel
    let space: String

    func body(content: Content) -> some View {
        let lifted = model.draggingID == id
        content
            .scaleEffect(lifted ? 1.06 : 1)
            .opacity(lifted ? 0.82 : 1)
            .zIndex(lifted ? 1 : 0)
            .simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .named(space))
                    .onChanged { value in
                        model.lastDragActivity = Date()
                        if model.draggingID != id { model.draggingID = id }
                        model.onDrag?(id, value.location)
                    }
                    .onEnded { _ in
                        model.lastDragActivity = Date()
                        model.draggingID = nil
                        model.onDragEnd?()
                    }
            )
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

/// A plain icon button on the bar with the shared hover highlight.
struct BarButton<Label: View>: View {
    let height: CGFloat
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 4)
                .frame(height: max(20, height - 8))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct PinButton: View {
    let pin: PinnedApp
    let metrics: TaskbarMetrics
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            AppIcon(bundleID: pin.bundleID)
                .frame(width: metrics.pinIconSize, height: metrics.pinIconSize)
                .overlay(alignment: .topTrailing) {
                    if let badge = pin.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                }
                .frame(width: metrics.pinIconSize + 7, height: metrics.totalHeight - 4)
                .overlay(alignment: .bottom) {
                    Circle()
                        .fill(Color.primary.opacity(pin.isRunning ? 0.7 : 0))
                        .frame(width: 4, height: 4)
                        .padding(.bottom, 1)
                }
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
            // The button's width comes from the row, which shares its room equally; what goes
            // inside follows from that width.
            GeometryReader { proxy in
                let fit = TaskbarLogic.buttonFit(width: proxy.size.width, iconSize: metrics.iconSize,
                                                 fontSize: metrics.fontSize, wantsTitle: showsLabel,
                                                 hasCount: button.windows.count > 1)
                HStack(spacing: fit.spacing) {
                    AppIcon(pid: button.pid)
                        .frame(width: metrics.iconSize, height: metrics.iconSize)
                        .overlay(alignment: .topTrailing) {
                            if let badge = button.badge { BadgeView(text: badge).offset(x: 6, y: -4) }
                        }
                    if fit.showsTitle {
                        FadingTitle(text: button.title,
                                    font: .system(size: metrics.fontSize, weight: button.isFocused ? .semibold : .regular))
                        if fit.showsCount {
                            Text("\(button.windows.count)")
                                .font(.system(size: max(9, metrics.fontSize - 2), weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.12)))
                        }
                    }
                }
                .padding(.horizontal, fit.padding)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(minWidth: showsLabel ? metrics.compactWidth : metrics.buttonHeight + 6,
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

/// A one-line title that fills the width it is given. A title too long for that width fades
/// out at the end instead of ending in an ellipsis, which leaves room for a letter or two more
/// on a narrow button.
private struct FadingTitle: View {
    let text: String
    let font: Font

    var body: some View {
        ViewThatFits(in: .horizontal) {
            label.frame(maxWidth: .infinity, alignment: .leading)
            // Takes exactly the width on offer; the full title is drawn over it and cut off.
            Color.clear
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { label }
                .clipped()
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 12)
                    }
                }
        }
    }

    private var label: some View {
        Text(text).font(font).lineLimit(1).fixedSize()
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
            HStack(spacing: 2) {
                Image(systemName: "chevron.up").font(.system(size: metrics.fontSize - 2, weight: .semibold))
                Text("\(count)").font(.system(size: metrics.fontSize, weight: .medium)).monospacedDigit()
            }
            .padding(.horizontal, 4)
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
                let time = Text(AgendaLogic.clockText(context.date, uses24Hour: appearance.clock24Hour))
                    .font(.system(size: metrics.fontSize, weight: .medium))
                let date = Text(context.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: max(10, metrics.fontSize - 1.5)))
                    .foregroundStyle(.secondary)
                Group {
                    if !appearance.clockShowsDate {
                        time
                    } else if metrics.clockOnOneLine {
                        // A short bar has no room for two lines, so the date moves beside the time.
                        HStack(spacing: 5) {
                            date
                            time
                        }
                    } else {
                        VStack(alignment: .trailing, spacing: 1) {
                            time
                            date
                        }
                    }
                }
                .monospacedDigit()
            }
            .padding(.horizontal, 5)
            .frame(height: max(20, metrics.totalHeight - 8))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.12 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Today's events and tasks")
    }
}

/// The optional extras that sit left of the tray and the clock.
private struct WidgetsView: View {
    let widgets: Set<TaskbarWidget>
    let metrics: TaskbarMetrics
    let onHide: (TaskbarWidget) -> Void
    let onClipboard: () -> Void
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var cpu = CPUMonitor.shared
    @ObservedObject private var awake = KeepAwake.shared

    var body: some View {
        let size = metrics.fontSize
        HStack(spacing: 0) {
            if widgets.contains(.media) {
                HStack(spacing: 0) {
                    media("backward.fill", .previous, "Previous track")
                    media("playpause.fill", .playPause, "Play or pause")
                    media("forward.fill", .next, "Next track")
                }
                .contextMenu { hide(.media) }
            }
            if widgets.contains(.cpu) {
                HStack(spacing: 3) {
                    Image(systemName: "cpu").font(.system(size: size))
                    Text("\(cpu.percent)%").font(.system(size: size, weight: .medium)).monospacedDigit()
                        .frame(minWidth: size * 1.9, alignment: .leading)
                }
                .padding(.horizontal, 4)
                .contextMenu { hide(.cpu) }
                .help("Processor load")
            }
            if widgets.contains(.battery), let state = battery.state {
                HStack(spacing: 3) {
                    Text("\(state.percent)%").font(.system(size: size, weight: .medium)).monospacedDigit()
                    Image(systemName: state.symbol).font(.system(size: size + 3))
                        .foregroundStyle(state.isLow ? Color.red : Color.primary)
                }
                .padding(.horizontal, 4)
                .contextMenu { hide(.battery) }
                .help(state.isCharging ? "Battery, charging" : (state.isPluggedIn ? "Battery, plugged in" : "Battery"))
            }
            if widgets.contains(.keepAwake) {
                BarButton(height: metrics.totalHeight, help: awake.isOn ? "Keeping the display awake. Click to stop." : "Keep the display awake") {
                    awake.toggle()
                } label: {
                    Image(systemName: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: size + 1))
                        .foregroundStyle(awake.isOn ? Color.accentColor : Color.primary)
                }
                .contextMenu { hide(.keepAwake) }
            }
            if widgets.contains(.clipboard) {
                BarButton(height: metrics.totalHeight, help: "Clipboard history", action: onClipboard) {
                    Image(systemName: "list.clipboard").font(.system(size: size + 1))
                }
                .contextMenu { hide(.clipboard) }
            }
        }
    }

    private func hide(_ widget: TaskbarWidget) -> some View {
        Button("Hide from Taskbar") { onHide(widget) }
    }

    private func media(_ symbol: String, _ key: MediaKeys.Key, _ help: String) -> some View {
        BarButton(height: metrics.totalHeight, help: help) { MediaKeys.press(key) } label: {
            Image(systemName: symbol).font(.system(size: metrics.fontSize))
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
                AppIcon(pid: pid).frame(width: 16, height: 16)
                Text(title).font(.system(size: 12)).lineLimit(1)
            }
            .frame(maxWidth: 240)
        }
        .padding(12)
    }
}
