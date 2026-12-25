import AppKit

/// Shows a whole window where it really is while the pointer rests on its preview. It is a picture, so nothing
/// moves or changes desktop, and it is let go as soon as the pointer leaves.
@MainActor
final class Peek {
    private var window: NSPanel?
    private var task: Task<Void, Never>?

    func show(_ id: CGWindowID) {
        task?.cancel()
        let delay = window == nil ? 0.4 : 0.1
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let shot = await Thumbnails.whole(id), !Task.isCancelled else { return }
            self?.put(shot.image, at: flipped(shot.frame))
        }
    }

    /// Waits a moment, in case the pointer is only crossing to the next preview.
    func leave() {
        task?.cancel()
        guard window != nil else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.15))
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        task?.cancel()
        task = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }

    private func put(_ image: CGImage, at frame: CGRect) {
        let window = self.window ?? makeWindow()
        self.window = window
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        window.contentView = view
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        window.invalidateShadow()
    }

    private func makeWindow() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1) // Over the windows, under the Dock.
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return window
    }
}
