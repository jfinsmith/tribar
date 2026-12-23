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
    private var order = TaskbarOrder()
    private var savedOrder: [String: Int] = [:]
    private var savedAppOrder: [String] = []
    private var firstSeen: [UInt32: Int] { order.sequence }

    private static let orderKey = "taskbarWindowOrder"
    private static let appOrderKey = "taskbarAppOrder"
    private static let orderBootKey = "taskbarWindowOrderBoot"

    /// When this Mac started, to the nearest few seconds. Window numbers start over at each
    /// start-up, so a saved window order only means something within the same one.
    private static var bootTime: Double {
        (Date().timeIntervalSince1970 - ProcessInfo.processInfo.systemUptime).rounded()
    }

    private func loadOrder() {
        let defaults = UserDefaults.standard
        let appOrder = defaults.stringArray(forKey: Self.appOrderKey) ?? []
        var sequence: [UInt32: Int] = [:]
        if abs(defaults.double(forKey: Self.orderBootKey) - Self.bootTime) < 30,
           let saved = defaults.dictionary(forKey: Self.orderKey) as? [String: Int] {
            sequence = TaskbarOrder.sequence(fromSaved: saved)
        }
        order = TaskbarOrder(sequence: sequence, appOrder: appOrder)
        savedOrder = order.saved
        savedAppOrder = appOrder
    }

    private func saveOrderIfChanged() {
        let defaults = UserDefaults.standard
        let current = order.saved
        if current != savedOrder {
            savedOrder = current
            defaults.set(current, forKey: Self.orderKey)
            defaults.set(Self.bootTime, forKey: Self.orderBootKey)
        }
        if order.appOrder != savedAppOrder {
            savedAppOrder = order.appOrder
            defaults.set(order.appOrder, forKey: Self.appOrderKey)
        }
    }

    private static func orderWindows(_ windows: [WindowInfo]) -> [TaskbarOrder.Window] {
        windows.map { TaskbarOrder.Window(id: $0.id, pid: $0.pid, bundleID: $0.bundleID) }
    }
    private var nudgeAttempts: [UInt32: Int] = [:]
    private var nudgeFrames: [UInt32: CGRect] = [:]
    private var pinNames: [String: String] = [:]
    private var pinNamesFor: [String] = []
    private var previewPanel: OverlayPanel?
    private var previewWork: DispatchWorkItem?
    private let agendaPopup = PopupPanel()
    private let startPopup = PopupPanel()
    private let clipboardPopup = PopupPanel()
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
        loadOrder()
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
        applyExtras()
    }

    private static let startKeys = "start-menu"
    private static let clipboardKeys = "clipboard-history"

    /// Starts and stops the Start menu, widgets and their shortcuts to match the settings.
    private func applyExtras() {
        guard started else { return }
        if settings.startEnabled {
            AppCatalog.shared.start()
            switch settings.startShortcut {
            case .controlEscape:
                GlobalKeys.shared.register(Self.startKeys, hotkey: Hotkey(keyCode: KeyCode.escape, modifiers: .maskControl)) { [weak self] in
                    self?.toggleStartMenu()
                }
            case .controlOptionSpace:
                GlobalKeys.shared.register(Self.startKeys, hotkey: Hotkey(keyCode: KeyCode.space, modifiers: [.maskControl, .maskAlternate])) { [weak self] in
                    self?.toggleStartMenu()
                }
            case .none:
                GlobalKeys.shared.unregister(Self.startKeys)
            }
        } else {
            AppCatalog.shared.stop()
            GlobalKeys.shared.unregister(Self.startKeys)
            startPopup.close()
        }

        if settings.isWidgetOn(.battery) { BatteryMonitor.shared.start() }
        if settings.isWidgetOn(.cpu) { CPUMonitor.shared.start() } else { CPUMonitor.shared.stop() }
        if !settings.isWidgetOn(.keepAwake) { KeepAwake.shared.set(false) }
        if settings.isWidgetOn(.clipboard) {
            ClipboardHistory.shared.start()
            GlobalKeys.shared.register(Self.clipboardKeys, hotkey: Hotkey(keyCode: KeyCode.v, modifiers: [.maskControl, .maskAlternate])) { [weak self] in
                self?.toggleClipboard()
            }
        } else {
            ClipboardHistory.shared.stop()
            GlobalKeys.shared.unregister(Self.clipboardKeys)
            clipboardPopup.close()
        }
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
        closePopups()
        GlobalKeys.shared.unregister(Self.startKeys)
        GlobalKeys.shared.unregister(Self.clipboardKeys)
        ClipboardHistory.shared.stop()
        CPUMonitor.shared.stop()
        KeepAwake.shared.set(false)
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
        appearance.fontSize = CGFloat(settings.taskbarTextSize)
        appearance.showsStart = settings.startEnabled
        appearance.startIcon = settings.startIcon
        appearance.showsShowDesktop = settings.taskbarShowsShowDesktop
        appearance.widgets = Set(settings.taskbarWidgets.compactMap(TaskbarWidget.init(rawValue:)))
        return appearance
    }

    // MARK: Bars

    /// Creates one bar per display. Called again whenever displays or settings change, or the Mac wakes.
    private func rebuild() {
        guard started else { return }
        applyExtras()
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
        model.onStartClick = { [weak self, weak panel] frame in
            guard let panel else { return }
            self?.toggleStartMenu(anchor: Self.screenRect(of: frame, in: panel))
        }
        model.onClipboardClick = { [weak self, weak panel] frame in
            guard let panel else { return }
            self?.toggleClipboard(anchor: Self.screenRect(of: frame, in: panel))
        }
        model.onShowDesktop = { [weak self] in self?.toggleShowDesktop() }
        model.onHidePart = { [weak self] part in self?.hidePart(part) }
        model.onDrag = { [weak self, weak model] id, point in
            guard let model else { return }
            self?.hidePreview()
            self?.drag(id, to: point, in: model)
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
        // Oldest first, so windows that arrive together keep the order they were opened in.
        order.update(windows: Self.orderWindows(windows.sorted { $0.id < $1.id }), now: Date())
        saveOrderIfChanged()
        let liveIDs = Set(windows.map(\.id))
        thumbnails.prune(keeping: liveIDs)

        resolvePinNamesIfNeeded()
        let appearance = self.appearance
        let pins = PinnedApps.resolve(settings.pinnedBundleIDs, names: pinNames, running: registry.runningBundleIDs,
                                      badges: badges.badges)
        for bar in bars {
            var items = TaskbarLogic.items(windows: windows, screenFrame: bar.screenFrame, isMainScreen: bar.isMain,
                                           allSpaces: settings.taskbarAllSpaces, focusedID: registry.focusedWindowID,
                                           firstSeen: firstSeen, badges: badges.badges)
            if let count = testButtonCount, bar.isMain {
                items = Array(items.prefix(count))
                items += (0..<max(0, count - items.count)).map { index in
                    TaskbarItem(id: UInt32(4_000_000 + index), pid: ProcessInfo.processInfo.processIdentifier,
                                bundleID: nil, appName: "Filler", title: "Filler window \(index + 1)",
                                isMinimized: false, isFocused: false, badge: nil)
                }
            }
            let buttons = TaskbarLogic.buttons(from: items, groupByApp: settings.taskbarGroupsByApp)

            // Decide between one row and two from the room the fixed parts leave.
            let single = TaskbarMetrics(height: appearance.height, rows: 1, showsLabels: appearance.showsLabels,
                                        fontSize: appearance.fontSize)
            let width = bar.area.width - appearance.inset * 2
            let font = single.fontSize
            var fixed: CGFloat = 12 + 10
            if appearance.showsStart { fixed += min(single.totalHeight - 10, 26) + 11 }
            if appearance.showsPins, !pins.isEmpty { fixed += CGFloat(pins.count) * (single.pinIconSize + 7) + 10 }
            if appearance.showsClock {
                fixed += appearance.clockShowsDate && single.clockOnOneLine ? font * 12 + 16 : font * 6.5 + 14
            }
            if appearance.showsShowDesktop { fixed += font + 19 }
            if appearance.showsTray, trayCount != nil { fixed += font * 2.6 + 12 }
            for widget in appearance.widgets {
                switch widget {
                case .media: fixed += (font + 9) * 3
                case .cpu: fixed += font * 3.4 + 12
                case .battery: fixed += BatteryMonitor.shared.state == nil ? 0 : font * 4.4 + 12
                case .keepAwake, .clipboard: fixed += font + 11
                }
            }
            let rowCount = TaskbarLogic.rowCount(buttonCount: buttons.count, availableWidth: width - fixed,
                                                 minButtonWidth: single.minButtonWidth, spacing: 4,
                                                 allowSecondRow: settings.taskbarSecondRow)
            // Titles are the user's choice; each button shows as much of its own as fits.
            let showsLabels = appearance.showsLabels
            let metrics = TaskbarMetrics(height: appearance.height, rows: rowCount, showsLabels: showsLabels,
                                         fontSize: appearance.fontSize)
            if bar.model.showsLabels != showsLabels { bar.model.showsLabels = showsLabels }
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
        guard let button, !agendaPopup.isOpen, !startPopup.isOpen, !clipboardPopup.isOpen else {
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

    // MARK: Reordering by drag

    /// Moves the dragged button or pin when the pointer has passed a neighbour's middle.
    private func drag(_ id: String, to point: CGPoint, in model: TaskbarModel) {
        if id.hasPrefix("pin-") {
            let order = model.pins.map { TaskbarView.pinID($0) }
            guard let from = order.firstIndex(of: id),
                  let to = TaskbarLogic.dragTarget(order: order, frames: model.frames, dragged: id, pointer: point) else { return }
            movePin(model.pins[from].bundleID, beside: model.pins[to].bundleID, after: to > from)
        } else {
            let buttons = model.buttons
            let order = buttons.map(\.id)
            guard let from = order.firstIndex(of: id),
                  let to = TaskbarLogic.dragTarget(order: order, frames: model.frames, dragged: id, pointer: point) else { return }
            moveButton(from: from, to: to, in: model)
        }
    }

    private func moveButton(from: Int, to: Int, in model: TaskbarModel) {
        let rearranged = TaskbarLogic.moved(model.buttons, from: from, to: to)
        order.apply(TaskbarLogic.reorderedSequence(buttons: rearranged, firstSeen: firstSeen),
                    windows: Self.orderWindows(registry.windows))
        update()
    }

    /// Pins live in the settings, which may also hold apps that are not installed and so not
    /// shown; the move is made relative to the neighbour rather than by position.
    private func movePin(_ bundleID: String, beside neighbour: String, after: Bool) {
        var pins = settings.pinnedBundleIDs.filter { $0 != bundleID }
        guard let index = pins.firstIndex(of: neighbour) else { return }
        pins.insert(bundleID, at: after ? index + 1 : index)
        settings.pinnedBundleIDs = pins
        update()
    }

    /// Switches off one optional part of the bar, from its right-click menu.
    private func hidePart(_ part: String) {
        switch part {
        case "start": settings.startEnabled = false
        case "tray": settings.taskbarShowsTray = false
        case "showDesktop": settings.taskbarShowsShowDesktop = false
        case "clock": settings.taskbarShowsClock = false
        default:
            if let widget = TaskbarWidget(rawValue: part) { settings.setWidget(widget, on: false) }
        }
    }

    // MARK: Popups

    private var mainBar: Bar? { bars.first(where: \.isMain) ?? bars.first }

    private func bar(for anchor: NSRect?) -> Bar? {
        guard let anchor else { return mainBar }
        return bars.first { $0.panel.frame.insetBy(dx: -2, dy: -2).intersects(anchor) } ?? mainBar
    }

    private func closePopups() {
        agendaPopup.close()
        startPopup.close()
        clipboardPopup.close()
    }

    /// Places a popup just above the bar, lined up with an edge of the thing that opened it.
    private static func origin(size: NSSize, barFrame: NSRect, anchor: NSRect?, alignRight: Bool) -> NSPoint {
        var x: CGFloat
        if alignRight {
            x = (anchor?.maxX ?? barFrame.maxX - 8) - size.width
        } else {
            x = anchor?.minX ?? barFrame.minX + 8
        }
        x = min(max(barFrame.minX + 8, x), barFrame.maxX - size.width - 8)
        return NSPoint(x: x, y: barFrame.maxY + 8)
    }

    public var isAgendaOpen: Bool { agendaPopup.isOpen }
    public var isStartMenuOpen: Bool { startPopup.isOpen }
    public var isClipboardOpen: Bool { clipboardPopup.isOpen }

    /// Opens or closes the popup with today's events and tasks, above the clock.
    public func toggleAgenda(anchor: NSRect? = nil) {
        if agendaPopup.isOpen {
            agendaPopup.close()
            return
        }
        guard started, let bar = bar(for: anchor) else { return }
        hidePreview()
        closePopups()
        AgendaStore.shared.refresh()
        let anchor = anchor ?? Self.screenRect(of: bar.model.clockFrame, in: bar.panel)
        let view = AgendaView(store: .shared, uses24Hour: settings.clock24Hour, worldClocks: settings.worldClocks) { [weak self] in
            self?.agendaPopup.close()
        }
        agendaPopup.show(view) { [weak panel = bar.panel] size in
            Self.origin(size: size, barFrame: panel?.frame ?? .zero, anchor: anchor, alignRight: true)
        }
    }

    public func closeAgenda() {
        agendaPopup.close()
    }

    /// Opens or closes the Start menu above the Start button.
    public func toggleStartMenu(anchor: NSRect? = nil) {
        if startPopup.isOpen {
            startPopup.close()
            return
        }
        guard started, settings.startEnabled, let bar = bar(for: anchor) else { return }
        hidePreview()
        closePopups()
        AppCatalog.shared.refresh()
        let anchor = anchor ?? Self.screenRect(of: bar.model.startFrame, in: bar.panel)
        let view = StartMenuView(catalog: .shared, onLaunch: { [weak self] app in
            self?.startPopup.close()
            AppCatalog.shared.launch(app)
        }, onDismiss: { [weak self] in self?.startPopup.close() })
        startPopup.show(view) { [weak panel = bar.panel] size in
            Self.origin(size: size, barFrame: panel?.frame ?? .zero, anchor: anchor, alignRight: false)
        }
    }

    /// Opens or closes the clipboard history above its tray button.
    public func toggleClipboard(anchor: NSRect? = nil) {
        if clipboardPopup.isOpen {
            clipboardPopup.close()
            return
        }
        guard started, settings.isWidgetOn(.clipboard), let bar = bar(for: anchor) else { return }
        hidePreview()
        closePopups()
        let anchor = anchor ?? Self.screenRect(of: bar.model.clipboardFrame, in: bar.panel)
        let view = ClipboardView(history: .shared, onPick: { [weak self] entry in
            self?.clipboardPopup.close()
            ClipboardHistory.shared.use(entry, paste: true)
        }, onDismiss: { [weak self] in self?.clipboardPopup.close() })
        clipboardPopup.show(view) { [weak panel = bar.panel] size in
            Self.origin(size: size, barFrame: panel?.frame ?? .zero, anchor: anchor, alignRight: true)
        }
    }

    /// Slides every window aside to show the desktop; a second call brings them back.
    public func toggleShowDesktop() {
        hidePreview()
        closePopups()
        PrivateAPI.toggleShowDesktop()
    }

    // MARK: Test support

    /// A fixed number of buttons for the main bar, so a test can crowd it to a known degree
    /// whatever the display's width: stand-ins are added after the real buttons, or real ones
    /// are left off. Always nil outside tests.
    private var testButtonCount: Int?

    /// Shows as many buttons on the main bar as make each about `buttonWidth` points wide;
    /// 0 goes back to the real buttons. Works from the room the row really has, as last laid out.
    public func crowd(toButtonWidth buttonWidth: Double) {
        defer { update() }
        guard buttonWidth > 0, let bar = bars.first(where: \.isMain) ?? bars.first else {
            testButtonCount = nil
            return
        }
        let frames = bar.model.buttons.compactMap { bar.model.frames[$0.id] }
        guard let first = frames.map(\.minX).min(), let last = frames.map(\.maxX).max() else { return }
        let room = Double(last - first + bar.model.slackFrame.width)
        testButtonCount = max(2, Int((room + 4) / (buttonWidth + 4)))
    }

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

    /// Button frames on screen, in top-left global coordinates, for tests that drag with the mouse.
    public var buttonFrames: [[String: Any]] {
        guard let bar = bars.first else { return [] }
        let origin = ScreenGeometry.topLeftRect(fromCocoa: bar.panel.frame).origin
        let metrics = bar.model.metrics
        func entry(_ id: String, _ name: String) -> [String: Any]? {
            guard let frame = bar.model.frames[id] else { return nil }
            let fit = TaskbarLogic.buttonFit(width: frame.width, iconSize: metrics.iconSize, fontSize: metrics.fontSize,
                                             wantsTitle: bar.model.showsLabels, hasCount: false)
            return ["id": id, "name": name, "x": Double(origin.x + frame.midX), "y": Double(origin.y + frame.midY),
                    "w": Double(frame.width), "titled": id.hasPrefix("pin-") ? false : fit.showsTitle,
                    "titleWidth": Double(fit.titleWidth)]
        }
        return bar.model.buttons.compactMap { entry($0.id, $0.title) }
            + bar.model.pins.compactMap { entry(TaskbarView.pinID($0), $0.name) }
    }

    /// The empty width between the window buttons and the right-hand parts of the main bar.
    public var slack: Double { Double((bars.first(where: \.isMain) ?? bars.first)?.model.slackFrame.width ?? 0) }

    /// Widths the buttons may take, for tests: the widest a titled button gets and the narrowest.
    public var buttonWidthLimits: [String: Double] {
        guard let metrics = (bars.first(where: \.isMain) ?? bars.first)?.model.metrics else { return [:] }
        return ["max": Double(metrics.labelledWidth), "min": Double(metrics.compactWidth)]
    }

    public func clickTray() {
        guard let bar = bars.first else { return }
        openTray?(Self.screenRect(of: bar.model.trayFrame, in: bar.panel))
    }
}
