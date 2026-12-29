import AppKit
import ApplicationServices
import PortholeCore

extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }

    func string(_ name: String) -> String? { value(name) as? String }

    func element(_ name: String) -> AXUIElement? {
        guard let value = value(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func elements(_ name: String) -> [AXUIElement] { value(name) as? [AXUIElement] ?? [] }

    /// In top-left coordinates, like everything from accessibility and the window list.
    var frame: CGRect? {
        guard let position = value(kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
}

struct AppWindow {
    let id: CGWindowID?
    let title: String
    /// Missing for windows on other desktops, which accessibility doesn't list.
    let element: AXUIElement?
    let isMinimized: Bool
    /// False for palettes, pop-ups and the like: not worth a preview, but still a reason not to quit.
    let isMain: Bool
}

/// What macOS itself is showing, for when an app wrongly says it has no windows.
func hasWindowOnScreen(_ pid: pid_t) -> Bool { frontWindow(of: pid) != nil }

/// An app's topmost window, without asking the app.
func frontWindow(of pid: pid_t) -> CGWindowID? {
    let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return shown.first { info in
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
              info[kCGWindowAlpha as String] as? Double ?? 1 > 0, let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
        return frame.width >= 100 && frame.height >= 60
    }?[kCGWindowNumber as String] as? CGWindowID
}

/// Whether an app is waiting for an answer, such as "Save changes?".
func isAsking(_ pid: pid_t) -> Bool {
    (listedWindows(of: pid) ?? []).contains { window in
        window.value(kAXModalAttribute) as? Bool == true || window.string(kAXSubroleAttribute) == kAXDialogSubrole
            || window.elements(kAXChildrenAttribute).contains { $0.string(kAXRoleAttribute) == kAXSheetRole }
    }
}

/// Whether web apps installed from this browser are open. They are apps of their own, but close with it.
@MainActor
func hasWebApps(_ browser: NSRunningApplication) -> Bool {
    guard let id = browser.bundleIdentifier else { return false }
    return NSWorkspace.shared.runningApplications.contains {
        guard $0.activationPolicy == .regular, !$0.isTerminated, $0 != browser else { return false }
        // Read directly, because Bundle would keep every app's details in memory.
        let info = $0.bundleURL.flatMap { NSDictionary(contentsOf: $0.appending(path: "Contents/Info.plist")) }
        return isWebApp($0.bundleIdentifier ?? "", label: info?["CrBundleIdentifier"] as? String, of: id)
    }
}

/// Whether an app lives in the menu bar and only borrows a place in the Dock while its window is open.
func isMenuBarApp(_ app: NSRunningApplication) -> Bool {
    let info = app.bundleURL.flatMap { NSDictionary(contentsOf: $0.appending(path: "Contents/Info.plist")) }
    let value = info?["LSUIElement"]
    return (value as? NSNumber)?.boolValue ?? (value as? NSString)?.boolValue ?? false // Older apps write it as text.
}

/// Whether an app has its own icon in the menu bar. No answer in time counts as yes, so that it isn't quit by mistake.
func hasMenuBarIcon(_ pid: pid_t) -> Bool {
    var bar: CFTypeRef?
    let answer = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXExtrasMenuBarAttribute as CFString, &bar)
    guard answer == .success, let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return answer == .cannotComplete }
    return !(bar as! AXUIElement).elements(kAXChildrenAttribute).isEmpty
}

/// The windows an app lists for accessibility. Nil if it didn't answer.
func listedWindows(of pid: pid_t) -> [AXUIElement]? {
    var list: CFTypeRef?
    let answer = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &list)
    return answer == .success || answer == .noValue ? list as? [AXUIElement] ?? [] : nil
}

/// Every open window of an app, on any desktop. Nil if the app didn't answer, which must never be
/// mistaken for having no windows.
func openWindows(of pid: pid_t) -> [AppWindow]? {
    guard let listed = listedWindows(of: pid) else { return nil }
    var windows = listed.compactMap { element -> AppWindow? in
        guard element.string(kAXRoleAttribute) == kAXWindowRole else { return nil } // Finder's desktop, for one.
        let kind = element.string(kAXSubroleAttribute)
        return AppWindow(id: Private.windowID(element), title: element.string(kAXTitleAttribute) ?? "", element: element,
                         isMinimized: element.value(kAXMinimizedAttribute) as? Bool ?? false,
                         isMain: kind == kAXStandardWindowSubrole || kind == kAXDialogSubrole)
    }

    let known = Set(windows.compactMap(\.id))
    let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var titles: [CGWindowID: String] = [:], order: [CGWindowID] = []
    for info in all where info[kCGWindowOwnerPID as String] as? pid_t == pid {
        guard info[kCGWindowLayer as String] as? Int == 0, info[kCGWindowIsOnscreen as String] as? Bool != true,
              info[kCGWindowAlpha as String] as? Double ?? 1 > 0,
              let id = info[kCGWindowNumber as String] as? CGWindowID, !known.contains(id),
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 100, frame.height >= 60 else { continue }
        order.append(id)
        titles[id] = info[kCGWindowName as String] as? String ?? ""
    }
    let elsewhere = Private.onOtherDesktops(order)
    windows += order.filter(elsewhere.contains).map {
        AppWindow(id: $0, title: titles[$0] ?? "", element: nil, isMinimized: false, isMain: true)
    }
    return windows
}
