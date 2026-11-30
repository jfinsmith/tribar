import AppKit
import Combine
import SwiftUI

/// Checks for new versions on a schedule, shows the update window, and runs the install.
public final class UpdateController: NSObject, ObservableObject, NSWindowDelegate {
    public static let shared = UpdateController()

    public enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case downloading(Double)
        case verifying
        case installing
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .verifying, .installing: return true
            default: return false
            }
        }
    }

    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var info: UpdateInfo?
    @Published public private(set) var lastCheck: Date?

    /// How often an automatic check runs while the app stays open.
    public static let interval: TimeInterval = 6 * 60 * 60
    private static let skippedKey = "updateSkippedVersion"
    private static let lastCheckKey = "updateLastCheck"
    private static let lastRunVersionKey = "lastRunVersion"
    private static let defaultRepository = "jfinsmith/tribar"

    private let settings = Settings.shared
    private var timer: Timer?
    private var updateWindow: NSWindow?
    private var whatsNewWindow: NSWindow?
    private var started = false

    private override init() {
        super.init()
        lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    // MARK: Where updates come from

    public var repository: String {
        (Bundle.main.infoDictionary?["TribarUpdateRepository"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? Self.defaultRepository
    }

    private var feedURL: URL {
        // The automated tests point the updater at a local feed.
        let environment = ProcessInfo.processInfo.environment
        if environment["TRIBAR_TEST_HOOKS"] == "1", let override = environment["TRIBAR_UPDATE_FEED"],
           let url = URL(string: override) {
            return url
        }
        return URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    public var releasesPage: URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    // MARK: Schedule

    /// Starts the schedule: one check shortly after launch, then one every six hours.
    public func start() {
        guard !started else { return }
        started = true
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue(force: true) }
    }

    /// Runs an automatic check when one is due. Looking once a minute, rather than setting a
    /// six-hour timer, keeps the schedule right across sleep.
    private func checkIfDue(force: Bool = false) {
        guard settings.autoUpdateCheck, !phase.isBusy, phase != .checking else { return }
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < Self.interval { return }
        check(userInitiated: false)
    }

    // MARK: Checking

    public func check(userInitiated: Bool) {
        guard !phase.isBusy, phase != .checking else {
            if userInitiated, info != nil { showUpdateWindow() }
            return
        }
        phase = .checking
        var request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tribar/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.finishCheck(data: data, response: response, error: error, userInitiated: userInitiated)
            }
        }.resume()
    }

    private func finishCheck(data: Data?, response: URLResponse?, error: Error?, userInitiated: Bool) {
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            // No release has been published yet.
            recordCheck()
            info = nil
            phase = .upToDate
            return
        }
        guard error == nil, let data, let release = try? UpdateLogic.parse(data) else {
            let reason = error?.localizedDescription ?? "the update server sent an unexpected answer"
            // A failed background check stays quiet and is simply tried again later.
            phase = userInitiated ? .failed("Could not check for updates: \(reason)") : .idle
            return
        }
        recordCheck()
        guard let update = UpdateLogic.update(from: release, current: AppInfo.version) else {
            info = nil
            phase = .upToDate
            return
        }
        info = update
        phase = .available
        let skipped = UserDefaults.standard.string(forKey: Self.skippedKey)
        if userInitiated || UpdateLogic.shouldOffer(update, skippedVersion: skipped) {
            showUpdateWindow()
        }
    }

    private func recordCheck() {
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: Self.lastCheckKey)
    }

    // MARK: The user's choices

    public func skipThisVersion() {
        if let info { UserDefaults.standard.set(info.version, forKey: Self.skippedKey) }
        updateWindow?.close()
    }

    public func remindLater() {
        updateWindow?.close()
    }

    public func openDownloadPage() {
        NSWorkspace.shared.open(info?.pageURL ?? releasesPage)
    }

    /// Downloads the update, checks it, swaps it in and restarts Tribar.
    public func install() {
        guard let info, !phase.isBusy else { return }
        phase = .downloading(0)
        UpdateInstaller.install(info, progress: { [weak self] step in
            switch step {
            case .downloading(let fraction): self?.phase = .downloading(fraction)
            case .verifying: self?.phase = .verifying
            case .installing: self?.phase = .installing
            }
        }, completion: { [weak self] result in
            switch result {
            case .success:
                // The helper script takes over once this process is gone.
                NSApp.terminate(nil)
            case .failure(let error):
                self?.phase = .failed(error.localizedDescription)
            }
        })
    }

    // MARK: Windows

    public var isUpdateWindowVisible: Bool { updateWindow?.isVisible ?? false }
    public var isWhatsNewVisible: Bool { whatsNewWindow?.isVisible ?? false }

    public func showUpdateWindow() {
        if updateWindow == nil {
            updateWindow = makeWindow(title: "Software Update", size: NSSize(width: 520, height: 440),
                                      content: UpdateView(controller: self))
        }
        present(updateWindow)
    }

    /// Shows what changed in the version that is running.
    public func showWhatsNew() {
        if whatsNewWindow == nil {
            whatsNewWindow = makeWindow(title: "What's New in Tribar", size: NSSize(width: 520, height: 480),
                                        content: WhatsNewView(version: AppInfo.version, notes: Self.bundledChangelog()))
        }
        present(whatsNewWindow)
    }

    /// Shows What's New once after the app changes version. A first install stays quiet.
    public func showWhatsNewIfUpdated() {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: Self.lastRunVersionKey)
        defaults.set(AppInfo.version, forKey: Self.lastRunVersionKey)
        guard let previous, previous != AppInfo.version,
              let old = AppVersion(previous), let new = AppVersion(AppInfo.version), new > old else { return }
        showWhatsNew()
    }

    private func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        window.contentView = NSHostingView(rootView: content)
        window.center()
        return window
    }

    private func present(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The release notes shipped inside the app, so What's New works offline.
    static func bundledChangelog() -> String {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    // MARK: Test support

    public var state: [String: Any] {
        var phaseName = "\(phase)"
        if case .failed(let message) = phase { phaseName = "failed: \(message)" }
        return [
            "phase": phaseName,
            "available": info?.version ?? "",
            "notes": info?.notes ?? "",
            "windowVisible": isUpdateWindowVisible,
            "whatsNewVisible": isWhatsNewVisible,
            "lastCheck": lastCheck.map { ISO8601DateFormatter().string(from: $0) } ?? "",
            "feed": feedURL.absoluteString,
        ]
    }
}
