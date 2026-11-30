import SwiftUI
import AppKit

/// One background for every Tribar surface: Liquid Glass on macOS 26 and later, and the
/// behind-window blur before that. Both sample what is behind the panel, which a SwiftUI
/// material inside a transparent window does not.
enum GlassSurface {
    static func make(content: NSView, cornerRadius: CGFloat) -> NSView {
        content.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        if cornerRadius > 0 { effect.maskImage = roundedMask(radius: cornerRadius) }
        content.frame = effect.bounds
        effect.addSubview(content)
        return effect
    }

    /// Changes the corner radius of a surface made by `make`.
    static func setCornerRadius(_ radius: CGFloat, on surface: NSView) {
        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else if let effect = surface as? NSVisualEffectView {
            effect.maskImage = radius > 0 ? roundedMask(radius: radius) : nil
        }
    }

    /// A stretchable rounded rectangle, the documented way to round a visual effect view.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// An app icon drawn from `IconCache`, with a quiet placeholder until the bitmap is ready.
struct AppIcon: View {
    let source: IconCache.Source
    @ObservedObject private var cache = IconCache.shared

    init(pid: Int32) { source = .pid(pid) }
    init(bundleID: String) { source = .bundleID(bundleID) }
    init(path: String) { source = .path(path) }

    var body: some View {
        if let image = cache.image(source) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: proxy.size.width * 0.22, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
            }
        }
    }
}

/// A borderless panel that floats over other apps without taking them out of focus.
class OverlayPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    init(level: NSWindow.Level, allowsKey: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.allowsKey = allowsKey
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = !allowsKey
    }
}

/// Lets buttons respond to the first click even though the panel is not the key window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
