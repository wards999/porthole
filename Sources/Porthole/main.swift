import AppKit

/// The short-lived copy that only checks for updates.
@MainActor
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { UpdateChecker.check() }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate: NSApplicationDelegate = CommandLine.arguments.contains(UpdateChecker.option) ? UpdateDelegate() : AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() } // The app itself doesn't keep its delegate alive.
}
