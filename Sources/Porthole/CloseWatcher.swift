import AppKit
import ApplicationServices
import PortholeCore

/// Quits an app when the red button, or Command-W if that is turned on, closes its last window.
///
/// It goes by the click or key rather than by windows disappearing, so an app that swaps its
/// windows around by itself is left alone.
@MainActor
final class CloseWatcher {
    private struct Closing {
        let app: NSRunningApplication
        let window: CGWindowID?
        let byKey: Bool
        let started = Date()
    }

    private var monitor: Any?
    private var closing: Closing?
    private var observer: AXObserver?
    private var checks: Task<Void, Never>?
    private var judging: Task<Void, Never>?

    /// Waits for the button to be let go, and only while it is held.
    private var releaseMonitor: Any?
    private var released: CGPoint?
    private var pressed: CGRect?

    private var modifierMonitor: Any?
    /// Listens to the keyboard, and only while Command is held.
    private var keyMonitor: Any?
    /// What was in front as Command went down. By the time the W arrives the window can be gone.
    private var held: (pid: pid_t, window: CGWindowID)?

    func start(commandW: Bool) {
        if monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] in self?.clicked($0) }
        }
        if !commandW {
            stopKeys()
        } else if modifierMonitor == nil {
            modifierMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.modifiersChanged($0) }
        }
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        stopKeys()
        stopWaitingForRelease()
        judging?.cancel()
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

        waitForRelease()
        let ordinary = info[kCGWindowLayer as String] as? Int == 0
        if judge(point, id, ordinary, app) { return }
        judging?.cancel()
        judging = Task { [weak self] in // An app can be slow to answer the first time it is asked.
            for delay in [0.15, 0.35, 0.5, 1, 2] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, !self.judge(point, id, ordinary, app) else { return }
            }
            trace.debug("never learned what was clicked")
        }
    }

    /// Letting go somewhere else is how a person changes their mind, and leaves the window open.
    private func waitForRelease() {
        stopWaitingForRelease()
        released = nil
        pressed = nil
        releaseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self else { return }
            self.stopWaitingForRelease()
            self.released = event.cgEvent?.location
            if self.pressed != nil, !self.releasedOnButton { self.forget() }
        }
        // Already let go: too quick to have gone anywhere.
        if !CGEventSource.buttonState(.combinedSessionState, button: .left) { stopWaitingForRelease() }
    }

    private func stopWaitingForRelease() {
        releaseMonitor.map(NSEvent.removeMonitor)
        releaseMonitor = nil
    }

    /// True while the button is still held.
    private var releasedOnButton: Bool {
        guard let released, let pressed, !pressed.insetBy(dx: -2, dy: -2).contains(released) else { return true }
        trace.debug("click: let go elsewhere")
        return false
    }

    /// Whether the click was on a window's red button. False if the app hasn't said enough to tell.
    private func judge(_ point: CGPoint, _ id: CGWindowID, _ ordinary: Bool, _ app: NSRunningApplication) -> Bool {
        guard let windows = listedWindows(of: app.processIdentifier) else {
            trace.debug("click: no answer about windows")
            return false
        }
        let hit = windows.filter { $0.element(kAXCloseButtonAttribute)?.frame?.contains(point) == true }
        if let window = hit.first(where: { Private.windowID($0) == id }) ?? hit.first {
            trace.debug("click: red button")
            pressed = window.element(kAXCloseButtonAttribute)?.frame
            if releasedOnButton { watch(window, of: app) }
            return true
        }
        if let window = windows.first(where: { Private.windowID($0) == id }) {
            return window.element(kAXCloseButtonAttribute)?.frame != nil // It has a red button, and that wasn't it.
        }
        // A quick click can close the window before the app has said where its red button was.
        guard ordinary, !isOnScreen(id) else {
            trace.debug("click: window not listed yet")
            return false
        }
        trace.debug("click: window already gone")
        watch(nil, of: app)
        return true
    }

    // MARK: Command-W

    private func stopKeys() {
        modifierMonitor.map(NSEvent.removeMonitor)
        modifierMonitor = nil
        stopListening()
    }

    private func stopListening() {
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        held = nil
    }

    private func modifiersChanged(_ event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return stopListening() }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] in self?.typed($0) }
        if let app = NSWorkspace.shared.frontmostApplication, mayQuit(app), let window = frontWindow(of: app.processIdentifier) {
            held = (app.processIdentifier, window)
        }
    }

    private func typed(_ event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              event.characters?.lowercased() == "w",
              let app = NSWorkspace.shared.frontmostApplication, mayQuit(app) else { return }
        let pid = app.processIdentifier
        guard let id = frontWindow(of: pid) ?? (held?.pid == pid ? held?.window : nil) else { return }
        trace.debug("Command-W")
        judging?.cancel()
        watch(listedWindows(of: pid)?.first { Private.windowID($0) == id }, id, of: app, byKey: true)
    }

    // MARK: Afterwards

    private func isOnScreen(_ id: CGWindowID) -> Bool {
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
        return info?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    private func mayQuit(_ app: NSRunningApplication) -> Bool {
        // Menu bar apps are meant to have no windows. One that borrows a place in the Dock has given it back by the time this is asked again.
        app.activationPolicy == .regular && !app.isTerminated && !Settings.isExcluded(app.bundleIdentifier)
    }

    /// Call as the window's red button is pressed, without the window if it has already gone.
    func watch(_ window: AXUIElement?, _ id: CGWindowID? = nil, of app: NSRunningApplication, byKey: Bool = false) {
        guard monitor != nil, mayQuit(app) else { return }
        forget()
        closing = Closing(app: app, window: id ?? window.flatMap(Private.windowID), byKey: byKey)

        // Tells us when the window goes, even if a "Save changes?" question comes first.
        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, _, me in
            guard let me else { return }
            MainActor.assumeIsolated { Unmanaged<CloseWatcher>.fromOpaque(me).takeUnretainedValue().check(after: [0.2, 0.6, 1, 2]) }
        }
        if let window, AXObserverCreate(app.processIdentifier, callback, &made) == .success, let made {
            AXObserverAddNotification(made, window, kAXUIElementDestroyedNotification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
            observer = made
        }
        // Some apps only hide the window and never say so.
        check(after: [0.6, 1, 2, 3])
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
                guard !hasWebApps(app) else { trace.debug("kept for its web apps"); return self.forget() }
                guard !(Settings.keepMenuBarApps && hasMenuBarIcon(app.processIdentifier)) else {
                    trace.debug("kept for its place in the menu bar")
                    return self.forget()
                }
                trace.debug("quitting")
                app.terminate() // The polite kind: the app can still ask about unsaved work.
                self.forget()
                return
            }
            // Command-W often closes only a tab. That is over, unless the app is asking about unsaved work.
            guard let self, !Task.isCancelled, let closing = self.closing, closing.byKey, !isAsking(closing.app.processIdentifier) else { return }
            self.forget()
        }
    }

    private func hasNoWindows() -> Bool {
        // A click from minutes ago (say, a save question that was cancelled) no longer counts.
        guard let closing, Date().timeIntervalSince(closing.started) < 120, mayQuit(closing.app) else { return false }
        let windows = openWindows(of: closing.app.processIdentifier)
        trace.debug("left open: \(windows?.count ?? -1)")
        // Some apps' red button only minimizes, which still means the person is done with that window.
        return windows?.allSatisfy { $0.isMinimized && $0.id != nil && $0.id == closing.window } == true
            && !hasWindowOnScreen(closing.app.processIdentifier)
    }
}
