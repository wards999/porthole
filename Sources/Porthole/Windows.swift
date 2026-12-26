import AppKit
import ApplicationServices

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
func hasWindowOnScreen(_ pid: pid_t) -> Bool {
    let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return shown.contains { info in
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
              info[kCGWindowAlpha as String] as? Double ?? 1 > 0, let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
        return frame.width >= 100 && frame.height >= 60
    }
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
