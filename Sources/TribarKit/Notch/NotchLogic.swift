import Foundation
import CoreGraphics

/// Pure geometry for the notch panel, kept free of AppKit so it can be unit tested.
/// Rectangles use AppKit screen coordinates: origin at the bottom left.
public enum NotchLogic {
    /// The notch's rectangle, or nil for a display without one. The areas left and right of
    /// the notch are what macOS reports as usable menu bar space on either side.
    public static func notchFrame(screen: CGRect, leftAreaWidth: CGFloat, rightAreaWidth: CGFloat,
                                  topInset: CGFloat) -> CGRect? {
        guard topInset > 0, leftAreaWidth > 0, rightAreaWidth > 0 else { return nil }
        let width = screen.width - leftAreaWidth - rightAreaWidth
        guard width > 20 else { return nil }
        return CGRect(x: screen.minX + leftAreaWidth, y: screen.maxY - topInset, width: width, height: topInset)
    }

    /// Where the open panel sits: centred on the notch, hanging from the top of the display.
    public static func panelFrame(notch: CGRect, screen: CGRect, contentHeight: CGFloat) -> CGRect {
        let width = min(max(notch.width + 300, 560), screen.width - 40)
        let height = notch.height + contentHeight
        var x = notch.midX - width / 2
        x = min(max(screen.minX + 20, x), screen.maxX - width - 20)
        return CGRect(x: x, y: screen.maxY - height, width: width, height: height)
    }

    /// The pointer counts as "at the notch" a few points around it, up to the top edge.
    public static func isAtNotch(_ point: CGPoint, notch: CGRect) -> Bool {
        point.x >= notch.minX - 6 && point.x <= notch.maxX + 6 && point.y >= notch.minY - 2
    }

    /// While files are dragged, the panel opens from a wider zone so it is easy to hit.
    public static func isInDropZone(_ point: CGPoint, notch: CGRect) -> Bool {
        abs(point.x - notch.midX) <= notch.width / 2 + 160 && point.y >= notch.minY - 70
    }

    /// Adds files to the shelf, skipping ones already there and keeping the newest forty.
    public static func adding(_ paths: [String], to shelf: [String], limit: Int = 40) -> [String] {
        var result = shelf
        for path in paths where !result.contains(path) { result.append(path) }
        return Array(result.suffix(limit))
    }
}
