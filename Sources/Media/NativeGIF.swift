import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

extension MovieComposition {
    func writeGIF(to url: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                  progress: (String) -> Void) throws {
        let fps = settings.fps
        let count = max(1, Int((duration.seconds * Double(fps)).rounded()))
        do {
            let gif = try GIFStream(url: url, loop: settings.loop)
            let changes = try GIFChanges(size: size)
            try renderFrames(crop: crop, size: size, count: count, settings: settings, progress: progress) { image, delay in
                try gif.append(changes.next(image), delay: delay)
            }
            try gif.finish()
        } catch is GIFStream.UnsupportedLayout {
            // A different ImageIO version may write different blocks. In that case
            // let the system write the entire animation in the scratch directory.
            try FileManager.default.removeItem(at: url)
            try writeFullFrames(to: url, crop: crop, size: size, count: count, settings: settings, progress: progress)
        }
    }

    private func writeFullFrames(to url: URL, crop: CGRect, size: CGSize, count: Int,
                                 settings: ExportSettings, progress: (String) -> Void) throws {
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw MediaError("Cannot create the GIF.")
        }
        // Per-frame palettes keep memory bounded. ImageIO counts the first play.
        var properties: [CFString: Any] = [kCGImagePropertyGIFHasGlobalColorMap: false]
        if settings.loop >= 0 {
            properties[kCGImagePropertyGIFLoopCount] = settings.loop == 0 ? 0 : settings.loop + 1
        }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: properties] as CFDictionary)
        try renderFrames(crop: crop, size: size, count: count, settings: settings, progress: progress) { image, delay in
            let timing = [kCGImagePropertyGIFDelayTime: Double(delay) / 100]
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: timing] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else {
            throw MediaError("Cannot finish the GIF. Check the available disk space.")
        }
    }

    private func renderFrames(crop: CGRect, size: CGSize, count: Int, settings: ExportSettings,
                              progress: (String) -> Void, append: (CGImage, Int) throws -> Void) throws {
        let fps = settings.fps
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
                let pause = index == count - 1 ? Int((settings.endPause * 100).rounded()) : 0
                try append(image, end - start + pause)
            }
        }
        try Task.checkCancellation()
    }
}
