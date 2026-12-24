import AppKit

/// The app icon in one color, as the menu bar wants it: a window seen through a porthole.
@MainActor
func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor.black.set()
        let ring = NSBezierPath(ovalIn: NSRect(x: 1.4, y: 1.4, width: 15.2, height: 15.2))
        ring.lineWidth = 1.6
        ring.stroke()

        NSBezierPath(ovalIn: NSRect(x: 3.3, y: 3.3, width: 11.4, height: 11.4)).addClip()
        let window = NSBezierPath(roundedRect: NSRect(x: 5.4, y: 6.2, width: 20, height: 20), xRadius: 1.2, yRadius: 1.2)
        for x in [6.6, 9, 11.4] { window.appendOval(in: NSRect(x: x, y: 7.4, width: 1.6, height: 1.6)) }
        window.appendRect(NSRect(x: 5.4, y: 10.2, width: 20, height: 0.8)) // Below the title bar.
        window.windingRule = .evenOdd
        window.fill()
        return true
    }
    image.isTemplate = true // macOS colors it to suit the menu bar.
    image.accessibilityDescription = "Porthole"
    return image
}
