import AVFoundation
import CoreImage
import ImageIO

extension ImportMedia {
    static func animationDelay(in properties: [CFString: Any]?) -> Double? {
        guard let properties else { return nil }
        let keys = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime)
        ]
        for (format, raw, adjusted) in keys {
            guard let info = properties[format] as? [CFString: Any],
                  let delay = info[raw] as? Double ?? info[adjusted] as? Double else { continue }
            return delay.isFinite && delay > 0 && delay <= 65535 ? delay : 0.1
        }
        return nil
    }

    /// Decode a pasted image in memory. Give a still two seconds on the
    /// timeline and preserve the original delays of an animation.
    public static func convertImage(_ data: Data, to destination: URL,
                                    progress: (MediaProgress) -> Void = { _ in }) async throws {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw MediaError("Cannot read the image on the clipboard.")
        }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let animated = animationDelay(in: info) != nil
        try await writeImages(count: 1, animated: animated, imageFPS: 1, stillTicks: 2,
                              to: destination, progress: progress) { _ in
            (source, "the image on the clipboard")
        }
    }

    static func importImages(_ files: [URL], animated: Bool, imageFPS: Int, to destination: URL,
                             engine: MediaEngine, progress: (MediaProgress) -> Void) async throws {
        try await writeImages(count: files.count, animated: animated, imageFPS: imageFPS,
                              to: destination, progress: progress) { index in
            let url = files[index]
            return (try imageSource(url, useFFmpeg: !animated && engine == .ffmpeg), url.lastPathComponent)
        }
    }

    /// Keep one sample per image. Round cumulative end times to avoid drift
    /// when a frame duration is a fraction of a millisecond.
    private static func writeImages(count fileCount: Int, animated: Bool, imageFPS: Int, stillTicks: Int64 = 1,
                                    to destination: URL, progress: (MediaProgress) -> Void,
                                    open: (Int) throws -> (CGImageSource, String)) async throws {
        let context = CIContext(options: [.cacheIntermediates: false])
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        var writer: FrameWriter?
        var size = CGSize.zero
        let rate = animated ? 100 : imageFPS
        let scale: Int32 = 60_000
        var elapsed = 0.0
        var written: Int64 = 0
        defer { writer?.cancel() }

        for fileIndex in 0..<fileCount {
            try Task.checkCancellation()
            let (source, name) = try open(fileIndex)
            let count = animated ? CGImageSourceGetCount(source) : 1
            for index in 0..<count {
                try Task.checkCancellation()
                let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                var ticks = stillTicks
                if animated {
                    elapsed += animationDelay(in: info) ?? 0.1
                    ticks = max(1, Int64((elapsed * Double(scale)).rounded()) - written)
                    written += ticks
                } else if animationDelay(in: info) != nil ||
                            (CGImageSourceGetCount(source) > 1 && info?[kCGImagePropertyGIFDictionary] != nil) {
                    // Inspect a folder image when it is open for decoding.
                    // A separate pass would read every file twice.
                    throw MediaError("Import \(name) separately. A sequence needs still images.")
                }
                let buffer = try autoreleasepool {
                    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                        throw MediaError("Cannot decode \(name).")
                    }
                    let orientation = info?[kCGImagePropertyOrientation] as? Int32 ?? 1
                    let input = CIImage(cgImage: image).oriented(forExifOrientation: orientation)
                    if writer == nil { size = input.extent.size }
                    guard size == input.extent.size else {
                        throw MediaError("\(name) has a different size. Use images with matching dimensions.")
                    }
                    let width = Int(ceil(size.width / 2)) * 2
                    let height = Int(ceil(size.height / 2)) * 2
                    if writer == nil {
                        writer = try FrameWriter(url: destination, width: width, height: height, fps: rate,
                                                 realTime: false, timeScale: animated ? scale : nil)
                    }
                    var pixelBuffer: CVPixelBuffer?
                    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
                    guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &pixelBuffer) == kCVReturnSuccess,
                          let pixelBuffer else { throw MediaError("Cannot allocate an image frame.") }
                    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                    let padded = input.transformed(by: CGAffineTransform(translationX: 0, y: bounds.height - size.height))
                    context.render(padded.composited(over: CIImage(color: .black)), to: pixelBuffer,
                                   bounds: bounds, colorSpace: color)
                    return pixelBuffer
                }
                guard let writer else { throw MediaError("Cannot create the image sequence.") }
                try await writer.appendWhenReady(buffer, holdingFor: ticks)
                let frame = animated ? index : fileIndex
                let total = animated ? count : fileCount
                if frame % max(1, total / 100) == 0 || frame == total - 1 {
                    progress(.frame(animated ? "Importing animation" : "Importing images", index: frame, count: total))
                }
            }
        }
        guard let writer else { throw MediaError("This image has no frames.") }
        try await writer.finish()
    }

    /// Decode mixed sequences one file at a time. A concatenated stream can
    /// treat the entire sequence as the codec of the first picture.
    private static func imageSource(_ url: URL, useFFmpeg: Bool) throws -> CGImageSource {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 {
            return source
        }
        guard useFFmpeg else { throw MediaError("Cannot read \(url.lastPathComponent).") }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: png) }
        try FFmpeg.run(["-i", url.path, "-frames:v", "1", png.path])
        let data = try Data(contentsOf: png)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw MediaError("Cannot decode \(url.lastPathComponent).")
        }
        return source
    }
}
