import AppKit
import ApplicationServices

/// The short-lived copy that only checks for updates.
@MainActor
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { UpdateChecker.check() }
}

if CommandLine.arguments.contains(SetupDelegate.check) { exit((AXIsProcessTrusted() ? 1 : 0) + (CGPreflightScreenCaptureAccess() ? 2 : 0)) }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let options = CommandLine.arguments
    let delegate: NSApplicationDelegate = options.contains(UpdateChecker.option) ? UpdateDelegate()
        : options.contains(SettingsDelegate.option) ? SettingsDelegate()
        : options.contains(SetupDelegate.option) ? SetupDelegate() : AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() } // The app itself doesn't keep its delegate alive.
}
