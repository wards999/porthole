import AppKit
import ApplicationServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let closeWatcher = CloseWatcher()
    private let dockWatcher = DockWatcher()
    private let dockClicks = DockClicks()
    private let previews = Previews()
    private var statusItem: NSStatusItem?
    private var waiting: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        // An app that has stopped responding must not hold this one up.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = menuBarIcon()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item

        dockWatcher.onHover = { [weak self] in
            if Settings.previews { self?.previews.hover($0) }
            if Settings.dockClick != .nothing { self?.dockClicks.hover($0) }
        }
        previews.onClose = { [weak self] in self?.closeWatcher.watch($0, of: $1) }

        // macOS announces when any app's Accessibility permission changes.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(permissionsChanged),
                                                            name: Notification.Name("com.apple.accessibility.api"), object: nil)
        Settings.observe(self, #selector(apply)) // The settings window is a separate process.
        apply()
        if Permissions.needsSetup { Companion.setup.open() }
    }

    /// Opening the app again, from Applications or Spotlight, shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        (Permissions.needsSetup ? Companion.setup : Companion.settings).open()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { Companion.settings.close() }

    @objc private func permissionsChanged() {
        Task { // The announcement comes slightly before the change.
            try? await Task.sleep(for: .seconds(1))
            apply()
            if !Permissions.accessibility { Companion.setup.open() } // Taken away while running.
        }
    }

    /// The announcement can come well before the change, so this keeps looking. Without any announcement macOS
    /// goes on giving this process its old answer; the setup window covers that by reopening the app.
    private func waitForPermission() {
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while !Permissions.accessibility { try? await Task.sleep(for: .seconds(2)) }
            self?.waiting = nil
            self?.apply()
        }
    }

    /// Turns each feature on or off to match the settings and permissions.
    @objc private func apply() {
        let allowed = Permissions.accessibility
        if !allowed { waitForPermission() }
        if allowed, Settings.quitOnClose { closeWatcher.start(commandW: Settings.quitOnCommandW) } else { closeWatcher.stop() }
        if allowed, Settings.previews || Settings.dockClick != .nothing { dockWatcher.start() } else { dockWatcher.stop() }
        if !allowed || !Settings.previews { previews.hide() }
        if !allowed || Settings.dockClick == .nothing { dockClicks.hover(nil) }
    }

    // MARK: Menu, built each time it opens

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        apply() // Puts right anything that didn't start, such as after the Dock was slow to answer.
        if !Permissions.accessibility {
            menu.addItem(item("Allow Accessibility…", #selector(openSetup)))
            menu.addItem(.separator())
        } else if Settings.previews, !Permissions.screen {
            menu.addItem(item("Allow Screen Recording for Pictures…", #selector(openSetup)))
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
    @objc private func togglePreviews() {
        Settings.previews.toggle()
        apply()
        if Settings.previews, Permissions.needsSetup { Companion.setup.open() }
    }

    @objc private func toggleExcluded(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if Settings.excluded.contains(id) { Settings.excluded.removeAll { $0 == id } } else { Settings.excluded.append(id) }
    }

    @objc private func toggleLogin() { LoginItem.toggle() }
    @objc private func openSettings() { Companion.settings.open() }
    @objc private func checkForUpdates() { UpdateChecker.openHelper() }

    @objc private func openSetup() { Companion.setup.open() }
}
