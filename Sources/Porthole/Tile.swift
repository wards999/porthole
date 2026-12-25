import AppKit

/// One window in the panel: its title, its picture, and its buttons while the pointer is on it.
@MainActor
final class Tile: NSView {
    static let inset: CGFloat = 8
    static let titleHeight: CGFloat = 32

    private static let titleStart: CGFloat = 32
    private static let roomForButtons: CGFloat = 180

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

    private let small = NSImageView()
    private let picture = NSImageView()
    private var hasPicture = false
    private let label: NSTextField
    private let canClose: Bool
    private var buttons: [NSButton] = []

    init(frame: CGRect, title: String, icon: NSImage? = nil, actions: [Action]) {
        label = NSTextField(labelWithString: title)
        canClose = actions.contains(.close)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10

        let top = frame.height - Self.titleHeight
        small.frame = CGRect(x: Self.inset, y: top + 7, width: 18, height: 18)
        small.image = icon
        addSubview(small)

        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: Self.titleStart, y: top + 7, width: frame.width - Self.titleStart - Self.inset, height: 17)
        addSubview(label)

        // The app's icon stands in until there is a picture, and stays if there can't be one.
        picture.frame = CGRect(x: Self.inset, y: Self.inset, width: frame.width - 2 * Self.inset, height: top - Self.inset)
        picture.imageScaling = .scaleProportionallyDown
        picture.image = icon
        picture.wantsLayer = true
        addSubview(picture)

        // Beside the title there is only room for both in a wide tile. In a narrow one the buttons go over the corner of
        // the picture, in colours of their own because a window can be any colour.
        let narrow = frame.width < Self.roomForButtons
        for (index, action) in actions.reversed().enumerated() { // From the right, where closing always is.
            let image = NSImage(systemSymbolName: action.look.symbol, accessibilityDescription: action.look.name) ?? NSImage()
            let button = NSButton(image: image, target: self, action: #selector(pressed))
            button.tag = action.rawValue
            button.isBordered = false
            button.frame = CGRect(x: frame.width - 26 - CGFloat(index) * 22, y: narrow ? top - 24 : top + 6, width: 20, height: 20)
            if narrow {
                button.symbolConfiguration = .init(paletteColors: [.white, .darkGray])
            } else {
                button.contentTintColor = .secondaryLabelColor
            }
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

    func show(icon: NSImage) {
        small.image = icon
        if !hasPicture { picture.image = icon }
    }

    func show(_ image: NSImage) {
        hasPicture = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.image = image
        // Follows the window's own outline, so a white window still stands out from a pale panel.
        let edge = NSShadow()
        edge.shadowColor = .black.withAlphaComponent(0.35)
        edge.shadowBlurRadius = 3
        edge.shadowOffset = NSSize(width: 0, height: -1)
        picture.shadow = edge
    }

    @objc private func pressed(_ sender: NSButton) { Action(rawValue: sender.tag).map(onAction) }

    private func highlight(_ on: Bool) {
        layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        buttons.forEach { $0.isHidden = !on }
        // The title makes room for buttons beside it.
        let end = on && bounds.width >= Self.roomForButtons ? buttons.last?.frame.minX : nil
        label.frame.size.width = (end ?? bounds.width - Self.inset) - Self.titleStart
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
