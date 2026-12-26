import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension MovieComposition {
    func writeGIF(to url: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                  progress: (String) -> Void) async throws {
        let fps = settings.fps
        let count = max(1, Int((duration.seconds * Double(fps)).rounded()))
        do {
            let gif = try GIFStream(url: url, loop: settings.loop)
            // Never reuse a previous color when a cover appears or disappears,
            // even if it is close enough to be considered compression noise.
            let boundaries = annotations.filter { $0.kind == .cover }
                .flatMap { $0.frameRanges(fps: fps, count: count) }
                .flatMap { [$0.lowerBound, $0.upperBound] }
            let changes = try GIFChanges(size: size, refreshFrames: Set(boundaries))
            try await renderFrames(crop: crop, size: size, count: count, settings: settings, progress: progress) { image, delay in
                try gif.append(changes.next(image), delay: delay)
            }
            try gif.finish()
        } catch is GIFStream.UnsupportedLayout {
            // A different ImageIO version may write different blocks. In that case
            // let the system write the entire animation in the scratch directory.
            try FileManager.default.removeItem(at: url)
            try await writeFullFrames(to: url, crop: crop, size: size, count: count, settings: settings, progress: progress)
        }
    }

    private func writeFullFrames(to url: URL, crop: CGRect, size: CGSize, count: Int,
                                 settings: ExportSettings, progress: (String) -> Void) async throws {
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw MediaError("Cannot create the GIF.")
        }
        // Per-frame palettes keep memory bounded. ImageIO counts the first play.
        var properties: [CFString: Any] = [kCGImagePropertyGIFHasGlobalColorMap: false]
        if settings.loop >= 0 {
            properties[kCGImagePropertyGIFLoopCount] = settings.loop == 0 ? 0 : settings.loop + 1
        }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: properties] as CFDictionary)
        try await renderFrames(crop: crop, size: size, count: count, settings: settings, progress: progress) { image, delay in
            let timing = [kCGImagePropertyGIFDelayTime: Double(delay) / 100]
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: timing] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else {
            throw MediaError("Cannot finish the GIF. Check the available disk space.")
        }
    }

    private func renderFrames(crop: CGRect, size: CGSize, count: Int, settings: ExportSettings,
                              progress: (String) -> Void, append: (CGImage, Int) throws -> Void) async throws {
        let fps = settings.fps
        try await videoFrames(crop: crop, size: size, fps: fps, count: count) { index, image in
            if index % fps == 0 || index == count - 1 {
                progress("Encoding GIF · Frame \(index + 1) of \(count)")
            }
            try autoreleasepool {
                // Round timestamps instead of individual frames to avoid accumulating drift.
                let start = (index * 100 + fps / 2) / fps
                let end = ((index + 1) * 100 + fps / 2) / fps
                let pause = index == count - 1 ? Int((settings.endPause * 100).rounded()) : 0
                try append(image, end - start + pause)
            }
        }
    }
}
