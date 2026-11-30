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

    /// False without Screen Recording permission, or when the user switched thumbnails off;
    /// callers then show app icons and the screen is never captured.
    public var isAvailable: Bool {
        Settings.shared.useThumbnails && Permissions.screenRecording && (PrivateAPI.capabilities["capture"] ?? false)
    }

    /// Drops every captured image, for when thumbnails are switched off.
    public func clear() {
        images.removeAll()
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

/// App icons as plain bitmaps, prepared off the main thread.
///
/// Drawing an `NSImage` icon directly can make the main thread wait on the system's icon
/// service, which stalls for seconds when its cache is cold. Views therefore only ever draw
/// bitmaps from this cache, and show a placeholder until one is ready.
public final class IconCache: ObservableObject {
    public static let shared = IconCache()

    public enum Source: Hashable {
        case pid(Int32)
        case bundleID(String)
        /// The app or file at this path.
        case path(String)
    }

    /// Bumped whenever an icon becomes available, so views redraw.
    @Published public private(set) var revision = 0
    private var images: [Source: CGImage] = [:]
    private var pending = Set<Source>()
    private let queue = DispatchQueue(label: "tribar.icons", qos: .userInitiated)
    private static let pixels = 160

    /// The icon if it is ready. Otherwise starts preparing it and returns nil.
    public func image(_ source: Source) -> CGImage? {
        if let image = images[source] { return image }
        guard !pending.contains(source) else { return nil }
        pending.insert(source)
        queue.async {
            let image = Self.load(source)
            DispatchQueue.main.async {
                self.pending.remove(source)
                guard let image else { return }
                self.images[source] = image
                self.announce()
            }
        }
        return nil
    }

    private var announcing = false

    /// Tells views that new icons are ready. Icons often arrive in bursts (a list of eighty
    /// apps), and redrawing every icon on screen once per arrival would stall the app, so a
    /// burst is announced once.
    private func announce() {
        guard !announcing else { return }
        announcing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            self.announcing = false
            self.revision += 1
        }
    }

    public func forget(pid: Int32) {
        images[.pid(pid)] = nil
    }

    private static func load(_ source: Source) -> CGImage? {
        let icon: NSImage
        switch source {
        case .pid(let pid):
            let app = NSRunningApplication(processIdentifier: pid)
            if let url = app?.bundleURL {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                icon = app?.icon ?? NSWorkspace.shared.icon(for: .application)
            }
        case .path(let path):
            icon = NSWorkspace.shared.icon(forFile: path)
        case .bundleID(let bundleID):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                icon = NSWorkspace.shared.icon(for: .application)
            }
        }
        return render(icon, pixels: pixels)
    }

    private static func render(_ image: NSImage, pixels: Int) -> CGImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        let size = NSSize(width: pixels, height: pixels)
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
