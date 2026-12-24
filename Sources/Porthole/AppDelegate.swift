import AppKit
import ApplicationServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let closeWatcher = CloseWatcher()
    private let dockWatcher = DockWatcher()
    private let previews = Previews()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        // An app that has stopped responding must not hold this one up.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Porthole")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item

        dockWatcher.onHover = { [weak self] in self?.previews.hover($0) }
        previews.onClose = { [weak self] in self?.closeWatcher.watch($0, of: $1) }

        // macOS announces when any app's Accessibility permission changes.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(permissionsChanged),
                                                            name: Notification.Name("com.apple.accessibility.api"), object: nil)
        Settings.observe(self, #selector(apply)) // The settings window is a separate process.
        if !AXIsProcessTrusted() { allowAccessibility() }
        apply()
    }

    /// Opening the app again, from Applications or Spotlight, shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsDelegate.open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { SettingsDelegate.close() }

    @objc private func permissionsChanged() {
        Task { // The announcement comes slightly before the change.
            try? await Task.sleep(for: .seconds(1))
            apply()
        }
    }

    /// Turns each feature on or off to match the settings and permissions.
    @objc private func apply() {
        let allowed = AXIsProcessTrusted()
        if allowed, Settings.quitOnClose { closeWatcher.start() } else { closeWatcher.stop() }
        if allowed, Settings.previews {
            dockWatcher.start()
            // Once only: after that the menu offers it.
            if !CGPreflightScreenCaptureAccess(), !UserDefaults.standard.bool(forKey: "askedForScreen") {
                UserDefaults.standard.set(true, forKey: "askedForScreen")
                CGRequestScreenCaptureAccess()
            }
        } else {
            dockWatcher.stop()
            previews.hide()
        }
    }

    // MARK: Menu, built each time it opens

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !AXIsProcessTrusted() {
            menu.addItem(item("Allow Accessibility…", #selector(allowAccessibility)))
            menu.addItem(.separator())
        } else if Settings.previews, !CGPreflightScreenCaptureAccess() {
            menu.addItem(item("Allow Screen Recording for Pictures…", #selector(allowScreen)))
            menu.addItem(.separator())
        }
        menu.addItem(item("Red Button Quits Apps", #selector(toggleQuit), on: Settings.quitOnClose))
        let never = item("Never Quit", nil)
        never.submenu = neverQuitMenu()
        never.isEnabled = Settings.quitOnClose
        menu.addItem(never)
        menu.addItem(item("Window Previews in the Dock", #selector(togglePreviews), on: Settings.previews))
        menu.addItem(.separator())
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: LoginItem.isOn))
        menu.addItem(item("Settings…", #selector(openSettings)))
        menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(item("Quit Porthole", #selector(NSApplication.terminate(_:)), target: NSApp))
    }

    private func neverQuitMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hint = item("Open an app to see it here", nil)
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        for app in ListedApp.sorted(ListedApp.excluded() + ListedApp.addable()) {
            let row = item(app.name, #selector(toggleExcluded), on: Settings.excluded.contains(app.id))
            row.representedObject = app.id
            row.image = app.icon
            menu.addItem(row)
        }
        return menu
    }

    private func item(_ title: String, _ action: Selector?, on: Bool = false, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target ?? self
        item.state = on ? .on : .off
        return item
    }

    @objc private func toggleQuit() { Settings.quitOnClose.toggle(); apply() }
    @objc private func togglePreviews() { Settings.previews.toggle(); apply() }

    @objc private func toggleExcluded(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if Settings.excluded.contains(id) { Settings.excluded.removeAll { $0 == id } } else { Settings.excluded.append(id) }
    }

    @objc private func toggleLogin() { LoginItem.toggle() }
    @objc private func openSettings() { SettingsDelegate.open() }
    @objc private func checkForUpdates() { UpdateChecker.openHelper() }

    @objc private func allowAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    @objc private func allowScreen() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
