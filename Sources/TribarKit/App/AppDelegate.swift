import AppKit
import Combine

public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var switcher: SwitcherController?
    public private(set) var taskbar: TaskbarController?
    public private(set) var menuBar: MenuBarController?
    public private(set) var notch: NotchController?

    private let settings = Settings.shared
    private let registry = WindowRegistry.shared
    private var cancellables = Set<AnyCancellable>()
    private var permissionTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var modulesStarted = false
    private var testHooks: TestHooks?

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installSignalHandlers()
        testHooks = TestHooks.installIfRequested(for: self)

        // If a previous run crashed with the Dock hidden and the setting is now off, put it back.
        if !settings.taskbarHideDock || !settings.taskbarEnabled { DockHider.restore() }

        if Permissions.accessibility {
            startModules()
        } else {
            SettingsWindow.shared.show(tab: .permissions)
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                guard Permissions.accessibility else { return }
                timer.invalidate()
                self?.startModules()
            }
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }

        UpdateController.shared.start()
        UpdateController.shared.showWhatsNewIfUpdated()

        settings.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &cancellables)
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.shared.show()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        switcher?.stop()
        notch?.stop()
        menuBar?.prepareForTermination()
        taskbar?.stop()
        DockHider.restore()
    }

    // MARK: Modules

    private func startModules() {
        guard !modulesStarted else { return }
        modulesStarted = true
        registry.start()
        applySettings()
    }

    /// Starts and stops modules to match the settings.
    private func applySettings() {
        guard modulesStarted else { return }

        if settings.switcherEnabled {
            if switcher == nil { switcher = SwitcherController() }
            if switcher?.isListening == false { switcher?.start() }
            switcher?.applyShortcut()
        } else {
            switcher?.stop()
        }

        if settings.taskbarEnabled {
            if taskbar == nil {
                let controller = TaskbarController()
                controller.openSettings = { SettingsWindow.shared.show() }
                controller.openTray = { [weak self] frame in self?.menuBar?.toggleDropdown(above: frame) }
                taskbar = controller
            }
            taskbar?.start()
            taskbar?.applyDockSetting()
        } else {
            taskbar?.stop()
        }

        if settings.menuBarEnabled {
            if menuBar == nil {
                let controller = MenuBarController()
                controller.openSettings = { SettingsWindow.shared.show() }
                controller.onCountChange = { [weak self] count in self?.taskbar?.setTrayCount(count) }
                menuBar = controller
            }
            menuBar?.start()
            taskbar?.setTrayCount(menuBar?.hidden.count)
        } else {
            menuBar?.stop()
            taskbar?.setTrayCount(nil)
        }

        if settings.notchEnabled {
            if notch == nil { notch = NotchController() }
            notch?.start()
        } else {
            notch?.stop()
        }

        if !settings.useThumbnails { Thumbnailer.shared.clear() }
    }

    // MARK: Signals

    /// Lets Ctrl-C and `kill` quit normally, so the Dock and hidden icons are restored.
    private func installSignalHandlers() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }
}
