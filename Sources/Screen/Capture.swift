// Screenshot of the window in use (or the whole display), never including our own panel.
import AppKit
import ScreenCaptureKit

enum Capture {
    static func jpeg(wholeScreen: Bool) async throws -> Data { try encode(try await image(wholeScreen: wholeScreen)) }

    #if TESTHOOKS
    static var testFrame = 0
    #endif

    static func image(wholeScreen: Bool) async throws -> CGImage {
        #if TESTHOOKS
        if let path = ProcessInfo.processInfo.environment["TEST_IMAGE"] {
            // TEST_SCROLL lists pictures to step through, as if you were scrolling.
            let frames = ProcessInfo.processInfo.environment["TEST_SCROLL"]?.split(separator: ",").map(String.init) ?? [path]
            let frame = frames[min(testFrame, frames.count - 1)]; testFrame += 1
            return NSImage(contentsOfFile: frame)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        }
        #endif
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let me = ProcessInfo.processInfo.processIdentifier
        let excluded = Set(Pref.excluded)
        if !wholeScreen, let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, excluded.contains(id) {
            throw Failure(errorDescription: "This app is on your never-look list.")
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
        let window = order.lazy.compactMap { id in content.windows.first { $0.windowID == id } }
            .first { $0.windowLayer == 0 && $0.owningApplication?.processID == front && front != me && $0.frame.width > 300 && $0.frame.height > 200 }
        if let window, !wholeScreen { return try await grab(SCContentFilter(desktopIndependentWindow: window), longest: 1800) }
        let hidden = content.applications.filter { $0.processID == me || excluded.contains($0.bundleIdentifier) }
        let main = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        let displays = wholeScreen ? content.displays.sorted { $0.frame.minX < $1.frame.minX } : [main].compactMap { $0 }
        var shots: [CGImage] = []
        for display in displays.prefix(3) {
            shots.append(try await grab(SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: []), longest: 1800))
        }
        guard let first = shots.first else { throw Failure(errorDescription: "No display to read") }
        if shots.count == 1 { return first }
        // Several displays are placed side by side in one picture.
        let width = shots.reduce(0) { $0 + $1.width }, height = shots.map(\.height).max()!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return first }
        var x = 0
        for shot in shots { context.draw(shot, in: CGRect(x: x, y: height - shot.height, width: shot.width, height: shot.height)); x += shot.width }
        return context.makeImage() ?? first
    }

    private static func grab(_ filter: SCContentFilter, longest: Double) async throws -> CGImage {
        let size = filter.contentRect.size
        let scale = min(Double(filter.pointPixelScale), longest / max(size.width, size.height))
        let config = SCStreamConfiguration()
        config.width = Int(size.width * scale); config.height = Int(size.height * scale); config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    static func encode(_ image: CGImage) throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        else { throw Failure(errorDescription: "Could not read the screenshot") }
        return data
    }
}
