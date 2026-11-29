import AppKit
import ApplicationServices

/// Reads notification badges from the Dock through Accessibility.
final class DockBadges {
    private let queue = DispatchQueue(label: "tribar.dock-badges", qos: .utility)
    private var timer: Timer?
    private(set) var badges: [String: String] = [:]
    var onChange: (() -> Void)?

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let pid = dock.processIdentifier
        queue.async {
            let result = Self.read(pid: pid)
            DispatchQueue.main.async {
                guard result != self.badges else { return }
                self.badges = result
                self.onChange?()
            }
        }
    }

    /// Bundle id to badge text, for every Dock item that currently shows a badge.
    static func read(pid: pid_t) -> [String: String] {
        let app = AXUIElement.application(pid, timeout: 0.5)
        var result: [String: String] = [:]
        for list in app.elements(kAXChildrenAttribute) {
            for item in list.elements(kAXChildrenAttribute) {
                guard let label = item.string("AXStatusLabel"), !label.isEmpty,
                      let url = item.url(kAXURLAttribute),
                      let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
                result[bundleID] = label
            }
        }
        return result
    }
}

/// Hides the real Dock while the taskbar replaces it, and puts it back exactly as it was.
public enum DockHider {
    private static let dockDomain = "com.apple.dock" as CFString
    private static let savedKey = "dockOriginalSettings"
    private static let hideDelay: Double = 1000

    public static var isHiddenByTribar: Bool {
        UserDefaults.standard.dictionary(forKey: savedKey) != nil
    }

    public static func hide() {
        guard !isHiddenByTribar else { return }
        var original: [String: Any] = [:]
        if let autohide = CFPreferencesCopyAppValue("autohide" as CFString, dockDomain) as? Bool {
            original["autohide"] = autohide
        }
        if let delay = CFPreferencesCopyAppValue("autohide-delay" as CFString, dockDomain) as? Double {
            original["autohide-delay"] = delay
        }
        UserDefaults.standard.set(original, forKey: savedKey)
        CFPreferencesSetAppValue("autohide" as CFString, NSNumber(value: true), dockDomain)
        CFPreferencesSetAppValue("autohide-delay" as CFString, NSNumber(value: hideDelay), dockDomain)
        CFPreferencesAppSynchronize(dockDomain)
        restartDock()
    }

    public static func restore() {
        guard let original = UserDefaults.standard.dictionary(forKey: savedKey) else { return }
        let autohide = original["autohide"] as? Bool
        let delay = original["autohide-delay"] as? Double
        let autohideValue: NSNumber? = autohide.map { NSNumber(value: $0) }
        let delayValue: NSNumber? = delay.map { NSNumber(value: $0) }
        CFPreferencesSetAppValue("autohide" as CFString, autohideValue, dockDomain)
        CFPreferencesSetAppValue("autohide-delay" as CFString, delayValue, dockDomain)
        CFPreferencesAppSynchronize(dockDomain)
        UserDefaults.standard.removeObject(forKey: savedKey)
        restartDock()
    }

    private static func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        try? process.run()
        process.waitUntilExit()
    }
}
