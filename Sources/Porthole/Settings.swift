import Foundation

enum Settings {
    private static let store = UserDefaults.standard

    static func register() { store.register(defaults: ["quitOnClose": true, "previews": true]) }

    static var quitOnClose: Bool {
        get { store.bool(forKey: "quitOnClose") }
        set { store.set(newValue, forKey: "quitOnClose") }
    }

    static var previews: Bool {
        get { store.bool(forKey: "previews") }
        set { store.set(newValue, forKey: "previews") }
    }

    /// Bundle identifiers of the apps that are never quit.
    static var excluded: [String] {
        get { store.stringArray(forKey: "excluded") ?? [] }
        set { store.set(newValue, forKey: "excluded") }
    }

    /// Finder can't usefully be quit, and an app with no identifier couldn't be excluded, so neither is touched.
    static func isExcluded(_ id: String?) -> Bool {
        guard let id else { return true }
        return id == "com.apple.finder" || excluded.contains(id)
    }
}
