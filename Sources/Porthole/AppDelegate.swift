import AppKit
import ApplicationServices
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let closeWatcher = CloseWatcher()
    private let dockWatcher = DockWatcher()
    private let previews = Previews()
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        // An app that has stopped responding must not hold this one up.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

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
        if !AXIsProcessTrusted() { allowAccessibility() }
        apply()
    }

    @objc private func permissionsChanged() {
        Task { // The announcement comes slightly before the change.
            try? await Task.sleep(for: .seconds(1))
            apply()
        }
    }

    /// Turns each feature on or off to match the settings and permissions.
    private func apply() {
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
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(item("Quit Porthole", #selector(NSApplication.terminate(_:)), target: NSApp))
    }

    private func neverQuitMenu() -> NSMenu {
        var names: [String: (name: String, icon: NSImage?)] = [:]
        for id in Settings.excluded {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            names[id] = (url.map { FileManager.default.displayName(atPath: $0.path) } ?? id,
                         url.map { NSWorkspace.shared.icon(forFile: $0.path) })
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, id != "com.apple.finder" else { continue }
            names[id] = (app.localizedName ?? id, app.icon)
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let hint = item("Open an app to see it here", nil)
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        for (id, app) in names.sorted(by: { $0.value.name.localizedStandardCompare($1.value.name) == .orderedAscending }) {
            let row = item(app.name, #selector(toggleExcluded), on: Settings.excluded.contains(id))
            row.representedObject = id
            let icon = app.icon?.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            row.image = icon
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

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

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
