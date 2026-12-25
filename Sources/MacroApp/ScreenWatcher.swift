import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

struct RGB: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double

    /// 0 (identical) to about 441 (black vs white).
    func distance(to o: RGB) -> Double {
        let dr = r - o.r, dg = g - o.g, db = b - o.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}

enum WatchError: LocalizedError {
    case noDisplay
    var errorDescription: String? { "No screen found at that spot." }
}

/// Streams a tiny 5×5 area of the screen and keeps its average color up to date.
/// The mouse pointer and this app's own windows are left out of the picture.
final class ScreenWatcher: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "macro.screenwatcher", qos: .userInteractive)
    private let lock = NSLock()
    private var _latest: RGB?

    var latest: RGB? {
        lock.lock(); defer { lock.unlock() }
        return _latest
    }

    func start(at point: CGPoint) async throws {
        await stop()
        clearLatest()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(point) })
            ?? content.displays.first else { throw WatchError.noDisplay }
        let bounds = CGDisplayBounds(display.displayID)
        let pid = ProcessInfo.processInfo.processIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == pid }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

        let size: CGFloat = 5
        let x = min(max(point.x - bounds.minX - size / 2, 0), bounds.width - size)
        let y = min(max(point.y - bounds.minY - size / 2, 0), bounds.height - size)

        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: x, y: y, width: size, height: size)
        config.width = Int(size)
        config.height = Int(size)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.queueDepth = 3

        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    private func clearLatest() {
        lock.lock()
        _latest = nil
        lock.unlock()
    }

    func stop() async {
        guard let s = stream else { return }
        stream = nil
        try? await s.stopCapture()
    }

    /// Reads the color at a point once.
    static func sample(at point: CGPoint) async -> RGB? {
        let watcher = ScreenWatcher()
        do { try await watcher.start(at: point) } catch { return nil }
        var color: RGB?
        for _ in 0..<100 {
            color = watcher.latest
            if color != nil { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        await watcher.stop()
        return color
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let pb = sampleBuffer.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }

        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var r = 0.0, g = 0.0, b = 0.0
        for row in 0..<h {
            for col in 0..<w {
                let o = row * rowBytes + col * 4
                b += Double(p[o])
                g += Double(p[o + 1])
                r += Double(p[o + 2])
            }
        }
        let n = Double(w * h)
        guard n > 0 else { return }
        lock.lock()
        _latest = RGB(r: r / n, g: g / n, b: b / n)
        lock.unlock()
    }
}
