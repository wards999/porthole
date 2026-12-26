import AppKit
import ApplicationServices
import PortholeCore

/// Shows an app's windows beside its Dock icon. The panel and its pictures exist only while on screen.
@MainActor
final class Previews {
    /// Called as a preview's close button is used, so that it counts as a red button.
    var onClose: (AXUIElement, NSRunningApplication) -> Void = { _, _ in }

    private var panel: NSPanel?
    private var iconFrame = CGRect.zero
    private var between = CGRect.zero
    private var opening: Task<Void, Never>?
    private var pictures: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var monitor: Any?
    private let peek = Peek()

    func hover(_ icon: DockIcon?) {
        opening?.cancel()
        guard let icon else {
            // With the panel up, the pointer may be on its way there: `pointerMoved` decides.
            if panel == nil { hide() }
            return
        }
        watchPointer()
        let delay = panel == nil ? Settings.previewDelay : 0.05
        opening = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // An app can be slow to answer the first time it is asked, or say it has no windows when it has.
            for pause in [0.25, 0.25, 0.25, 0.25, 0.5, 0.5, 1, 1, 2, 2, 0] {
                guard !Task.isCancelled, let self, !self.show(icon) else { return }
                try? await Task.sleep(for: .seconds(pause))
            }
            hoverLog.debug("gave up")
        }
    }

    func hide() {
        opening?.cancel()
        pictures?.cancel()
        leaving?.cancel()
        leaving = nil
        peek.hide()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    /// False if there is nothing to show yet, so it is worth asking again.
    @discardableResult
    private func show(_ icon: DockIcon, afterAction: Bool = false) -> Bool {
        // Read now rather than on arrival, because a magnified icon grows.
        guard let frame = icon.element.frame.map(flipped) else {
            hoverLog.debug("no answer about the icon")
            return false
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }),
              frame.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) || (afterAction && pointerIsNear()) else {
            guard panel != nil else { // An icon that has just joined the Dock is still moving into place.
                hoverLog.debug("the pointer isn't on the icon")
                return false
            }
            // The Dock can mention an icon again just as the pointer moves from it to the panel.
            if !pointerIsNear() { hide() }
            return true
        }
        guard let windows = openWindows(of: icon.app.processIdentifier)?.filter(\.isMain) else {
            hoverLog.debug("no answer about windows")
            return icon.app.isTerminated
        }
        hoverLog.debug("\(windows.count) windows")
        if windows.isEmpty, panel == nil { return false }
        guard !windows.isEmpty, windows.count > 1 || afterAction || !Settings.severalOnly else {
            hide()
            return true
        }

        let area = CGSize(width: screen.frame.width - 16, height: screen.frame.height - frame.height - 80)
        let grid = TileGrid(count: windows.count, within: area, vertical: icon.edge != .bottom, scale: Settings.previewSize)
        let content = NSView(frame: CGRect(origin: .zero, size: grid.size))
        let glass = NSGlassEffectView(frame: content.frame) // The same material as the Dock.
        glass.cornerRadius = 20
        glass.contentView = content

        var tiles: [CGWindowID: Tile] = [:]
        for (index, window) in windows.prefix(grid.shown).enumerated() {
            let tile = Tile(frame: grid.frame(at: index), title: window.title.isEmpty ? icon.app.localizedName ?? "" : window.title,
                            actions: actions(for: window))
            tile.onPick = { [weak self] in
                self?.hide()
                bringForward(window, of: icon.app)
            }
            tile.onAction = { [weak self] in self?.act($0, on: window, icon) }
            if let id = window.id, Settings.peek {
                tile.onPoint = { [weak self] on in if on { self?.peek.show(id) } else { self?.peek.leave() } }
            }
            content.addSubview(tile)
            if let id = window.id { tiles[id] = tile }
        }

        peek.hide()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        iconFrame = frame
        panel.contentView = glass
        let place = panelFrame(size: grid.size, icon: frame, screen: screen.frame, edge: icon.edge)
        panel.setFrame(place, display: true)
        // Over the Dock's name label, which the pointer crosses on its way up.
        between = icon.edge == .bottom ? CGRect(x: place.minX, y: frame.maxY, width: place.width, height: max(0, place.minY - frame.maxY)) : frame
        panel.orderFrontRegardless()
        panel.invalidateShadow()

        pictures?.cancel()
        let size = CGSize(width: grid.tile.width - 2 * Tile.inset, height: grid.tile.height - Tile.titleHeight - Tile.inset)
        let ids = windows.prefix(grid.shown).compactMap(\.id)
        let waiting = tiles, scale = screen.backingScaleFactor
        let all = content.subviews.compactMap { $0 as? Tile }, app = icon.app
        Task {
            guard let image = await Thumbnails.icon(of: app, scale: scale) else { return }
            all.forEach { $0.show(icon: image) }
        }
        pictures = Task { [weak panel] in
            await Thumbnails.take(of: ids, fitting: size, scale: scale) { waiting[$0]?.show(NSImage(cgImage: $1, size: .zero)) }
            panel?.invalidateShadow()
        }
        return true
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu // Above the Dock.
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }

    /// The pointer is followed only while it is on a Dock icon or the panel is up.
    private func watchPointer() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            // Clicks on the panel itself aren't reported here, so this one is somewhere else, such as the Dock icon.
            if event.type == .leftMouseDown || event.type == .rightMouseDown { self.hide() } else { self.pointerMoved() }
        }
    }

    private func pointerMoved() {
        guard panel != nil, !pointerIsNear() else {
            leaving?.cancel()
            leaving = nil
            return
        }
        guard leaving == nil else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled, let self else { return }
            self.leaving = nil
            if !self.pointerIsNear() { self.hide() }
        }
    }

    private func pointerIsNear() -> Bool {
        guard let panel else { return false }
        return [panel.frame, iconFrame, between].contains { $0.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) }
    }

    /// Only what the window can do: a small dialog can't fill the screen, nor a full-screen window be minimized.
    private func actions(for window: AppWindow) -> [Tile.Action] {
        guard let element = window.element else { return [] }
        return Tile.Action.allCases.filter {
            switch $0 {
            case .minimize: !window.isMinimized && element.element(kAXMinimizeButtonAttribute)?.value(kAXEnabledAttribute) as? Bool == true
            case .fullScreen: element.element(kAXFullScreenButtonAttribute) != nil
            case .close: true
            }
        }
    }

    private func act(_ action: Tile.Action, on window: AppWindow, _ icon: DockIcon) {
        guard let element = window.element else { return }
        switch action {
        case .minimize:
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        case .fullScreen:
            hide()
            bringForward(window, of: icon.app)
            let on = element.value("AXFullScreen") as? Bool ?? false
            Task {
                if window.isMinimized { try? await Task.sleep(for: .seconds(0.6)) } // Until it is out of the Dock.
                AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, on ? kCFBooleanFalse : kCFBooleanTrue)
            }
            return
        case .close:
            guard let button = element.element(kAXCloseButtonAttribute) else { return }
            onClose(element, icon.app)
            AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
        peek.hide()
        opening?.cancel()
        opening = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled, let self, self.panel != nil else { return }
            self.show(icon, afterAction: true)
        }
    }
}

/// Accessibility measures down from the top of the main screen, AppKit up from its bottom.
@MainActor
func flipped(_ frame: CGRect) -> CGRect {
    let height = NSScreen.screens.first?.frame.height ?? 0
    return CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
}

@MainActor
private func bringForward(_ window: AppWindow, of app: NSRunningApplication) {
    if app.isHidden { app.unhide() }
    if window.isMinimized, let element = window.element {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
    let moved = window.id.map { Private.bringForward($0, pid: app.processIdentifier) } ?? false
    if let element = window.element { AXUIElementPerformAction(element, kAXRaiseAction as CFString) }
    if !moved {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
}
