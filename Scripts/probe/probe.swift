// Environment probe: reports what a machine lets Tribar do. Run in CI and locally.
import AppKit
import ApplicationServices
import CoreGraphics

func line(_ k: String, _ v: Any) { print("\(k): \(v)") }

let v = ProcessInfo.processInfo.operatingSystemVersion
line("os", "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
line("axTrusted", AXIsProcessTrusted())
line("screenCapturePreflight", CGPreflightScreenCaptureAccess())
line("screens", NSScreen.screens.map { "\($0.frame) visible=\($0.visibleFrame)" })

let handle = dlopen(nil, RTLD_NOW)
_ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
for s in ["CGSMainConnectionID", "CGSCopyManagedDisplaySpaces", "CGSCopySpacesForWindows",
          "CGSHWCaptureWindowList", "_AXUIElementGetWindow", "_SLPSSetFrontProcessWithOptions",
          "SLPSPostEventRecordTo", "CGSSetSymbolicHotKeyEnabled", "GetProcessForPID",
          "CGSManagedDisplayGetCurrentSpace", "SLSMainConnectionID", "_AXUIElementCreateWithRemoteToken",
          "CGSGetActiveSpace", "CGSCopyWindowsWithOptionsAndTags"] {
    line("sym \(s)", dlsym(handle, s) != nil)
}

let opts: CGWindowListOption = [.optionAll]
let wins = (CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]]) ?? []
line("windowCountAll", wins.count)
var byLayer: [Int: Int] = [:]
for w in wins { byLayer[(w[kCGWindowLayer as String] as? Int) ?? -1, default: 0] += 1 }
line("byLayer", byLayer.sorted { $0.key < $1.key })
for w in wins where ((w[kCGWindowLayer as String] as? Int) ?? 0) == 25 || ((w[kCGWindowLayer as String] as? Int) ?? 0) == 24 {
    line(" menubar-level window", "owner=\(w[kCGWindowOwnerName as String] ?? "?") name=\(w[kCGWindowName as String] ?? "?") bounds=\(w[kCGWindowBounds as String] ?? "?") layer=\(w[kCGWindowLayer as String] ?? "?")")
}
for w in wins where ((w[kCGWindowLayer as String] as? Int) ?? -1) == 0 {
    line(" normal window", "owner=\(w[kCGWindowOwnerName as String] ?? "?") name=\(w[kCGWindowName as String] ?? "nil") onscreen=\(w[kCGWindowIsOnscreen as String] ?? "nil") bounds=\(w[kCGWindowBounds as String] ?? "?")")
}

func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var out: AnyObject?
    let err = AXUIElementCopyAttributeValue(e, a as CFString, &out)
    return err == .success ? out : nil
}
func attrNames(_ e: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyAttributeNames(e, &names)
    return (names as? [String]) ?? []
}
func describe(_ e: AXUIElement) -> String {
    let role = attr(e, "AXRole") as? String ?? "?"
    let sub = attr(e, "AXSubrole") as? String ?? ""
    let title = attr(e, "AXTitle") as? String ?? ""
    let desc = attr(e, "AXDescription") as? String ?? ""
    let ident = attr(e, "AXIdentifier") as? String ?? ""
    var frame = ""
    if let p = attr(e, "AXPosition"), let s = attr(e, "AXSize") {
        var pt = CGPoint.zero; var sz = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
        frame = "(\(Int(pt.x)),\(Int(pt.y)) \(Int(sz.width))x\(Int(sz.height)))"
    }
    return "\(role)/\(sub) title='\(title)' desc='\(desc)' id='\(ident)' \(frame)"
}
func dump(_ e: AXUIElement, depth: Int, max: Int) {
    print(String(repeating: "  ", count: depth) + describe(e))
    guard depth < max, let kids = attr(e, "AXChildren") as? [AXUIElement] else { return }
    for k in kids.prefix(40) { dump(k, depth: depth + 1, max: max) }
}

print("--- running apps")
for app in NSWorkspace.shared.runningApplications {
    let name = app.localizedName ?? "?"
    let el = AXUIElementCreateApplication(app.processIdentifier)
    let extras = attr(el, "AXExtrasMenuBar")
    let windows = attr(el, "AXWindows") as? [AXUIElement]
    if extras != nil || (windows?.count ?? 0) > 0 || app.activationPolicy == .regular {
        print("app \(name) pid=\(app.processIdentifier) bundle=\(app.bundleIdentifier ?? "?") policy=\(app.activationPolicy.rawValue) axWindows=\(windows?.count ?? -1) extras=\(extras != nil)")
    }
    if let extras { dump(extras as! AXUIElement, depth: 1, max: 3) }
    if name == "MenuBarAgent" || name == "Dock" {
        print(" attrs: \(attrNames(el))")
        if let ws = windows { for w in ws.prefix(4) { dump(w, depth: 1, max: name == "Dock" ? 1 : 4) } }
        if name == "Dock", let kids = attr(el, "AXChildren") as? [AXUIElement] {
            for k in kids.prefix(3) { dump(k, depth: 1, max: 2) }
        }
    }
}

let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                            eventsOfInterest: CGEventMask(mask),
                            callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil)
line("activeEventTap", tap != nil)
line("dockAutohide", UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "autohide") ?? "unset")
