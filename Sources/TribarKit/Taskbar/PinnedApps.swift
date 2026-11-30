import AppKit

public struct PinnedApp: Identifiable, Equatable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public var isRunning: Bool
    public var badge: String?
}

public enum PinnedApps {
    /// Seeds the pins from the apps the user already keeps in the Dock.
    public static func importFromDock(limit: Int = 10) -> [String] {
        var result = ["com.apple.finder"]
        let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] ?? []
        for app in apps {
            guard let tile = app["tile-data"] as? [String: Any],
                  let bundleID = tile["bundle-identifier"] as? String,
                  !result.contains(bundleID) else { continue }
            result.append(bundleID)
            if result.count >= limit { break }
        }
        return result
    }

    /// Display names for bundle identifiers; apps that are not installed are left out.
    /// Asks a system service, so call it off the main thread.
    public static func names(for bundleIDs: [String]) -> [String: String] {
        var names: [String: String] = [:]
        for bundleID in bundleIDs {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            names[bundleID] = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return names
    }

    public static func resolve(_ bundleIDs: [String], names: [String: String], running: Set<String>,
                               badges: [String: String]) -> [PinnedApp] {
        bundleIDs.compactMap { bundleID in
            guard let name = names[bundleID] else { return nil }
            return PinnedApp(bundleID: bundleID, name: name, isRunning: running.contains(bundleID), badge: badges[bundleID])
        }
    }

    public static func launch(_ bundleID: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
