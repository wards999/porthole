import AppKit
import ApplicationServices
import PortholeCore

/// Quits an app when the red button closes its last window.
///
/// It goes by the click rather than by windows disappearing, so an app that swaps its windows
/// around by itself, or a window closed with Command-W, is left alone.
@MainActor
final class CloseWatcher {
    private struct Closing {
        let app: NSRunningApplication
        let started = Date()
    }

    private var monitor: Any?
    private var closing: Closing?
    private var observer: AXObserver?
    private var checks: Task<Void, Never>?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] in self?.clicked($0) }
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        forget()
    }

    /// Runs for every click anywhere, so it gives up as early and cheaply as it can.
    private func clicked(_ event: NSEvent) {
        guard let point = event.cgEvent?.location else { return }
        let number = NSWindow.windowNumber(at: event.locationInWindow, belowWindowWithWindowNumber: 0)
        guard number > 0, let id = CGWindowID(exactly: number),
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), couldBeCloseButton(point, window: frame),
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let app = NSRunningApplication(processIdentifier: pid), mayQuit(app) else { return }

        let windows = AXUIElementCreateApplication(pid).elements(kAXWindowsAttribute)
        let hit = windows.filter {
            $0.element(kAXCloseButtonAttribute)?.frame?.contains(point) == true
        }
        if let window = hit.first(where: { Private.windowID($0) == id }) ?? hit.first {
            watch(window, of: app)
        } else if info[kCGWindowLayer as String] as? Int == 0, !windows.contains(where: { Private.windowID($0) == id }), !isOnScreen(id) {
            watch(nil, of: app) // A quick click can close the window before the app has said where its red button was.
        }
    }

    private func isOnScreen(_ id: CGWindowID) -> Bool {
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
        return info?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    private func mayQuit(_ app: NSRunningApplication) -> Bool {
        // Menu bar apps are meant to have no windows.
        app.activationPolicy == .regular && !app.isTerminated && !Settings.isExcluded(app.bundleIdentifier)
    }

    /// Call as the window's red button is pressed, without the window if it has already gone.
    func watch(_ window: AXUIElement?, of app: NSRunningApplication) {
        guard monitor != nil, mayQuit(app) else { return }
        forget()
        closing = Closing(app: app)

        // Tells us when the window goes, even if a "Save changes?" question comes first.
        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, _, me in
            guard let me else { return }
            MainActor.assumeIsolated { Unmanaged<CloseWatcher>.fromOpaque(me).takeUnretainedValue().check(after: [0.2]) }
        }
        if let window, AXObserverCreate(app.processIdentifier, callback, &made) == .success, let made {
            AXObserverAddNotification(made, window, kAXUIElementDestroyedNotification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
            observer = made
        }
        // Some apps only hide the window and never say so.
        check(after: [0.6, 1, 2])
    }

    private func forget() {
        checks?.cancel()
        checks = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        closing = nil
    }

    private func check(after delays: [Double]) {
        checks?.cancel()
        checks = Task { [weak self] in
            for delay in delays {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                guard self.hasNoWindows() else { continue }
                // Look twice: some apps close one window just before opening the next.
                try? await Task.sleep(for: .seconds(0.7))
                guard !Task.isCancelled, self.hasNoWindows(), let app = self.closing?.app else { continue }
                app.terminate() // The polite kind: the app can still ask about unsaved work.
                self.forget()
                return
            }
        }
    }

    private func hasNoWindows() -> Bool {
        // A click from minutes ago (say, a save question that was cancelled) no longer counts.
        guard let closing, Date().timeIntervalSince(closing.started) < 120, mayQuit(closing.app) else { return false }
        return openWindows(of: closing.app.processIdentifier)?.isEmpty == true
    }
}
