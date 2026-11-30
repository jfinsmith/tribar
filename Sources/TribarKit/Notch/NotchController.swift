import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files parked in the notch panel until you drag them somewhere.
final class FileShelf: ObservableObject {
    static let shared = FileShelf()
    private static let key = "shelfPaths"
    @Published private(set) var paths: [String]

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        paths = saved.filter { FileManager.default.fileExists(atPath: $0) }
    }

    func add(_ new: [String]) {
        set(NotchLogic.adding(new, to: paths))
    }

    func remove(_ path: String) {
        set(paths.filter { $0 != path })
    }

    func clear() {
        set([])
    }

    private func set(_ value: [String]) {
        paths = value
        UserDefaults.standard.set(value, forKey: Self.key)
    }
}

/// The panel that drops out of a MacBook's notch when the pointer rests on it, or when files
/// are dragged up to it: media controls, the date and next event, the battery, and a shelf
/// for files.
public final class NotchController {
    private let settings: Settings
    private var panel: OverlayPanel?
    private var monitors: [Any] = []
    private var closeTimer: Timer?
    private var openWork: DispatchWorkItem?
    private var outsideCount = 0
    private var lastDragCount = NSPasteboard(name: .drag).changeCount
    private var started = false
    private var screenObserver: NSObjectProtocol?
    private let model = NotchModel()

    /// The notch and its display, in AppKit screen coordinates.
    public private(set) var notch: CGRect?
    private var screenFrame: CGRect = .zero
    private static let contentHeight: CGFloat = 148

    public init(settings: Settings = .shared) {
        self.settings = settings
    }

    public var isAvailable: Bool { notch != nil }
    public var isOpen: Bool { panel?.isVisible ?? false }
    public var panelFrame: NSRect? { isOpen ? panel?.frame : nil }

    public func start() {
        guard !started else { return }
        started = true
        locateNotch()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.close()
                self?.locateNotch()
            }
        let moved: (NSEvent) -> Void = { [weak self] _ in self?.pointerMoved() }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: moved) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { event in
            moved(event)
            return event
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged], handler: { [weak self] _ in
            self?.pointerDragged()
        }) { monitors.append(monitor) }
        BatteryMonitor.shared.start()
    }

    public func stop() {
        guard started else { return }
        started = false
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        close()
    }

    private func locateNotch() {
        notch = nil
        for screen in NSScreen.screens {
            if let frame = NotchLogic.notchFrame(screen: screen.frame,
                                                 leftAreaWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
                                                 rightAreaWidth: screen.auxiliaryTopRightArea?.width ?? 0,
                                                 topInset: screen.safeAreaInsets.top) {
                notch = frame
                screenFrame = screen.frame
                return
            }
        }
        // The automated tests run on displays without a notch and pretend there is one.
        let environment = ProcessInfo.processInfo.environment
        if environment["TRIBAR_TEST_HOOKS"] == "1", environment["TRIBAR_FAKE_NOTCH"] == "1", let screen = NSScreen.screens.first {
            notch = CGRect(x: screen.frame.midX - 95, y: screen.frame.maxY - 32, width: 190, height: 32)
            screenFrame = screen.frame
        }
    }

    // MARK: Opening and closing

    private func pointerMoved() {
        guard let notch, !isOpen else { return }
        guard NotchLogic.isAtNotch(NSEvent.mouseLocation, notch: notch) else {
            openWork?.cancel()
            openWork = nil
            return
        }
        guard openWork == nil else { return }
        // A short rest on the notch opens it; brushing past on the way to a menu does not.
        let work = DispatchWorkItem { [weak self] in
            guard let self, let notch = self.notch else { return }
            self.openWork = nil
            if NotchLogic.isAtNotch(NSEvent.mouseLocation, notch: notch) { self.open() }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func pointerDragged() {
        guard let notch, !isOpen else { return }
        let count = NSPasteboard(name: .drag).changeCount
        guard count != lastDragCount else { return }
        guard NotchLogic.isInDropZone(NSEvent.mouseLocation, notch: notch) else { return }
        let types = NSPasteboard(name: .drag).types ?? []
        guard types.contains(.fileURL) else { return }
        lastDragCount = count
        open()
    }

    public func open() {
        guard started, let notch, !isOpen else { return }
        if panel == nil {
            let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
            let panel = OverlayPanel(level: level)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            panel.hasShadow = true
            panel.contentView = FirstMouseHostingView(rootView: NotchView(model: model, shelf: .shared,
                                                                          battery: .shared, agenda: .shared))
            self.panel = panel
        }
        model.notchHeight = notch.height
        model.uses24Hour = settings.clock24Hour
        AgendaStore.shared.refresh()
        let frame = NotchLogic.panelFrame(notch: notch, screen: screenFrame, contentHeight: Self.contentHeight)
        panel?.setFrame(frame, display: true)
        panel?.alphaValue = 0
        panel?.orderFrontRegardless()
        model.shown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel?.animator().alphaValue = 1
        }
        DispatchQueue.main.async { [weak self] in self?.model.shown = true }

        outsideCount = 0
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in self?.checkPointer() }
        RunLoop.main.add(timer, forMode: .common)
        closeTimer = timer
    }

    /// Closes the panel once the pointer has been away from it for a moment.
    private func checkPointer() {
        guard let frame = panel?.frame, !model.pinnedOpen else { return }
        if frame.insetBy(dx: -16, dy: -16).contains(NSEvent.mouseLocation) {
            outsideCount = 0
        } else {
            outsideCount += 1
            if outsideCount >= 3 { close() }
        }
    }

    public func close() {
        closeTimer?.invalidate()
        closeTimer = nil
        openWork?.cancel()
        openWork = nil
        model.shown = false
        panel?.orderOut(nil)
    }

    // MARK: Test support

    /// Keeps the panel open with the pointer elsewhere, for screenshots.
    public func setPinnedOpen(_ pinned: Bool) {
        model.pinnedOpen = pinned
        if pinned { open() } else { close() }
    }

    public var state: [String: Any] {
        [
            "available": isAvailable,
            "open": isOpen,
            "notch": notch.map { NSStringFromRect($0) } ?? "",
            "frame": panelFrame.map { NSStringFromRect($0) } ?? "",
            "shelf": FileShelf.shared.paths.map { ($0 as NSString).lastPathComponent },
        ]
    }
}

final class NotchModel: ObservableObject {
    @Published var shown = false
    @Published var notchHeight: CGFloat = 32
    @Published var uses24Hour = false
    var pinnedOpen = false
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var shelf: FileShelf
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var agenda: AgendaStore
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 10) {
            // The physical notch covers this strip.
            Color.clear.frame(height: model.notchHeight)
            HStack(alignment: .center) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                            .font(.system(size: 13, weight: .semibold))
                        Text(nextEventText(now: context.date))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 14) {
                    mediaButton("backward.fill", .previous)
                    mediaButton("playpause.fill", .playPause, size: 19)
                    mediaButton("forward.fill", .next)
                }

                HStack(spacing: 5) {
                    if let state = battery.state {
                        Text("\(state.percent)%").font(.system(size: 12, weight: .medium)).monospacedDigit()
                        Image(systemName: state.symbol).font(.system(size: 15))
                            .foregroundStyle(state.isLow ? Color.red : Color.white)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            shelfRow
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous)
                .fill(Color.black)
        )
        .environment(\.colorScheme, .dark)
        .scaleEffect(x: model.shown ? 1 : 0.86, y: model.shown ? 1 : 0.5, anchor: .top)
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: model.shown)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.isFileURL else { return }
                    DispatchQueue.main.async { shelf.add([url.path]) }
                }
            }
            return true
        }
    }

    private var shelfRow: some View {
        HStack(spacing: 8) {
            if shelf.paths.isEmpty {
                Text(dropTargeted ? "Drop to park files here" : "Drag files here to park them")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(dropTargeted ? 0.9 : 0.5))
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.paths, id: \.self) { path in
                            ShelfChip(path: path) { shelf.remove(path) }
                        }
                    }
                }
                Button { shelf.clear() } label: {
                    Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Clear the shelf")
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.white.opacity(dropTargeted ? 0.7 : 0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private func mediaButton(_ symbol: String, _ key: MediaKeys.Key, size: CGFloat = 15) -> some View {
        Button { MediaKeys.press(key) } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func nextEventText(now: Date) -> String {
        guard agenda.eventAccess == .granted else { return "Click the taskbar clock to add your calendar" }
        let upcoming = agenda.events.first { !$0.isAllDay && $0.end > now }
        guard let upcoming else { return agenda.events.isEmpty ? "No events today" : "No more events today" }
        return "\(AgendaLogic.clockText(upcoming.start, uses24Hour: model.uses24Hour))  \(upcoming.title)"
    }
}

private struct ShelfChip: View {
    let path: String
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let url = URL(fileURLWithPath: path)
        HStack(spacing: 6) {
            AppIcon(path: path).frame(width: 26, height: 26)
            Text(url.lastPathComponent).font(.system(size: 11)).lineLimit(1).frame(maxWidth: 110)
            if hovering {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hovering ? 0.2 : 0.11)))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .help("Drag out to use it; double-click to open")
    }
}
