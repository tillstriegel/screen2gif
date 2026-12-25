import AVFoundation
import CoreImage
import ImageIO

extension ImportMedia {
    /// Normalize stills and animated GIFs to the same 30 fps editing copy as movie imports.
    static func importImages(_ files: [URL], animated: Bool, imageFPS: Int, to destination: URL) async throws {
        let context = CIContext(options: [.cacheIntermediates: false])
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        var writer: FrameWriter?
        var size = CGSize.zero
        var seconds = 0.0
        var frame = 0
        defer { writer?.cancel() }

        for url in files {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                throw MediaError("Cannot read \(url.lastPathComponent).")
            }
            let count = animated ? CGImageSourceGetCount(source) : 1
            for index in 0..<count {
                try Task.checkCancellation()
                let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                seconds += animated ? GIFFrames.delay(in: info) : 1 / Double(imageFPS)
                let end = max(1, Int((seconds * 30).rounded()))
                guard end > frame else { continue }
                let buffer = try autoreleasepool {
                    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                        throw MediaError("Cannot decode \(url.lastPathComponent).")
                    }
                    let orientation = info?[kCGImagePropertyOrientation] as? Int32 ?? 1
                    let input = CIImage(cgImage: image).oriented(forExifOrientation: orientation)
                    if writer == nil { size = input.extent.size }
                    guard size == input.extent.size else { throw MediaError("Use images with matching dimensions.") }
                    let width = Int(ceil(size.width / 2)) * 2
                    let height = Int(ceil(size.height / 2)) * 2
                    if writer == nil {
                        writer = try FrameWriter(url: destination, width: width, height: height, fps: 30, realTime: false)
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
                while frame < end {
                    try await writer.appendWhenReady(buffer)
                    frame += 1
                }
            }
        }
        guard let writer else { throw MediaError("This image has no frames.") }
        try await writer.finish()
    }
}
