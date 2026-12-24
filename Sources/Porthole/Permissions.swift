import AppKit
import ApplicationServices

@MainActor
enum Permissions {
    /// Needed for both features.
    static var accessibility: Bool { AXIsProcessTrusted() }
    /// Needed only for the pictures. An app that is already open isn't told of a change.
    static var screen: Bool { CGPreflightScreenCaptureAccess() }

    static var needsSetup: Bool { !accessibility || (Settings.previews && !screen && !Settings.skipPictures) }

    static func askAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func askScreen() { CGRequestScreenCaptureAccess() }

    static func openSettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }
}
