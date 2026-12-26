import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Read the encoded GIF, including its palette, variable delays and final pause.
public actor GIFFrames {
    public nonisolated let size: CGSize
    public nonisolated let bytes: Int
    public nonisolated let delays: [Double]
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
            return Self.delay(in: frame)
        }
    }

    static func delay(in properties: [CFString: Any]?) -> Double {
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
        return delay > 0 ? delay : 0.1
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
