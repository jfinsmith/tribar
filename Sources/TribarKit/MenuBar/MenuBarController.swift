import AppKit
import SwiftUI

/// The menu bar module: a button that shows how many icons are hidden and drops down a list
/// of them. On macOS 26 and earlier, icons left of a divider are hidden by widening it.
public final class MenuBarController: NSObject {
    private let settings: Settings
    private let model = MenuBarModel()
    private let queue = DispatchQueue(label: "tribar.menubar", qos: .userInitiated)
    private let ownPID = getpid()

    private var countItem: NSStatusItem?
    private var dividerItem: NSStatusItem?
    private var panel: OverlayPanel?
    private var scanTimer: Timer?
    private var dismissMonitor: Any?
    private var collapseMonitor: Any?
    private var collapseTimer: Timer?
    private var notificationTokens: [NSObjectProtocol] = []
    private var elements: [String: AXUIElement] = [:]
    private var scanning = false
    private var started = false

    public private(set) var entries: [MenuBarEntry] = []
    public private(set) var hidden: [MenuBarEntry] = []
    public private(set) var collapsed = false
    public var openSettings: (() -> Void)?

    /// The divider trick stopped working in macOS 27, where one system process lays out the bar.
    public static var legacyHidingSupported: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27
    }

    public init(settings: Settings = .shared) {
        self.settings = settings
        super.init()
        model.onActivate = { [weak self] entry in self?.activate(entry) }
        model.onToggleShowAll = { [weak self] in self?.toggleShowAll() }
        model.onSettings = { [weak self] in
            self?.closeDropdown()
            self?.openSettings?()
        }
        model.onQuit = { NSApp.terminate(nil) }
        model.onDismiss = { [weak self] in self?.closeDropdown() }
        model.supported = Self.legacyHidingSupported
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

        if Self.legacyHidingSupported {
            let divider = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
            divider.autosaveName = "TribarDivider"
            divider.isVisible = true
            divider.button?.image = Self.dividerImage()
            divider.button?.setAccessibilityLabel("Tribar divider")
            dividerItem = divider
            setCollapsed(true)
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

    public func stop() {
        guard started else { return }
        started = false
        closeDropdown()
        disarmAutoCollapse()
        scanTimer?.invalidate()
        scanTimer = nil
        notificationTokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        notificationTokens.removeAll()
        // Give the icons back before the items go away.
        if let dividerItem {
            dividerItem.length = Self.expandedDividerLength
            NSStatusBar.system.removeStatusItem(dividerItem)
        }
        if let countItem { NSStatusBar.system.removeStatusItem(countItem) }
        dividerItem = nil
        countItem = nil
    }

    // MARK: Hiding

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
        disarmAutoCollapse()
        setCollapsed(!collapsed)
        scanSoon(after: 0.4)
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
        let apps = NSWorkspace.shared.runningApplications.map {
            (pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier)
        }
        let ownPID = self.ownPID
        queue.async {
            let result = MenuBarScanner.scan(apps: apps, ownPID: ownPID)
            DispatchQueue.main.async {
                self.scanning = false
                self.entries = result.entries
                self.elements = result.elements
                self.classify()
                completion?()
            }
        }
    }

    private func classify() {
        if let dividerFrame = dividerItem?.button?.window?.frame {
            hidden = MenuBarLogic.hidden(entries, dividerMinX: dividerFrame.minX)
        } else {
            hidden = []
        }
        if model.hidden != hidden { model.hidden = hidden }
        updateCountButton()
        if panel?.isVisible == true { sizeDropdown() }
    }

    // MARK: Count button

    private func updateCountButton() {
        guard let button = countItem?.button else { return }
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

    public func openDropdown() {
        guard started, let button = countItem?.button, let buttonWindow = button.window else { return }
        if panel == nil {
            let panel = OverlayPanel(level: .popUpMenu, allowsKey: true)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.hasShadow = true
            panel.contentView = FirstMouseHostingView(rootView: MenuBarDropdownView(model: model))
            self.panel = panel
        }
        model.query = ""
        sizeDropdown(anchor: buttonWindow.frame)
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

    private func sizeDropdown(anchor: NSRect? = nil) {
        guard let panel, let host = panel.contentView else { return }
        let anchor = anchor ?? countItem?.button?.window?.frame ?? panel.frame
        let size = host.fittingSize
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        var x = anchor.maxX - size.width
        if let screen {
            x = min(max(screen.frame.minX + 8, x), screen.frame.maxX - size.width - 8)
        }
        panel.setFrame(NSRect(x: x, y: anchor.minY - size.height - 6, width: size.width, height: size.height), display: true)
    }

    // MARK: Opening a hidden icon

    /// Brings the hidden icons back, presses the chosen one so its own menu opens in place,
    /// then hides the icons again once the user clicks elsewhere.
    public func activate(_ entry: MenuBarEntry) {
        closeDropdown()
        guard let element = elements[entry.id] else { return }
        let shouldRecollapse = collapsed
        if collapsed { setCollapsed(false) }
        queue.async {
            let deadline = Date().addingTimeInterval(1.2)
            var frame = element.frame
            while Date() < deadline, (frame?.minX ?? -1) < 0 {
                usleep(40_000)
                frame = element.frame
            }
            usleep(120_000)
            AXUIElementSetMessagingTimeout(element, 1.0)
            let status = element.performRaw(kAXPressAction)
            // A menu that opens keeps its app busy, so a timeout here still means it worked.
            let unsupported = status == .actionUnsupported || status == .attributeUnsupported
                || status == .notImplemented || status == .failure
            if unsupported, let frame = element.frame {
                Self.click(at: CGPoint(x: frame.midX, y: frame.midY))
            }
            DispatchQueue.main.async {
                if shouldRecollapse { self.armAutoCollapse(for: entry.pid) }
                self.scanSoon(after: 0.3)
            }
        }
    }

    private static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        down?.post(tap: .cghidEventTap)
        usleep(30_000)
        up?.post(tap: .cghidEventTap)
    }

    private func armAutoCollapse(for pid: Int32) {
        disarmAutoCollapse()
        collapseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            let mouse = NSEvent.mouseLocation
            if Self.isInMenuBar(mouse) || Self.isInsideOverlayWindow(of: pid, at: mouse) { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.finishAutoCollapse() }
        }
        let timer = Timer(timeInterval: 30, repeats: false) { [weak self] _ in self?.finishAutoCollapse() }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    private func disarmAutoCollapse() {
        if let collapseMonitor { NSEvent.removeMonitor(collapseMonitor) }
        collapseMonitor = nil
        collapseTimer?.invalidate()
        collapseTimer = nil
    }

    private func finishAutoCollapse() {
        guard collapseMonitor != nil || collapseTimer != nil else { return }
        disarmAutoCollapse()
        setCollapsed(true)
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
            "supported": Self.legacyHidingSupported,
            "collapsed": collapsed,
            "count": hidden.count,
            "hidden": hidden.map(\.label),
            "all": entries.map { "\($0.label) @\(Int($0.frame.minX))" },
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

    public func setShowAll(_ showAll: Bool) {
        guard collapsed == showAll else { return }
        toggleShowAll()
    }
}
