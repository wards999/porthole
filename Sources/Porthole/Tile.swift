import AppKit

/// One window in the panel: its title, its picture, and its buttons while the pointer is on it.
@MainActor
final class Tile: NSView {
    static let inset: CGFloat = 8
    static let titleHeight: CGFloat = 28

    var onPick: () -> Void = {}
    var onAction: (Action) -> Void = { _ in }
    var onPoint: (Bool) -> Void = { _ in }

    /// In the order they are shown.
    enum Action: Int, CaseIterable {
        case minimize, fullScreen, close

        fileprivate var look: (symbol: String, name: String) {
            switch self {
            case .minimize: ("minus.circle.fill", "Minimize window")
            case .fullScreen: ("arrow.up.left.and.arrow.down.right.circle.fill", "Full screen")
            case .close: ("xmark.circle.fill", "Close window")
            }
        }
    }

    private let picture = NSImageView()
    private let label: NSTextField
    private let canClose: Bool
    private var buttons: [NSButton] = []

    init(frame: CGRect, title: String, icon: NSImage?, actions: [Action]) {
        label = NSTextField(labelWithString: title)
        canClose = actions.contains(.close)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8

        let top = frame.height - Self.titleHeight
        let small = NSImageView(frame: CGRect(x: Self.inset, y: top + 6, width: 16, height: 16))
        small.image = icon
        addSubview(small)

        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: 30, y: top + 6, width: frame.width - 30 - Self.inset, height: 16)
        addSubview(label)

        // The app's icon stands in until there is a picture, and stays if there can't be one.
        picture.frame = CGRect(x: Self.inset, y: Self.inset, width: frame.width - 2 * Self.inset, height: top - Self.inset)
        picture.imageScaling = .scaleProportionallyDown
        picture.image = icon
        addSubview(picture)

        for (index, action) in actions.reversed().enumerated() { // From the right, where closing always is.
            let image = NSImage(systemSymbolName: action.look.symbol, accessibilityDescription: action.look.name) ?? NSImage()
            let button = NSButton(image: image, target: self, action: #selector(pressed))
            button.tag = action.rawValue
            button.isBordered = false
            button.frame = CGRect(x: frame.width - 26 - CGFloat(index) * 22, y: top + 4, width: 20, height: 20)
            button.isHidden = true
            addSubview(button)
            buttons.append(button)
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ image: NSImage) {
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.image = image
    }

    @objc private func pressed(_ sender: NSButton) { Action(rawValue: sender.tag).map(onAction) }

    private func highlight(_ on: Bool) {
        layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        buttons.forEach { $0.isHidden = !on }
        // The title makes room for the buttons.
        label.frame.size.width = (on ? buttons.last?.frame.minX ?? bounds.width - Self.inset : bounds.width - Self.inset) - 30
        onPoint(on)
    }

    // Clicks on the title and picture belong to the tile; only the buttons are separate.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { highlight(true) }
    override func mouseExited(with event: NSEvent) { highlight(false) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() }
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, canClose { onAction(.close) }
    }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
}
