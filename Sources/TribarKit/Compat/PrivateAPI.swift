import AppKit
import ApplicationServices

/// The compatibility layer: every private or fragile macOS call lives in this file.
///
/// Symbols are resolved at run time, so a call Apple removes switches one feature off
/// instead of stopping the app from launching. The window focus sequence and the remote
/// token layout follow the technique published in yabai (MIT licence, Åsmund Vikane).
public enum PrivateAPI {
    private static let skylight: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        _ = skylight
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias AXWindowFn = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias CaptureFn = @convention(c) (Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32) -> UnsafeRawPointer?
    private typealias SpacesForWindowsFn = @convention(c) (Int32, Int32, UnsafeRawPointer) -> UnsafeRawPointer?
    private typealias DisplaySpacesFn = @convention(c) (Int32) -> UnsafeRawPointer?
    private typealias PSNForPIDFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias SetFrontFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> Int32
    private typealias PostEventFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias SymbolicHotKeyFn = @convention(c) (Int32, Bool) -> Int32
    private typealias RemoteTokenFn = @convention(c) (UnsafeRawPointer) -> UnsafeRawPointer?

    private static let connectionFn = symbol("CGSMainConnectionID", as: ConnectionFn.self)
    private static let axWindowFn = symbol("_AXUIElementGetWindow", as: AXWindowFn.self)
    private static let captureFn = symbol("CGSHWCaptureWindowList", as: CaptureFn.self)
    private static let spacesForWindowsFn = symbol("CGSCopySpacesForWindows", as: SpacesForWindowsFn.self)
    private static let displaySpacesFn = symbol("CGSCopyManagedDisplaySpaces", as: DisplaySpacesFn.self)
    private static let psnForPIDFn = symbol("GetProcessForPID", as: PSNForPIDFn.self)
    private static let setFrontFn = symbol("_SLPSSetFrontProcessWithOptions", as: SetFrontFn.self)
    private static let postEventFn = symbol("SLPSPostEventRecordTo", as: PostEventFn.self)
    private static let symbolicHotKeyFn = symbol("CGSSetSymbolicHotKeyEnabled", as: SymbolicHotKeyFn.self)
    private static let remoteTokenFn = symbol("_AXUIElementCreateWithRemoteToken", as: RemoteTokenFn.self)

    /// Which capabilities resolved on this system, for the settings window and test dumps.
    public static var capabilities: [String: Bool] {
        [
            "windowID": axWindowFn != nil,
            "capture": captureFn != nil && connectionFn != nil,
            "spaces": spacesForWindowsFn != nil && displaySpacesFn != nil && connectionFn != nil,
            "focus": psnForPIDFn != nil && setFrontFn != nil && postEventFn != nil,
            "symbolicHotKeys": symbolicHotKeyFn != nil,
            "remoteElements": remoteTokenFn != nil,
            "showDesktop": dockNotificationFn != nil,
        ]
    }

    public static func connectionID() -> Int32? {
        connectionFn?()
    }

    /// The window server id behind an Accessibility window element.
    public static func windowID(of element: AXUIElement) -> UInt32? {
        guard let fn = axWindowFn else { return nil }
        var id: UInt32 = 0
        let status = fn(UnsafeRawPointer(Unmanaged.passUnretained(element).toOpaque()), &id)
        return status == 0 && id != 0 ? id : nil
    }

    /// A still image of one window, including windows that are minimized or on another Space.
    /// Needs Screen Recording permission; returns nil without it.
    public static func captureWindow(_ windowID: UInt32) -> CGImage? {
        guard let fn = captureFn, let cid = connectionID() else { return nil }
        var id = windowID
        // ignoreGlobalClipShape (1 << 11) | nominalResolution (1 << 9)
        guard let raw = fn(cid, &id, 1, (1 << 11) | (1 << 9)) else { return nil }
        let array = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as NSArray
        guard let first = array.firstObject else { return nil }
        let object = first as CFTypeRef
        guard CFGetTypeID(object) == CGImage.typeID else { return nil }
        return (object as! CGImage)
    }

    /// The Spaces a window belongs to. Empty when the call is unavailable.
    public static func spaces(forWindow windowID: UInt32) -> [UInt64] {
        guard let fn = spacesForWindowsFn, let cid = connectionID() else { return [] }
        let ids = [NSNumber(value: windowID)] as CFArray
        let raw = withExtendedLifetime(ids) {
            fn(cid, 7, UnsafeRawPointer(Unmanaged.passUnretained(ids).toOpaque()))
        }
        guard let raw else { return [] }
        let array = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as NSArray
        return array.compactMap { ($0 as? NSNumber)?.uint64Value }
    }

    /// One dictionary per display, describing its Spaces and the current one.
    public static func managedDisplaySpaces() -> [[String: Any]] {
        guard let fn = displaySpacesFn, let cid = connectionID(), let raw = fn(cid) else { return [] }
        let array = Unmanaged<CFArray>.fromOpaque(raw).takeRetainedValue() as NSArray
        return array.compactMap { $0 as? [String: Any] }
    }

    /// Brings one specific window of another app to the front, switching Space if needed.
    /// Returns false when the private calls are unavailable, so the caller can fall back.
    @discardableResult
    public static func focusWindow(pid: pid_t, windowID: UInt32) -> Bool {
        guard let getPSN = psnForPIDFn, let setFront = setFrontFn, let post = postEventFn else { return false }
        var psn: (UInt32, UInt32) = (0, 0)
        let ok: Bool = withUnsafeMutablePointer(to: &psn) { pointer -> Bool in
            let raw = UnsafeMutableRawPointer(pointer)
            guard getPSN(pid, raw) == 0 else { return false }
            _ = setFront(raw, windowID, 0x200) // kCPSUserGenerated
            var bytes = [UInt8](repeating: 0, count: 0xf8)
            bytes[0x04] = 0xf8
            bytes[0x3a] = 0x10
            withUnsafeBytes(of: windowID) { source in
                for index in 0..<4 { bytes[0x3c + index] = source[index] }
            }
            for index in 0x20..<0x30 { bytes[index] = 0xff }
            bytes[0x08] = 0x01
            _ = post(raw, &bytes)
            bytes[0x08] = 0x02
            _ = post(raw, &bytes)
            return true
        }
        return ok
    }

    private typealias DockNotificationFn = @convention(c) (UnsafeRawPointer, Int32) -> Void
    private static let dockNotificationFn = symbol("CoreDockSendNotification", as: DockNotificationFn.self)

    /// Toggles the system's Show Desktop: windows slide to the screen edges, and back again
    /// on the next call. Falls back to the Mission Control helper when the direct call is gone.
    @discardableResult
    public static func toggleShowDesktop() -> Bool {
        if let fn = dockNotificationFn {
            let name = "com.apple.showdesktop.awake" as CFString
            withExtendedLifetime(name) {
                fn(UnsafeRawPointer(Unmanaged.passUnretained(name).toOpaque()), 0)
            }
            return true
        }
        let helper = "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control"
        guard FileManager.default.isExecutableFile(atPath: helper) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["1"]
        return (try? process.run()) != nil
    }

    /// Turns a system keyboard shortcut on or off (1 and 2 are Cmd-Tab and Cmd-Shift-Tab).
    public static func setSymbolicHotKey(_ id: Int32, enabled: Bool) {
        _ = symbolicHotKeyFn?(id, enabled)
    }

    /// An Accessibility element addressed by its raw id inside another process. Used to find
    /// windows on other Spaces, which the normal window list leaves out.
    public static func remoteElement(pid: pid_t, elementID: UInt64) -> AXUIElement? {
        guard let fn = remoteTokenFn else { return nil }
        var token = Data(count: 20)
        token.withUnsafeMutableBytes { buffer in
            buffer.storeBytes(of: Int32(pid), toByteOffset: 0, as: Int32.self)
            buffer.storeBytes(of: Int32(0), toByteOffset: 4, as: Int32.self)
            buffer.storeBytes(of: Int32(0x636f_636f), toByteOffset: 8, as: Int32.self)
            buffer.storeBytes(of: elementID, toByteOffset: 12, as: UInt64.self)
        }
        let data = token as CFData
        let raw = withExtendedLifetime(data) {
            fn(UnsafeRawPointer(Unmanaged.passUnretained(data).toOpaque()))
        }
        guard let raw else { return nil }
        return Unmanaged<AXUIElement>.fromOpaque(raw).takeRetainedValue()
    }
}
