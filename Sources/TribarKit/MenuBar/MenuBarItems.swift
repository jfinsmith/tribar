import AppKit
import ApplicationServices

/// One icon in the menu bar that belongs to another app or to the system.
public struct MenuBarEntry: Identifiable, Equatable {
    public var id: String
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var label: String
    /// Top-left global coordinates.
    public var frame: CGRect
}

/// Reads the menu bar's icons through Accessibility. Works the same on every macOS version
/// because each app still exposes its own icons under its "extras" menu bar.
enum MenuBarScanner {
    struct Result {
        var entries: [MenuBarEntry] = []
        var elements: [String: AXUIElement] = [:]
    }

    static func scan(apps: [(pid: pid_t, name: String, bundleID: String?)], ownPID: pid_t) -> Result {
        var result = Result()
        for app in apps where app.pid != ownPID {
            let element = AXUIElement.application(app.pid, timeout: 0.25)
            guard let extras = element.element("AXExtrasMenuBar") else { continue }
            var index = 0
            for item in menuExtras(under: extras, depth: 0) {
                guard let frame = item.frame, frame.width > 1, frame.height > 1 else { continue }
                let id = "\(app.pid)#\(index)"
                index += 1
                result.entries.append(MenuBarEntry(id: id, pid: app.pid, appName: app.name, bundleID: app.bundleID,
                                                   label: label(for: item, appName: app.name), frame: frame))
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

    private static func label(for item: AXUIElement, appName: String) -> String {
        let candidates = [item.string(kAXDescriptionAttribute), item.string(kAXTitleAttribute), item.string(kAXHelpAttribute)]
        let own = candidates.compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let own, own.count <= 40 else { return appName }
        return own == appName || appName.isEmpty ? own : "\(appName): \(own)"
    }
}

/// Pure rules for the count button.
public enum MenuBarLogic {
    /// Entries left of the divider are the hidden ones.
    public static func hidden(_ entries: [MenuBarEntry], dividerMinX: CGFloat) -> [MenuBarEntry] {
        entries.filter { $0.frame.maxX <= dividerMinX + 1 }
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
}
