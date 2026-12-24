import AppKit
import ApplicationServices

@MainActor
enum Permissions {
    /// Needed for both features.
    static var accessibility: Bool { AXIsProcessTrusted() }
    /// Needed only for the pictures. macOS tells an app that is already open only after it is reopened.
    static var screen: Bool { CGPreflightScreenCaptureAccess() }

    static func allowAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func allowScreen() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
