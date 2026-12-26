import AppKit

/// Explains each missing permission and brings up macOS's own question about it. Another short-lived copy.
///
/// macOS tells an open app nothing about Screen Recording, and about Accessibility only by an announcement it
/// could miss. So this asks through new processes, and reopens the menu bar copy as it quits if anything changed.
@MainActor
final class SetupDelegate: NSObject, NSApplicationDelegate {
    static let option = "--setup"
    /// Runs without a window and answers with its exit code: 1 for Accessibility plus 2 for Screen Recording.
    static let check = "--permission-check"

    @MainActor
    private final class Row {
        let mark = NSImageView()
        let button: NSButton
        let view: NSView
        var asked = false

        init(_ name: String, _ reason: String, target: AnyObject, action: Selector) {
            button = NSButton(title: "Allow \(name)…", target: target, action: action)
            let title = NSTextField(labelWithString: name)
            title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            let text = NSTextField(wrappingLabelWithString: reason)
            text.textColor = .secondaryLabelColor
            text.preferredMaxLayoutWidth = 380
            let words = NSStackView(views: [title, text, button])
            words.orientation = .vertical
            words.alignment = .leading
            words.spacing = 6
            mark.symbolConfiguration = .init(pointSize: 22, weight: .regular)
            mark.widthAnchor.constraint(equalToConstant: 30).isActive = true
            let row = NSStackView(views: [mark, words])
            row.alignment = .top
            row.spacing = 12
            view = row
        }

        func show(allowed: Bool) {
            mark.image = NSImage(systemSymbolName: allowed ? "checkmark.circle.fill" : "exclamationmark.circle",
                                 accessibilityDescription: allowed ? "Allowed" : "Not allowed yet")
            mark.contentTintColor = allowed ? .systemGreen : .systemOrange
            button.isHidden = allowed
            if asked { button.title = "Open System Settings" }
        }
    }

    private lazy var accessibilityRow = Row("Accessibility", "Lets Porthole notice the red button and the Dock. Nothing works without it.",
                                            target: self, action: #selector(allowAccessibility))
    private lazy var screenRow = Row("Screen Recording", "Lets previews show pictures of your windows. Pictures are never saved or sent anywhere.",
                                     target: self, action: #selector(allowScreen))
    private let hint = NSTextField(wrappingLabelWithString: "")
    private lazy var finish = NSButton(title: "", target: self, action: #selector(finished))
    private var window: NSWindow?
    private var timer: Timer?
    private var check: Process?
    private var accessibility = Permissions.accessibility
    private var screen = Permissions.screen
    private var changed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = companionMenu(closing: "Close Setup")
        onlyCopy()

        let heading = NSTextField(labelWithString: "Porthole needs your permission")
        heading.font = .boldSystemFont(ofSize: 17)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 420
        finish.keyEquivalent = "\r"
        let content = NSStackView(views: [heading, accessibilityRow.view, screenRow.view, hint, finish])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 18
        content.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        content.widthAnchor.constraint(equalToConstant: 470).isActive = true

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Porthole Setup"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentView = content
        self.window = window
        refresh()
        window.center()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showAgain), name: Companion.show,
                                                            object: Self.option, suspensionBehavior: .deliverImmediately)
        comeForward(window)

        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    @objc private func showAgain() { window.map(comeForward) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if changed { try? reopenPorthole() }
    }

    /// A newer setup window replaces an older one, whichever copy opened it.
    private func onlyCopy() {
        let name = Notification.Name("io.github.wards999.porthole.setup"), me = String(ProcessInfo.processInfo.processIdentifier)
        let center = DistributedNotificationCenter.default()
        center.postNotificationName(name, object: me, userInfo: nil, deliverImmediately: true)
        center.addObserver(self, selector: #selector(anotherOpened), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func anotherOpened(_ notification: Notification) {
        if notification.object as? String != String(ProcessInfo.processInfo.processIdentifier) { NSApp.terminate(nil) }
    }

    private func look() {
        guard !(accessibility && screen), check == nil else { return }
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [Self.check]
        process.terminationHandler = { process in
            let answer = process.terminationReason == .exit ? process.terminationStatus : 0
            Task { @MainActor [weak self] in
                self?.noticed(accessibility: answer & 1 != 0, screen: answer & 2 != 0)
            }
        }
        do { try process.run(); check = process } catch {}
    }

    private func noticed(accessibility: Bool, screen: Bool) {
        check = nil
        guard accessibility && !self.accessibility || screen && !self.screen else { return }
        self.accessibility = self.accessibility || accessibility
        self.screen = self.screen || screen
        changed = true
        refresh()
        if self.accessibility, self.screen { window?.orderFrontRegardless() } // All set, so come back into view.
    }

    /// macOS's question and System Settings open in the middle, so get out of their way.
    private func moveAside() {
        guard let window, let screen = window.screen?.visibleFrame else { return }
        window.setFrameOrigin(NSPoint(x: screen.maxX - window.frame.width - 12, y: screen.minY + 12))
    }

    private func refresh() {
        accessibilityRow.show(allowed: accessibility)
        screenRow.show(allowed: screen)
        if accessibility, screen {
            hint.stringValue = "All set. The first time you see a preview, macOS may ask about bypassing its private window picker. Choose Allow."
            finish.title = "Done"
        } else {
            hint.stringValue = "In the list macOS shows you, switch on Porthole. This window notices when you have."
            finish.title = accessibility ? "Continue Without Pictures" : "Not Now"
        }
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        if window.contentLayoutRect.size != size { window.setContentSize(size) }
    }

    /// macOS's question comes first. If it is dismissed, the button then opens the right page of System Settings.
    @objc private func allowAccessibility() {
        if accessibilityRow.asked { Permissions.openSettings("Privacy_Accessibility") } else { Permissions.askAccessibility() }
        accessibilityRow.asked = true
        moveAside()
        refresh()
    }

    @objc private func allowScreen() {
        // macOS asks this only once ever, so if it has been answered before, go straight to the list.
        if screenRow.asked || Settings.askedForScreen { Permissions.openSettings("Privacy_ScreenCapture") } else { Permissions.askScreen() }
        Settings.askedForScreen = true
        screenRow.asked = true
        moveAside()
        refresh()
    }

    @objc private func finished() {
        if accessibility, !screen { Settings.skipPictures = true }
        NSApp.terminate(nil)
    }
}
