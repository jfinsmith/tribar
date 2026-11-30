import AppKit
import SwiftUI
import Combine

/// The Option-Tab window switcher.
public final class SwitcherController {
    private let registry: WindowRegistry
    private let thumbnails: Thumbnailer
    private let settings: Settings
    private let model = SwitcherModel()
    private static let keysID = "switcher"
    /// Every window offered in this session, before any search narrows it.
    private var sessionWindows: [WindowInfo] = []
    private var searching = false
    private var clickMonitor: Any?
    private var panel: OverlayPanel?
    private var showWork: DispatchWorkItem?
    private var mouseAtShow: NSPoint = .zero
    private var modifierTimer: Timer?
    private var modifierMisses = 0
    private var replacedSystemSwitcher = false

    public private(set) var isActive = false
    public var isPanelVisible: Bool { panel?.isVisible ?? false }
    public var selectedWindow: WindowInfo? {
        model.windows.indices.contains(model.selection) ? model.windows[model.selection] : nil
    }
    public var candidateCount: Int { model.windows.count }

    /// How long Option must be held before the panel is drawn. A quicker tap switches
    /// straight to the previous window with nothing on screen.
    public var showDelay: TimeInterval = 0.12

    public init(registry: WindowRegistry = .shared, thumbnails: Thumbnailer = .shared, settings: Settings = .shared) {
        self.registry = registry
        self.thumbnails = thumbnails
        self.settings = settings
        model.onHover = { [weak self] index in self?.hover(index) }
        model.onClick = { [weak self] index in
            guard let self, self.isActive else { return }
            self.model.selection = index
            self.commit()
        }
    }

    // MARK: Lifecycle

    @discardableResult
    public func start() -> Bool {
        let started = GlobalKeys.shared.register(Self.keysID, priority: 10) { [weak self] event in
            self?.handleKey(event) ?? false
        }
        applyShortcut()
        return started
    }

    public func stop() {
        cancel()
        GlobalKeys.shared.unregister(Self.keysID)
        restoreSystemSwitcher()
    }

    public var isListening: Bool { GlobalKeys.shared.isRegistered(Self.keysID) && GlobalKeys.shared.isRunning }

    private static let replacedKey = "systemSwitcherReplaced"

    /// Call after the shortcut setting changes.
    public func applyShortcut() {
        if settings.switcherShortcut == .commandTab, isListening {
            PrivateAPI.setSymbolicHotKey(1, enabled: false)
            PrivateAPI.setSymbolicHotKey(2, enabled: false)
            replacedSystemSwitcher = true
            UserDefaults.standard.set(true, forKey: Self.replacedKey)
        } else {
            restoreSystemSwitcher()
        }
    }

    /// Turns the system's Command-Tab back on. Also covers a previous run that ended without
    /// the chance to do so.
    private func restoreSystemSwitcher() {
        guard replacedSystemSwitcher || UserDefaults.standard.bool(forKey: Self.replacedKey) else { return }
        PrivateAPI.setSymbolicHotKey(1, enabled: true)
        PrivateAPI.setSymbolicHotKey(2, enabled: true)
        replacedSystemSwitcher = false
        UserDefaults.standard.set(false, forKey: Self.replacedKey)
    }

    // MARK: Keyboard

    private var modifier: CGEventFlags {
        settings.switcherShortcut == .commandTab ? .maskCommand : .maskAlternate
    }

    private func handleKey(_ event: KeyEvent) -> Bool {
        let keyCode = event.keyCode
        let flags = event.flags
        let held = flags.contains(modifier)
        switch event.type {
        case .flagsChanged:
            // While searching, the switcher stays open with nothing held down.
            if isActive, !held, !searching { commit() }
            return false
        case .keyDown:
            if keyCode == KeyCode.tab || keyCode == KeyCode.grave, held, flags.intersection(otherModifiers).isEmpty {
                let reverse = flags.contains(.maskShift)
                // The key above Tab switches between the windows of the app in front.
                if isActive { step(reverse ? -1 : 1) } else { begin(reverse: reverse, currentAppOnly: keyCode == KeyCode.grave) }
                return true
            }
            guard isActive else { return false }
            switch keyCode {
            case KeyCode.left: move(dx: -1, dy: 0)
            case KeyCode.right: move(dx: 1, dy: 0)
            case KeyCode.up: move(dx: 0, dy: -1)
            case KeyCode.down: move(dx: 0, dy: 1)
            case KeyCode.tab: step(flags.contains(.maskShift) ? -1 : 1)
            case KeyCode.returnKey: commit()
            case KeyCode.escape:
                if searching, !(model.query ?? "").isEmpty { setQuery("") } else { cancel() }
            default:
                if searching {
                    typeInSearch(event)
                } else {
                    switch keyCode {
                    case KeyCode.space: commit()
                    case KeyCode.w: closeSelected()
                    case KeyCode.m: minimizeSelected()
                    case KeyCode.q: quitSelected()
                    case KeyCode.s, KeyCode.slash: beginSearch()
                    default: break
                    }
                }
            }
            return true
        case .keyUp:
            return isActive
        default:
            return false
        }
    }

    // MARK: Search

    /// Turns the open switcher into a search: type to narrow the windows, Return to switch.
    public func beginSearch() {
        guard isActive, !searching else { return }
        searching = true
        modifierTimer?.invalidate()
        modifierTimer = nil
        model.query = ""
        showWork?.cancel()
        present(on: panel?.screen ?? targetScreen())
        // With no key held, a click anywhere else is the way out.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.cancel()
        }
    }

    private func typeInSearch(_ event: KeyEvent) {
        var query = model.query ?? ""
        if event.keyCode == KeyCode.delete {
            guard !query.isEmpty else { return }
            query.removeLast()
        } else {
            let typed = event.characters.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "." || $0 == "-" || $0 == "_" }
            guard !typed.isEmpty, query.count < 40 else { return }
            query += typed
        }
        setQuery(query)
    }

    public func setQuery(_ query: String) {
        guard isActive, searching else { return }
        model.query = query
        let matches = SwitcherLogic.search(sessionWindows, query: query)
        model.windows = matches
        model.selection = 0
        relayout()
    }

    private func relayout() {
        guard let screen = panel?.screen ?? NSScreen.main else { return }
        model.layout = SwitcherLayout.compute(count: max(model.windows.count, 1), screen: screen.visibleFrame.size,
                                              maxThumbnailWidth: settings.switcherSize.maxThumbnailWidth)
        if isPanelVisible { position(on: screen) }
    }

    private var otherModifiers: CGEventFlags {
        settings.switcherShortcut == .commandTab ? [.maskAlternate, .maskControl] : [.maskCommand, .maskControl]
    }

    // MARK: Session

    /// Starts a switching session. With `watchModifier`, the session also ends when the
    /// shortcut's modifier is found to be up, in case its release event never arrived.
    public func begin(reverse: Bool = false, watchModifier: Bool = true, currentAppOnly: Bool = false) {
        guard !isActive else { return }
        let frontPID = registry.focusedWindowID.flatMap { registry.window($0)?.pid } ?? registry.windows.first?.pid
        let windows = SwitcherLogic.candidates(from: registry.windows, includeOtherSpaces: settings.switcherAllSpaces,
                                               onlyPID: currentAppOnly ? frontPID : nil)
        guard !windows.isEmpty else { return }
        isActive = true
        sessionWindows = windows
        let screen = targetScreen()
        model.windows = windows
        model.selection = SwitcherLogic.initialSelection(count: windows.count, reverse: reverse)
        model.layout = SwitcherLayout.compute(count: windows.count, screen: screen.visibleFrame.size,
                                              maxThumbnailWidth: settings.switcherSize.maxThumbnailWidth)
        thumbnails.prune(keeping: Set(registry.windows.map(\.id)))
        thumbnails.refresh(windows.map(\.id))

        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.present(on: screen) }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + showDelay, execute: work)
        if watchModifier { startModifierWatch() }
    }

    /// macOS can drop the key-release event (a busy system switches an event tap off for a
    /// moment; password fields hide keys entirely). Without this check the switcher would
    /// stay open with nothing held down.
    private func startModifierWatch() {
        modifierTimer?.invalidate()
        modifierMisses = 0
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, self.isActive else { return }
            if CGEventSource.flagsState(.combinedSessionState).contains(self.modifier) {
                self.modifierMisses = 0
            } else {
                self.modifierMisses += 1
                if self.modifierMisses >= 3 { self.commit() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
    }

    public func step(_ delta: Int) {
        guard isActive else { return }
        model.selection = SwitcherLogic.step(model.selection, by: delta, count: model.windows.count)
    }

    public func move(dx: Int, dy: Int) {
        guard isActive else { return }
        model.selection = SwitcherLogic.move(model.selection, dx: dx, dy: dy,
                                             count: model.windows.count, columns: model.layout.columns)
    }

    public func commit() {
        guard isActive else { return }
        let target = selectedWindow
        dismiss()
        if let target { registry.focus(target.id) }
    }

    public func cancel() {
        guard isActive else { return }
        dismiss()
    }

    private func dismiss() {
        modifierTimer?.invalidate()
        modifierTimer = nil
        showWork?.cancel()
        showWork = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        isActive = false
        searching = false
        model.query = nil
        model.shown = false
        panel?.orderOut(nil)
    }

    private func closeSelected() {
        guard let window = selectedWindow else { return }
        registry.close(window.id)
        remove(window)
    }

    private func quitSelected() {
        guard let window = selectedWindow else { return }
        registry.quitApp(pid: window.pid)
        let remaining = model.windows.filter { $0.pid != window.pid }
        replaceWindows(remaining)
    }

    private func minimizeSelected() {
        guard let window = selectedWindow else { return }
        registry.setMinimized(window.id, !window.isMinimized)
        if let index = model.windows.firstIndex(where: { $0.id == window.id }) {
            model.windows[index].isMinimized.toggle()
        }
    }

    private func remove(_ window: WindowInfo) {
        replaceWindows(model.windows.filter { $0.id != window.id })
    }

    private func replaceWindows(_ windows: [WindowInfo]) {
        // Windows that just left the visible list also leave the session's full list.
        let kept = Set(windows.map(\.id))
        let removed = Set(model.windows.map(\.id)).subtracting(kept)
        sessionWindows.removeAll { removed.contains($0.id) }
        guard !windows.isEmpty else {
            cancel()
            return
        }
        model.windows = windows
        model.selection = SwitcherLogic.selectionAfterRemoval(model.selection, newCount: windows.count)
        if let screen = panel?.screen ?? NSScreen.main {
            model.layout = SwitcherLayout.compute(count: windows.count, screen: screen.visibleFrame.size,
                                                  maxThumbnailWidth: settings.switcherSize.maxThumbnailWidth)
            if isPanelVisible { position(on: screen) }
        }
    }

    private func hover(_ index: Int) {
        // Ignore the pointer until it actually moves, so a resting mouse does not steal the selection.
        guard isActive, isPanelVisible else { return }
        let now = NSEvent.mouseLocation
        guard abs(now.x - mouseAtShow.x) > 2 || abs(now.y - mouseAtShow.y) > 2 else { return }
        model.selection = index
    }

    // MARK: Panel

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func makePanel() -> OverlayPanel {
        let panel = OverlayPanel(level: .popUpMenu, allowsKey: true)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hasShadow = true
        let host = FirstMouseHostingView(rootView: SwitcherView(model: model, thumbnails: thumbnails))
        panel.contentView = GlassSurface.make(content: host, cornerRadius: 28)
        return panel
    }

    private func position(on screen: NSScreen) {
        guard let panel else { return }
        var size = model.layout.panel
        size.height += model.searchHeight
        size.width = max(size.width, model.query == nil ? 0 : 360)
        let area = screen.visibleFrame
        let origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func present(on screen: NSScreen) {
        guard isActive else { return }
        if panel == nil { panel = makePanel() }
        position(on: screen)
        mouseAtShow = NSEvent.mouseLocation
        panel?.alphaValue = 0
        panel?.orderFrontRegardless()
        panel?.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel?.animator().alphaValue = 1
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isActive else { return }
            self.model.shown = true
        }
    }

    /// The panel's frame in AppKit screen coordinates, for tests.
    public var panelFrame: NSRect? { isPanelVisible ? panel?.frame : nil }
}
