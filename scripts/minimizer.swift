// A test app whose red button only minimizes, as some file managers' do. Takes the number of windows to open, and any of:
// "closes" (the red button really closes), "icon" (in the menu bar), "undocked" (no Dock icon),
// "borrows" (gives up its Dock icon as its window closes).
import AppKit

final class Minimizer: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [NSWindow] = []
    var icon: NSStatusItem?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("icon") {
            icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            icon?.button?.title = "Test"
        }
        for n in 1...max(1, CommandLine.arguments.compactMap(Int.init).first ?? 1) {
            let window = NSWindow(contentRect: CGRect(x: 100 + 40 * n, y: 400 - 40 * n, width: 500, height: 300),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Window \(n)"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            windows.append(window)
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if CommandLine.arguments.contains("closes") {
            if CommandLine.arguments.contains("borrows") { NSApp.setActivationPolicy(.accessory) }
            return true
        }
        sender.miniaturize(nil)
        return false
    }
}
let delegate = Minimizer()
NSApplication.shared.setActivationPolicy(CommandLine.arguments.contains("undocked") ? .accessory : .regular)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
