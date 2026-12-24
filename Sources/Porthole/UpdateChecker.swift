import AppKit
import CryptoKit
import PortholeCore

/// Updates when asked, as Vault and Glance do: Check for Updates makes one request to GitHub, and
/// Update Now downloads the new version, checks it, puts it in place of this one and reopens it.
///
/// This runs in a second copy of the app that quits when its window closes, so the one in the menu
/// bar never has to hold any of it in memory.
@MainActor
enum UpdateChecker {
    private struct Problem: LocalizedError { let errorDescription: String? }

    private static var window: NSWindow?
    private static var perform: () -> Void = {}
    private static var helper: Process?

    static let option = "--update"

    /// Called in the menu bar copy.
    static func openHelper() {
        if let helper, helper.isRunning {
            NSRunningApplication(processIdentifier: helper.processIdentifier)?.activate()
            return
        }
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [option]
        do { try process.run() } catch { NSSound.beep() }
        helper = process
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    static func check() {
        showProgress("Checking for updates…")
        Task {
            do {
                show(try await ask())
            } catch {
                show("Couldn't check for updates", error.localizedDescription, offersPage: true)
            }
        }
    }

    private static func ask() async throws -> UpdateResult {
        guard let current = AppVersion(currentVersion) else {
            throw Problem(errorDescription: "This copy doesn't know its own version.")
        }
        var feed = Updates.feed
        var source = Updates.downloads
        #if TESTING
        // Build machines try a whole update using a release list on their own disk.
        if let test = UserDefaults.standard.string(forKey: "updateFeed"), let url = URL(string: test) {
            feed = url
            source = "file:///"
        }
        #endif
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        note("Release list received")
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw Problem(errorDescription: status == 403 || status == 429
                ? "GitHub is limiting requests from your connection. Try again in an hour."
                : "GitHub replied with an error (\(status)).")
        }
        do {
            return try Updates.evaluate(data, current: current, downloads: source)
        } catch {
            throw Problem(errorDescription: "GitHub's reply couldn't be understood.")
        }
    }

    private static func show(_ result: UpdateResult) {
        switch result {
        case .available(let update):
            show("Porthole \(update.version) is available",
                 "You have version \(currentVersion)." + (update.isTest ? " The new one is marked as a test release." : "")
                     + " Update Now downloads it from GitHub, checks it, replaces this copy and reopens the app.",
                 action: "Update Now", dismiss: "Later") { install(update) }
            if isTestingInstall { install(update) }
        case .upToDate:
            show("You're up to date", "Porthole \(currentVersion) is the newest version.")
        case .noReleases:
            show("No releases yet", "You have version \(currentVersion). Nothing has been published to compare it with.")
        }
    }

    private static var isTestingInstall: Bool {
        #if TESTING
        return UserDefaults.standard.bool(forKey: "testInstall")
        #else
        return false
        #endif
    }

    // MARK: - Installing

    private static func install(_ update: AvailableUpdate) {
        let app = Bundle.main.bundleURL
        // Also false when macOS runs a new download from a read-only place until it is moved.
        guard app.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            show("Porthole can't replace itself here",
                 "Move Porthole to your Applications folder and try again, or install the new version by hand.",
                 offersPage: true)
            return
        }
        showProgress("Downloading version \(update.version)…")
        Task {
            do {
                let old = try await Task.detached { try await replace(app, with: update) }.value
                reopen(app, deleting: old)
            } catch {
                show("Version \(update.version) wasn't installed",
                     error.localizedDescription + " You still have version \(currentVersion).", offersPage: true)
            }
        }
    }

    /// Returns where the old copy went. If anything fails, the running copy is left in place.
    nonisolated private static func replace(_ app: URL, with update: AvailableUpdate) async throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appending(path: "Porthole-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let (download, response) = try await URLSession(configuration: .ephemeral).download(from: update.url)
        defer { try? files.removeItem(at: download) }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw Problem(errorDescription: "The download failed (\(status)).")
        }
        let image = work.appending(path: "update.dmg")
        try files.moveItem(at: download, to: image)

        await showProgress("Checking the download…")
        guard try sha256(of: image) == update.sha256 else {
            throw Problem(errorDescription: "The download didn't match the fingerprint GitHub published for it, so it was deleted.")
        }

        await showProgress("Installing version \(update.version)…")
        let mount = work.appending(path: "mount", directoryHint: .isDirectory)
        guard run("/usr/bin/hdiutil", "attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path) else {
            throw Problem(errorDescription: "The download couldn't be opened.")
        }
        // Beside the running copy, so the swap is a rename on the same disk.
        let folder = app.deletingLastPathComponent()
        let new = folder.appending(path: ".Porthole-new.app", directoryHint: .isDirectory)
        let old = folder.appending(path: ".Porthole-old.app", directoryHint: .isDirectory)
        try? files.removeItem(at: new)
        try? files.removeItem(at: old)
        let copied = run("/usr/bin/ditto", mount.appending(path: "Porthole.app").path, new.path)
        if !run("/usr/bin/hdiutil", "detach", mount.path) { _ = run("/usr/bin/hdiutil", "detach", "-force", mount.path) }
        do {
            guard copied else { throw Problem(errorDescription: "The new version couldn't be copied.") }
            let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
            guard run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path),
                  info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                  info?["CFBundleShortVersionString"] as? String == update.version else {
                throw Problem(errorDescription: "The download isn't a complete copy of version \(update.version).")
            }
            try files.moveItem(at: app, to: old)
            do {
                try files.moveItem(at: new, to: app)
            } catch {
                try files.moveItem(at: old, to: app)
                throw error
            }
        } catch {
            try? files.removeItem(at: new)
            throw error
        }
        return old
    }

    nonisolated private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func run(_ tool: String, _ arguments: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// A small shell waits for both copies to quit, deletes the old version and opens the new one.
    private static func reopen(_ app: URL, deleting old: URL) {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", #"old="$1"; app="$2"; shift 2; for p; do while kill -0 "$p" 2>/dev/null; do sleep 0.2; done; done; /bin/rm -rf "$old"; /usr/bin/open "$app""#,
                           "sh", old.path, app.path, String(me)] + others.map { String($0.processIdentifier) }
        do {
            try shell.run()
        } catch {
            show("The new version is installed", "Quit Porthole and open it again to use it.")
            return
        }
        others.forEach { $0.terminate() }
        NSApp.terminate(nil)
    }

    // MARK: - The window

    private static func show(_ title: String, _ text: String, action: String? = nil, dismiss: String = "OK",
                             perform: @escaping () -> Void = {}) {
        note("\(title): \(text)")
        let body = NSTextField(wrappingLabelWithString: text)
        body.preferredMaxLayoutWidth = 380
        let close = NSButton(title: dismiss, target: NSApp, action: #selector(NSApplication.terminate(_:)))
        close.keyEquivalent = action == nil ? "\r" : "\u{1b}"
        var buttons = [close]
        if let action {
            self.perform = perform
            let button = NSButton(title: action, target: Pressed.shared, action: #selector(Pressed.press))
            button.keyEquivalent = "\r"
            buttons.append(button)
        }
        let row = NSStackView()
        buttons.forEach { row.addView($0, in: .trailing) }
        open([heading(title), body, row], trailing: row)
        note("Message on screen: \(window?.isVisible == true)")
    }

    private static func show(_ title: String, _ text: String, offersPage: Bool) {
        show(title, text, action: "Open Download Page", dismiss: "Not Now") {
            NSWorkspace.shared.open(Updates.page)
            NSApp.terminate(nil)
        }
    }

    private static func showProgress(_ title: String) {
        note(title)
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        open([NSStackView(views: [spinner, heading(title)])], trailing: nil)
    }

    private static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    private static func open(_ views: [NSView], trailing: NSView?) {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.widthAnchor.constraint(equalToConstant: 420).isActive = true
        trailing?.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20).isActive = true

        let first = window == nil
        let window = self.window ?? NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        self.window = window
        window.title = "Porthole Update"
        window.isReleasedWhenClosed = false
        window.level = .floating // A menu bar app can't always come to the front by itself.
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        if first { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    private final class Pressed: NSObject {
        static let shared = Pressed()
        @objc func press() { UpdateChecker.perform() }
    }

    /// Lets the build machines' tests see each step.
    private static func note(_ text: String) {
        #if TESTING
        FileHandle.standardError.write(Data("\(Date().formatted(.iso8601)) \(text)\n".utf8))
        #endif
    }
}
