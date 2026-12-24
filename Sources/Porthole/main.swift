import AppKit

/// The short-lived copy that only checks for updates.
@MainActor
final class UpdateDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { UpdateChecker.check() }
}

let delegate: NSApplicationDelegate = CommandLine.arguments.contains(UpdateChecker.option) ? UpdateDelegate() : AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
