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

@Test func chosenSizeIsUsedUntilWindowsNoLongerFit() {
    let one = TileGrid(count: 1, within: screen.size, vertical: false, scale: 2)
    #expect(one.tile == CGSize(width: 440, height: 328))
    let many = TileGrid(count: 40, within: screen.size, vertical: false, scale: 2)
    #expect(many.tile.width < 440 && many.shown == 40)
    #expect(TileGrid(count: 1, within: screen.size, vertical: false, scale: 0.6).tile == CGSize(width: 132, height: 98))
}

@Test(arguments: [1, 2, 7, 20, 60, 500], [(true, 1.0), (false, 1.0), (true, 2.0), (false, 2.0), (true, 0.6), (false, 0.6)])
func everyTileIsInsideThePanelAndThePanelFits(count: Int, setup: (vertical: Bool, scale: Double)) {
    let grid = TileGrid(count: count, within: screen.size, vertical: setup.vertical, scale: setup.scale)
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
    #expect(corner.minX == 8 && corner.minY == 109)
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

@Test func webAppsAreToldFromTheirBrowser() {
    #expect(isWebApp("com.brave.Browser.app.abcdef", label: nil, of: "com.brave.Browser"))
    #expect(isWebApp("org.example.music", label: "com.brave.Browser", of: "com.brave.Browser"))
    #expect(!isWebApp("com.brave.Browser", label: nil, of: "com.brave.Browser"))
    #expect(!isWebApp("com.brave.Browser.app.abcdef", label: "com.brave.Browser", of: "com.google.Chrome"))
}
