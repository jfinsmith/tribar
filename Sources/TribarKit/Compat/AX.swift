import AppKit
import ApplicationServices

/// Small typed wrappers over the Accessibility C API.
public extension AXUIElement {
    static func application(_ pid: pid_t, timeout: Float = 0.4) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, timeout)
        return element
    }

    func raw(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        return status == .success ? value : nil
    }

    func string(_ attribute: String) -> String? {
        raw(attribute) as? String
    }

    func bool(_ attribute: String) -> Bool? {
        (raw(attribute) as? NSNumber)?.boolValue
    }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = raw(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func elements(_ attribute: String) -> [AXUIElement] {
        guard let value = raw(attribute), CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        let array = value as! NSArray
        var result: [AXUIElement] = []
        result.reserveCapacity(array.count)
        for item in array {
            let object = item as CFTypeRef
            if CFGetTypeID(object) == AXUIElementGetTypeID() {
                result.append(object as! AXUIElement)
            }
        }
        return result
    }

    /// Like `elements`, but also reports why the read failed, so callers can tell "this app
    /// has no windows" from "this app did not answer".
    func elementsResult(_ attribute: String) -> (error: AXError, elements: [AXUIElement]) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return (status, []) }
        let array = value as! NSArray
        var result: [AXUIElement] = []
        result.reserveCapacity(array.count)
        for item in array {
            let object = item as CFTypeRef
            if CFGetTypeID(object) == AXUIElementGetTypeID() {
                result.append(object as! AXUIElement)
            }
        }
        return (status, result)
    }

    func point(_ attribute: String) -> CGPoint? {
        guard let value = raw(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    func size(_ attribute: String) -> CGSize? {
        guard let value = raw(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    func url(_ attribute: String) -> URL? {
        raw(attribute) as? URL
    }

    /// Position and size in global coordinates with the origin at the top left of the main display.
    var frame: CGRect? {
        guard let origin = point(kAXPositionAttribute), let size = size(kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    @discardableResult
    func set(_ attribute: String, bool value: Bool) -> Bool {
        AXUIElementSetAttributeValue(self, attribute as CFString, value ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    @discardableResult
    func set(position: CGPoint) -> Bool {
        var point = position
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, value) == .success
    }

    @discardableResult
    func set(size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, value) == .success
    }

    func performRaw(_ action: String) -> AXError {
        AXUIElementPerformAction(self, action as CFString)
    }

    @discardableResult
    func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(self, action as CFString) == .success
    }
}

/// Screen geometry helpers. Accessibility and the window server measure from the top left of
/// the main display; AppKit measures from its bottom left.
public enum ScreenGeometry {
    public static var mainHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    public static func topLeftRect(fromCocoa rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func cocoaRect(fromTopLeft rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func cocoaPoint(fromTopLeft point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }
}
