import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Read the encoded GIF, including its palette, variable delays and final pause.
public actor GIFFrames {
    public nonisolated let size: CGSize
    public nonisolated let bytes: Int
    public nonisolated let delays: [Double]
    public nonisolated let starts: [Double]
    public nonisolated let duration: Double
    public nonisolated let playCount: Int
    private let source: CGImageSource
    private var canvas: GIFCanvas?

    public init(url: URL) async throws {
        try await self.init(url: url, draft: nil)
    }

    public init(preview: EncodedMedia) async throws {
        try await self.init(url: preview.url, draft: preview)
    }

    private init(url: URL, draft: EncodedMedia?) async throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) == UTType.gif.identifier as CFString, CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw MediaError("Cannot open this GIF. Check that the file is still available.")
        }
        self.source = source
        size = CGSize(width: width, height: height)
        bytes = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        let global = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = global?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        playCount = gif?[kCGImagePropertyGIFLoopCount] as? Int ?? 1
        delays = try (0..<CGImageSourceGetCount(source)).map { index in
            try Task.checkCancellation()
            let frame = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return ImportMedia.animationDelay(in: frame) ?? 0.1
        }
        // GIF times are in hundredths. Accumulating seconds would put some
        // exact boundaries just beyond the corresponding slider position.
        var ticks = 0
        starts = delays.map { delay in
            defer { ticks += max(1, Int((delay * 100).rounded())) }
            return Double(ticks) / 100
        }
        duration = Double(ticks) / 100
        if let draft, size == draft.result.size {
            canvas = try? GIFCanvas(url: url, size: size, count: delays.count)
            try Task.checkCancellation()
        }
    }

    public nonisolated func frameIndex(at seconds: Double) -> Int {
        var low = 0
        var high = starts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if starts[middle] <= seconds { low = middle }
            else { high = middle }
        }
        return low
    }

    public func image(at index: Int) throws -> CGImage {
        try Task.checkCancellation()
        guard delays.indices.contains(index) else { throw MediaError("That GIF frame is not available.") }
        if let canvas {
            do { return try canvas.image(at: index) }
            catch is CancellationError { throw CancellationError() }
            catch { self.canvas = nil } // An unfamiliar layout can still use ImageIO.
        }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let frame = CGImageSourceCreateImageAtIndex(source, index, options) else {
            throw MediaError("Cannot decode frame \(index + 1).")
        }
        // ImageIO can defer GIF compositing until the first draw, even with
        // immediate caching. Resolve it on this actor before updating the view.
        guard let context = CGContext(data: nil, width: frame.width, height: frame.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw MediaError("Cannot allocate the GIF preview.")
        }
        context.setBlendMode(.copy)
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        try Task.checkCancellation()
        guard let rendered = context.makeImage() else { throw MediaError("Cannot display this GIF frame.") }
        return rendered
    }
}
