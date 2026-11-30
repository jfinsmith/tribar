import Foundation
import Combine

public enum SwitcherShortcut: String, CaseIterable, Identifiable {
    case optionTab
    case commandTab
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .optionTab: return "Option-Tab"
        case .commandTab: return "Command-Tab (replaces the system switcher)"
        }
    }
}

public enum SwitcherSize: String, CaseIterable, Identifiable {
    case small, medium, large
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    /// The widest a thumbnail is drawn, in points.
    public var maxThumbnailWidth: CGFloat {
        switch self {
        case .small: return 160
        case .medium: return 208
        case .large: return 272
        }
    }
}

public enum TaskbarStyle: String, CaseIterable, Identifiable {
    /// Edge to edge, like the Windows taskbar.
    case bar
    /// A rounded bar that floats a little above the screen edge.
    case floating
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .bar: return "Edge to edge"
        case .floating: return "Floating"
        }
    }
}

public enum TaskbarAlignment: String, CaseIterable, Identifiable {
    case leading, center
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .leading: return "Left"
        case .center: return "Centre"
        }
    }
}

public enum StartIcon: String, CaseIterable, Identifiable {
    case apple, grid, tribar
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .apple: return "Silver apple"
        case .grid: return "Grid"
        case .tribar: return "Three bars"
        }
    }
}

public enum StartShortcut: String, CaseIterable, Identifiable {
    case controlEscape, controlOptionSpace, none
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .controlEscape: return "Control-Escape"
        case .controlOptionSpace: return "Control-Option-Space"
        case .none: return "None"
        }
    }
}

/// The small extras that can sit next to the clock.
public enum TaskbarWidget: String, CaseIterable, Identifiable {
    case media, cpu, battery, keepAwake, clipboard
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .media: return "Media controls"
        case .cpu: return "Processor load"
        case .battery: return "Battery"
        case .keepAwake: return "Keep awake"
        case .clipboard: return "Clipboard history"
        }
    }
    public var note: String {
        switch self {
        case .media: return "Previous, play or pause, next. Works with whatever app is playing."
        case .cpu: return "How busy the processor is, updated every two seconds."
        case .battery: return "Charge and whether it is charging. Hidden on Macs without a battery."
        case .keepAwake: return "Click to stop the display sleeping until you click again."
        case .clipboard: return "Recent text you copied. Kept in memory only and forgotten when Tribar quits; text marked private by password managers is skipped."
        }
    }
}

public enum TaskbarTint: String, CaseIterable, Identifiable {
    case none, accent, dark, light
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .none: return "Clear glass"
        case .accent: return "Accent colour"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

/// User settings, stored in UserDefaults.
public final class Settings: ObservableObject {
    public static let shared = Settings()
    private let defaults = UserDefaults.standard

    public static let taskbarHeightRange: ClosedRange<Double> = 26...68
    public static let taskbarTextSizeRange: ClosedRange<Double> = 10...16

    // Modules
    @Published public var switcherEnabled: Bool { didSet { defaults.set(switcherEnabled, forKey: Key.switcherEnabled) } }
    @Published public var taskbarEnabled: Bool { didSet { defaults.set(taskbarEnabled, forKey: Key.taskbarEnabled) } }
    @Published public var menuBarEnabled: Bool { didSet { defaults.set(menuBarEnabled, forKey: Key.menuBarEnabled) } }
    @Published public var autoUpdateCheck: Bool { didSet { defaults.set(autoUpdateCheck, forKey: Key.autoUpdateCheck) } }
    /// Off means Tribar never captures the screen, so macOS never shows its recording indicator.
    @Published public var useThumbnails: Bool { didSet { defaults.set(useThumbnails, forKey: Key.useThumbnails) } }

    // Switcher
    @Published public var switcherShortcut: SwitcherShortcut { didSet { defaults.set(switcherShortcut.rawValue, forKey: Key.switcherShortcut) } }
    @Published public var switcherAllSpaces: Bool { didSet { defaults.set(switcherAllSpaces, forKey: Key.switcherAllSpaces) } }
    @Published public var switcherSize: SwitcherSize { didSet { defaults.set(switcherSize.rawValue, forKey: Key.switcherSize) } }

    // Taskbar behaviour
    @Published public var taskbarHideDock: Bool { didSet { defaults.set(taskbarHideDock, forKey: Key.taskbarHideDock) } }
    @Published public var taskbarKeepWindowsClear: Bool { didSet { defaults.set(taskbarKeepWindowsClear, forKey: Key.taskbarKeepWindowsClear) } }
    @Published public var taskbarAllSpaces: Bool { didSet { defaults.set(taskbarAllSpaces, forKey: Key.taskbarAllSpaces) } }
    @Published public var taskbarGroupsByApp: Bool { didSet { defaults.set(taskbarGroupsByApp, forKey: Key.taskbarGroupsByApp) } }
    @Published public var pinnedBundleIDs: [String] { didSet { defaults.set(pinnedBundleIDs, forKey: Key.pinnedBundleIDs) } }

    // Taskbar appearance
    @Published public var taskbarStyle: TaskbarStyle { didSet { defaults.set(taskbarStyle.rawValue, forKey: Key.taskbarStyle) } }
    @Published public var taskbarHeight: Double { didSet { defaults.set(taskbarHeight, forKey: Key.taskbarHeight) } }
    @Published public var taskbarSecondRow: Bool { didSet { defaults.set(taskbarSecondRow, forKey: Key.taskbarSecondRow) } }
    @Published public var taskbarShowsLabels: Bool { didSet { defaults.set(taskbarShowsLabels, forKey: Key.taskbarShowsLabels) } }
    @Published public var taskbarAlignment: TaskbarAlignment { didSet { defaults.set(taskbarAlignment.rawValue, forKey: Key.taskbarAlignment) } }
    @Published public var taskbarTint: TaskbarTint { didSet { defaults.set(taskbarTint.rawValue, forKey: Key.taskbarTint) } }
    @Published public var taskbarShowsPins: Bool { didSet { defaults.set(taskbarShowsPins, forKey: Key.taskbarShowsPins) } }
    @Published public var taskbarShowsTray: Bool { didSet { defaults.set(taskbarShowsTray, forKey: Key.taskbarShowsTray) } }
    @Published public var taskbarShowsClock: Bool { didSet { defaults.set(taskbarShowsClock, forKey: Key.taskbarShowsClock) } }
    @Published public var clockShowsDate: Bool { didSet { defaults.set(clockShowsDate, forKey: Key.clockShowsDate) } }
    @Published public var clock24Hour: Bool { didSet { defaults.set(clock24Hour, forKey: Key.clock24Hour) } }
    @Published public var taskbarTextSize: Double { didSet { defaults.set(taskbarTextSize, forKey: Key.taskbarTextSize) } }
    @Published public var taskbarShowsShowDesktop: Bool { didSet { defaults.set(taskbarShowsShowDesktop, forKey: Key.taskbarShowsShowDesktop) } }
    @Published public var taskbarWidgets: [String] { didSet { defaults.set(taskbarWidgets, forKey: Key.taskbarWidgets) } }
    @Published public var worldClocks: [String] { didSet { defaults.set(worldClocks, forKey: Key.worldClocks) } }

    // Start menu
    @Published public var startEnabled: Bool { didSet { defaults.set(startEnabled, forKey: Key.startEnabled) } }
    @Published public var startIcon: StartIcon { didSet { defaults.set(startIcon.rawValue, forKey: Key.startIcon) } }
    @Published public var startShortcut: StartShortcut { didSet { defaults.set(startShortcut.rawValue, forKey: Key.startShortcut) } }

    // Notch
    @Published public var notchEnabled: Bool { didSet { defaults.set(notchEnabled, forKey: Key.notchEnabled) } }

    public func isWidgetOn(_ widget: TaskbarWidget) -> Bool { taskbarWidgets.contains(widget.rawValue) }

    public func setWidget(_ widget: TaskbarWidget, on: Bool) {
        var list = taskbarWidgets.filter { $0 != widget.rawValue }
        if on { list.append(widget.rawValue) }
        taskbarWidgets = list
    }

    private enum Key {
        static let switcherEnabled = "switcherEnabled"
        static let taskbarEnabled = "taskbarEnabled"
        static let menuBarEnabled = "menuBarEnabled"
        static let autoUpdateCheck = "autoUpdateCheck"
        static let useThumbnails = "useThumbnails"
        static let switcherShortcut = "switcherShortcut"
        static let switcherAllSpaces = "switcherAllSpaces"
        static let switcherSize = "switcherSize"
        static let taskbarHideDock = "taskbarHideDock"
        static let taskbarKeepWindowsClear = "taskbarKeepWindowsClear"
        static let taskbarAllSpaces = "taskbarAllSpaces"
        static let taskbarGroupsByApp = "taskbarGroupsByApp"
        static let pinnedBundleIDs = "pinnedBundleIDs"
        static let taskbarStyle = "taskbarStyle"
        static let taskbarHeight = "taskbarHeight"
        static let taskbarSecondRow = "taskbarSecondRow"
        static let taskbarShowsLabels = "taskbarShowsLabels"
        static let taskbarAlignment = "taskbarAlignment"
        static let taskbarTint = "taskbarTint"
        static let taskbarShowsPins = "taskbarShowsPins"
        static let taskbarShowsTray = "taskbarShowsTray"
        static let taskbarShowsClock = "taskbarShowsClock"
        static let clockShowsDate = "clockShowsDate"
        static let clock24Hour = "clock24Hour"
        static let taskbarTextSize = "taskbarTextSize"
        static let taskbarShowsShowDesktop = "taskbarShowsShowDesktop"
        static let taskbarWidgets = "taskbarWidgets"
        static let worldClocks = "worldClocks"
        static let startEnabled = "startEnabled"
        static let startIcon = "startIcon"
        static let startShortcut = "startShortcut"
        static let notchEnabled = "notchEnabled"
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Key.switcherEnabled: true,
            Key.taskbarEnabled: true,
            Key.menuBarEnabled: true,
            Key.autoUpdateCheck: true,
            Key.useThumbnails: true,
            Key.switcherShortcut: SwitcherShortcut.optionTab.rawValue,
            Key.switcherAllSpaces: true,
            Key.switcherSize: SwitcherSize.medium.rawValue,
            Key.taskbarHideDock: false,
            Key.taskbarKeepWindowsClear: true,
            Key.taskbarAllSpaces: false,
            Key.taskbarGroupsByApp: false,
            Key.taskbarStyle: TaskbarStyle.bar.rawValue,
            Key.taskbarHeight: 46.0,
            Key.taskbarSecondRow: true,
            Key.taskbarShowsLabels: true,
            Key.taskbarAlignment: TaskbarAlignment.leading.rawValue,
            Key.taskbarTint: TaskbarTint.none.rawValue,
            Key.taskbarShowsPins: true,
            Key.taskbarShowsTray: true,
            Key.taskbarShowsClock: true,
            Key.clockShowsDate: true,
            Key.clock24Hour: false,
            Key.taskbarTextSize: 12.0,
            Key.taskbarShowsShowDesktop: true,
            Key.taskbarWidgets: [TaskbarWidget.media.rawValue, TaskbarWidget.battery.rawValue,
                                 TaskbarWidget.keepAwake.rawValue, TaskbarWidget.clipboard.rawValue],
            Key.worldClocks: [String](),
            Key.startEnabled: true,
            Key.startIcon: StartIcon.apple.rawValue,
            Key.startShortcut: StartShortcut.controlEscape.rawValue,
            Key.notchEnabled: true,
        ])
        switcherEnabled = defaults.bool(forKey: Key.switcherEnabled)
        taskbarEnabled = defaults.bool(forKey: Key.taskbarEnabled)
        menuBarEnabled = defaults.bool(forKey: Key.menuBarEnabled)
        autoUpdateCheck = defaults.bool(forKey: Key.autoUpdateCheck)
        useThumbnails = defaults.bool(forKey: Key.useThumbnails)
        switcherShortcut = SwitcherShortcut(rawValue: defaults.string(forKey: Key.switcherShortcut) ?? "") ?? .optionTab
        switcherAllSpaces = defaults.bool(forKey: Key.switcherAllSpaces)
        switcherSize = SwitcherSize(rawValue: defaults.string(forKey: Key.switcherSize) ?? "") ?? .medium
        taskbarHideDock = defaults.bool(forKey: Key.taskbarHideDock)
        taskbarKeepWindowsClear = defaults.bool(forKey: Key.taskbarKeepWindowsClear)
        taskbarAllSpaces = defaults.bool(forKey: Key.taskbarAllSpaces)
        taskbarGroupsByApp = defaults.bool(forKey: Key.taskbarGroupsByApp)
        taskbarStyle = TaskbarStyle(rawValue: defaults.string(forKey: Key.taskbarStyle) ?? "") ?? .bar
        let height = defaults.double(forKey: Key.taskbarHeight)
        taskbarHeight = min(max(height, Self.taskbarHeightRange.lowerBound), Self.taskbarHeightRange.upperBound)
        taskbarSecondRow = defaults.bool(forKey: Key.taskbarSecondRow)
        taskbarShowsLabels = defaults.bool(forKey: Key.taskbarShowsLabels)
        taskbarAlignment = TaskbarAlignment(rawValue: defaults.string(forKey: Key.taskbarAlignment) ?? "") ?? .leading
        taskbarTint = TaskbarTint(rawValue: defaults.string(forKey: Key.taskbarTint) ?? "") ?? .none
        taskbarShowsPins = defaults.bool(forKey: Key.taskbarShowsPins)
        taskbarShowsTray = defaults.bool(forKey: Key.taskbarShowsTray)
        taskbarShowsClock = defaults.bool(forKey: Key.taskbarShowsClock)
        clockShowsDate = defaults.bool(forKey: Key.clockShowsDate)
        clock24Hour = defaults.bool(forKey: Key.clock24Hour)
        let textSize = defaults.double(forKey: Key.taskbarTextSize)
        taskbarTextSize = min(max(textSize, Self.taskbarTextSizeRange.lowerBound), Self.taskbarTextSizeRange.upperBound)
        taskbarShowsShowDesktop = defaults.bool(forKey: Key.taskbarShowsShowDesktop)
        taskbarWidgets = defaults.stringArray(forKey: Key.taskbarWidgets) ?? []
        worldClocks = defaults.stringArray(forKey: Key.worldClocks) ?? []
        startEnabled = defaults.bool(forKey: Key.startEnabled)
        startIcon = StartIcon(rawValue: defaults.string(forKey: Key.startIcon) ?? "") ?? .apple
        startShortcut = StartShortcut(rawValue: defaults.string(forKey: Key.startShortcut) ?? "") ?? .controlEscape
        notchEnabled = defaults.bool(forKey: Key.notchEnabled)
        if let saved = defaults.stringArray(forKey: Key.pinnedBundleIDs) {
            pinnedBundleIDs = saved
        } else {
            pinnedBundleIDs = PinnedApps.importFromDock()
        }
    }
}
