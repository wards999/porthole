import AppKit
import PortholeCore
import ServiceManagement
import UniformTypeIdentifiers

/// The settings window. Like the updater, it is a second copy of the app that quits when its window
/// closes, so the one in the menu bar never has to hold any of it in memory.
@MainActor
final class SettingsDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let option = "--settings"

    private var window: NSWindow?
    private var excluded: [ListedApp] = []
    private let table = NSTableView()
    private let sample = NSView()
    private let sizeLabel = NSTextField(labelWithString: "")
    private let delayLabel = NSTextField(labelWithString: "")
    private lazy var quit = checkbox("Quit an app when its last window is closed", #selector(quitChanged))
    private lazy var commandW = checkbox("Also when it is closed with ⌘W", #selector(commandWChanged))
    private lazy var menuBarApps = checkbox("Keep apps with a menu bar icon running", #selector(menuBarAppsChanged))
    private lazy var previews = checkbox("Show an app's windows when pointing at its Dock icon", #selector(previewsChanged))
    private lazy var peek = checkbox("Show the whole window when pointing at its preview", #selector(peekChanged))
    private lazy var several = checkbox("Only for apps with more than one window", #selector(severalChanged))
    private lazy var dockClick = NSPopUpButton(frame: .zero, pullsDown: false)
    private lazy var login = checkbox("Open Porthole at login", #selector(loginChanged))
    private lazy var size = slider("Preview size", Settings.sizes, step: 0.1, #selector(sizeChanged))
    private lazy var delay = slider("Delay", 0...1, step: 0.1, #selector(delayChanged))
    private let accessibility = NSTextField(labelWithString: "")
    private let screen = NSTextField(labelWithString: "")
    private lazy var allowAccessibility = NSButton(title: "Allow…", target: self, action: #selector(askAccessibility))
    private lazy var allowScreen = NSButton(title: "Allow…", target: self, action: #selector(askScreen))
    private lazy var add = NSPopUpButton(frame: .zero, pullsDown: true)
    private lazy var remove = NSButton(title: "Remove", target: self, action: #selector(removeSelected))

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        NSApp.setActivationPolicy(.regular) // An ordinary window, in the Dock and the app switcher while it is open.
        NSApp.mainMenu = companionMenu(closing: "Close Settings")

        let content = content()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Porthole Settings"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()
        self.window = window

        refresh()
        Settings.observe(self, #selector(refresh))
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showAgain), name: Companion.show,
                                                            object: Self.option, suspensionBehavior: .deliverImmediately)
        comeForward(window)
    }

    @objc private func showAgain() { window.map(comeForward) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    /// Open at Login can also be changed in System Settings.
    func applicationDidBecomeActive(_ notification: Notification) { refresh() }

    // MARK: Layout

    private func content() -> NSView {
        let quit = quitSection(), clicks = clickSection(), general = generalSection(), previews = previewSection()
        let view = NSView()
        [quit, clicks, general, previews].forEach(view.addSubview)
        let gap: CGFloat = 16
        NSLayoutConstraint.activate([
            quit.topAnchor.constraint(equalTo: view.topAnchor, constant: gap),
            quit.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: gap),
            clicks.topAnchor.constraint(equalTo: quit.bottomAnchor, constant: gap),
            clicks.leadingAnchor.constraint(equalTo: quit.leadingAnchor),
            general.topAnchor.constraint(equalTo: clicks.bottomAnchor, constant: gap),
            general.leadingAnchor.constraint(equalTo: quit.leadingAnchor),
            general.bottomAnchor.constraint(equalTo: previews.bottomAnchor), // The list of apps takes up the slack.
            previews.topAnchor.constraint(equalTo: quit.topAnchor),
            previews.leadingAnchor.constraint(equalTo: quit.trailingAnchor, constant: gap),
            previews.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -gap),
            previews.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -gap),
        ])
        return view
    }

    private func quitSection() -> NSView {
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app")))
        table.headerView = nil
        table.rowHeight = 24
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Never quit these apps")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: "Add App", action: nil, keyEquivalent: ""))
        add.menu = menu
        let buttons = NSStackView(views: [add, remove])

        let note = NSTextField(wrappingLabelWithString: "Finder is never quit. Calculator, System Settings and a few other apps quit by themselves when closed, which Porthole can't prevent.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.preferredMaxLayoutWidth = 298
        let section = section("Red Button", width: 330, [quit, commandW, menuBarApps, caption("Never quit these apps:"), scroll, buttons, note])
        scroll.widthAnchor.constraint(equalToConstant: 298).isActive = true
        return section
    }

    private func clickSection() -> NSView {
        dockClick.addItems(withTitles: ["Do nothing more", "Minimize its window", "Minimize it if it's the only window"]) // As in DockClick.
        dockClick.target = self
        dockClick.action = #selector(dockClickChanged)
        dockClick.setAccessibilityLabel("Clicking the Dock icon")
        return section("Dock Icon", width: 330, [caption("Clicking the icon of the app in front:"), dockClick])
    }

    private func generalSection() -> NSView {
        let updates = NSButton(title: "Check for Updates…", target: self, action: #selector(checkForUpdates))
        return section("General", width: 330, [NSStackView(views: [accessibility, allowAccessibility]), NSStackView(views: [screen, allowScreen]), login, NSStackView(views: [updates, caption("Version \(UpdateChecker.currentVersion)")])])
    }

    private func previewSection() -> NSView {
        // As big as the largest single preview, so that the sample is always true to size.
        let largest = grid(Settings.sizes.upperBound).size
        sample.widthAnchor.constraint(equalToConstant: largest.width).isActive = true
        sample.heightAnchor.constraint(equalToConstant: largest.height).isActive = true

        let rows = NSGridView(views: [
            [NSTextField(labelWithString: "Preview size:"), size, sizeLabel],
            [NSTextField(labelWithString: "Delay before showing:"), delay, delayLabel],
        ])
        rows.column(at: 0).xPlacement = .trailing
        rows.rowAlignment = .firstBaseline
        rows.rowSpacing = 10
        rows.setContentHuggingPriority(.required, for: .horizontal)
        rows.setContentHuggingPriority(.required, for: .vertical)
        sizeLabel.widthAnchor.constraint(equalToConstant: 60).isActive = true
        size.widthAnchor.constraint(equalToConstant: 220).isActive = true
        delay.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let reset = NSButton(title: "Use Standard Size and Delay", target: self, action: #selector(resetPreviews))
        return section("Dock Previews", width: largest.width + 32, [previews, several, peek, rows, NSStackView(views: [caption("Actual size:"), reset]), sample])
    }

    /// A titled group on a rounded background.
    private func section(_ title: String, width: CGFloat, _ views: [NSView]) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize + 1)
        let stack = NSStackView(views: [heading] + views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.distribution = .fill
        let group = Group()
        group.translatesAutoresizingMaskIntoConstraints = false
        group.addSubview(stack)
        NSLayoutConstraint.activate([
            group.widthAnchor.constraint(equalToConstant: width),
            stack.leadingAnchor.constraint(equalTo: group.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: group.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: group.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: group.bottomAnchor, constant: -16),
        ])
        return group
    }

    private final class Group: NSView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { // Again whenever light or dark mode changes.
            layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
            layer?.cornerRadius = 10
        }
    }

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func checkbox(_ title: String, _ action: Selector) -> NSButton {
        NSButton(checkboxWithTitle: title, target: self, action: action)
    }

    private func slider(_ name: String, _ range: ClosedRange<Double>, step: Double, _ action: Selector) -> NSSlider {
        let slider = NSSlider(value: range.lowerBound, minValue: range.lowerBound, maxValue: range.upperBound, target: self, action: action)
        slider.numberOfTickMarks = Int(((range.upperBound - range.lowerBound) / step).rounded()) + 1
        slider.allowsTickMarkValuesOnly = true
        slider.setAccessibilityLabel(name)
        return slider
    }

    // MARK: Showing the settings

    /// Also called when the menu in the menu bar changes one.
    @objc private func refresh() {
        quit.state = Settings.quitOnClose ? .on : .off
        commandW.state = Settings.quitOnCommandW ? .on : .off
        commandW.isEnabled = Settings.quitOnClose
        menuBarApps.state = Settings.keepMenuBarApps ? .on : .off
        menuBarApps.isEnabled = Settings.quitOnClose
        previews.state = Settings.previews ? .on : .off
        peek.state = Settings.peek ? .on : .off
        several.state = Settings.severalOnly ? .on : .off
        dockClick.selectItem(at: Settings.dockClick.rawValue)
        login.state = LoginItem.isOn ? .on : .off
        show(Permissions.accessibility, "Accessibility", "needed for both features", in: accessibility, allowAccessibility)
        show(Permissions.screen, "Screen Recording", "needed for pictures", in: screen, allowScreen)
        size.doubleValue = Settings.previewSize
        delay.doubleValue = Settings.previewDelay
        let now = ListedApp.excluded()
        if now.map(\.id) != excluded.map(\.id) {
            excluded = now
            table.reloadData()
        }
        add.isEnabled = Settings.quitOnClose
        table.isEnabled = Settings.quitOnClose
        size.isEnabled = Settings.previews
        delay.isEnabled = Settings.previews
        several.isEnabled = Settings.previews
        peek.isEnabled = Settings.previews && Permissions.screen
        tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        showSample()
    }

    private func show(_ allowed: Bool, _ name: String, _ reason: String, in label: NSTextField, _ button: NSButton) {
        label.stringValue = allowed ? "✓ \(name) allowed" : "⚠️ \(name): \(reason)"
        label.textColor = allowed ? .secondaryLabelColor : .labelColor
        button.isHidden = allowed
    }

    private func grid(_ scale: Double) -> TileGrid {
        TileGrid(count: 1, within: CGSize(width: 2000, height: 2000), vertical: false, scale: scale)
    }

    private func showSample() {
        sizeLabel.stringValue = "\(Int((Settings.previewSize * 100).rounded()))%"
        delayLabel.stringValue = Settings.previewDelay == 0 ? "None" : String(format: "%.1f s", Settings.previewDelay)

        let grid = grid(Settings.previewSize), room = self.grid(Settings.sizes.upperBound).size
        let panel = NSBox(frame: CGRect(x: ((room.width - grid.size.width) / 2).rounded(), y: ((room.height - grid.size.height) / 2).rounded(),
                                        width: grid.size.width, height: grid.size.height))
        panel.boxType = .custom
        panel.titlePosition = .noTitle
        panel.cornerRadius = 20
        panel.borderColor = .separatorColor
        panel.fillColor = .windowBackgroundColor
        panel.contentViewMargins = .zero
        panel.alphaValue = Settings.previews ? 1 : 0.4
        let tile = Tile(frame: grid.frame(at: 0), title: "Example window", icon: NSApp.applicationIconImage, actions: [])
        tile.show(Self.exampleWindow)
        panel.contentView?.addSubview(tile)
        sample.subviews = [panel]
    }

    private static let exampleWindow = NSImage(size: NSSize(width: 800, height: 500), flipped: true) { frame in
        NSColor.white.setFill()
        NSBezierPath(roundedRect: frame, xRadius: 20, yRadius: 20).fill()
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 28 + index * 40, y: 28, width: 26, height: 26)).fill()
        }
        NSColor(white: 0.8, alpha: 1).setFill()
        for (index, width) in [420, 700, 660, 710, 380].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: 40, y: 110 + index * 64, width: width, height: 26), xRadius: 13, yRadius: 13).fill()
        }
        return true
    }

    // MARK: Changing them

    @objc private func quitChanged() { Settings.quitOnClose = quit.state == .on; refresh() }
    @objc private func commandWChanged() { Settings.quitOnCommandW = commandW.state == .on }
    @objc private func menuBarAppsChanged() { Settings.keepMenuBarApps = menuBarApps.state == .on }
    @objc private func previewsChanged() {
        Settings.previews = previews.state == .on
        if Settings.previews, Permissions.needsSetup { Companion.setup.open() }
        refresh()
    }
    @objc private func peekChanged() { Settings.peek = peek.state == .on }
    @objc private func severalChanged() { Settings.severalOnly = several.state == .on }
    @objc private func dockClickChanged() { Settings.dockClick = Settings.DockClick(rawValue: dockClick.indexOfSelectedItem) ?? .nothing }
    @objc private func sizeChanged() { Settings.previewSize = (size.doubleValue * 10).rounded() / 10; showSample() }
    @objc private func delayChanged() { Settings.previewDelay = (delay.doubleValue * 10).rounded() / 10; showSample() }
    @objc private func resetPreviews() { Settings.resetPreviews(); refresh() }
    @objc private func loginChanged() { LoginItem.toggle(); refresh() }
    @objc private func askAccessibility() { Companion.setup.open() }
    @objc private func askScreen() { Companion.setup.open() }
    @objc private func checkForUpdates() { UpdateChecker.openHelper() }

    // MARK: Never quit

    /// The first item is the button's own title.
    func menuNeedsUpdate(_ menu: NSMenu) {
        while menu.items.count > 1 { menu.removeItem(at: 1) }
        for app in ListedApp.addable() {
            let item = NSMenuItem(title: app.name, action: #selector(addRunning), keyEquivalent: "")
            item.target = self
            item.image = app.icon
            item.representedObject = app.id
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let other = NSMenuItem(title: "Other App…", action: #selector(addOther), keyEquivalent: "")
        other.target = self
        menu.addItem(other)
    }

    private func exclude(_ ids: [String]) {
        var all = Settings.excluded
        for id in ids where !all.contains(id) && id != "com.apple.finder" { all.append(id) }
        Settings.excluded = all
        refresh()
    }

    @objc private func addRunning(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { exclude([id]) }
    }

    @objc private func addOther() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK { self?.exclude(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }) }
        }
    }

    @objc private func removeSelected() {
        let gone = Set(table.selectedRowIndexes.map { excluded[$0].id })
        Settings.excluded.removeAll { gone.contains($0) }
        refresh()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { excluded.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let icon = NSImageView(image: excluded[row].icon ?? NSImage())
        let name = NSTextField(labelWithString: excluded[row].name)
        name.lineBreakMode = .byTruncatingTail
        return NSStackView(views: [icon, name])
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        remove.isEnabled = Settings.quitOnClose && !table.selectedRowIndexes.isEmpty
    }
}

@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func toggle() {
        do {
            if isOn { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }
}
