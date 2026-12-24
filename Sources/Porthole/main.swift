import AppKit

/// The short-lived copy that only checks for updates.
@MainActor
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { UpdateChecker.check() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let options = CommandLine.arguments
    let delegate: NSApplicationDelegate = options.contains(UpdateChecker.option) ? UpdateDelegate()
        : options.contains(SettingsDelegate.option) ? SettingsDelegate() : AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() } // The app itself doesn't keep its delegate alive.
}
