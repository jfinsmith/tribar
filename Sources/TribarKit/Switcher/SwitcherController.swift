import AppKit
import SwiftUI
import Combine

/// The Option-Tab window switcher.
public final class SwitcherController {
    private let registry: WindowRegistry
    private let thumbnails: Thumbnailer
    private let settings: Settings
    private let model = SwitcherModel()
    private let tap = KeyTap()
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
        tap.handler = { [weak self] type, keyCode, flags, _ in
            self?.handleKey(type: type, keyCode: keyCode, flags: flags) ?? false
        }
    }

    // MARK: Lifecycle

    @discardableResult
    public func start() -> Bool {
        let started = tap.start()
        applyShortcut()
        return started
    }

    public func stop() {
        cancel()
        tap.stop()
        restoreSystemSwitcher()
    }

    public var isListening: Bool { tap.isRunning }

    private static let replacedKey = "systemSwitcherReplaced"

    /// Call after the shortcut setting changes.
    public func applyShortcut() {
        if settings.switcherShortcut == .commandTab, tap.isRunning {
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

    private func handleKey(type: CGEventType, keyCode: Int64, flags: CGEventFlags) -> Bool {
        let held = flags.contains(modifier)
        switch type {
        case .flagsChanged:
            if isActive, !held { commit() }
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
            case KeyCode.escape: cancel()
            case KeyCode.returnKey, KeyCode.space: commit()
            case KeyCode.w: closeSelected()
            case KeyCode.m: minimizeSelected()
            case KeyCode.q: quitSelected()
            default: break
            }
            return true
        case .keyUp:
            return isActive
        default:
            return false
        }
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
        isActive = false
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
        let size = model.layout.panel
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
