import AppKit
import ScreenCaptureKit

/// None of this runs on the main thread: macOS can take seconds to answer, even for an icon it hasn't drawn
/// before, and until then a panel that has been put up wouldn't appear.
enum Thumbnails {
    /// The app's icon, already drawn. Left to itself, an icon is only fetched as the panel is drawn.
    static func icon(of app: NSRunningApplication, scale: CGFloat) async -> NSImage? {
        let size = NSSize(width: 32, height: 32)
        var area = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        return app.icon?.cgImage(forProposedRect: &area, context: nil, hints: nil).map { NSImage(cgImage: $0, size: size) }
    }

    /// One small still picture per window. macOS does the shrinking, so no full-size copies are held for these.
    static func take(of ids: [CGWindowID], fitting size: CGSize, scale: CGFloat,
                     each: @escaping @MainActor @Sendable (CGWindowID, CGImage) -> Void) async {
        // Checked first so that hovering over the Dock never brings up a permission question.
        guard !ids.isEmpty, CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let window = content.windows.first(where: { $0.windowID == id }),
                  window.frame.width > 0, window.frame.height > 0 else { continue }
            let shrink = min(size.width / window.frame.width, size.height / window.frame.height, 1) * scale
            if let image = await picture(of: window, scale: shrink), !Task.isCancelled { await each(id, image) }
        }
    }

    /// One window at full sharpness, and where it is, measured from the top left.
    static func whole(_ id: CGWindowID) async -> (image: CGImage, frame: CGRect)? {
        guard CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false), !Task.isCancelled,
              let window = content.windows.first(where: { $0.windowID == id }), window.frame.width > 0, window.frame.height > 0 else { return nil }
        let frame = window.frame
        let scale = await MainActor.run {
            let place = flipped(frame)
            return NSScreen.screens.filter { $0.frame.intersects(place) }.map(\.backingScaleFactor).max() ?? 1
        }
        return await picture(of: window, scale: scale).map { ($0, frame) }
    }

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
