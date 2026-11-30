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

/// User settings, stored in UserDefaults.
public final class Settings: ObservableObject {
    public static let shared = Settings()
    private let defaults = UserDefaults.standard

    @Published public var switcherEnabled: Bool { didSet { defaults.set(switcherEnabled, forKey: Key.switcherEnabled) } }
    @Published public var taskbarEnabled: Bool { didSet { defaults.set(taskbarEnabled, forKey: Key.taskbarEnabled) } }
    @Published public var menuBarEnabled: Bool { didSet { defaults.set(menuBarEnabled, forKey: Key.menuBarEnabled) } }
    @Published public var switcherShortcut: SwitcherShortcut { didSet { defaults.set(switcherShortcut.rawValue, forKey: Key.switcherShortcut) } }
    @Published public var switcherAllSpaces: Bool { didSet { defaults.set(switcherAllSpaces, forKey: Key.switcherAllSpaces) } }
    @Published public var taskbarHideDock: Bool { didSet { defaults.set(taskbarHideDock, forKey: Key.taskbarHideDock) } }
    @Published public var taskbarKeepWindowsClear: Bool { didSet { defaults.set(taskbarKeepWindowsClear, forKey: Key.taskbarKeepWindowsClear) } }
    @Published public var taskbarAllSpaces: Bool { didSet { defaults.set(taskbarAllSpaces, forKey: Key.taskbarAllSpaces) } }
    @Published public var autoUpdateCheck: Bool { didSet { defaults.set(autoUpdateCheck, forKey: Key.autoUpdateCheck) } }
    @Published public var pinnedBundleIDs: [String] { didSet { defaults.set(pinnedBundleIDs, forKey: Key.pinnedBundleIDs) } }

    private enum Key {
        static let switcherEnabled = "switcherEnabled"
        static let taskbarEnabled = "taskbarEnabled"
        static let menuBarEnabled = "menuBarEnabled"
        static let switcherShortcut = "switcherShortcut"
        static let switcherAllSpaces = "switcherAllSpaces"
        static let taskbarHideDock = "taskbarHideDock"
        static let taskbarKeepWindowsClear = "taskbarKeepWindowsClear"
        static let taskbarAllSpaces = "taskbarAllSpaces"
        static let pinnedBundleIDs = "pinnedBundleIDs"
        static let autoUpdateCheck = "autoUpdateCheck"
    }

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Key.switcherEnabled: true,
            Key.taskbarEnabled: true,
            Key.menuBarEnabled: true,
            Key.switcherShortcut: SwitcherShortcut.optionTab.rawValue,
            Key.switcherAllSpaces: true,
            Key.taskbarHideDock: false,
            Key.taskbarKeepWindowsClear: true,
            Key.taskbarAllSpaces: false,
            Key.autoUpdateCheck: true,
        ])
        switcherEnabled = defaults.bool(forKey: Key.switcherEnabled)
        taskbarEnabled = defaults.bool(forKey: Key.taskbarEnabled)
        menuBarEnabled = defaults.bool(forKey: Key.menuBarEnabled)
        switcherShortcut = SwitcherShortcut(rawValue: defaults.string(forKey: Key.switcherShortcut) ?? "") ?? .optionTab
        switcherAllSpaces = defaults.bool(forKey: Key.switcherAllSpaces)
        taskbarHideDock = defaults.bool(forKey: Key.taskbarHideDock)
        taskbarKeepWindowsClear = defaults.bool(forKey: Key.taskbarKeepWindowsClear)
        taskbarAllSpaces = defaults.bool(forKey: Key.taskbarAllSpaces)
        autoUpdateCheck = defaults.bool(forKey: Key.autoUpdateCheck)
        if let saved = defaults.stringArray(forKey: Key.pinnedBundleIDs) {
            pinnedBundleIDs = saved
        } else {
            pinnedBundleIDs = PinnedApps.importFromDock()
        }
    }
}
