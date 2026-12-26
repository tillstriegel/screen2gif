import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

extension MovieComposition {
    /// AVFoundation samples the edited timeline at the requested frame rate.
    /// Stream one frame at a time to ImageIO, which chooses its own palette.
    func writeGIF(to url: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                  progress: (String) -> Void) throws {
        let fps = settings.fps
        let count = max(1, Int((duration.seconds * Double(fps)).rounded()))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.videoComposition = instructions(crop: crop, size: size, fps: fps)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MediaError("Cannot read the edited movie.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? MediaError("Cannot start reading the movie.") }
        defer { reader.cancelReading() }

        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw MediaError("Cannot create a GIF.")
        }
        // A global palette makes ImageIO buffer the entire movie until finalize.
        // Per-frame palettes keep memory bounded on long or high-resolution takes.
        var properties: [CFString: Any] = [kCGImagePropertyGIFHasGlobalColorMap: false]
        if settings.loop >= 0 {
            // ImageIO counts the first play. The GIF extension and UI count repeats.
            properties[kCGImagePropertyGIFLoopCount] = settings.loop == 0 ? 0 : settings.loop + 1
        }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: properties] as CFDictionary)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        var latest: CGImage?
        for index in 0..<count {
            try Task.checkCancellation()
            if index % fps == 0 || index == count - 1 {
                progress("Encoding GIF · Frame \(index + 1) of \(count)")
            }
            try autoreleasepool {
                // When upsampling, AVFoundation can extend the last sample
                // instead of repeating it. Only hold it after a clean EOF.
                if reader.status == .reading, let sample = output.copyNextSampleBuffer() {
                    var frame: CGImage?
                    guard let buffer = sample.imageBuffer,
                          VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
                          let frame else { throw MediaError("Cannot read a video frame.") }
                    // The decoder can assign an NTSC profile to untagged small videos.
                    // Their RGB values already represent screen colors.
                    latest = hasColorPrimaries ? frame : (frame.copy(colorSpace: sRGB) ?? frame)
                } else if reader.status != .completed {
                    throw reader.error ?? MediaError("The movie ended before the selected range.")
                }
                guard let image = latest else { throw MediaError("No video frames in the selected range.") }
                // GIF delays are whole hundredths. Round timestamps, not individual
                // frames, so rates such as 15 fps do not accumulate timing drift.
                let start = (index * 100 + fps / 2) / fps
                let end = ((index + 1) * 100 + fps / 2) / fps
                let delay = Double(end - start) / 100 + (index == count - 1 ? settings.endPause : 0)
                CGImageDestinationAddImage(gif, image, [
                    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
                ] as CFDictionary)
            }
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(gif) else {
            throw MediaError("Cannot finish the GIF. Check the available disk space.")
        }
    }
}
