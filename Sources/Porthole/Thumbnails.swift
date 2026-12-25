import AppKit
import ScreenCaptureKit

enum Thumbnails {
    /// One small still picture per window. macOS does the shrinking, so no full-size copies are held for these.
    @MainActor
    static func take(of ids: [CGWindowID], fitting size: CGSize, scale: CGFloat,
                     each: @MainActor (CGWindowID, CGImage) -> Void) async {
        // Checked first so that hovering over the Dock never brings up a permission question.
        guard !ids.isEmpty, CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  window.frame.width > 0, window.frame.height > 0 else { continue }
            let shrink = min(size.width / window.frame.width, size.height / window.frame.height, 1) * scale
            if let image = await picture(of: window, scale: shrink), !Task.isCancelled { each(id, image) }
        }
    }

    /// One window at full sharpness, and where it is, measured from the top left.
    @MainActor
    static func whole(_ id: CGWindowID) async -> (image: CGImage, frame: CGRect)? {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false), !Task.isCancelled,
              let window = content.windows.first(where: { $0.windowID == id }), window.frame.width > 0, window.frame.height > 0 else { return nil }
        let place = flipped(window.frame)
        let scale = NSScreen.screens.filter { $0.frame.intersects(place) }.map(\.backingScaleFactor).max() ?? 1
        return await picture(of: window, scale: scale).map { ($0, window.frame) }
    }

    @MainActor
    private static func picture(of window: SCWindow, scale: CGFloat) async -> CGImage? {
        let options = SCStreamConfiguration()
        options.width = max(1, Int(window.frame.width * scale))
        options.height = max(1, Int(window.frame.height * scale))
        options.scalesToFit = true
        options.showsCursor = false
        options.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: options)
    }
}
