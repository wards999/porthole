import CoreGraphics

/// Which side of the screen the Dock is on.
public enum DockEdge: Sendable { case bottom, left, right }

/// How the preview tiles are arranged.
public struct TileGrid: Equatable, Sendable {
    public static let gap: CGFloat = 8
    public static let padding: CGFloat = 10
    static let fullTile = CGSize(width: 220, height: 164)

    public let columns: Int
    public let rows: Int
    public let tile: CGSize
    /// Fewer than asked for only when even the smallest tiles can't all fit.
    public let shown: Int

    public init(count: Int, within area: CGSize, vertical: Bool, scale: CGFloat = 1) {
        func fit(_ length: CGFloat, _ tile: CGFloat) -> Int {
            max(1, Int((length - 2 * Self.padding + Self.gap) / (tile + Self.gap)))
        }
        var tile = Self.fullTile, across = 1, down = 1
        // The size asked for, or the largest smaller one that lets every window in.
        let smallest = min(scale, 0.6)
        for scale in [scale, scale * 0.8, scale * 0.6, smallest].filter({ $0 >= smallest }) {
            tile = CGSize(width: (Self.fullTile.width * scale).rounded(), height: (Self.fullTile.height * scale).rounded())
            across = fit(area.width, tile.width)
            down = fit(area.height, tile.height)
            if across * down >= count { break }
        }
        let shown = max(1, min(count, across * down))
        if vertical {
            rows = min(shown, down)
            columns = (shown + rows - 1) / rows
        } else {
            columns = min(shown, across)
            rows = (shown + columns - 1) / columns
        }
        self.tile = tile
        self.shown = shown
    }

    public var size: CGSize {
        CGSize(width: CGFloat(columns) * (tile.width + Self.gap) - Self.gap + 2 * Self.padding,
               height: CGFloat(rows) * (tile.height + Self.gap) - Self.gap + 2 * Self.padding)
    }

    /// Reading order from the top left, in bottom-left coordinates.
    public func frame(at index: Int) -> CGRect {
        let column = CGFloat(index % columns), row = CGFloat(index / columns)
        return CGRect(x: Self.padding + column * (tile.width + Self.gap),
                      y: size.height - Self.padding - tile.height - row * (tile.height + Self.gap),
                      width: tile.width, height: tile.height)
    }
}

/// Puts the panel beside its Dock icon, clear of the name label that a Dock at the bottom shows above it,
/// and keeps it on the screen. Bottom-left coordinates.
public func panelFrame(size: CGSize, icon: CGRect, screen: CGRect, edge: DockEdge) -> CGRect {
    let gap: CGFloat = 8
    var origin: CGPoint
    switch edge {
    case .bottom: origin = CGPoint(x: icon.midX - size.width / 2, y: icon.maxY + 44)
    case .left: origin = CGPoint(x: icon.maxX + gap, y: icon.midY - size.height / 2)
    case .right: origin = CGPoint(x: icon.minX - gap - size.width, y: icon.midY - size.height / 2)
    }
    origin.x = max(screen.minX + gap, min(origin.x, screen.maxX - size.width - gap))
    origin.y = max(screen.minY + gap, min(origin.y, screen.maxY - size.height - gap))
    return CGRect(origin: origin, size: size)
}

/// A cheap first look at a click: could it be on a window's red button at all?
/// Right-to-left languages put the buttons on the right.
public func couldBeCloseButton(_ point: CGPoint, window: CGRect) -> Bool {
    window.contains(point) && point.y - window.minY < 70
        && min(point.x - window.minX, window.maxX - point.x) < 70
}

/// Chrome, Brave, Edge and the like name an installed web app after themselves, com.brave.Browser.app.abc,
/// and label it with the browser it needs.
public func isWebApp(_ id: String, label: String?, of browser: String) -> Bool {
    label == browser || id.hasPrefix(browser + ".app.")
}
