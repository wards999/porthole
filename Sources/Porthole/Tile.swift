import AppKit

/// One window in the panel: its title, its picture, and a close button while the pointer is on it.
@MainActor
final class Tile: NSView {
    static let inset: CGFloat = 8
    static let titleHeight: CGFloat = 28

    var onPick: () -> Void = {}
    var onClose: () -> Void = {}

    private let picture = NSImageView()
    private var closeButton: NSButton?

    init(frame: CGRect, title: String, icon: NSImage?, canClose: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8

        let top = frame.height - Self.titleHeight
        let small = NSImageView(frame: CGRect(x: Self.inset, y: top + 6, width: 16, height: 16))
        small.image = icon
        addSubview(small)

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: 30, y: top + 6, width: frame.width - 30 - 28, height: 16)
        addSubview(label)

        // The app's icon stands in until there is a picture, and stays if there can't be one.
        picture.frame = CGRect(x: Self.inset, y: Self.inset, width: frame.width - 2 * Self.inset, height: top - Self.inset)
        picture.imageScaling = .scaleProportionallyDown
        picture.image = icon
        addSubview(picture)

        if canClose {
            let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close window") ?? NSImage()
            let button = NSButton(image: image, target: self, action: #selector(closePressed))
            button.isBordered = false
            button.frame = CGRect(x: frame.width - 26, y: top + 4, width: 20, height: 20)
            button.isHidden = true
            addSubview(button)
            closeButton = button
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ image: CGImage) {
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.image = NSImage(cgImage: image, size: .zero)
    }

    @objc private func closePressed() { onClose() }

    private func highlight(_ on: Bool) {
        layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        closeButton?.isHidden = !on
    }

    // Clicks on the title and picture belong to the tile; only the close button is separate.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === closeButton ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { highlight(true) }
    override func mouseExited(with event: NSEvent) { highlight(false) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() }
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, closeButton != nil { onClose() }
    }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
}
