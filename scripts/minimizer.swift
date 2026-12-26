// A test app whose red button only minimizes, as some file managers' do. Takes the number of windows to open.
import AppKit

final class Minimizer: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var windows: [NSWindow] = []
    func applicationDidFinishLaunching(_ notification: Notification) {
        for n in 1...max(1, CommandLine.arguments.compactMap(Int.init).first ?? 1) {
            let window = NSWindow(contentRect: CGRect(x: 100 + 40 * n, y: 400 - 40 * n, width: 500, height: 300),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Window \(n)"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.makeKeyAndOrderFront(nil)
            windows.append(window)
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender.miniaturize(nil); return false }
}
let delegate = Minimizer()
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
