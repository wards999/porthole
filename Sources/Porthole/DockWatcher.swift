import AppKit
import ApplicationServices
import PortholeCore

/// A running app's icon in the Dock.
struct DockIcon {
    let app: NSRunningApplication
    let element: AXUIElement
    let edge: DockEdge
}

/// Hears from the Dock itself which icon the pointer is on, so nothing runs while the Dock isn't in use.
@MainActor
final class DockWatcher {
    var onHover: (DockIcon?) -> Void = { _ in }

    private var list: AXUIElement?
    private var observer: AXObserver?
    private var exit: DispatchSourceProcess?
    private var attaching: Task<Void, Never>?
    private var settling: Task<Void, Never>?
    private var told: DockIcon?

    func start() {
        guard observer == nil, attaching == nil else { return }
        attaching = Task { [weak self] in
            // The Dock may still be starting, at login or after a restart.
            for _ in 0..<15 {
                guard !Task.isCancelled, let self else { return }
                if self.attach() { break }
                try? await Task.sleep(for: .seconds(2))
            }
            if !Task.isCancelled { self?.attaching = nil }
        }
    }

    func stop() {
        attaching?.cancel()
        attaching = nil
        settling?.cancel()
        settling = nil
        told = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        list = nil
        exit?.cancel()
        exit = nil
    }

    private func attach() -> Bool {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let list = AXUIElementCreateApplication(dock.processIdentifier).elements(kAXChildrenAttribute)
                .first(where: { $0.string(kAXRoleAttribute) == kAXListRole }) else { return false }

        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, _, me in
            guard let me else { return }
            MainActor.assumeIsolated { Unmanaged<DockWatcher>.fromOpaque(me).takeUnretainedValue().hoverChanged() }
        }
        guard AXObserverCreate(dock.processIdentifier, callback, &made) == .success, let made,
              AXObserverAddNotification(made, list, kAXSelectedChildrenChangedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        observer = made
        self.list = list

        let exit = DispatchSource.makeProcessSource(identifier: dock.processIdentifier, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.stop()
                self?.start()
            }
        }
        exit.activate()
        self.exit = exit
        return true
    }

    private func hoverChanged() {
        tell(hoveredIcon())
        // Now and then the Dock's answer is out of date and it never says so, so it is checked against the pointer
        // until the two have agreed twice.
        settling?.cancel()
        settling = Task { [weak self] in
            var agreed = 0
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(0.25))
                guard !Task.isCancelled, let self else { return }
                let icon = self.hoveredIcon(), isOn = icon.map(self.pointerIsOn) ?? true
                self.tell(isOn ? icon : nil)
                agreed = isOn ? agreed + 1 : 0
                if agreed == 2 { return }
            }
        }
    }

    private func tell(_ icon: DockIcon?) {
        if let icon, let told, CFEqual(icon.element, told.element), icon.app == told.app { return }
        if icon == nil, told == nil { return }
        told = icon
        onHover(icon)
    }

    private func pointerIsOn(_ icon: DockIcon) -> Bool {
        icon.element.frame.map(flipped)?.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) == true
    }

    private func hoveredIcon() -> DockIcon? {
        guard let list, let item = list.elements(kAXSelectedChildrenAttribute).first,
              item.string(kAXSubroleAttribute) == "AXApplicationDockItem",
              let url = item.value(kAXURLAttribute) as? URL, let app = runningApp(at: url) else { return nil }
        var edge = DockEdge.bottom
        if list.string(kAXOrientationAttribute) == kAXVerticalOrientationValue, let frame = item.frame {
            let screen = NSScreen.screens.first { $0.frame.minX <= frame.midX && frame.midX < $0.frame.maxX }
            edge = frame.midX < (screen?.frame.midX ?? 0) ? .left : .right
        }
        return DockIcon(app: app, element: item, edge: edge)
    }

    /// Asks for the app by name, because the workspace's list of running apps can be out of date for
    /// one that opened while this app was idle.
    private func runningApp(at url: URL) -> NSRunningApplication? {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.activationPolicy == .regular }
        // Two copies of an app can share a name. Safari's real location isn't the one the Dock shows.
        return running.first { $0.bundleURL?.path == url.path } ?? running.first
    }
}
