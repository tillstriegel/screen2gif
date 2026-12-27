import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension MovieComposition {
    func writeGIF(to url: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                  progress: (MediaProgress) -> Void) async throws {
        let fps = settings.fps
        let count = frameCount(fps: fps)
        do {
            let gif = try GIFStream(url: url, loop: settings.loop)
            // Never reuse a previous color when a cover appears or disappears,
            // even if it is close enough to be considered compression noise.
            let boundaries = annotations.filter { $0.kind == .cover }
                .flatMap { $0.frameRanges(fps: fps, count: count) }
                .flatMap { [$0.lowerBound, $0.upperBound] }
            let refresh = settings.direction.refreshFrames(at: boundaries, count: count)
            let changes = try AnimationChanges(size: size, mode: .gif, refreshFrames: refresh)
            try await renderFrames(crop: crop, size: size, count: count, settings: settings, progress: progress) { image, delay in
                try gif.append(changes.next(image), delay: delay)
                try settings.checkAnimationSize(gif.bytesWritten)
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
                                 settings: ExportSettings, progress: (MediaProgress) -> Void) async throws {
        let total = settings.direction.frameCount(for: count)
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, total, nil) else {
            throw MediaError("Cannot create the GIF.")
        }
        // Per-frame palettes keep memory bounded. ImageIO counts the first play.
        var properties: [CFString: Any] = [kCGImagePropertyGIFHasGlobalColorMap: false]
        if settings.loop >= 0 {
            properties[kCGImagePropertyGIFLoopCount] = settings.playCount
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
                              progress: (MediaProgress) -> Void, append: (CGImage, Int) throws -> Void) async throws {
        let fps = settings.fps
        let total = settings.direction.frameCount(for: count)
        try await videoFrames(crop: crop, size: size, fps: fps, count: count,
                              backdrop: settings.backdrop, direction: settings.direction) { index, image in
            if index % max(1, fps / 3) == 0 || index == total - 1 {
                progress(.frame("Encoding GIF", index: index, count: total))
            }
            try autoreleasepool {
                try append(image, settings.delay(at: index, count: total, scale: 100))
            }
        }
    }
}
