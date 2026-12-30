// While you talk, notice when the window changes (scrolling, switching) and keep the new text.
import AppKit

@MainActor final class Watcher {
    private var loop: Task<Void, Never>?
    private var last: CGImage?, lastPrint: [UInt8] = [], reads: [Task<[String], Never>] = [], failure: Error?
    private(set) var views = 0

    func start(onView: @escaping @MainActor (Int) -> Void) {
        loop = Task {
            let began = Date()
            while !Task.isCancelled && Date().timeIntervalSince(began) < 300 {
                if await look() { onView(views) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Returns true when there was something new. Unchanged screens cost only a tiny comparison.
    private func look() async -> Bool {
        if Keys.inPasswordField { return false }
        do {
            let image = try await Capture.image(wholeScreen: false)
            let print = Self.fingerprint(image)
            let changed = lastPrint.isEmpty || zip(print, lastPrint).filter { abs(Int($0) - Int($1)) > 12 }.count > print.count / 50
            guard changed, views < 40 else { return false }
            // The view is kept straight away. Text is read only once there is more than one, in the background.
            if let first = last, views == 1 { reads.append(Self.read(first)) }
            last = image; lastPrint = print; views += 1
            if views > 1 { reads.append(Self.read(image)) }
            return true
        } catch { failure = error; return false }
    }

    private static func read(_ image: CGImage) -> Task<[String], Never> {
        Task.detached { (try? Secrets.lines(image).map(\.text)) ?? [] }
    }

    static func fingerprint(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 64 * 64)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .low
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        return pixels
    }

    func stop() { loop?.cancel() }

    /// The latest picture, plus the collected text if more than one view was seen.
    func finish() async throws -> (jpeg: Data, text: String, views: Int) {
        loop?.cancel(); await loop?.value
        if last == nil { _ = await lookOnce() }
        guard let last else { throw failure ?? Failure(errorDescription: "Could not read the screen") }
        // Lines already seen are skipped, so overlapping scroll positions don't repeat.
        var seen = Set<String>(), collected: [String] = []
        for read in reads {
            for line in await read.value where seen.insert(line.trimmingCharacters(in: .whitespaces)).inserted { collected.append(line) }
        }
        return (try Capture.encode(last), String(collected.joined(separator: "\n").prefix(20000)), views)
    }
    private func lookOnce() async -> Bool { await Task { await look() }.value }
}
