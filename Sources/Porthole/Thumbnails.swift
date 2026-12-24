import AppKit
import ScreenCaptureKit

enum Thumbnails {
    /// One small still picture per window. macOS does the shrinking, so no full-size copy is ever held here.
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
            let options = SCStreamConfiguration()
            options.width = max(1, Int(window.frame.width * shrink))
            options.height = max(1, Int(window.frame.height * shrink))
            options.scalesToFit = true
            options.showsCursor = false
            options.ignoreShadowsSingleWindow = true
            let filter = SCContentFilter(desktopIndependentWindow: window)
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: options),
               !Task.isCancelled {
                each(id, image)
            }
        }
    }
}
