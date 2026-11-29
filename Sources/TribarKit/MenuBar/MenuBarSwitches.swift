import AppKit

/// Shows and hides other apps' menu bar icons on macOS 27 through System Settings' own
/// "Allow in the Menu Bar" switches, which the system applies within a second.
///
/// The switches live in a file inside a protected container. macOS lets Tribar use that one
/// file once the user picks it in an Open panel (or grants Full Disk Access). The approach
/// follows the Chest project (https://github.com/boringbar/chest, MIT licence).
enum MenuBarSwitches {
    private static let key = "trackedApplications" as CFString
    private static let bookmarkKey = "menuBarSwitchesBookmark"
    static let fileURL = URL(fileURLWithPath: NSHomeDirectory()
        + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
    /// An absolute path makes CFPreferences use that very file. The write still goes through
    /// the preferences daemon, which tells the menu bar about it.
    private static var domain: CFString {
        fileURL.deletingPathExtension().path as CFString
    }

    static var fileExists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static var hasAccess: Bool {
        let descriptor = Darwin.open(fileURL.path, O_RDONLY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    /// Renews access from the bookmark saved when the user picked the file. Call at launch.
    static func restoreAccess() {
        guard !hasAccess, let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return }
        _ = url.startAccessingSecurityScopedResource()
        if stale { saveBookmark(url) }
    }

    /// Asks the user to pick the switches file. Only that file can be chosen.
    static func requestAccess(completion: @escaping (Bool) -> Void) {
        let panel = NSOpenPanel()
        let delegate = OnlyThisFile(fileURL)
        panel.delegate = delegate
        panel.directoryURL = fileURL
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Select \(fileURL.lastPathComponent) and click Allow. This lets Tribar use macOS's own menu bar switches. It can open no other file in this folder."
        panel.prompt = "Allow"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            withExtendedLifetime(delegate) {}
            if response == .OK, let url = panel.url { saveBookmark(url) }
            completion(hasAccess)
        }
    }

    private static func saveBookmark(_ url: URL) {
        guard let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                                               relativeTo: nil) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    static func load() -> [Any]? {
        // The system adds entries while Tribar runs, so always read a fresh copy: writing a
        // stale list back would drop them.
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard let data = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Data else {
            return nil
        }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [Any]
    }

    private static func store(_ list: [Any]) {
        guard let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) else { return }
        CFPreferencesSetValue(key, data as CFData, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    enum Outcome: Equatable {
        case done
        /// macOS has not listed this app yet, so it has no switch to flip.
        case untracked
        case noAccess
    }

    /// Shows (`allowed`) or hides one app's icons. `identities` are the names the app may be
    /// listed under: its bundle identifier and its executable's path.
    @discardableResult
    static func set(_ allowed: Bool, for identities: Set<String>) -> Outcome {
        guard hasAccess else { return .noAccess }
        guard let list = load() else { return .untracked }
        let result = AllowList.setting(allowed, for: identities, in: list)
        if result.changed { store(result.list) }
        return result.found ? .done : .untracked
    }

    /// Whether the app has a switch, and what it says. nil when macOS has not listed the app.
    static func isAllowed(_ identities: Set<String>) -> Bool? {
        load().flatMap { AllowList.isAllowed(identities, in: $0) }
    }

    static func entries() -> [AllowList.Entry] {
        load().map(AllowList.entries(in:)) ?? []
    }
}

/// Enables only one file in an Open panel, and the folders on the way to it.
private final class OnlyThisFile: NSObject, NSOpenSavePanelDelegate {
    private let path: String

    init(_ url: URL) {
        path = url.standardizedFileURL.path
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let candidate = url.standardizedFileURL.path
        return candidate == path || path.hasPrefix(candidate + "/")
    }
}
