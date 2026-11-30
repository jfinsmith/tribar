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
        let surface: NSView
        var screenFrame: CGRect // top-left global coordinates
        var usableTop: CGFloat // y just below the menu bar, top-left global coordinates
        var area: NSRect // where the bar may sit, in AppKit coordinates: the display, above a visible Dock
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
    private var agendaPanel: OverlayPanel?
    private var agendaHost: NSView?
    private var agendaMonitor: Any?
    private var appliedHideDock: Bool?
    private var trayCount: Int?
    private var started = false

    public var openSettings: (() -> Void)?
    /// Called with the tray button's frame on screen when it is clicked.
    public var openTray: ((NSRect) -> Void)?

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
        // Appearance changes apply as the user moves a slider.
        settings.objectWillChange
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.rebuild() }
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
        closeAgenda()
        bars.forEach { $0.panel.orderOut(nil) }
        bars.removeAll()
        appliedHideDock = nil
        DockHider.restore()
    }

    /// Hides or restores the Dock when that setting changes.
    public func applyDockSetting() {
        guard started, appliedHideDock != settings.taskbarHideDock else { return }
        appliedHideDock = settings.taskbarHideDock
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

    // MARK: Appearance

    private var appearance: TaskbarAppearance {
        var appearance = TaskbarAppearance()
        appearance.style = settings.taskbarStyle
        appearance.height = CGFloat(settings.taskbarHeight)
        appearance.showsLabels = settings.taskbarShowsLabels
        appearance.alignment = settings.taskbarAlignment
        appearance.tint = settings.taskbarTint
        appearance.showsPins = settings.taskbarShowsPins
        appearance.showsTray = settings.taskbarShowsTray
        appearance.showsClock = settings.taskbarShowsClock
        appearance.clockShowsDate = settings.clockShowsDate
        appearance.clock24Hour = settings.clock24Hour
        return appearance
    }

    // MARK: Bars

    /// Creates one bar per display. Called again whenever displays or settings change, or the Mac wakes.
    private func rebuild() {
        guard started else { return }
        let screens = NSScreen.screens
        while bars.count > screens.count {
            bars.removeLast().panel.orderOut(nil)
        }
        for (index, screen) in screens.enumerated() {
            if index >= bars.count { bars.append(makeBar()) }
            // Sit above a visible Dock; sit on the screen edge when the Dock is hidden.
            let bottom = screen.visibleFrame.minY > screen.frame.minY ? screen.visibleFrame.minY : screen.frame.minY
            bars[index].area = NSRect(x: screen.frame.minX, y: bottom, width: screen.frame.width,
                                      height: screen.frame.maxY - bottom)
            bars[index].screenFrame = ScreenGeometry.topLeftRect(fromCocoa: screen.frame)
            bars[index].usableTop = ScreenGeometry.topLeftRect(fromCocoa: screen.visibleFrame).minY
            bars[index].isMain = index == 0
        }
        update()
        bars.forEach { $0.panel.orderFrontRegardless() }
    }

    private func makeBar() -> Bar {
        let model = TaskbarModel()
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        let panel = TaskbarPanel(level: level)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let surface = GlassSurface.make(content: FirstMouseHostingView(rootView: TaskbarView(model: model)), cornerRadius: 0)
        panel.contentView = surface

        model.onActivate = { [weak self] button in self?.activate(button) }
        model.onFocusWindow = { [weak self] item in self?.registry.focus(item.id) }
        model.onClose = { [weak self] item in self?.registry.close(item.id) }
        model.onToggleMinimize = { [weak self] item in
            if item.isMinimized { self?.registry.focus(item.id) } else { self?.registry.setMinimized(item.id, true) }
        }
        model.onQuit = { [weak self] button in self?.registry.quitApp(pid: button.pid) }
        model.onTogglePin = { [weak self] bundleID in self?.togglePin(bundleID) }
        model.onLaunchPin = { [weak self] pin in self?.launch(pin) }
        model.onOpenSettings = { [weak self] in self?.openSettings?() }
        model.onQuitTribar = { NSApp.terminate(nil) }
        model.isPinned = { [weak self] bundleID in self?.settings.pinnedBundleIDs.contains(bundleID) ?? false }
        model.onHover = { [weak self, weak panel] button, frame in
            guard let panel else { return }
            self?.hover(button, buttonFrame: frame, in: panel)
        }
        model.onClockClick = { [weak self, weak panel] frame in
            guard let panel else { return }
            self?.toggleAgenda(anchor: Self.screenRect(of: frame, in: panel))
        }
        model.onTrayClick = { [weak self, weak panel] frame in
            guard let panel else { return }
            self?.openTray?(Self.screenRect(of: frame, in: panel))
        }
        panel.onMiddleClick = { [weak self, weak model] point in
            guard let button = model?.button(at: point) else { return }
            self?.registry.close(button.primary.id)
        }
        return Bar(panel: panel, model: model, surface: surface, screenFrame: .zero, usableTop: 0, area: .zero, isMain: false)
    }

    /// Converts a frame in the bar's own coordinates (origin top left) to screen coordinates.
    private static func screenRect(of frame: CGRect, in panel: NSPanel) -> NSRect {
        NSRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Recomputes every bar's buttons, rows and size from the registry and the settings.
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
        let appearance = self.appearance
        let pins = PinnedApps.resolve(settings.pinnedBundleIDs, names: pinNames, running: registry.runningBundleIDs,
                                      badges: badges.badges)
        for bar in bars {
            let items = TaskbarLogic.items(windows: windows, screenFrame: bar.screenFrame, isMainScreen: bar.isMain,
                                           allSpaces: settings.taskbarAllSpaces, focusedID: registry.focusedWindowID,
                                           firstSeen: firstSeen, badges: badges.badges)
            let buttons = TaskbarLogic.buttons(from: items, groupByApp: settings.taskbarGroupsByApp)

            // Decide between one row and two from the room the fixed parts leave.
            let single = TaskbarMetrics(height: appearance.height, rows: 1, showsLabels: appearance.showsLabels)
            let width = bar.area.width - appearance.inset * 2
            var fixed: CGFloat = 20 + 12
            if appearance.showsPins, !pins.isEmpty { fixed += CGFloat(pins.count) * (single.pinIconSize + 14) + 14 }
            if appearance.showsClock { fixed += single.fontSize * 8 + 14 }
            if appearance.showsTray, trayCount != nil { fixed += single.fontSize * 3 + 26 }
            let rowCount = TaskbarLogic.rowCount(buttonCount: buttons.count, availableWidth: width - fixed,
                                                 minButtonWidth: single.minButtonWidth, spacing: 4,
                                                 allowSecondRow: settings.taskbarSecondRow)
            let metrics = TaskbarMetrics(height: appearance.height, rows: rowCount, showsLabels: appearance.showsLabels)
            let rows = TaskbarLogic.rows(buttons, count: rowCount)

            if bar.model.appearance != appearance {
                bar.model.appearance = appearance
                GlassSurface.setCornerRadius(appearance.cornerRadius, on: bar.surface)
                bar.panel.hasShadow = appearance.style == .floating
            }
            if bar.model.metrics != metrics { bar.model.metrics = metrics }
            if bar.model.rows != rows { bar.model.rows = rows }
            if bar.model.pins != pins { bar.model.pins = pins }
            if bar.model.trayCount != trayCount { bar.model.trayCount = trayCount }

            let frame = NSRect(x: bar.area.minX + appearance.inset, y: bar.area.minY + appearance.inset,
                               width: width, height: metrics.totalHeight)
            if bar.panel.frame != frame { bar.panel.setFrame(frame, display: true) }
        }
        if settings.taskbarKeepWindowsClear { keepWindowsClear(windows) }
    }

    /// Shows the tray button with this count, or hides it when nil.
    public func setTrayCount(_ count: Int?) {
        guard trayCount != count else { return }
        trayCount = count
        update()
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

    private func activate(_ button: TaskbarButton) {
        hidePreview()
        if button.windows.count > 1 {
            // A grouped button steps through its app's windows.
            registry.focus(TaskbarLogic.nextWindow(in: button).id)
        } else {
            activate(button.primary)
        }
    }

    private func activate(_ item: TaskbarItem) {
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
        let gap = appearance.inset
        for window in windows where window.isOnCurrentSpace && !window.isMinimized && !window.isFullscreen && !window.isAppHidden {
            guard let bar = bars.first(where: { $0.screenFrame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) }),
                  bar.panel.isVisible else { continue }
            let barTop = ScreenGeometry.topLeftRect(fromCocoa: bar.panel.frame).minY - gap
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

    private func hover(_ button: TaskbarButton?, buttonFrame: CGRect, in panel: NSPanel) {
        previewWork?.cancel()
        guard let button, agendaPanel?.isVisible != true else {
            let work = DispatchWorkItem { [weak self] in self?.hidePreview() }
            previewWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
            return
        }
        let item = button.primary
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

    // MARK: Clock popup

    public var isAgendaOpen: Bool { agendaPanel?.isVisible ?? false }

    /// Opens or closes the popup with today's events and tasks, above the clock.
    public func toggleAgenda(anchor: NSRect? = nil) {
        if isAgendaOpen {
            closeAgenda()
            return
        }
        guard started, let bar = bars.first(where: { anchor.map($0.panel.frame.intersects) ?? $0.isMain }) ?? bars.first else { return }
        hidePreview()
        if agendaPanel == nil {
            let panel = OverlayPanel(level: .popUpMenu, allowsKey: true)
            panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
            panel.hasShadow = true
            agendaPanel = panel
        }
        guard let panel = agendaPanel else { return }
        let host = FirstMouseHostingView(rootView: AgendaView(store: .shared, uses24Hour: settings.clock24Hour) { [weak self] in
            self?.closeAgenda()
        })
        agendaHost = host
        panel.contentView = GlassSurface.make(content: host, cornerRadius: 20)
        AgendaStore.shared.refresh()
        positionAgenda(above: bar.panel.frame, anchor: anchor)
        panel.orderFrontRegardless()
        panel.makeKey()
        // Events arrive a moment after the first refresh and change the popup's height.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.isAgendaOpen else { return }
            self.positionAgenda(above: bar.panel.frame, anchor: anchor)
        }
        agendaMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeAgenda()
        }
    }

    private func positionAgenda(above barFrame: NSRect, anchor: NSRect?) {
        guard let panel = agendaPanel, let host = agendaHost else { return }
        let size = host.fittingSize
        let right = anchor?.maxX ?? barFrame.maxX - 8
        let x = min(max(barFrame.minX + 8, right - size.width), barFrame.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: barFrame.maxY + 8, width: size.width, height: size.height), display: true)
    }

    public func closeAgenda() {
        if let agendaMonitor { NSEvent.removeMonitor(agendaMonitor) }
        agendaMonitor = nil
        agendaPanel?.orderOut(nil)
    }

    // MARK: Test support

    public struct BarState {
        public var frame: CGRect
        public var visible: Bool
        public var items: [String]
        public var buttons: [String]
        public var rows: Int
        public var focused: String?
        public var pins: [String]
        public var style: String
        public var trayCount: Int?
    }

    public var state: [BarState] {
        bars.map { bar in
            let windows = bar.model.buttons.flatMap(\.windows)
            return BarState(frame: bar.panel.frame, visible: bar.panel.isVisible,
                            items: windows.map { "\($0.appName): \($0.title)" },
                            buttons: bar.model.buttons.map { "\($0.title) x\($0.windows.count)" },
                            rows: bar.model.rows.count,
                            focused: windows.first(where: \.isFocused).map { "\($0.appName): \($0.title)" },
                            pins: bar.model.pins.map(\.name),
                            style: bar.model.appearance.style.rawValue,
                            trayCount: bar.model.trayCount)
        }
    }

    /// Bundle id to badge text, as last read from the Dock.
    public var badgeSnapshot: [String: String] { badges.badges }

    /// Acts as a click on the button of the window whose name contains `text`.
    public func activateItem(matching text: String) -> Bool {
        for bar in bars {
            for button in bar.model.buttons {
                guard let item = button.windows.first(where: { "\($0.appName): \($0.title)".localizedCaseInsensitiveContains(text) }) else { continue }
                if button.windows.count > 1 { activate(button) } else { activate(item) }
                return true
            }
        }
        return false
    }

    public func clickTray() {
        guard let bar = bars.first else { return }
        openTray?(Self.screenRect(of: bar.model.trayFrame, in: bar.panel))
    }
}
