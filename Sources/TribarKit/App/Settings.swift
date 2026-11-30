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

    public static let taskbarHeightRange: ClosedRange<Double> = 32...68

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
        if let saved = defaults.stringArray(forKey: Key.pinnedBundleIDs) {
            pinnedBundleIDs = saved
        } else {
            pinnedBundleIDs = PinnedApps.importFromDock()
        }
    }
}
