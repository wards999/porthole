import Foundation

/// Shared by the menu bar copy and the settings window, which are separate processes.
enum Settings {
    private static let store = UserDefaults.standard
    private static let changed = Notification.Name("io.github.wards999.porthole.settings")

    static let sizes = 0.6...2.0

    static func register() {
        store.register(defaults: ["quitOnClose": true, "previews": true, "previewSize": 1.0, "previewDelay": 0.3, "peek": true])
    }

    static var quitOnClose: Bool {
        get { store.bool(forKey: "quitOnClose") }
        set { store.set(newValue, forKey: "quitOnClose"); announce() }
    }

    /// Off unless chosen: closing a browser's last tab with Command-W would quit the browser.
    static var quitOnCommandW: Bool {
        get { store.bool(forKey: "quitOnCommandW") }
        set { store.set(newValue, forKey: "quitOnCommandW"); announce() }
    }

    /// Whether apps with an icon in both the menu bar and the Dock go on running without windows. Those that
    /// leave the Dock along with their window always do.
    static var keepMenuBarApps: Bool {
        get { store.bool(forKey: "keepMenuBarApps") }
        set { store.set(newValue, forKey: "keepMenuBarApps") } // Read when an app is about to quit.
    }

    static var previews: Bool {
        get { store.bool(forKey: "previews") }
        set { store.set(newValue, forKey: "previews"); announce() }
    }

    /// 1 is the standard size.
    static var previewSize: Double {
        get { min(max(store.double(forKey: "previewSize"), sizes.lowerBound), sizes.upperBound) }
        set { store.set(newValue, forKey: "previewSize") } // Read at each hover, so there is nobody to tell.
    }

    /// Seconds the pointer rests on a Dock icon before its windows appear.
    static var previewDelay: Double {
        get { min(max(store.double(forKey: "previewDelay"), 0), 1) }
        set { store.set(newValue, forKey: "previewDelay") }
    }

    /// Whether pointing at a preview shows the whole window.
    static var peek: Bool {
        get { store.bool(forKey: "peek") }
        set { store.set(newValue, forKey: "peek") }
    }

    /// Whether an app needs more than one window to get previews.
    static var severalOnly: Bool {
        get { store.bool(forKey: "severalOnly") }
        set { store.set(newValue, forKey: "severalOnly") }
    }

    /// What clicking the Dock icon of the app in front does.
    enum DockClick: Int, CaseIterable { case nothing, minimize, minimizeOnly }
    static var dockClick: DockClick {
        get { DockClick(rawValue: store.integer(forKey: "dockClick")) ?? .nothing }
        set { store.set(newValue.rawValue, forKey: "dockClick"); announce() }
    }

    static func resetPreviews() {
        store.removeObject(forKey: "previewSize")
        store.removeObject(forKey: "previewDelay")
    }

    /// macOS shows its Screen Recording question only once.
    static var askedForScreen: Bool {
        get { store.bool(forKey: "askedForScreen") }
        set { store.set(newValue, forKey: "askedForScreen") }
    }

    /// Chosen in setup: don't ask for Screen Recording at every start.
    static var skipPictures: Bool {
        get { store.bool(forKey: "skipPictures") }
        set { store.set(newValue, forKey: "skipPictures") }
    }

    /// Bundle identifiers of the apps that are never quit.
    static var excluded: [String] {
        get { store.stringArray(forKey: "excluded") ?? [] }
        set { store.set(newValue, forKey: "excluded"); announce() }
    }

    /// Finder can't usefully be quit, and an app with no identifier couldn't be excluded, so neither is touched.
    static func isExcluded(_ id: String?) -> Bool {
        guard let id else { return true }
        return id == "com.apple.finder" || excluded.contains(id)
    }

    // MARK: Telling the other copy

    private static func announce() {
        store.synchronize() // The other copy reads as soon as it hears.
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    static func observe(_ observer: Any, _ action: Selector) {
        DistributedNotificationCenter.default().addObserver(observer, selector: action, name: changed, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
    }
}
