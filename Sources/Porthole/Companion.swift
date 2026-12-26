import AppKit

/// A second copy of the app that shows one window and quits when it closes, so the one in the menu
/// bar never has to hold any of it in memory.
@MainActor
final class Companion {
    static let settings = Companion(SettingsDelegate.option)
    static let setup = Companion(SetupDelegate.option)

    /// Sent when a window that is already open is asked for again.
    static let show = Notification.Name("io.github.wards999.porthole.show")

    private let option: String
    private var running: NSRunningApplication?

    private init(_ option: String) { self.option = option }

    func open() {
        if let running, !running.isTerminated {
            DistributedNotificationCenter.default().postNotificationName(Self.show, object: option, userInfo: nil, deliverImmediately: true)
            return
        }
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.arguments = [option]
        options.addsToRecentItems = false
        Task {
            do { running = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) } catch { NSSound.beep() }
        }
    }

    func close() { running?.terminate() }
}

/// Puts a window in front of every other app's. macOS turns down an app that asks to come forward by itself while
/// another is in use, even when it was opened from the menu bar a moment ago.
@MainActor
func comeForward(_ window: NSWindow) {
    NSApp.unhide(nil)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    Task {
        // Asked too soon after opening, macOS ignores even this, so ask until it has happened.
        for _ in 0..<20 {
            window.orderFrontRegardless()
            if let id = CGWindowID(exactly: window.windowNumber) { _ = Private.bringForward(id, pid: ProcessInfo.processInfo.processIdentifier) }
            NSApp.activate()
            try? await Task.sleep(for: .seconds(0.1))
            if NSApp.isActive && window.isKeyWindow || !window.isVisible { return }
        }
    }
}

/// The menus a window needs for its usual shortcuts.
@MainActor
func companionMenu(closing: String) -> NSMenu {
    let app = NSMenu()
    app.addItem(withTitle: "Hide", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(withTitle: closing, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let window = NSMenu(title: "Window")
    window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    let bar = NSMenu()
    for menu in [app, window] {
        let item = NSMenuItem()
        item.submenu = menu
        bar.addItem(item)
    }
    return bar
}

/// Waits for the listed processes to go, then opens the app. macOS can turn that down while it is still catching
/// up with the old copy going, so this looks for the new one and asks again until it is there and stays.
private let reopening = #"""
old="$1"; app="$2"; shift 2
for p; do while kill -0 "$p" 2>/dev/null; do sleep 0.2; done; done
[ -z "$old" ] || /bin/rm -rf "$old"
for try in 1 2 3 4 5 6 7 8 9 10; do
  /usr/bin/open "$app"
  seen=0
  for look in 1 2 3 4 5 6 7 8; do
    sleep 0.5
    if /bin/ps -axo comm= | /usr/bin/grep -qF "$app/Contents/MacOS/"; then seen=$((seen + 1)); else seen=0; fi
    [ "$seen" = 4 ] && exit 0
  done
done
"""#

/// Quits every other copy. A small shell waits for them and this one, then opens the app again.
@MainActor
func reopenPorthole(deleting old: URL? = nil) throws {
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        .filter { $0.processIdentifier != me }
    let shell = Process()
    shell.executableURL = URL(filePath: "/bin/sh")
    shell.arguments = ["-c", reopening, "sh", old?.path ?? "", Bundle.main.bundleURL.path, String(me)]
        + others.map { String($0.processIdentifier) }
    try shell.run()
    others.forEach { $0.terminate() }
}
