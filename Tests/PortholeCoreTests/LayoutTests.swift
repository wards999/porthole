import CoreGraphics
import Testing
@testable import PortholeCore

private let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)

@Test func oneRowWhenThereIsRoom() {
    let grid = TileGrid(count: 3, within: screen.size, vertical: false)
    #expect(grid.columns == 3 && grid.rows == 1 && grid.shown == 3)
    #expect(grid.tile == TileGrid.fullTile)
}

@Test func sideDockStacksTiles() {
    let grid = TileGrid(count: 3, within: screen.size, vertical: true)
    #expect(grid.columns == 1 && grid.rows == 3)
}

@Test(arguments: [1, 2, 7, 20, 60, 500], [true, false])
func everyTileIsInsideThePanelAndThePanelFits(count: Int, vertical: Bool) {
    let grid = TileGrid(count: count, within: screen.size, vertical: vertical)
    let panel = CGRect(origin: .zero, size: grid.size)
    #expect(panel.width <= screen.width && panel.height <= screen.height)
    #expect(grid.columns * grid.rows >= grid.shown)
    let frames = (0..<grid.shown).map(grid.frame(at:))
    for (index, frame) in frames.enumerated() {
        #expect(panel.contains(frame))
        #expect(!frames[..<index].contains { $0.intersects(frame) })
    }
}

@Test func panelStaysOnScreenBesideTheIcon() {
    let size = CGSize(width: 700, height: 180)
    let corner = panelFrame(size: size, icon: CGRect(x: 5, y: 5, width: 60, height: 60), screen: screen, edge: .bottom)
    #expect(corner.minX == 8 && corner.minY == 73)
    let right = panelFrame(size: size, icon: CGRect(x: 1405, y: 900, width: 60, height: 60), screen: screen, edge: .right)
    #expect(right.maxX == 1397 && right.maxY == 948)
}

@Test func onlyTopCornersCanBeCloseButtons() {
    let window = CGRect(x: 100, y: 100, width: 800, height: 600)
    #expect(couldBeCloseButton(CGPoint(x: 118, y: 118), window: window))
    #expect(couldBeCloseButton(CGPoint(x: 882, y: 118), window: window))
    #expect(!couldBeCloseButton(CGPoint(x: 500, y: 118), window: window))
    #expect(!couldBeCloseButton(CGPoint(x: 118, y: 400), window: window))
    #expect(!couldBeCloseButton(CGPoint(x: 90, y: 118), window: window))
}
