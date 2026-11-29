import AppKit
import ApplicationServices

/// One icon in the menu bar that belongs to another app or to the system.
public struct MenuBarEntry: Identifiable, Equatable {
    public var id: String
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var executablePath: String?
    public var label: String
    /// Top-left global coordinates.
    public var frame: CGRect

    public init(id: String, pid: Int32, appName: String, bundleID: String? = nil, executablePath: String? = nil,
                label: String, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.executablePath = executablePath
        self.label = label
        self.frame = frame
    }

    /// The name this app's icons are remembered under.
    public var appKey: String? { bundleID ?? executablePath }

    /// Every name macOS may list this app under.
    public var identities: Set<String> { Set([bundleID, executablePath].compactMap { $0 }) }
}

/// How icons are hidden on this version of macOS.
public enum MenuBarMode: String {
    /// macOS 26 and earlier: icons left of a divider are pushed off screen by widening it.
    case divider
    /// macOS 27 and later: the system's own per-app "Allow in the Menu Bar" switches.
    case systemSwitches

    public static var current: MenuBarMode {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? .systemSwitches : .divider
    }
}

struct MenuBarApp {
    var pid: pid_t
    var name: String
    var bundleID: String?
    var executablePath: String?
}

/// Reads the menu bar's icons through Accessibility. Works the same on every macOS version
/// because each app exposes its own icons under its "extras" menu bar, even while hidden.
enum MenuBarScanner {
    struct Result {
        var entries: [MenuBarEntry] = []
        var elements: [String: AXUIElement] = [:]
    }

    static func scan(apps: [MenuBarApp], ownPID: pid_t) -> Result {
        var result = Result()
        for app in apps where app.pid != ownPID {
            let element = AXUIElement.application(app.pid, timeout: 0.25)
            guard let extras = element.element("AXExtrasMenuBar") else { continue }
            var index = 0
            for item in menuExtras(under: extras, depth: 0) {
                let frame = item.frame ?? .zero
                // Items with no size are placeholders; hidden items keep their last size.
                guard frame.width > 1, frame.height > 1 else { continue }
                let id = "\(app.pid)#\(index)"
                index += 1
                result.entries.append(MenuBarEntry(id: id, pid: app.pid, appName: app.name, bundleID: app.bundleID,
                                                   executablePath: app.executablePath,
                                                   label: label(for: item, app: app), frame: frame))
                result.elements[id] = item
            }
        }
        result.entries.sort { $0.frame.minX < $1.frame.minX }
        return result
    }

    /// Menu bar items sit directly under the extras bar, or one level down inside a hosting view.
    private static func menuExtras(under element: AXUIElement, depth: Int) -> [AXUIElement] {
        var found: [AXUIElement] = []
        for child in element.elements(kAXChildrenAttribute) {
            if child.string(kAXRoleAttribute) == kAXMenuBarItemRole {
                found.append(child)
            } else if depth < 2 {
                found.append(contentsOf: menuExtras(under: child, depth: depth + 1))
            }
        }
        return found
    }

    private static func label(for item: AXUIElement, app: MenuBarApp) -> String {
        let candidates = [item.string(kAXDescriptionAttribute), item.string(kAXTitleAttribute), item.string(kAXHelpAttribute)]
        let own = candidates.compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return MenuBarLogic.label(itemText: own, appName: app.name, bundleID: app.bundleID)
    }
}

/// Pure rules for the count button.
public enum MenuBarLogic {
    /// Divider mode: entries left of the divider are the hidden ones.
    public static func hidden(_ entries: [MenuBarEntry], dividerMinX: CGFloat) -> [MenuBarEntry] {
        entries.filter { $0.frame.maxX <= dividerMinX + 1 }
    }

    /// System switches mode: entries of the apps the user chose to hide.
    public static func hidden(_ entries: [MenuBarEntry], hiddenApps: Set<String>) -> [MenuBarEntry] {
        entries.filter { entry in entry.appKey.map(hiddenApps.contains) ?? false }
    }

    /// System switches mode: one row per app that could be hidden, in menu bar order.
    public static func hideable(_ entries: [MenuBarEntry], hiddenApps: Set<String>,
                                tracked: (MenuBarEntry) -> Bool) -> [MenuBarEntry] {
        var seen = Set<String>()
        return entries.filter { entry in
            guard let key = entry.appKey, !hiddenApps.contains(key), !seen.contains(key), tracked(entry) else { return false }
            seen.insert(key)
            return true
        }
    }

    public static func filter(_ entries: [MenuBarEntry], query: String) -> [MenuBarEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.appName.localizedCaseInsensitiveContains(query)
        }
    }

    /// The divider's width while hiding: wide enough to push every icon off the widest display.
    public static func collapsedLength(widestScreen: CGFloat) -> CGFloat {
        max(500, min(widestScreen * 2, 10_000))
    }

    /// The name shown for an icon: the app's name, plus the icon's own description when it adds something.
    public static func label(itemText: String?, appName: String, bundleID: String?) -> String {
        let text = itemText?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty, text.count <= 40 else { return appName.isEmpty ? "Menu bar icon" : appName }
        if appName.isEmpty || text == appName { return text }
        // System icons (Clock, Wi-Fi) read better without the name of the process that draws them.
        if bundleID?.hasPrefix("com.apple.") == true { return text }
        return "\(appName): \(text)"
    }
}
