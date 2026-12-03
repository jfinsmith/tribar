import AppKit
import ApplicationServices
import Combine

/// The single source of truth about other apps' windows. The switcher and the taskbar both
/// read from here, so windows are tracked once.
///
/// Reading another app's windows means asking that app, and a busy app answers late or not
/// at all. Each app is therefore read on its own, in parallel, with a short deadline. An app
/// that misses the deadline keeps the windows it last reported, so its taskbar buttons stay
/// put and it never holds up the others.
public final class WindowRegistry: ObservableObject {
    public static let shared = WindowRegistry()

    /// Most recently focused first.
    @Published public private(set) var windows: [WindowInfo] = []
    @Published public private(set) var focusedWindowID: UInt32?
    /// Bundle identifiers of the running apps that have a Dock presence.
    @Published public private(set) var runningBundleIDs: Set<String> = []
    /// Counts completed refreshes, so tests can wait for fresh data.
    public private(set) var generation: Int = 0

    private let coordinator = DispatchQueue(label: "tribar.registry", qos: .userInitiated)
    private let workers = DispatchQueue(label: "tribar.registry.apps", qos: .userInitiated, attributes: .concurrent)
    private let actions = DispatchQueue(label: "tribar.registry.actions", qos: .userInteractive)
    private let ownPID = getpid()
    private var timer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    // Main thread only.
    private var started = false
    private var refreshScheduled = false
    private var refreshInFlight = false
    private var refreshAgain = false

    // Guarded by `lock`.
    private let lock = NSLock()
    private var elements: [UInt32: AXUIElement] = [:]
    private var stamps: [UInt32: UInt64] = [:]
    private var counter: UInt64 = 1
    private var lastFocused: UInt32?

    // Coordinator queue only.
    private var appStates: [pid_t: AppState] = [:]

    /// How long one refresh waits for apps to answer before publishing what it has.
    private static let deadline: TimeInterval = 0.6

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

    /// Coalesces bursts of change notifications into one refresh, and never runs two at once.
    public func scheduleRefresh(after delay: TimeInterval = 0.06) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard started else { return }
        if refreshInFlight {
            refreshAgain = true
            return
        }
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            guard self.started else { return }
            self.refreshInFlight = true
            let ownPID = self.ownPID
            // App lookups talk to a system service, so they stay off the main thread.
            self.coordinator.async { self.refresh(apps: Self.captureApps(excluding: ownPID)) }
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

    // MARK: Per-app state

    private struct ServerWindow {
        var id: UInt32
        var bounds: CGRect
        var alpha: Double
    }

    /// What one app reported the last time it answered.
    private struct AppScan {
        var windows: [WindowInfo] = []
        var elements: [UInt32: AXUIElement] = [:]
        var focused: UInt32?
    }

    private final class AppState {
        let lock = NSLock()
        // Guarded by `lock`.
        var busy = false
        var scan: AppScan?
        var observer: AXObserver?
        // Touched only by the one worker that holds `busy`.
        var remoteCache: [UInt32: AXUIElement] = [:]
        var remoteScanTime = Date.distantPast
    }

    // MARK: Refresh (coordinator queue)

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
            serverByPID[pid, default: []].append(ServerWindow(id: id, bounds: bounds, alpha: alpha))
            orderByID[id] = index
        }

        // Forget apps that have quit.
        let livePIDs = Set(apps.map(\.pid))
        for (pid, state) in appStates where !livePIDs.contains(pid) {
            state.lock.lock()
            let observer = state.observer
            state.observer = nil
            state.lock.unlock()
            if let observer {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            appStates[pid] = nil
        }

        // Ask every app at once. An app still answering an earlier request is left alone.
        let group = DispatchGroup()
        for app in apps {
            let state: AppState
            if let existing = appStates[app.pid] {
                state = existing
            } else {
                state = AppState()
                appStates[app.pid] = state
            }
            state.lock.lock()
            let wasBusy = state.busy
            if !wasBusy { state.busy = true }
            state.lock.unlock()
            if wasBusy { continue }
            let server = serverByPID[app.pid] ?? []
            group.enter()
            workers.async {
                let scan = self.scan(app: app, state: state, server: server, spaces: spaces)
                state.lock.lock()
                if let scan { state.scan = scan }
                state.lock.unlock()
                group.leave()
                // Registering for change notices can also wait on the app; it does not delay the result.
                self.ensureObserver(pid: app.pid, state: state)
                state.lock.lock()
                state.busy = false
                state.lock.unlock()
            }
        }
        _ = group.wait(timeout: .now() + Self.deadline)

        // Merge what each app last reported.
        var result: [WindowInfo] = []
        var newElements: [UInt32: AXUIElement] = [:]
        var focused: UInt32?
        for app in apps {
            guard let state = appStates[app.pid] else { continue }
            state.lock.lock()
            let scan = state.scan
            state.lock.unlock()
            guard let scan else { continue }
            // A stale report may list windows that have since closed; the window server knows.
            let serverIDs = Set((serverByPID[app.pid] ?? []).map(\.id))
            for var window in scan.windows where serverIDs.contains(window.id) {
                window.isAppHidden = app.isHidden
                window.appName = app.name
                result.append(window)
                newElements[window.id] = scan.elements[window.id]
            }
            if app.isFrontmost, let id = scan.focused, serverIDs.contains(id) {
                focused = id
            }
        }

        lock.lock()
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
        for index in result.indices {
            result[index].focusStamp = stamps[result[index].id] ?? 0
        }
        lock.unlock()
        result.sort { $0.focusStamp > $1.focusStamp }

        let snapshot = result
        let focusedID = focused
        let running = Set(apps.compactMap(\.bundleID))
        DispatchQueue.main.async {
            self.generation += 1
            if self.runningBundleIDs != running { self.runningBundleIDs = running }
            if self.windows != snapshot { self.windows = snapshot }
            if self.focusedWindowID != focusedID { self.focusedWindowID = focusedID }
            self.refreshInFlight = false
            if self.refreshAgain {
                self.refreshAgain = false
                self.scheduleRefresh()
            }
        }
    }

    /// Reads one app's windows. Returns nil when the app did not answer, so the caller keeps
    /// what the app reported before. Runs on a worker thread.
    private func scan(app: AppSnapshot, state: AppState, server: [ServerWindow], spaces: SpaceSnapshot) -> AppScan? {
        let appElement = AXUIElement.application(app.pid)
        let listed = appElement.elementsResult(kAXWindowsAttribute)
        if listed.error == .cannotComplete { return nil }

        var scan = AppScan()
        var seen = Set<UInt32>()
        for element in listed.elements {
            guard let id = PrivateAPI.windowID(of: element), !seen.contains(id) else { continue }
            guard Self.isUserWindow(element) else { continue }
            seen.insert(id)
            scan.elements[id] = element
            scan.windows.append(Self.makeInfo(element: element, id: id, app: app, onCurrentSpace: true))
        }
        let focusedElement = appElement.element(kAXFocusedWindowAttribute) ?? appElement.element(kAXMainWindowAttribute)
        if let focusedElement, let id = PrivateAPI.windowID(of: focusedElement), seen.contains(id) {
            scan.focused = id
        }

        // Windows on other Spaces are missing from the Accessibility window list.
        let foreign = server.filter { window in
            guard !seen.contains(window.id), window.alpha > 0.01,
                  window.bounds.width >= 120, window.bounds.height >= 80 else { return false }
            let windowSpaces = PrivateAPI.spaces(forWindow: window.id)
            return !windowSpaces.isEmpty && Set(windowSpaces).isDisjoint(with: spaces.current)
        }
        if !foreign.isEmpty {
            // A window that was just on this Space is already known; only strangers need the search.
            state.lock.lock()
            let previous = state.scan
            state.lock.unlock()
            let known = previous?.elements ?? [:]
            let strangers = Set(foreign.map(\.id)).subtracting(known.keys)
            let remote = strangers.isEmpty ? [:] : remoteElements(pid: app.pid, state: state, wanted: strangers)
            for window in foreign {
                if let element = remote[window.id] ?? known[window.id] {
                    scan.elements[window.id] = element
                    scan.windows.append(Self.makeInfo(element: element, id: window.id, app: app, onCurrentSpace: false))
                } else if let last = previous?.windows.first(where: { $0.id == window.id }) {
                    // Still exists according to the window server; keep what was last known.
                    var kept = last
                    kept.isOnCurrentSpace = false
                    scan.windows.append(kept)
                }
            }
        }
        return scan
    }

    private static func makeInfo(element: AXUIElement, id: UInt32, app: AppSnapshot, onCurrentSpace: Bool) -> WindowInfo {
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
    private func remoteElements(pid: pid_t, state: AppState, wanted: Set<UInt32>) -> [UInt32: AXUIElement] {
        let missing = wanted.subtracting(state.remoteCache.keys)
        if !missing.isEmpty, Date().timeIntervalSince(state.remoteScanTime) > 4 {
            state.remoteScanTime = Date()
            var cache: [UInt32: AXUIElement] = [:]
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
            state.remoteCache = cache
        }
        return state.remoteCache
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

    private func ensureObserver(pid: pid_t, state: AppState) {
        state.lock.lock()
        let exists = state.observer != nil
        state.lock.unlock()
        guard !exists else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, registryObserverCallback, &created) == .success, let observer = created else { return }
        let appElement = AXUIElement.application(pid)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.watchedNotifications {
            AXObserverAddNotification(observer, appElement, name as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        state.lock.lock()
        state.observer = observer
        state.lock.unlock()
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

    private func element(_ id: UInt32) -> AXUIElement? {
        lock.lock()
        defer { lock.unlock() }
        return elements[id]
    }

    /// Brings a window to the front, restoring it if minimized and switching Space if needed.
    public func focus(_ id: UInt32) {
        guard let info = window(id) else { return }
        focusedWindowID = id
        actions.async {
            if info.isAppHidden {
                NSRunningApplication(processIdentifier: info.pid)?.unhide()
            }
            let element = self.element(id)
            if info.isMinimized {
                element?.set(kAXMinimizedAttribute, bool: false)
            }
            let focusedPrivately = PrivateAPI.focusWindow(pid: info.pid, windowID: id)
            element?.perform(kAXRaiseAction)
            if !focusedPrivately {
                element?.set(kAXMainAttribute, bool: true)
                NSRunningApplication(processIdentifier: info.pid)?.activate(options: [])
            }
            self.lock.lock()
            self.counter += 1
            self.stamps[id] = self.counter
            self.lastFocused = id
            self.lock.unlock()
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.12) }
        }
    }

    public func setMinimized(_ id: UInt32, _ minimized: Bool) {
        actions.async {
            self.element(id)?.set(kAXMinimizedAttribute, bool: minimized)
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.12) }
        }
    }

    public func close(_ id: UInt32) {
        actions.async {
            if let button = self.element(id)?.element(kAXCloseButtonAttribute) {
                button.perform(kAXPressAction)
            }
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.2) }
        }
    }

    public func quitApp(pid: Int32) {
        actions.async {
            NSRunningApplication(processIdentifier: pid)?.terminate()
            DispatchQueue.main.async { self.scheduleRefresh(after: 0.4) }
        }
    }

    /// Moves a window, and resizes it unless `resize` is false. `frame` uses top-left global coordinates.
    public func setFrame(_ id: UInt32, _ frame: CGRect, resize: Bool = true) {
        actions.async {
            guard let element = self.element(id) else { return }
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
