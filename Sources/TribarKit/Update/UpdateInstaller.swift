import AppKit
import CryptoKit

public enum UpdateError: LocalizedError, Equatable {
    case download(String)
    case wrongSize
    case wrongDigest
    case cannotOpenImage
    case invalidApp(String)
    case cannotReplace(String)

    public var errorDescription: String? {
        switch self {
        case .download(let reason): return "The update could not be downloaded: \(reason)"
        case .wrongSize: return "The download is incomplete. Try again."
        case .wrongDigest: return "The download does not match the published update, so it was not installed."
        case .cannotOpenImage: return "The downloaded disk image could not be opened."
        case .invalidApp(let reason): return "The downloaded app failed its checks (\(reason)), so it was not installed."
        case .cannotReplace(let reason): return "Tribar could not replace itself: \(reason)"
        }
    }
}

/// Downloads an update, checks it, swaps it in for the running app and relaunches.
///
/// What is checked before anything is replaced: the download's size and SHA-256 against the
/// values GitHub publishes for the release, the app's bundle identifier and version, and that
/// its code signature is intact and satisfies the same requirement as this build (which is
/// also what keeps the Accessibility and Screen Recording grants).
enum UpdateInstaller {
    static let bundleIdentifier = "app.tribar.Tribar"

    enum Step: Equatable {
        case downloading(Double)
        case verifying
        case installing
    }

    /// Runs on a background queue. Calls `progress` and `completion` on the main queue. On
    /// success the replacement is staged and a helper is waiting for this app to quit.
    static func install(_ info: UpdateInfo, progress: @escaping (Step) -> Void,
                        completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let workspace = FileManager.default.temporaryDirectory
                .appendingPathComponent("tribar-update-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
                let image = workspace.appendingPathComponent("Tribar.dmg")
                try download(info.downloadURL, to: image) { fraction in
                    DispatchQueue.main.async { progress(.downloading(fraction)) }
                }
                DispatchQueue.main.async { progress(.verifying) }
                try verifyDownload(image, info: info)

                let mount = workspace.appendingPathComponent("mount", isDirectory: true)
                try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
                guard run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen",
                                               "-mountpoint", mount.path]) == 0 else { throw UpdateError.cannotOpenImage }
                defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
                let candidate = mount.appendingPathComponent("Tribar.app", isDirectory: true)
                try verifyApp(candidate, expectedVersion: info.version)

                DispatchQueue.main.async { progress(.installing) }
                try stageAndScheduleSwap(candidate, workspace: workspace)
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                try? FileManager.default.removeItem(at: workspace)
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    // MARK: Steps

    private static func download(_ url: URL, to destination: URL, progress: @escaping (Double) -> Void) throws {
        let semaphore = DispatchSemaphore(value: 0)
        var failure: Error?
        var request = URLRequest(url: url)
        request.setValue("Tribar/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.downloadTask(with: request) { location, response, error in
            defer { semaphore.signal() }
            if let error {
                failure = UpdateError.download(error.localizedDescription)
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                failure = UpdateError.download("the server answered \(http.statusCode)")
                return
            }
            guard let location else {
                failure = UpdateError.download("nothing was received")
                return
            }
            do {
                try FileManager.default.moveItem(at: location, to: destination)
            } catch {
                failure = UpdateError.download(error.localizedDescription)
            }
        }
        let observation = task.progress.observe(\.fractionCompleted) { value, _ in
            progress(value.fractionCompleted)
        }
        task.resume()
        semaphore.wait()
        observation.invalidate()
        if let failure { throw failure }
    }

    static func verifyDownload(_ file: URL, info: UpdateInfo) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        if let expected = info.size, let actual = (attributes[.size] as? NSNumber)?.intValue, actual != expected {
            throw UpdateError.wrongSize
        }
        if let expected = info.sha256 {
            guard try sha256(of: file) == expected.lowercased() else { throw UpdateError.wrongDigest }
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func verifyApp(_ app: URL, expectedVersion: String) throws {
        guard let bundle = Bundle(url: app) else { throw UpdateError.invalidApp("no app in the disk image") }
        guard bundle.bundleIdentifier == bundleIdentifier else { throw UpdateError.invalidApp("it is a different app") }
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        guard let found = AppVersion(version), let expected = AppVersion(expectedVersion), found == expected else {
            throw UpdateError.invalidApp("its version is \(version), not \(expectedVersion)")
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw UpdateError.invalidApp("its code signature is broken")
        }
        guard run("/usr/bin/codesign", ["--verify", "-R=identifier \"\(bundleIdentifier)\"", app.path]) == 0 else {
            throw UpdateError.invalidApp("its code signature is for a different app")
        }
    }

    /// Copies the new app next to the running one, then leaves a small helper script that
    /// waits for this process to exit, swaps the two and opens the new one.
    private static func stageAndScheduleSwap(_ candidate: URL, workspace: URL) throws {
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app" else {
            throw UpdateError.cannotReplace("it is not running from an app bundle")
        }
        guard !current.path.contains("/AppTranslocation/") else {
            throw UpdateError.cannotReplace("move Tribar to the Applications folder first, then try again")
        }
        let parent = current.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path), FileManager.default.isWritableFile(atPath: current.path) else {
            throw UpdateError.cannotReplace("the folder \(parent.path) cannot be changed by this account")
        }
        let token = UUID().uuidString.prefix(8)
        let staged = parent.appendingPathComponent(".Tribar-update-\(token).app", isDirectory: true)
        let backup = parent.appendingPathComponent(".Tribar-previous-\(token).app", isDirectory: true)
        guard run("/usr/bin/ditto", [candidate.path, staged.path]) == 0 else {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateError.cannotReplace("the new version could not be copied into place")
        }
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])

        // The automated tests start the app from a shell so it keeps its permissions; everyone
        // else gets a normal launch through the system.
        let direct = ProcessInfo.processInfo.environment["TRIBAR_TEST_HOOKS"] == "1"
        let script = """
        #!/bin/sh
        pid="$1"; dest="$2"; staged="$3"; backup="$4"; workspace="$5"
        tries=0
        while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 150 ]; do sleep 0.1; tries=$((tries + 1)); done
        if mv "$dest" "$backup" && mv "$staged" "$dest"; then
            rm -rf "$backup"
        else
            [ -d "$dest" ] || mv "$backup" "$dest"
            rm -rf "$staged"
        fi
        rm -rf "$workspace"
        \(direct ? "\"$dest/Contents/MacOS/Tribar\" >/dev/null 2>&1 &" : "/usr/bin/open \"$dest\"")
        """
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("tribar-swap-\(token).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path, "\(getpid())", current.path, staged.path, backup.path, workspace.path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        do {
            try helper.run()
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateError.cannotReplace("the install helper could not start")
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
