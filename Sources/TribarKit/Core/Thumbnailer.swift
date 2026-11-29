import AppKit
import Combine

/// One cache of window thumbnails, shared by the switcher and the taskbar previews.
/// Images are captured on demand, never as a continuous stream.
public final class Thumbnailer: ObservableObject {
    public static let shared = Thumbnailer()

    @Published public private(set) var images: [UInt32: CGImage] = [:]
    private let queue = DispatchQueue(label: "tribar.thumbnails", qos: .userInitiated)
    private var inFlight = Set<UInt32>()

    private init() {}

    /// False without Screen Recording permission; callers then show app icons.
    public var isAvailable: Bool {
        Permissions.screenRecording && (PrivateAPI.capabilities["capture"] ?? false)
    }

    public func refresh(_ ids: [UInt32], maxPixelWidth: CGFloat = 560) {
        guard isAvailable else { return }
        let wanted = ids.filter { !inFlight.contains($0) }
        guard !wanted.isEmpty else { return }
        wanted.forEach { inFlight.insert($0) }
        queue.async {
            for id in wanted {
                let image = PrivateAPI.captureWindow(id).flatMap { Self.downscale($0, maxPixelWidth: maxPixelWidth) }
                DispatchQueue.main.async {
                    self.inFlight.remove(id)
                    if let image { self.images[id] = image }
                }
            }
        }
    }

    public func prune(keeping ids: Set<UInt32>) {
        let stale = images.keys.filter { !ids.contains($0) }
        guard !stale.isEmpty else { return }
        for id in stale { images[id] = nil }
    }

    static func downscale(_ image: CGImage, maxPixelWidth: CGFloat) -> CGImage? {
        guard image.width > 1, image.height > 1 else { return nil }
        let scale = min(1, maxPixelWidth / CGFloat(image.width))
        if scale >= 1 { return image }
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}

/// App icons by process, cached.
public final class IconCache {
    public static let shared = IconCache()
    private var byPID: [Int32: NSImage] = [:]
    private var byBundle: [String: NSImage] = [:]

    public func icon(pid: Int32) -> NSImage {
        if let cached = byPID[pid] { return cached }
        let image = NSRunningApplication(processIdentifier: pid)?.icon
            ?? NSWorkspace.shared.icon(for: .application)
        byPID[pid] = image
        return image
    }

    public func icon(bundleID: String) -> NSImage {
        if let cached = byBundle[bundleID] { return cached }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: .application)
        }
        byBundle[bundleID] = image
        return image
    }

    public func forget(pid: Int32) {
        byPID[pid] = nil
    }
}
