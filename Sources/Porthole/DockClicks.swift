import AppKit
import ApplicationServices

/// Clicking the Dock icon of the app already in front minimizes its window, like the Windows taskbar.
///
/// It only listens, and only while the pointer is on an app's icon. The Dock still gets every click at once
/// and does what it always does, which for the app in front is nothing.
@MainActor
final class DockClicks {
    private var icon: DockIcon?
    private var monitor: Any?
    private var minimizing: Task<Void, Never>?

    func hover(_ icon: DockIcon?) {
        self.icon = icon
        if icon == nil {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        } else if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] in self?.pressed($0) }
        }
    }

    private func pressed(_ event: NSEvent) {
        minimizing?.cancel()
        let app = icon.map { AXUIElementCreateApplication($0.app.processIdentifier) }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
              let icon, let app, let point = event.cgEvent?.location, icon.element.frame?.contains(point) == true,
              app.value(kAXFrontmostAttribute) as? Bool == true, let window = target(icon.app, app) else { return }
        minimizing = Task {
            // A longer press opens the icon's menu, and a drag moves it.
            for _ in 0..<10 where NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .seconds(0.05)) }
            // The Dock tells the app about the click, and an app with nothing left open would bring the window back.
            try? await Task.sleep(for: .seconds(0.15))
            guard !Task.isCancelled, NSEvent.pressedMouseButtons & 1 == 0,
                  icon.element.frame?.contains(CGEvent(source: nil)?.location ?? point) == true else { return }
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Nil when everything is minimized already, so that the Dock's own click brings a window back.
    private func target(_ running: NSRunningApplication, _ app: AXUIElement) -> AXUIElement? {
        guard let windows = openWindows(of: running.processIdentifier)?.filter(\.isMain) else { return nil }
        if Settings.dockClick == .minimizeOnly, windows.count != 1 { return nil }
        let open = windows.filter { !$0.isMinimized }
        let focused = app.element(kAXFocusedWindowAttribute).flatMap(Private.windowID)
        return (open.first { $0.id != nil && $0.id == focused } ?? open.first { $0.element != nil })?.element
    }
}
