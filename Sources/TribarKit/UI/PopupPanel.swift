import AppKit
import SwiftUI

/// A glass popup that hangs off the taskbar: the clock's agenda, the Start menu, the
/// clipboard history. It takes the keyboard, and closes on Escape or a click elsewhere.
final class PopupPanel {
    private var panel: OverlayPanel?
    private var host: NSView?
    private var monitor: Any?
    private var resizeObserver: NSObjectProtocol?
    private var place: ((NSSize) -> NSPoint)?
    var onClose: (() -> Void)?

    var isOpen: Bool { panel?.isVisible ?? false }
    var frame: NSRect? { isOpen ? panel?.frame : nil }

    /// Shows `content`. `place` is given the content's size and returns where its bottom-left corner goes.
    func show<Content: View>(_ content: Content, cornerRadius: CGFloat = 20, place: @escaping (NSSize) -> NSPoint) {
        close(notify: false)
        if panel == nil {
            let panel = OverlayPanel(level: .popUpMenu, allowsKey: true)
            panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
            panel.hasShadow = true
            self.panel = panel
            // The content resizes its window from the top; put it back so the popup stays
            // attached to the taskbar as lists grow and shrink.
            resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel,
                                                                    queue: .main) { [weak self] _ in
                self?.reposition()
            }
        }
        let host = FirstMouseHostingView(rootView: content)
        self.host = host
        self.place = place
        panel?.contentView = GlassSurface.make(content: host, cornerRadius: cornerRadius)
        reposition()
        panel?.orderFrontRegardless()
        panel?.makeKey()
        // Content often settles a moment after it first appears (lists load, text wraps).
        for delay in [0.05, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isOpen else { return }
                self.reposition()
            }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close()
        }
    }

    func reposition() {
        guard let panel, let host, let place else { return }
        let size = host.fittingSize
        let target = NSRect(origin: place(size), size: size)
        if panel.frame != target { panel.setFrame(target, display: true) }
    }

    func close(notify: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let wasOpen = isOpen
        panel?.orderOut(nil)
        if wasOpen, notify { onClose?() }
    }
}
