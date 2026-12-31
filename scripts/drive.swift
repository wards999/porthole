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
func fail(_ why: String) -> Never { FileHandle.standardError.write(Data("DRIVE: \(why)\n".utf8)); exit(1) }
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
func press(_ p: CGPoint, _ down: CGEventType, _ up: CGEventType, _ button: CGMouseButton) {
    for type in [down, up] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)!.post(tap: .cghidEventTap)
        usleep(90_000)
    }
}
func click(_ p: CGPoint) {
    move(p); usleep(200_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
    usleep(90_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}
/// Command and a key, pressed in turn as fingers would.
func command(_ code: CGKeyCode) {
    for (key, down) in [(55, true), (code, true), (code, false), (55, false)] as [(CGKeyCode, Bool)] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)!
        if key == 55 { event.type = .flagsChanged }
        event.flags = key == 55 && !down ? [] : .maskCommand
        event.post(tap: .cghidEventTap)
        usleep(80_000)
    }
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

func item(_ title: String, in e: AXUIElement) -> AXUIElement? {
    for child in get(e, "AXChildren") as? [AXUIElement] ?? [] {
        if ["AXTitle", "AXDescription", "AXValue"].contains(where: { get(child, $0) as? String == title }) { return child }
        if let found = item(title, in: child) { return found }
    }
    return nil
}
func openMenu() -> AXUIElement {
    let extras = wait(5, "the menu bar icon") { get(app("io.github.wards999.porthole"), "AXExtrasMenuBar").map { $0 as! AXUIElement } }
    guard let icon = (get(extras, "AXChildren") as? [AXUIElement])?.first else { fail("no menu bar icon") }
    click(center(frame(icon)))
    return icon
}
/// The settings window, which belongs to a second copy of Porthole. Brought to the front first.
func settings() -> AXUIElement {
    let copy = wait(10, "the settings copy") {
        NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.wards999.porthole").first { $0.activationPolicy == .regular }
    }
    let e = AXUIElementCreateApplication(copy.processIdentifier)
    let window = wait(5, "the settings window") { (get(e, "AXWindows") as? [AXUIElement])?.first }
    if get(e, "AXFrontmost") as? Bool != true {
        AXUIElementSetAttributeValue(e, "AXFrontmost" as CFString, kCFBooleanTrue)
        usleep(500_000)
    }
    return window
}

guard AXIsProcessTrusted() else { fail("no Accessibility permission") }
let args = CommandLine.arguments
switch args[1] {
case "red-button": // Click the front window's red button.
    let b = wait(5, "a window") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } }
    click(center(frame(b as! AXUIElement)))
case "yellow-button": // Click the front window's yellow button.
    let b = wait(5, "a window") { windows(args[2]).first.flatMap { get($0, "AXMinimizeButton") } }
    click(center(frame(b as! AXUIElement)))
case "red-button-quickly": // No pause between pressing and letting go, so the window is gone almost at once.
    let b = wait(5, "a window") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } }
    let p = center(frame(b as! AXUIElement))
    move(p); usleep(300_000)
    for _ in 0..<5 { // A click can be lost on its way, which says nothing about Porthole.
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
        }
        usleep(1_000_000)
        if shown(args[2]) == 0 { exit(0) }
        print("DRIVE: the click didn't land")
    }
    fail("the window wouldn't close")
case "close-quietly": // Close it without the pointer, like Command-W.
    let b = wait(20, "a window") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } } // On a new machine the app can be slow to answer.
    AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString)
case "shown": _ = wait(30, "\(args[3]) windows, now \(shown(args[2]))") { shown(args[2]) == Int(args[3])! ? true : nil }
case "front": // The app in use, and the one whose window is on top.
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let top = all.first { $0["kCGWindowLayer"] as? Int == 0 }?["kCGWindowOwnerName"] as? String
    print("\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")/\(top ?? "none")")
case "command-w": // To whichever window has the keyboard.
    command(13)
case "command-t": command(17)
case "type": // One letter.
    for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!.post(tap: .cghidEventTap); usleep(80_000) }
case "red-button-slide-off": // Press it, then let go somewhere else.
    let b = wait(5, "a window") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } }
    let p = center(frame(b as! AXUIElement))
    move(p); usleep(200_000)
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
    for step in 1...20 {
        usleep(30_000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: CGPoint(x: p.x + 8 * Double(step), y: p.y + 8 * Double(step)), mouseButton: .left)!.post(tap: .cghidEventTap)
    }
    CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: CGPoint(x: p.x + 160, y: p.y + 160), mouseButton: .left)!.post(tap: .cghidEventTap)
case "fill-screen":
    AXUIElementSetAttributeValue(wait(5, "a window") { windows(args[2]).first }, "AXFullScreen" as CFString, kCFBooleanTrue)
    usleep(4_000_000)
case "red-button-full-screen": // It only appears once the pointer rests at the top of the screen.
    move(CGPoint(x: 300, y: 300)); move(CGPoint(x: 300, y: 0)); usleep(2_000_000)
    let b = wait(5, "a red button") { windows(args[2]).first.flatMap { get($0, "AXCloseButton") } }
    print("DRIVE: the red button is at \(frame(b as! AXUIElement))")
    click(center(frame(b as! AXUIElement)))
case "answer": // Press a button in the question an app is asking.
    AXUIElementPerformAction(wait(5, args[3]) { item(args[3], in: app(args[2])) }, "AXPress" as CFString)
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
case "menu": // Choose an item from the menu bar menu.
    let icon = openMenu()
    AXUIElementPerformAction(wait(5, args[2]) { item(args[2], in: icon) }, "AXPress" as CFString)
case "settings-click": // Click something in the settings window by name, or the far end of it.
    let window = settings()
    let f = frame(wait(5, "\(args[2]) in settings") { item(args[2], in: window) })
    click(args.count > 3 ? CGPoint(x: f.maxX - 8, y: f.midY) : center(f))
case "announce": // What macOS sends when Accessibility is switched in System Settings, which editing its database skips.
    DistributedNotificationCenter.default().postNotificationName(.init("com.apple.accessibility.api"), object: nil, userInfo: nil, deliverImmediately: true)
    usleep(500_000)
case "allow-pictures": // macOS asks about the first picture in the middle of the screen, over whatever is there.
    for _ in 0..<30 {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let asked = all.filter { $0["kCGWindowLayer"] as? Int != 0 && $0["kCGWindowOwnerName"] as? String != "Porthole" }
            .compactMap { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! NSDictionary) }
            .first { (240...320).contains($0.width) && (300...420).contains($0.height) }
        guard let asked else { usleep(100_000); continue }
        click(CGPoint(x: asked.midX, y: asked.minY + asked.height * 0.82)); usleep(1_000_000)
        exit(0)
    }
    print("DRIVE: no question about pictures")
case "settings-close":
    click(center(frame(get(settings(), "AXCloseButton") as! AXUIElement)))
case "never-quit": // Tick an app in the menu bar menu, as a person would.
    let icon = openMenu()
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
case "point": // Rest on one of the panel's tiles, counting from 0.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 120 + 228 * Double(args[2])!, y: p.midY)); usleep(2_000_000)
case "panel-hover":
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 60, y: p.midY)); usleep(200_000)
case "cross": // From the icon slowly up through the gap below the panel, then into it.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: CGEvent(source: nil)!.location.x, y: p.maxY + 22)); usleep(700_000)
    move(CGPoint(x: p.midX, y: p.maxY - 20)); usleep(700_000)
case "peek": // Prints where the whole-window picture is, or "none".
    let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    print(all.filter { $0["kCGWindowOwnerName"] as? String == "Porthole" && $0["kCGWindowLayer"] as? Int == 19 }
        .compactMap { CGRect(dictionaryRepresentation: $0["kCGWindowBounds"] as! NSDictionary) }.first.map { "\($0)" } ?? "none")
case "where": print(windows(args[2]).first { get($0, "AXTitle") as? String == args[3] }.map { "\(frame($0))" } ?? "none")
case "full-screen": print(windows(args[2]).contains { get($0, "AXFullScreen") as? Bool == true } ? "yes" : "no")
case "middle-click": // On the panel's first tile.
    guard let p = panel() else { fail("no panel") }
    let spot = CGPoint(x: p.minX + 120, y: p.midY)
    move(spot); usleep(300_000)
    press(spot, .otherMouseDown, .otherMouseUp, .center)
case "panel-button": // The first tile's minimize (2) or full screen (1) button, counting from the right.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 120, y: p.midY)); usleep(300_000)
    click(CGPoint(x: p.minX + 10 + 220 - 16 - 22 * Double(args[2])!, y: p.minY + 10 + 14))
case "dock-click": // Click where the pointer is.
    click(CGEvent(source: nil)!.location)
case "pick": // Click the middle of the panel's first tile.
    guard let p = panel() else { fail("no panel") }
    click(CGPoint(x: p.minX + 120, y: p.midY))
case "panel-close": // Click the first tile's close button.
    guard let p = panel() else { fail("no panel") }
    move(CGPoint(x: p.minX + 120, y: p.midY)); usleep(300_000)
    click(CGPoint(x: p.minX + 10 + 220 - 16, y: p.minY + 10 + 14))
default: fail("unknown: \(args[1])")
}
