import AppKit
import SwiftUI

/// The menu bar module: a button that shows how many icons are hidden and drops down a list
/// of them. Clicking a name opens that icon's own menu.
///
/// Two ways of hiding sit behind the same button, chosen by macOS version (`MenuBarMode`).
public final class MenuBarController: NSObject {
    private let settings: Settings
    private let model = MenuBarModel()
    private let queue = DispatchQueue(label: "tribar.menubar", qos: .userInitiated)
    private let ownPID = getpid()
    public let mode: MenuBarMode

    private var countItem: NSStatusItem?
    private var dividerItem: NSStatusItem?
    private var panel: OverlayPanel?
    private var dropdownHost: NSView?
    private var scanTimer: Timer?
    private var dismissMonitor: Any?
    private var rehideMonitor: Any?
    private var rehideTimer: Timer?
    private var rehideAction: (() -> Void)?
    private var notificationTokens: [NSObjectProtocol] = []
    private var elements: [String: AXUIElement] = [:]
    private var tracked: [AllowList.Entry] = []
    private var scanning = false
    private var started = false
    private var lastReportedCount: Int?

    public private(set) var entries: [MenuBarEntry] = []
    public private(set) var hidden: [MenuBarEntry] = []
    /// Divider mode: whether the icons left of the divider are pushed off screen.
    public private(set) var collapsed = false
    public var openSettings: (() -> Void)?
    /// Called when the number of hidden icons changes.
    public var onCountChange: ((Int) -> Void)?
    /// Where the open dropdown hangs from, and whether it opens upwards (from the taskbar tray).
    private var dropdownAnchor: NSRect?
    private var dropdownOpensUpward = false

    private static let hiddenAppsKey = "menuBarHiddenApps"
    /// System switches mode: the apps the user chose to hide.
    private var hiddenApps: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.hiddenAppsKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.hiddenAppsKey) }
    }

    public init(settings: Settings = .shared, mode: MenuBarMode = .current) {
        self.settings = settings
        self.mode = mode
        super.init()
        model.mode = mode
        model.onActivate = { [weak self] entry in self?.activate(entry) }
        model.onHide = { [weak self] entry in self?.hide(entry) }
        model.onShow = { [weak self] entry in self?.show(entry) }
        model.onToggleShowAll = { [weak self] in self?.toggleShowAll() }
        model.onRequestAccess = { [weak self] in self?.requestAccess() }
        model.onSettings = { [weak self] in
            self?.closeDropdown()
            self?.openSettings?()
        }
        model.onQuit = { NSApp.terminate(nil) }
        model.onDismiss = { [weak self] in self?.closeDropdown() }
    }

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true

        // Created first so it ends up on the right of the divider.
        let count = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        count.autosaveName = "TribarCount"
        count.behavior = []
        count.isVisible = true
        count.button?.target = self
        count.button?.action = #selector(countClicked(_:))
        count.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        count.button?.setAccessibilityLabel("Tribar hidden icons")
        countItem = count

        switch mode {
        case .divider:
            let divider = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
            divider.autosaveName = "TribarDivider"
            divider.isVisible = true
            divider.button?.image = Self.dividerImage()
            divider.button?.setAccessibilityLabel("Tribar divider")
            dividerItem = divider
            setCollapsed(true)
        case .systemSwitches:
            MenuBarSwitches.restoreAccess()
            model.needsAccess = !MenuBarSwitches.hasAccess
            applyHiddenApps(allowed: false)
        }
        updateCountButton()

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            notificationTokens.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scanSoon()
            })
        }
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.collapsed else { return }
                self.setCollapsed(true)
            })
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.scan() }
        RunLoop.main.add(timer, forMode: .common)
        scanTimer = timer
        scanSoon()
    }

    /// Stops the module and gives every hidden icon back.
    public func stop() {
        guard started else { return }
        started = false
        lastReportedCount = nil
        closeDropdown()
        disarmRehide()
        scanTimer?.invalidate()
        scanTimer = nil
        notificationTokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        notificationTokens.removeAll()
        savePositions()
        if mode == .systemSwitches { applyHiddenApps(allowed: true) }
        if let dividerItem {
            dividerItem.length = Self.expandedDividerLength
            Self.remove(dividerItem)
        }
        if let countItem { Self.remove(countItem) }
        dividerItem = nil
        countItem = nil
    }

    /// Call when the app is about to quit. Gives hidden icons back where that needs doing,
    /// but leaves Tribar's own items alone so macOS remembers where they sit.
    public func prepareForTermination() {
        guard started else { return }
        closeDropdown()
        disarmRehide()
        savePositions()
        if mode == .systemSwitches { applyHiddenApps(allowed: true) }
    }

    private static func positionKey(_ item: NSStatusItem) -> String {
        "NSStatusItem Preferred Position \(item.autosaveName ?? "")"
    }

    /// Removing a status item makes macOS forget its position in the menu bar, and with it
    /// which icons sit left of the divider. The position is put back so it survives.
    private static func remove(_ item: NSStatusItem) {
        let key = positionKey(item)
        let saved = UserDefaults.standard.object(forKey: key)
        NSStatusBar.system.removeStatusItem(item)
        if let saved { UserDefaults.standard.set(saved, forKey: key) }
    }

    /// Records where Tribar's own items sit, as a distance from the right end of the menu bar.
    /// macOS only remembers a status item's place after the user drags it, so without this
    /// the divider would land somewhere else on every launch and the hidden set would change.
    private func savePositions() {
        for item in [countItem, dividerItem].compactMap({ $0 }) {
            guard let frame = item.button?.window?.frame,
                  let screen = NSScreen.screens.first(where: { $0.frame.minX < frame.maxX && frame.maxX <= $0.frame.maxX + 1
                      && $0.frame.minY <= frame.midY && frame.midY <= $0.frame.maxY }) else { continue }
            let distance = Double(screen.frame.maxX - frame.maxX)
            guard distance >= 0 else { continue }
            let key = Self.positionKey(item)
            if UserDefaults.standard.double(forKey: key) != distance || UserDefaults.standard.object(forKey: key) == nil {
                UserDefaults.standard.set(distance, forKey: key)
            }
        }
    }

    // MARK: Divider mode

    private static let expandedDividerLength: CGFloat = 12

    private func setCollapsed(_ value: Bool) {
        guard let dividerItem else { return }
        collapsed = value
        if value {
            let widest = NSScreen.screens.map(\.frame.width).max() ?? 1440
            dividerItem.length = MenuBarLogic.collapsedLength(widestScreen: widest)
        } else {
            dividerItem.length = Self.expandedDividerLength
        }
        model.showingAll = !value
    }

    private func toggleShowAll() {
        guard mode == .divider else { return }
        disarmRehide()
        setCollapsed(!collapsed)
        scanSoon(after: 0.4)
    }

    // MARK: System switches mode

    private func applyHiddenApps(allowed: Bool) {
        guard MenuBarSwitches.hasAccess else { return }
        for key in hiddenApps {
            MenuBarSwitches.set(allowed, for: [key])
        }
    }

    private func requestAccess() {
        closeDropdown()
        MenuBarSwitches.requestAccess { [weak self] granted in
            guard let self else { return }
            self.model.needsAccess = !granted
            if granted { self.applyHiddenApps(allowed: false) }
            self.scan()
        }
    }

    /// Hides every icon of the entry's app, and remembers the choice.
    public func hide(_ entry: MenuBarEntry) {
        guard mode == .systemSwitches, let key = entry.appKey else { return }
        switch MenuBarSwitches.set(false, for: entry.identities) {
        case .done:
            hiddenApps.insert(key)
            model.notice = nil
        case .untracked:
            model.notice = "macOS has not listed \(entry.appName) yet. Open System Settings › Menu Bar once, then try again."
        case .noAccess:
            model.needsAccess = true
        }
        classify()
        scanSoon(after: 1.2)
    }

    /// Puts the entry's app back in the menu bar for good.
    public func show(_ entry: MenuBarEntry) {
        guard mode == .systemSwitches, let key = entry.appKey else { return }
        disarmRehide()
        MenuBarSwitches.set(true, for: entry.identities)
        hiddenApps.remove(key)
        classify()
        scanSoon(after: 1.2)
    }

    // MARK: Scanning

    private func scanSoon(after delay: TimeInterval = 0.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.scan() }
    }

    /// Re-reads the menu bar and updates the count. Safe to call often; overlapping calls are dropped.
    public func scan(completion: (() -> Void)? = nil) {
        guard started, !scanning else {
            completion?()
            return
        }
        scanning = true
        let ownPID = self.ownPID
        let readSwitches = mode == .systemSwitches
        queue.async {
            // App lookups talk to a system service, so they stay off the main thread.
            let apps = NSWorkspace.shared.runningApplications.map {
                MenuBarApp(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier,
                           executablePath: $0.executableURL?.path)
            }
            let result = MenuBarScanner.scan(apps: apps, ownPID: ownPID)
            let tracked = readSwitches ? MenuBarSwitches.entries() : []
            DispatchQueue.main.async {
                self.scanning = false
                self.entries = result.entries
                self.elements = result.elements
                self.tracked = tracked
                self.classify()
                completion?()
            }
        }
    }

    private func classify() {
        var hideable: [MenuBarEntry] = []
        switch mode {
        case .divider:
            if let dividerFrame = dividerItem?.button?.window?.frame {
                hidden = MenuBarLogic.hidden(entries, dividerMinX: dividerFrame.minX)
            } else {
                hidden = []
            }
        case .systemSwitches:
            model.needsAccess = !MenuBarSwitches.hasAccess
            let hiddenApps = self.hiddenApps
            let tracked = self.tracked
            hidden = MenuBarLogic.hidden(entries, hiddenApps: hiddenApps)
            hideable = MenuBarLogic.hideable(entries, hiddenApps: hiddenApps) { entry in
                !AllowList.switching(entry.identities, in: tracked).isEmpty
            }
        }
        if model.hidden != hidden { model.hidden = hidden }
        if model.hideable != hideable { model.hideable = hideable }
        savePositions()
        updateCountButton()
        if panel?.isVisible == true { sizeDropdown() }
    }

    // MARK: Count button

    private func updateCountButton() {
        guard let button = countItem?.button else { return }
        if lastReportedCount != hidden.count {
            lastReportedCount = hidden.count
            onCountChange?(hidden.count)
        }
        button.image = Self.countImage(hidden.count)
        button.toolTip = hidden.isEmpty ? "Tribar: no hidden icons" : "Tribar: \(hidden.count) hidden icons"
    }

    /// A filled rounded badge with the number cut out of it, drawn as a template so it follows
    /// the menu bar's light or dark appearance.
    static func countImage(_ count: Int) -> NSImage {
        let text = "\(count)" as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textSize = text.size(withAttributes: attributes)
        let size = NSSize(width: max(20, ceil(textSize.width) + 11), height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let origin = NSPoint(x: (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2)
            text.draw(at: origin, withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func dividerImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 6, height: 16), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.75, y: 2, width: 1.5, height: rect.height - 4),
                         xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func countClicked(_ sender: Any?) {
        toggleDropdown()
    }

    // MARK: Dropdown

    public var isDropdownOpen: Bool { panel?.isVisible ?? false }

    public func toggleDropdown() {
        if isDropdownOpen { closeDropdown() } else { openDropdown() }
    }

    /// Opens the list of hidden icons under the count button.
    public func openDropdown() {
        guard let frame = countItem?.button?.window?.frame else { return }
        openDropdown(anchor: frame, upward: false)
    }

    /// Opens or closes the list above a frame on screen, such as the taskbar's tray button.
    public func toggleDropdown(above anchor: NSRect) {
        if isDropdownOpen { closeDropdown() } else { openDropdown(anchor: anchor, upward: true) }
    }

    private func openDropdown(anchor: NSRect, upward: Bool) {
        guard started else { return }
        if panel == nil {
            let panel = OverlayPanel(level: .popUpMenu, allowsKey: true)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.hasShadow = true
            let host = FirstMouseHostingView(rootView: MenuBarDropdownView(model: model))
            panel.contentView = GlassSurface.make(content: host, cornerRadius: 18)
            dropdownHost = host
            self.panel = panel
        }
        model.query = ""
        model.notice = nil
        dropdownAnchor = anchor
        dropdownOpensUpward = upward
        sizeDropdown()
        panel?.orderFrontRegardless()
        panel?.makeKey()
        scan()
        dismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closeDropdown()
        }
    }

    public func closeDropdown() {
        if let dismissMonitor { NSEvent.removeMonitor(dismissMonitor) }
        dismissMonitor = nil
        panel?.orderOut(nil)
    }

    private func sizeDropdown() {
        guard let panel, let host = dropdownHost else { return }
        let anchor = dropdownAnchor ?? countItem?.button?.window?.frame ?? panel.frame
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        var x = anchor.maxX - size.width
        if let screen {
            x = min(max(screen.frame.minX + 8, x), screen.frame.maxX - size.width - 8)
        }
        let y = dropdownOpensUpward ? anchor.maxY + 10 : anchor.minY - size.height - 6
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    // MARK: Opening a hidden icon

    /// Brings the hidden icon back, presses it so its own menu opens in place, then hides it
    /// again once the user clicks elsewhere.
    public func activate(_ entry: MenuBarEntry) {
        closeDropdown()
        guard let element = elements[entry.id] else { return }
        disarmRehide()

        let rehide: (() -> Void)?
        switch mode {
        case .divider:
            let wasCollapsed = collapsed
            if collapsed { setCollapsed(false) }
            rehide = wasCollapsed ? { [weak self] in self?.setCollapsed(true) } : nil
        case .systemSwitches:
            let identities = entry.identities
            MenuBarSwitches.set(true, for: identities)
            rehide = { [weak self] in
                guard let self, let key = entry.appKey, self.hiddenApps.contains(key) else { return }
                MenuBarSwitches.set(false, for: identities)
            }
        }

        let waitsForSystem = mode == .systemSwitches
        queue.async {
            if waitsForSystem {
                // The system redraws the menu bar within about a second of the switch.
                usleep(1_000_000)
            }
            let deadline = Date().addingTimeInterval(1.2)
            var frame = element.frame
            while Date() < deadline, !Self.isOnScreen(frame) {
                usleep(40_000)
                frame = element.frame
            }
            usleep(120_000)
            Self.press(element, pid: entry.pid)
            DispatchQueue.main.async {
                if let rehide { self.armRehide(for: entry.pid, action: rehide) }
                self.scanSoon(after: 0.3)
            }
        }
    }

    private static func isOnScreen(_ frame: CGRect?) -> Bool {
        guard let frame, frame.width > 1 else { return false }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.contains { ScreenGeometry.topLeftRect(fromCocoa: $0.frame).contains(center) }
    }

    /// Presses a menu bar icon through Accessibility. If nothing opens, falls back to a real
    /// click, which some icons (SwiftUI ones, for example) insist on.
    private static func press(_ element: AXUIElement, pid: Int32) {
        let before = overlayWindows(of: pid)
        AXUIElementSetMessagingTimeout(element, 1.0)
        _ = element.performRaw(kAXPressAction)
        let deadline = Date().addingTimeInterval(0.7)
        while Date() < deadline {
            if !overlayWindows(of: pid).subtracting(before).isEmpty { return }
            usleep(50_000)
        }
        guard let frame = element.frame, isOnScreen(frame) else { return }
        click(at: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// The ids of the on-screen windows an app has, used to notice a menu or popover opening.
    private static func overlayWindows(of pid: Int32) -> Set<UInt32> {
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        return Set(windows.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == pid else { return nil }
            return window[kCGWindowNumber as String] as? UInt32
        })
    }

    private static func click(at point: CGPoint) {
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        if let original { CGWarpMouseCursorPosition(original) }
    }

    /// Hides the icons again once the user clicks away from the menu bar and from whatever the
    /// icon opened, or after half a minute.
    private func armRehide(for pid: Int32, action: @escaping () -> Void) {
        disarmRehide()
        rehideAction = action
        rehideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            let mouse = NSEvent.mouseLocation
            if Self.isInMenuBar(mouse) || Self.isInsideOverlayWindow(of: pid, at: mouse) { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.finishRehide() }
        }
        let timer = Timer(timeInterval: 30, repeats: false) { [weak self] _ in self?.finishRehide() }
        RunLoop.main.add(timer, forMode: .common)
        rehideTimer = timer
    }

    private func disarmRehide() {
        if let rehideMonitor { NSEvent.removeMonitor(rehideMonitor) }
        rehideMonitor = nil
        rehideTimer?.invalidate()
        rehideTimer = nil
        rehideAction = nil
    }

    private func finishRehide() {
        guard let action = rehideAction else { return }
        disarmRehide()
        action()
        scanSoon(after: 0.4)
    }

    private static func isInMenuBar(_ point: NSPoint) -> Bool {
        NSScreen.screens.contains { screen in
            point.x >= screen.frame.minX && point.x <= screen.frame.maxX
                && point.y >= screen.frame.maxY - 40 && point.y <= screen.frame.maxY
        }
    }

    /// True when the point is inside a menu or popover that the icon's app has on screen.
    private static func isInsideOverlayWindow(of pid: Int32, at point: NSPoint) -> Bool {
        let target = CGPoint(x: point.x, y: ScreenGeometry.mainHeight - point.y)
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == pid,
                  ((window[kCGWindowLayer as String] as? Int) ?? 0) > 0,
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary)
                    .flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) }) else { return false }
            return bounds.contains(target)
        }
    }

    // MARK: Test support

    public var state: [String: Any] {
        [
            "mode": mode.rawValue,
            "collapsed": collapsed,
            "needsAccess": model.needsAccess,
            "count": hidden.count,
            "hidden": hidden.map(\.label),
            "hideable": model.hideable.map(\.label),
            "all": entries.map { "\($0.label) @\(Int($0.frame.minX))" },
            "tracked": tracked.map { "\($0.key)=\($0.isAllowed)" },
            "notice": model.notice ?? "",
            "dropdownOpen": isDropdownOpen,
            "countFrame": countItem?.button?.window.map { NSStringFromRect($0.frame) } ?? "",
            "dividerFrame": dividerItem?.button?.window.map { NSStringFromRect($0.frame) } ?? "",
        ]
    }

    public func activateEntry(matching text: String) -> Bool {
        guard let entry = hidden.first(where: { $0.label.localizedCaseInsensitiveContains(text) }) else { return false }
        activate(entry)
        return true
    }

    public func hideEntry(matching text: String) -> Bool {
        guard let entry = entries.first(where: { $0.label.localizedCaseInsensitiveContains(text) }) else { return false }
        hide(entry)
        return true
    }

    public func showEntry(matching text: String) -> Bool {
        guard let entry = hidden.first(where: { $0.label.localizedCaseInsensitiveContains(text) }) else { return false }
        show(entry)
        return true
    }

    public func setShowAll(_ showAll: Bool) {
        guard mode == .divider, collapsed == showAll else { return }
        toggleShowAll()
    }

    /// Fires the pending re-hide now, as a click elsewhere would.
    public func finishRehideNow() {
        finishRehide()
    }
}
