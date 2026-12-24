// Test helper: works other apps with a real pointer, the way a person would.
import AppKit
import ApplicationServices

func get(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func frame(_ e: AXUIElement) -> CGRect {
    var f = CGRect.zero
    if let p = get(e, "AXPosition") { AXValueGetValue(p as! AXValue, .cgPoint, &f.origin) }
    if let s = get(e, "AXSize") { AXValueGetValue(s as! AXValue, .cgSize, &f.size) }
    return f
}
func fail(_ why: String) -> Never { print("DRIVE: \(why)"); exit(1) }
func app(_ id: String) -> AXUIElement {
    guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { fail("\(id) isn't running") }
    return AXUIElementCreateApplication(a.processIdentifier)
}
func move(_ p: CGPoint) {
    let start = CGEvent(source: nil)!.location
    for step in 1...20 {
        let t = CGFloat(step) / 20
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: CGPoint(x: start.x + (p.x - start.x) * t, y: start.y + (p.y - start.y) * t),
                mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(10_000)
    }
}
func click(_ p: CGPoint) {
    move(p); usleep(200_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
    usleep(90_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}
func center(_ f: CGRect) -> CGPoint { CGPoint(x: f.midX, y: f.midY) }
func windows(_ id: String) -> [AXUIElement] { get(app(id), "AXWindows") as? [AXUIElement] ?? [] }
func panel() -> CGRect? {
    let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return all.filter { $0["kCGWindowOwnerName"] as? String == "Porthole" && $0["kCGWindowLayer"] as? Int == 101 }
        .compactMap { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! NSDictionary) }.first
}

guard AXIsProcessTrusted() else { fail("no Accessibility permission") }
let args = CommandLine.arguments
switch args[1] {
case "red-button": // Click the front window's red button.
    guard let w = windows(args[2]).first, let b = get(w, "AXCloseButton") else { fail("no window") }
    click(center(frame(b as! AXUIElement)))
case "close-quietly": // Close it without the pointer, like Command-W.
    guard let w = windows(args[2]).first, let b = get(w, "AXCloseButton") else { fail("no window") }
    AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString)
case "count": print(windows(args[2]).count)
case "minimize":
    for w in windows(args[2]) { AXUIElementSetAttributeValue(w, "AXMinimized" as CFString, kCFBooleanTrue) }
case "minimized": print(windows(args[2]).filter { get($0, "AXMinimized") as? Bool == true }.count)
case "hover": // Point at an app's Dock icon by name.
    let lists = get(app("com.apple.dock"), "AXChildren") as? [AXUIElement] ?? []
    let icons = lists.flatMap { get($0, "AXChildren") as? [AXUIElement] ?? [] }
    guard let icon = icons.first(where: { get($0, "AXTitle") as? String == args[2] }) else { fail("no Dock icon for \(args[2])") }
    move(center(frame(icon)))
    usleep(1_500_000)
case "away": move(CGPoint(x: 400, y: 300)); usleep(1_000_000)
case "panel": // Prints the panel's size, or "none".
    print(panel().map { "\(Int($0.width))x\(Int($0.height))" } ?? "none")
case "pick": // Click the middle of the panel's first tile.
    guard let p = panel() else { fail("no panel") }
    click(CGPoint(x: p.minX + 120, y: p.midY))
case "panel-close": // Click the first tile's close button.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 120, y: p.midY)); usleep(300_000)
    click(CGPoint(x: p.minX + 10 + 220 - 16, y: p.minY + 10 + 14))
default: fail("unknown: \(args[1])")
}
