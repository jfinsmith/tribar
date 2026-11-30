import AppKit
import ApplicationServices

public enum Permissions {
    /// Required: without it the app cannot see or control other apps' windows.
    public static var accessibility: Bool {
        AXIsProcessTrusted()
    }

    /// Optional: adds window thumbnails. Everything works without it, using app icons.
    public static var screenRecording: Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    public static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    public static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
