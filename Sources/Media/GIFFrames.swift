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

    public init(url: URL) async throws {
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
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard delays.indices.contains(index),
              let frame = CGImageSourceCreateImageAtIndex(source, index, options) else {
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
