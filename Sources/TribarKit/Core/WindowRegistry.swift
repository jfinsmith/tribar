import AppKit
import ApplicationServices
import Combine

/// The single source of truth about other apps' windows. The switcher and the taskbar both
/// read from here, so windows are tracked once.
public final class WindowRegistry: ObservableObject {
    public static let shared = WindowRegistry()

    /// Most recently focused first.
    @Published public private(set) var windows: [WindowInfo] = []
    @Published public private(set) var focusedWindowID: UInt32?
    /// Bundle identifiers of the running apps that have a Dock presence.
    @Published public private(set) var runningBundleIDs: Set<String> = []
    /// Counts completed refreshes, so tests can wait for fresh data.
    public private(set) var generation: Int = 0

    private let queue = DispatchQueue(label: "tribar.registry", qos: .userInitiated)
    private let ownPID = getpid()
    private var timer: Timer?
    private var started = false
    private var refreshScheduled = false
    private var workspaceObservers: [NSObjectProtocol] = []

    // Touched only on `queue`.
    private var elements: [UInt32: AXUIElement] = [:]
    private var stamps: [UInt32: UInt64] = [:]
    private var counter: UInt64 = 1
    private var observers: [pid_t: AXObserver] = [:]
    private var remoteCache: [pid_t: [UInt32: AXUIElement]] = [:]
    private var remoteScanTimes: [pid_t: Date] = [:]
    private var lastFocused: UInt32?

    private init() {}

    // MARK: Lifecycle

    public func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification,
        ]
        for name in names {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRefresh()
            })
        }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in self?.scheduleRefresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        scheduleRefresh(after: 0)
    }

    public func stop() {
        guard started else { return }
        started = false
        timer?.invalidate()
        timer = nil
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers.removeAll()
    }

    /// Coalesces bursts of change notifications into one refresh.
    public func scheduleRefresh(after delay: TimeInterval = 0.06) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard started, !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            // App lookups talk to a system service, so they stay off the main thread.
            let ownPID = self.ownPID
            self.queue.async { self.refresh(apps: Self.captureApps(excluding: ownPID)) }
        }
    }

    private static func captureApps(excluding ownPID: pid_t) -> [AppSnapshot] {
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != ownPID, !app.isTerminated else { return nil }
            return AppSnapshot(pid: app.processIdentifier,
                               name: app.localizedName ?? app.bundleIdentifier ?? "App",
                               bundleID: app.bundleIdentifier,
                               isHidden: app.isHidden,
                               isFrontmost: app.processIdentifier == frontmost)
        }
    }

    // MARK: Refresh (on queue)

    private struct ServerWindow {
        var id: UInt32
        var pid: pid_t
        var bounds: CGRect
        var alpha: Double
        var order: Int
    }

    private func refresh(apps: [AppSnapshot]) {
        let spaces = SpaceSnapshot.read()
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        let raw = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        var serverByPID: [pid_t: [ServerWindow]] = [:]
        var orderByID: [UInt32: Int] = [:]
        for (index, entry) in raw.enumerated() {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? UInt32,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32 else { continue }
            let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary
            let bounds = boundsDictionary.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1
            serverByPID[pid, default: []].append(ServerWindow(id: id, pid: pid, bounds: bounds, alpha: alpha, order: index))
            orderByID[id] = index
        }

        var result: [WindowInfo] = []
        var newElements: [UInt32: AXUIElement] = [:]
        var focused: UInt32?
        let livePIDs = Set(apps.map(\.pid))

        for app in apps {
            let appElement = AXUIElement.application(app.pid)
            ensureObserver(pid: app.pid, appElement: appElement)
            var seen = Set<UInt32>()
            for element in appElement.elements(kAXWindowsAttribute) {
                guard let id = PrivateAPI.windowID(of: element), !seen.contains(id) else { continue }
                guard Self.isUserWindow(element) else { continue }
                seen.insert(id)
                newElements[id] = element
                result.append(makeInfo(element: element, id: id, app: app, onCurrentSpace: true))
            }
            if app.isFrontmost, let focusedElement = appElement.element(kAXFocusedWindowAttribute),
               let id = PrivateAPI.windowID(of: focusedElement), seen.contains(id) {
                focused = id
            }

            // Windows on other Spaces are missing from the Accessibility window list.
            let foreign = (serverByPID[app.pid] ?? []).filter { window in
                guard !seen.contains(window.id), window.alpha > 0.01,
                      window.bounds.width >= 120, window.bounds.height >= 80 else { return false }
                let windowSpaces = PrivateAPI.spaces(forWindow: window.id)
                return !windowSpaces.isEmpty && Set(windowSpaces).isDisjoint(with: spaces.current)
            }
            if !foreign.isEmpty {
                let remote = remoteElements(pid: app.pid, wanted: Set(foreign.map(\.id)))
                for window in foreign {
                    guard let element = remote[window.id] else { continue }
                    newElements[window.id] = element
                    result.append(makeInfo(element: element, id: window.id, app: app, onCurrentSpace: false))
                }
            }
        }

        // Focus order: unseen windows start in front-to-back order; the focused one moves to the front.
        let unseen = result.filter { stamps[$0.id] == nil }
            .sorted { (orderByID[$0.id] ?? Int.max) > (orderByID[$1.id] ?? Int.max) }
        for window in unseen {
            counter += 1
            stamps[window.id] = counter
        }
        if let focused, focused != lastFocused {
            counter += 1
            stamps[focused] = counter
        }
        if focused != nil { lastFocused = focused }
        let liveIDs = Set(result.map(\.id))
        stamps = stamps.filter { liveIDs.contains($0.key) }
        elements = newElements
        for pid in Array(observers.keys) where !livePIDs.contains(pid) {
            if let observer = observers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            remoteCache[pid] = nil
            remoteScanTimes[pid] = nil
        }

        for index in result.indices {
            result[index].focusStamp = stamps[result[index].id] ?? 0
        }
        result.sort { $0.focusStamp > $1.focusStamp }

        let snapshot = result
        let focusedID = focused
        let running = Set(apps.compactMap(\.bundleID))
        DispatchQueue.main.async {
            self.generation += 1
            if self.runningBundleIDs != running { self.runningBundleIDs = running }
            if self.windows != snapshot { self.windows = snapshot }
            if self.focusedWindowID != focusedID { self.focusedWindowID = focusedID }
        }
    }

    private func makeInfo(element: AXUIElement, id: UInt32, app: AppSnapshot, onCurrentSpace: Bool) -> WindowInfo {
        WindowInfo(id: id,
                   pid: app.pid,
                   appName: app.name,
                   bundleID: app.bundleID,
                   title: element.string(kAXTitleAttribute) ?? "",
                   frame: element.frame ?? .zero,
                   isMinimized: element.bool(kAXMinimizedAttribute) ?? false,
                   isAppHidden: app.isHidden,
                   isFullscreen: element.bool("AXFullScreen") ?? false,
                   isOnCurrentSpace: onCurrentSpace)
    }

    private static func isUserWindow(_ element: AXUIElement) -> Bool {
        let subrole = element.string(kAXSubroleAttribute) ?? ""
        if subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole { return true }
        if subrole == kAXFloatingWindowSubrole || subrole == kAXSystemFloatingWindowSubrole
            || subrole == kAXSystemDialogSubrole { return false }
        // Apps with custom window frames often report no useful subrole.
        guard let size = element.size(kAXSizeAttribute) else { return false }
        let title = element.string(kAXTitleAttribute) ?? ""
        return size.width >= 300 && size.height >= 200 && !title.isEmpty
    }

    /// Finds window elements on other Spaces by probing the app's element ids directly.
    private func remoteElements(pid: pid_t, wanted: Set<UInt32>) -> [UInt32: AXUIElement] {
        var cache = remoteCache[pid] ?? [:]
        let missing = wanted.subtracting(cache.keys)
        let lastScan = remoteScanTimes[pid] ?? .distantPast
        if !missing.isEmpty, Date().timeIntervalSince(lastScan) > 4 {
            remoteScanTimes[pid] = Date()
            cache.removeAll()
            let deadline = Date().addingTimeInterval(0.25)
            for elementID in UInt64(0)..<1000 {
                if elementID % 50 == 0, Date() > deadline { break }
                guard let element = PrivateAPI.remoteElement(pid: pid, elementID: elementID) else { continue }
                AXUIElementSetMessagingTimeout(element, 0.2)
                guard let subrole = element.string(kAXSubroleAttribute),
                      subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole,
                      let id = PrivateAPI.windowID(of: element) else { continue }
                cache[id] = element
            }
            remoteCache[pid] = cache
        }
        return cache
    }

    // MARK: Change notifications

    private static let watchedNotifications: [String] = [
        kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
        kAXWindowCreatedNotification, kAXApplicationActivatedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
        kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
        kAXWindowMovedNotification, kAXWindowResizedNotification,
    ]

    private func ensureObserver(pid: pid_t, appElement: AXUIElement) {
        guard observers[pid] == nil else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, registryObserverCallback, &created) == .success, let observer = created else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.watchedNotifications {
            AXObserverAddNotification(observer, appElement, name as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    fileprivate func handleNotification(_ name: String) {
        // Delivered on the main run loop. Dragging a window sends a stream of move and resize
        // notices, so those are coalesced over a longer interval.
        let isGeometry = name == kAXWindowMovedNotification || name == kAXWindowResizedNotification
        scheduleRefresh(after: isGeometry ? 0.3 : 0.06)
    }

    // MARK: Actions

    public func window(_ id: UInt32) -> WindowInfo? {
        windows.first { $0.id == id }
    }

    /// Brings a window to the front, restoring it if minimized and switching Space if needed.
    public func focus(_ id: UInt32) {
        guard let info = window(id) else { return }
        if info.isAppHidden {
            NSRunningApplication(processIdentifier: info.pid)?.unhide()
        }
        focusedWindowID = id
        queue.async {
            let element = self.elements[id]
            if info.isMinimized {
                element?.set(kAXMinimizedAttribute, bool: false)
            }
            let focusedPrivately = PrivateAPI.focusWindow(pid: info.pid, windowID: id)
            element?.perform(kAXRaiseAction)
            if !focusedPrivately {
                element?.set(kAXMainAttribute, bool: true)
                DispatchQueue.main.async {
                    NSRunningApplication(processIdentifier: info.pid)?.activate(options: [])
                }
            }
            self.counter += 1
            self.stamps[id] = self.counter
            self.lastFocused = id
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.12) }
        }
    }

    public func setMinimized(_ id: UInt32, _ minimized: Bool) {
        queue.async {
            self.elements[id]?.set(kAXMinimizedAttribute, bool: minimized)
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.12) }
        }
    }

    public func close(_ id: UInt32) {
        queue.async {
            if let button = self.elements[id]?.element(kAXCloseButtonAttribute) {
                button.perform(kAXPressAction)
            }
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.2) }
        }
    }

    public func quitApp(pid: Int32) {
        NSRunningApplication(processIdentifier: pid)?.terminate()
        scheduleRefresh(after: 0.4)
    }

    /// Moves a window, and resizes it unless `resize` is false. `frame` uses top-left global coordinates.
    public func setFrame(_ id: UInt32, _ frame: CGRect, resize: Bool = true) {
        queue.async {
            guard let element = self.elements[id] else { return }
            if resize { element.set(size: frame.size) }
            element.set(position: frame.origin)
            if resize { element.set(size: frame.size) }
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.25) }
        }
    }
}

private func registryObserverCallback(_ observer: AXObserver, _ element: AXUIElement,
                                      _ notification: CFString, _ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let registry = Unmanaged<WindowRegistry>.fromOpaque(context).takeUnretainedValue()
    registry.handleNotification(notification as String)
}
