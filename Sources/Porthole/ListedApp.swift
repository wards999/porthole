import AppKit

/// An app as it appears in the Never Quit list.
@MainActor
struct ListedApp {
    let id: String
    let name: String
    let icon: NSImage?

    private init(id: String, name: String, icon: NSImage?) {
        self.id = id
        self.name = name
        self.icon = icon?.copy() as? NSImage
        self.icon?.size = NSSize(width: 16, height: 16)
    }

    /// An app that has since been deleted is still listed, by its identifier.
    private init(id: String) {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        self.init(id: id, name: url.map { FileManager.default.displayName(atPath: $0.path) } ?? id,
                  icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) })
    }

    static func excluded() -> [ListedApp] { sorted(Settings.excluded.map(ListedApp.init(id:))) }

    /// Open apps that aren't on the list yet.
    static func addable() -> [ListedApp] {
        let skipped = Set(Settings.excluded + ["com.apple.finder", Bundle.main.bundleIdentifier ?? ""])
        var found: [String: ListedApp] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, !skipped.contains(id) else { continue }
            found[id] = ListedApp(id: id, name: app.localizedName ?? id, icon: app.icon)
        }
        return sorted(Array(found.values))
    }

    static func sorted(_ apps: [ListedApp]) -> [ListedApp] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
