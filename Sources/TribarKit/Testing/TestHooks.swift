import AppKit

/// A remote control used only by the automated tests. It is off unless the app is started
/// with TRIBAR_TEST_HOOKS=1, and it listens for commands sent by `Tribar --test <command>`.
final class TestHooks: NSObject {
    static let notificationName = Notification.Name("app.tribar.test.command")
    private unowned let app: AppDelegate
    private let dumpPath: String

    static func installIfRequested(for app: AppDelegate) -> TestHooks? {
        guard ProcessInfo.processInfo.environment["TRIBAR_TEST_HOOKS"] == "1" else { return nil }
        return TestHooks(app: app)
    }

    private init(app: AppDelegate) {
        self.app = app
        self.dumpPath = ProcessInfo.processInfo.environment["TRIBAR_TEST_DUMP"] ?? "/tmp/tribar-state.json"
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(received(_:)),
                                                            name: Self.notificationName, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
    }

    @objc private func received(_ notification: Notification) {
        let command = notification.userInfo?["command"] as? String ?? ""
        let argument = notification.userInfo?["argument"] as? String ?? ""
        switch command {
        case "dump": dump()
        case "refresh": WindowRegistry.shared.scheduleRefresh(after: 0)
        case "switcher-begin": app.switcher?.begin(reverse: argument == "reverse", watchModifier: false)
        case "switcher-next": app.switcher?.step(1)
        case "switcher-commit": app.switcher?.commit()
        case "switcher-cancel": app.switcher?.cancel()
        case "taskbar-activate": _ = app.taskbar?.activateItem(matching: argument)
        case "taskbar-crowd": app.taskbar?.crowd(toButtonWidth: Double(argument) ?? 0)
        case "menubar-open": app.menuBar?.openDropdown()
        case "menubar-close": app.menuBar?.closeDropdown()
        case "menubar-scan": app.menuBar?.scan()
        case "menubar-show-all": app.menuBar?.setShowAll(true)
        case "menubar-hide": app.menuBar?.setShowAll(false)
        case "menubar-activate": _ = app.menuBar?.activateEntry(matching: argument)
        case "menubar-hide-app": _ = app.menuBar?.hideEntry(matching: argument)
        case "menubar-show-app": _ = app.menuBar?.showEntry(matching: argument)
        case "menubar-rehide": app.menuBar?.finishRehideNow()
        case "settings": SettingsWindow.shared.show(tab: SettingsTab(rawValue: argument))
        case "update-check": UpdateController.shared.check(userInitiated: argument == "manual")
        case "update-install": UpdateController.shared.install()
        case "update-skip": UpdateController.shared.skipThisVersion()
        case "whats-new": UpdateController.shared.showWhatsNew()
        case "agenda-toggle": app.taskbar?.toggleAgenda()
        case "start-toggle": app.taskbar?.toggleStartMenu()
        case "clipboard-toggle": app.taskbar?.toggleClipboard()
        case "show-desktop": app.taskbar?.toggleShowDesktop()
        case "switcher-search": app.switcher?.beginSearch()
        case "switcher-query": app.switcher?.setQuery(argument)
        case "notch-open": app.notch?.setPinnedOpen(true)
        case "notch-close": app.notch?.setPinnedOpen(false)
        case "shelf-add": FileShelf.shared.add([argument])
        case "shelf-clear": FileShelf.shared.clear()
        case "widget-on": if let widget = TaskbarWidget(rawValue: argument) { Settings.shared.setWidget(widget, on: true) }
        case "widget-off": if let widget = TaskbarWidget(rawValue: argument) { Settings.shared.setWidget(widget, on: false) }
        case "world-clock": Settings.shared.worldClocks = argument.isEmpty ? [] : argument.split(separator: ",").map(String.init)
        case "keep-awake": KeepAwake.shared.set(argument == "1")
        case "tray-click": app.taskbar?.clickTray()
        case "switcher-begin-app": app.switcher?.begin(watchModifier: false, currentAppOnly: true)
        case "set":
            let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { apply(setting: parts[0], value: parts[1]) }
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }

    private func apply(setting: String, value: String) {
        let settings = Settings.shared
        let flag = value == "1" || value == "true"
        switch setting {
        case "switcherEnabled": settings.switcherEnabled = flag
        case "taskbarEnabled": settings.taskbarEnabled = flag
        case "menuBarEnabled": settings.menuBarEnabled = flag
        case "taskbarHideDock": settings.taskbarHideDock = flag
        case "taskbarKeepWindowsClear": settings.taskbarKeepWindowsClear = flag
        case "taskbarAllSpaces": settings.taskbarAllSpaces = flag
        case "switcherAllSpaces": settings.switcherAllSpaces = flag
        case "switcherShortcut": settings.switcherShortcut = SwitcherShortcut(rawValue: value) ?? .optionTab
        case "switcherSize": settings.switcherSize = SwitcherSize(rawValue: value) ?? .medium
        case "useThumbnails": settings.useThumbnails = flag
        case "taskbarStyle": settings.taskbarStyle = TaskbarStyle(rawValue: value) ?? .bar
        case "taskbarHeight": settings.taskbarHeight = Double(value) ?? 46
        case "taskbarSecondRow": settings.taskbarSecondRow = flag
        case "taskbarShowsLabels": settings.taskbarShowsLabels = flag
        case "taskbarAlignment": settings.taskbarAlignment = TaskbarAlignment(rawValue: value) ?? .leading
        case "taskbarTint": settings.taskbarTint = TaskbarTint(rawValue: value) ?? .none
        case "taskbarShowsPins": settings.taskbarShowsPins = flag
        case "taskbarShowsTray": settings.taskbarShowsTray = flag
        case "taskbarShowsClock": settings.taskbarShowsClock = flag
        case "taskbarGroupsByApp": settings.taskbarGroupsByApp = flag
        case "clock24Hour": settings.clock24Hour = flag
        case "taskbarTextSize": settings.taskbarTextSize = Double(value) ?? 12
        case "taskbarShowsShowDesktop": settings.taskbarShowsShowDesktop = flag
        case "startEnabled": settings.startEnabled = flag
        case "startIcon": settings.startIcon = StartIcon(rawValue: value) ?? .apple
        case "notchEnabled": settings.notchEnabled = flag
        default: break
        }
    }

    private func rect(_ rect: CGRect) -> [Double] {
        [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
    }

    private func dump() {
        let registry = WindowRegistry.shared
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var state: [String: Any] = [
            "os": "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            "version": AppInfo.version,
            "permissions": ["accessibility": Permissions.accessibility, "screenRecording": Permissions.screenRecording],
            "capabilities": PrivateAPI.capabilities,
            "screens": NSScreen.screens.map { rect($0.frame) },
            "dockHiddenByTribar": DockHider.isHiddenByTribar,
            "settingsVisible": SettingsWindow.shared.isVisible,
        ]
        let focused = registry.focusedWindowID.flatMap { registry.window($0) }
        state["registry"] = [
            "generation": registry.generation,
            "focused": focused.map { "\($0.appName): \($0.displayTitle)" } ?? "",
            "windows": registry.windows.map { window -> [String: Any] in
                ["id": window.id, "app": window.appName, "title": window.title, "minimized": window.isMinimized,
                 "hidden": window.isAppHidden, "fullscreen": window.isFullscreen,
                 "currentSpace": window.isOnCurrentSpace, "frame": rect(window.frame)]
            },
        ]
        if let switcher = app.switcher {
            state["switcher"] = [
                "listening": switcher.isListening, "active": switcher.isActive, "visible": switcher.isPanelVisible,
                "count": switcher.candidateCount,
                "selected": switcher.selectedWindow.map { "\($0.appName): \($0.displayTitle)" } ?? "",
                "frame": switcher.panelFrame.map { rect($0) } ?? [],
            ]
        }
        if let taskbar = app.taskbar {
            state["taskbar"] = taskbar.state.map { bar -> [String: Any] in
                ["frame": rect(bar.frame), "visible": bar.visible, "items": bar.items,
                 "focused": bar.focused ?? "", "pins": bar.pins, "buttons": bar.buttons, "rows": bar.rows,
                 "style": bar.style, "trayCount": bar.trayCount ?? -1]
            }
            state["buttonFrames"] = taskbar.buttonFrames
            state["buttonSlack"] = taskbar.slack
            state["buttonLimits"] = taskbar.buttonWidthLimits
            state["start"] = ["open": taskbar.isStartMenuOpen, "apps": AppCatalog.shared.apps.count,
                              "top": StartLogic.ordered(AppCatalog.shared.apps, query: "").suffix(3).map(\.name)]
            state["clipboard"] = ["open": taskbar.isClipboardOpen, "running": ClipboardHistory.shared.isRunning,
                                  "entries": ClipboardHistory.shared.entries.map(\.preview)]
            state["widgets"] = ["battery": BatteryMonitor.shared.state.map { "\($0.percent)%" } ?? "none",
                                "cpu": CPUMonitor.shared.percent, "keepAwake": KeepAwake.shared.isOn,
                                "enabled": Settings.shared.taskbarWidgets]
            state["agenda"] = ["visible": taskbar.isAgendaOpen,
                               "events": AgendaStore.shared.eventAccess.rawValue,
                               "tasks": AgendaStore.shared.taskAccess.rawValue]
            state["badges"] = taskbar.badgeSnapshot.map { "\($0.key)=\($0.value)" }.sorted()
        }
        if let menuBar = app.menuBar {
            state["menubar"] = menuBar.state
        }
        if let notch = app.notch { state["notch"] = notch.state }
        state["hotkeys"] = ["start": GlobalKeys.shared.isRegistered("start-menu"),
                            "clipboard": GlobalKeys.shared.isRegistered("clipboard-history")]
        state["thumbnails"] = Thumbnailer.shared.images.count
        state["update"] = UpdateController.shared.state
        state["pid"] = Int(getpid())
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: dumpPath), options: .atomic)
    }
}
