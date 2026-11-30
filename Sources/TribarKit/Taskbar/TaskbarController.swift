import AppKit
import SwiftUI
import Combine

/// A taskbar panel that also reports middle clicks, which SwiftUI does not deliver.
final class TaskbarPanel: OverlayPanel {
    var onMiddleClick: ((CGPoint) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .otherMouseUp, event.buttonNumber == 2 {
            let location = event.locationInWindow
            onMiddleClick?(CGPoint(x: location.x, y: frame.height - location.y))
            return
        }
        super.sendEvent(event)
    }
}

/// One bar per display, listing that display's windows.
public final class TaskbarController {
    private struct Bar {
        let panel: TaskbarPanel
        let model: TaskbarModel
        var screenFrame: CGRect // top-left global coordinates
        var usableTop: CGFloat // y just below the menu bar, top-left global coordinates
        var isMain: Bool
    }

    private let registry: WindowRegistry
    private let thumbnails: Thumbnailer
    private let settings: Settings
    private let badges = DockBadges()
    private var bars: [Bar] = []
    private var cancellables = Set<AnyCancellable>()
    private var notificationTokens: [NSObjectProtocol] = []
    private var firstSeen: [UInt32: Int] = [:]
    private var nextSequence = 0
    private var nudgeAttempts: [UInt32: Int] = [:]
    private var nudgeFrames: [UInt32: CGRect] = [:]
    private var pinNames: [String: String] = [:]
    private var pinNamesFor: [String] = []
    private var previewPanel: OverlayPanel?
    private var previewWork: DispatchWorkItem?
    private var started = false

    public var openSettings: (() -> Void)?

    public init(registry: WindowRegistry = .shared, thumbnails: Thumbnailer = .shared, settings: Settings = .shared) {
        self.registry = registry
        self.thumbnails = thumbnails
        self.settings = settings
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        rebuild()
        registry.$windows.combineLatest(registry.$focusedWindowID, registry.$runningBundleIDs)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.update() }
            .store(in: &cancellables)
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                     object: nil, queue: .main) { [weak self] _ in self?.rebuildSoon() })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            notificationTokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.rebuildSoon()
            })
        }
        badges.onChange = { [weak self] in self?.update() }
        badges.start()
        applyDockSetting()
    }

    public func stop() {
        guard started else { return }
        started = false
        cancellables.removeAll()
        notificationTokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        notificationTokens.removeAll()
        badges.stop()
        hidePreview()
        bars.forEach { $0.panel.orderOut(nil) }
        bars.removeAll()
        DockHider.restore()
    }

    public func applyDockSetting() {
        guard started else { return }
        if settings.taskbarHideDock {
            DockHider.hide()
        } else {
            DockHider.restore()
        }
        rebuildSoon(delay: 1.2)
    }

    private func rebuildSoon(delay: TimeInterval = 0.3) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.started else { return }
            self.rebuild()
        }
    }

    // MARK: Bars

    /// Creates one bar per display. Called again whenever displays change or the Mac wakes.
    private func rebuild() {
        let screens = NSScreen.screens
        while bars.count > screens.count {
            bars.removeLast().panel.orderOut(nil)
        }
        for (index, screen) in screens.enumerated() {
            if index >= bars.count { bars.append(makeBar()) }
            // Sit above a visible Dock; sit on the screen edge when the Dock is hidden.
            let bottom = screen.visibleFrame.minY > screen.frame.minY ? screen.visibleFrame.minY : screen.frame.minY
            let frame = NSRect(x: screen.frame.minX, y: bottom, width: screen.frame.width, height: TaskbarView.height)
            bars[index].panel.setFrame(frame, display: true)
            bars[index].screenFrame = ScreenGeometry.topLeftRect(fromCocoa: screen.frame)
            bars[index].usableTop = ScreenGeometry.topLeftRect(fromCocoa: screen.visibleFrame).minY
            bars[index].isMain = index == 0
            bars[index].panel.orderFrontRegardless()
        }
        update()
    }

    private func makeBar() -> Bar {
        let model = TaskbarModel()
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        let panel = TaskbarPanel(level: level)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.contentView = GlassSurface.make(content: FirstMouseHostingView(rootView: TaskbarView(model: model)),
                                              cornerRadius: 0)

        model.onActivate = { [weak self] item in self?.activate(item) }
        model.onClose = { [weak self] item in self?.registry.close(item.id) }
        model.onToggleMinimize = { [weak self] item in
            if item.isMinimized { self?.registry.focus(item.id) } else { self?.registry.setMinimized(item.id, true) }
        }
        model.onQuit = { [weak self] item in self?.registry.quitApp(pid: item.pid) }
        model.onTogglePin = { [weak self] bundleID in self?.togglePin(bundleID) }
        model.onLaunchPin = { [weak self] pin in self?.launch(pin) }
        model.onOpenSettings = { [weak self] in self?.openSettings?() }
        model.onQuitTribar = { NSApp.terminate(nil) }
        model.isPinned = { [weak self] bundleID in self?.settings.pinnedBundleIDs.contains(bundleID) ?? false }
        model.onHover = { [weak self, weak panel] item, frame in
            guard let panel else { return }
            self?.hover(item, buttonFrame: frame, in: panel)
        }
        panel.onMiddleClick = { [weak self, weak model] point in
            guard let item = model?.item(at: point) else { return }
            self?.registry.close(item.id)
        }
        return Bar(panel: panel, model: model, screenFrame: .zero, usableTop: 0, isMain: false)
    }

    /// Recomputes every bar's buttons from the registry.
    private func update() {
        guard started else { return }
        let windows = registry.windows
        for window in windows where firstSeen[window.id] == nil {
            firstSeen[window.id] = nextSequence
            nextSequence += 1
        }
        let liveIDs = Set(windows.map(\.id))
        firstSeen = firstSeen.filter { liveIDs.contains($0.key) }
        thumbnails.prune(keeping: liveIDs)

        resolvePinNamesIfNeeded()
        let pins = PinnedApps.resolve(settings.pinnedBundleIDs, names: pinNames, running: registry.runningBundleIDs,
                                      badges: badges.badges)
        for bar in bars {
            let items = TaskbarLogic.items(windows: windows, screenFrame: bar.screenFrame, isMainScreen: bar.isMain,
                                           allSpaces: settings.taskbarAllSpaces, focusedID: registry.focusedWindowID,
                                           firstSeen: firstSeen, badges: badges.badges)
            if bar.model.items != items { bar.model.items = items }
            if bar.model.pins != pins { bar.model.pins = pins }
        }
        if settings.taskbarKeepWindowsClear { keepWindowsClear(windows) }
    }

    /// Looks up the pinned apps' names in the background whenever the list of pins changes.
    private func resolvePinNamesIfNeeded() {
        let wanted = settings.pinnedBundleIDs
        guard wanted != pinNamesFor else { return }
        pinNamesFor = wanted
        DispatchQueue.global(qos: .userInitiated).async {
            let names = PinnedApps.names(for: wanted)
            DispatchQueue.main.async {
                self.pinNames = names
                self.update()
            }
        }
    }

    // MARK: Actions

    private func activate(_ item: TaskbarItem) {
        hidePreview()
        if item.isFocused {
            registry.setMinimized(item.id, true)
        } else {
            registry.focus(item.id)
        }
    }

    private func togglePin(_ bundleID: String) {
        if let index = settings.pinnedBundleIDs.firstIndex(of: bundleID) {
            settings.pinnedBundleIDs.remove(at: index)
        } else {
            settings.pinnedBundleIDs.append(bundleID)
        }
        update()
    }

    private func launch(_ pin: PinnedApp) {
        if let window = registry.windows.first(where: { $0.bundleID == pin.bundleID }) {
            registry.focus(window.id)
        } else {
            PinnedApps.launch(pin.bundleID)
        }
    }

    // MARK: Keeping windows clear of the bar

    /// macOS has no way to reserve screen space, so windows that reach under the bar are
    /// resized after the fact. Apps that refuse are left alone after three tries.
    private func keepWindowsClear(_ windows: [WindowInfo]) {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let liveIDs = Set(windows.map(\.id))
        nudgeAttempts = nudgeAttempts.filter { liveIDs.contains($0.key) }
        nudgeFrames = nudgeFrames.filter { liveIDs.contains($0.key) }
        for window in windows where window.isOnCurrentSpace && !window.isMinimized && !window.isFullscreen && !window.isAppHidden {
            guard let bar = bars.first(where: { $0.screenFrame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) }),
                  bar.panel.isVisible else { continue }
            let barTop = ScreenGeometry.topLeftRect(fromCocoa: bar.panel.frame).minY
            if nudgeFrames[window.id] != window.frame {
                // The window moved or changed since the last try, so start over.
                nudgeAttempts[window.id] = 0
            }
            let attempts = nudgeAttempts[window.id] ?? 0
            // First try shrinking; a window that comes back unchanged cannot be resized, so move it.
            guard let target = TaskbarLogic.clearedFrame(for: window.frame, screenFrame: bar.screenFrame, barTop: barTop,
                                                         usableTop: bar.usableTop, preferMoving: attempts >= 1) else {
                nudgeAttempts[window.id] = nil
                nudgeFrames[window.id] = nil
                continue
            }
            guard attempts < 3 else { continue }
            nudgeAttempts[window.id] = attempts + 1
            nudgeFrames[window.id] = window.frame
            registry.setFrame(window.id, target, resize: attempts == 0)
        }
    }

    // MARK: Hover preview

    private func hover(_ item: TaskbarItem?, buttonFrame: CGRect, in panel: NSPanel) {
        previewWork?.cancel()
        guard let item else {
            let work = DispatchWorkItem { [weak self] in self?.hidePreview() }
            previewWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
            return
        }
        thumbnails.refresh([item.id])
        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.showPreview(for: item, buttonFrame: buttonFrame, in: panel)
        }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func showPreview(for item: TaskbarItem, buttonFrame: CGRect, in bar: NSPanel) {
        let view = TaskbarPreviewView(title: item.title, image: thumbnails.images[item.id], pid: item.pid)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        if previewPanel == nil {
            let panel = OverlayPanel(level: .popUpMenu)
            panel.ignoresMouseEvents = true
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
            previewPanel = panel
        }
        guard let preview = previewPanel else { return }
        preview.contentView = GlassSurface.make(content: host, cornerRadius: 16)
        var x = bar.frame.minX + buttonFrame.midX - size.width / 2
        x = min(max(bar.frame.minX + 8, x), bar.frame.maxX - size.width - 8)
        preview.setFrame(NSRect(x: x, y: bar.frame.maxY + 8, width: size.width, height: size.height), display: true)
        preview.orderFrontRegardless()
    }

    private func hidePreview() {
        previewWork?.cancel()
        previewPanel?.orderOut(nil)
    }

    // MARK: Test support

    public struct BarState: Codable {
        public var frame: CGRect
        public var visible: Bool
        public var items: [String]
        public var focused: String?
        public var pins: [String]
    }

    public var state: [BarState] {
        bars.map { bar in
            BarState(frame: bar.panel.frame, visible: bar.panel.isVisible,
                     items: bar.model.items.map { "\($0.appName): \($0.title)" },
                     focused: bar.model.items.first(where: \.isFocused).map { "\($0.appName): \($0.title)" },
                     pins: bar.model.pins.map(\.name))
        }
    }

    /// Bundle id to badge text, as last read from the Dock.
    public var badgeSnapshot: [String: String] { badges.badges }

    public func activateItem(matching text: String) -> Bool {
        for bar in bars {
            if let item = bar.model.items.first(where: { "\($0.appName): \($0.title)".localizedCaseInsensitiveContains(text) }) {
                activate(item)
                return true
            }
        }
        return false
    }
}
