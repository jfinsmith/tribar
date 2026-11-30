import AppKit
import CoreServices

/// The apps installed on this Mac and how much each is used.
final class AppCatalog: ObservableObject {
    static let shared = AppCatalog()
    @Published private(set) var apps: [AppEntry] = []

    private static let countsKey = "startActivationCounts"
    private var activations: [String: Int]
    private var systemCounts: [String: Double] = [:]
    private var found: [AppEntry] = []
    private var observer: NSObjectProtocol?
    private var lastScan = Date.distantPast
    private var scanning = false

    private init() {
        activations = (UserDefaults.standard.dictionary(forKey: Self.countsKey) as? [String: Int]) ?? [:]
    }

    /// Starts counting which apps you bring forward, and reads the installed apps.
    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let bundleID = app.bundleIdentifier, app.activationPolicy == .regular else { return }
                self?.record(bundleID)
            }
        refresh()
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    private func record(_ bundleID: String) {
        activations[bundleID, default: 0] += 1
        UserDefaults.standard.set(activations, forKey: Self.countsKey)
        rescore()
    }

    /// Re-reads the installed apps, at most once a minute.
    func refresh(force: Bool = false) {
        guard !scanning, force || Date().timeIntervalSince(lastScan) > 60 else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let (entries, counts) = Self.scan()
            DispatchQueue.main.async {
                self.scanning = false
                self.lastScan = Date()
                self.found = entries
                self.systemCounts = counts
                self.rescore()
            }
        }
    }

    private func rescore() {
        let scored = found.map { app -> AppEntry in
            var app = app
            app.score = StartLogic.score(systemUseCount: systemCounts[app.path] ?? 0,
                                         activations: app.bundleID.flatMap { activations[$0] } ?? 0)
            return app
        }
        if scored != apps { apps = scored }
    }

    /// Looks for apps in the usual folders, one level of subfolders deep.
    private static func scan() -> ([AppEntry], [String: Double]) {
        let home = NSHomeDirectory()
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/Applications/Utilities", home + "/Applications", "/System/Library/CoreServices/Applications"]
        let manager = FileManager.default
        var paths: [String] = []
        for root in roots {
            for item in (try? manager.contentsOfDirectory(atPath: root)) ?? [] where !item.hasPrefix(".") {
                let path = root + "/" + item
                if item.hasSuffix(".app") {
                    paths.append(path)
                } else if root != "/System/Applications" || item != "Utilities" {
                    for inner in (try? manager.contentsOfDirectory(atPath: path)) ?? [] where inner.hasSuffix(".app") {
                        paths.append(path + "/" + inner)
                    }
                }
            }
        }
        paths.append("/System/Library/CoreServices/Finder.app")
        var entries: [AppEntry] = []
        var counts: [String: Double] = [:]
        for path in paths {
            let bundle = Bundle(path: path)
            // Helpers that never show in the Dock are not something to launch from a menu.
            if (bundle?.object(forInfoDictionaryKey: "LSUIElement") as? Bool) == true { continue }
            if (bundle?.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool) == true { continue }
            let name = manager.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            entries.append(AppEntry(name: name, path: path, bundleID: bundle?.bundleIdentifier))
            if let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
               let count = MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? NSNumber {
                counts[path] = count.doubleValue
            }
        }
        return (StartLogic.deduplicated(entries), counts)
    }

    func launch(_ app: AppEntry) {
        if let bundleID = app.bundleID { record(bundleID) }
        DispatchQueue.global(qos: .userInitiated).async {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
