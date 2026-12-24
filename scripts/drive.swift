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
/// Asks the window list rather than the app, so that Porthole is still the first to question it.
func shown(_ id: String) -> Int {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier else { return 0 }
    let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return all.filter { $0["kCGWindowOwnerPID"] as? pid_t == pid && $0["kCGWindowLayer"] as? Int == 0 }.count
}
func wait<T>(_ seconds: Int, _ what: @autoclosure () -> String, _ find: () -> T?) -> T {
    for _ in 0..<(seconds * 10) { if let found = find() { return found }; usleep(100_000) }
    fail("waited \(seconds) s for \(what())")
}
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
    let b = wait(5, "a window") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } }
    click(center(frame(b as! AXUIElement)))
case "close-quietly": // Close it without the pointer, like Command-W.
    guard let w = windows(args[2]).first, let b = get(w, "AXCloseButton") else { fail("no window") }
    AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString)
case "shown": _ = wait(30, "\(args[3]) windows, now \(shown(args[2]))") { shown(args[2]) == Int(args[3])! ? true : nil }
case "count": print(windows(args[2]).count)
case "minimize":
    for w in windows(args[2]) { AXUIElementSetAttributeValue(w, "AXMinimized" as CFString, kCFBooleanTrue) }
case "minimized": print(windows(args[2]).filter { get($0, "AXMinimized") as? Bool == true }.count)
case "hover": // Point at an app's Dock icon by name.
    let icon = wait(20, "a Dock icon for \(args[2])") { () -> AXUIElement? in
        let lists = get(app("com.apple.dock"), "AXChildren") as? [AXUIElement] ?? []
        return lists.flatMap { get($0, "AXChildren") as? [AXUIElement] ?? [] }.first { get($0, "AXTitle") as? String == args[2] }
    }
    move(center(frame(icon)))
    usleep(1_500_000)
case "never-quit": // Tick an app in the menu bar menu, as a person would.
    let extras = wait(5, "the menu bar icon") { get(app("io.github.wards999.porthole"), "AXExtrasMenuBar").map { $0 as! AXUIElement } }
    guard let icon = (get(extras, "AXChildren") as? [AXUIElement])?.first else { fail("no menu bar icon") }
    click(center(frame(icon)))
    func item(_ title: String, in e: AXUIElement) -> AXUIElement? {
        for child in get(e, "AXChildren") as? [AXUIElement] ?? [] {
            if get(child, "AXTitle") as? String == title { return child }
            if let found = item(title, in: child) { return found }
        }
        return nil
    }
    let never = wait(5, "Never Quit") { item("Never Quit", in: icon) }
    move(center(frame(never)))
    let row = wait(5, "\(args[2]) in the menu") { item(args[2], in: never) }
    usleep(1_000_000)
    let shot = Process()
    shot.executableURL = URL(filePath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "shots/menu.png"]
    try? shot.run(); shot.waitUntilExit()
    AXUIElementPerformAction(row, "AXPress" as CFString)
case "away": move(CGPoint(x: 400, y: 300)); usleep(1_000_000)
case "panel": // Prints the panel's size, or "none".
    print(panel().map { "\(Int($0.width))x\(Int($0.height))" } ?? "none")
case "first-panel": // Waits for the panel and prints how long it took after pointing.
    let start = Date()
    _ = wait(10, "the first panel") { panel() }
    print(String(format: "%.1f s", 1.5 + Date().timeIntervalSince(start)))
case "pick": // Click the middle of the panel's first tile.
    guard let p = panel() else { fail("no panel") }
    click(CGPoint(x: p.minX + 120, y: p.midY))
case "panel-close": // Click the first tile's close button.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 120, y: p.midY)); usleep(300_000)
    click(CGPoint(x: p.minX + 10 + 220 - 16, y: p.minY + 10 + 14))
default: fail("unknown: \(args[1])")
}
