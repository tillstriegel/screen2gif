import CoreGraphics
import Foundation

extension MovieComposition {
    /// Stream the same edited pixels as the built-in encoder. A GIF needs two
    /// passes, one for its palette and one for the final file. No clip movies
    /// or full-size markup images need to be written to disk.
    func writeWithFFmpeg(to output: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                         format: ExportFormat, progress: (MediaProgress) -> Void) async throws {
        let fps = settings.fps
        let count = frameCount(fps: fps)
        let width = Int(size.width), height = Int(size.height)
        if format == .webp, width > 16383 || height > 16383 {
            throw MediaError("WebP supports up to 16,383 pixels per side. Choose a smaller width.")
        }
        var input = ["-f", "rawvideo", "-video_size", "\(width)x\(height)", "-pixel_format", "bgra",
                     "-framerate", String(fps)]
        if format == .mp4 {
            // These describe the sRGB canvas before conversion to YUV.
            input += ["-color_primaries", "bt709", "-color_trc", "iec61966-2-1"]
        }
        input += ["-i", "pipe:0"]
        let canvas = CGRect(origin: .zero, size: size)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else {
            throw MediaError("Cannot allocate the frame. Try a smaller width.")
        }

        let changes = format == .webp ? try AnimationChanges(size: size, mode: .lossless) : nil
        let passes = format == .gif ? 2 : 1
        func run(_ title: String, _ arguments: [String], pass: Int = 1, webPFrames: URL? = nil) async throws {
            // Choose the GIF palette once from each source frame. A return
            // trip does not introduce new colors.
            let direction: ExportDirection = pass < passes ? .forward : settings.direction
            let total = direction.frameCount(for: count)
            try await FFmpeg.stream(input + arguments) { pipe in
                try await videoFrames(crop: crop, size: size, fps: fps, count: count,
                                      backdrop: settings.backdrop, direction: direction) { index, image in
                    if index % max(1, fps / 3) == 0 || index == total - 1 {
                        progress(.frame(title, index: index, count: total, pass: pass, passes: passes))
                    }
                    try autoreleasepool {
                        if let changes {
                            let update = try changes.next(image)
                            var rect = update.rect
                            rect.origin.y = canvas.height - rect.maxY
                            context.clear(canvas)
                            context.draw(update.image, in: rect)
                        } else {
                            context.setFillColor(gray: 0, alpha: 1)
                            context.fill(canvas)
                            context.draw(image, in: canvas)
                        }
                        try pipe.write(data, count: width * height * 4)
                        // WebP is a single pass. Restarting a two-pass GIF
                        // here would require building another full palette.
                        if let webPFrames, settings.targetMB > 0, index % 4 == 0,
                           let info = try? FileManager.default.attributesOfItem(atPath: webPFrames.path),
                           let bytes = info[.size] as? Int {
                            try settings.checkAnimationSize(bytes)
                        }
                    }
                }
            }
        }

        if format == .mp4 {
            try await run("Encoding MP4", ["-vf", "scale=out_color_matrix=bt709:out_range=tv",
                                           "-c:v", "libx264", "-crf", "17", "-pix_fmt", "yuv420p",
                                           "-movflags", "+faststart", output.path])
        } else if format == .webp {
            let frames = output.deletingLastPathComponent().appendingPathComponent("frames.webp")
            defer { try? FileManager.default.removeItem(at: frames) }
            // In lossless mode, quality controls compression effort. Keep
            // the fast setting for long recordings and large screens.
            try await run("Encoding WebP", ["-c:v", "libwebp", "-lossless", "1", "-compression_level", "1",
                                            "-quality", "0", "-threads", "1", "-f", "image2pipe", frames.path],
                          webPFrames: frames)
            try WebPOutput.write(frames: frames, to: output, size: size,
                                 count: settings.direction.frameCount(for: count), settings: settings)
        } else {
            let palette = output.deletingLastPathComponent().appendingPathComponent("colors.png")
            let colors = try settings.paletteFilter(for: annotations, crop: crop, count: count)
            try await run("Choosing \(settings.colors) colors", ["-vf", colors, "-frames:v", "1",
                                                                 "-update", "1", palette.path])
            let filter = "paletteuse=dither=\(settings.dither.rawValue):diff_mode=rectangle"
            let total = settings.direction.frameCount(for: count)
            let delay = settings.delay(at: total - 1, count: total, scale: 100)
            try await run("Compressing GIF", ["-i", palette.path, "-lavfi", filter, "-gifflags", "+offsetting+transdiff",
                                               "-loop", String(settings.loop), "-final_delay", String(delay), output.path],
                          pass: 2)
        }
    }
}

extension ExportSettings {
    /// A short, thin arrow can disappear when the rest of the movie uses
    /// similar colors. Keep up to one eighth of the palette for markup.
    func paletteFilter(for marks: [Annotation], crop: CGRect, count: Int) throws -> String {
        guard (4...256).contains(colors) else { throw MediaError("Choose 4 to 256 GIF colors.") }
        var accents: [Annotation.Color] = []
        let limit = colors / 8
        // Prefer fine strokes, then the frontmost marks.
        for strokes in [true, false] {
            for mark in marks.reversed() {
                if accents.count == limit { break }
                guard (mark.kind == .arrow || mark.kind == .highlight) == strokes,
                      mark.color != .black, mark.color != .white, !accents.contains(mark.color),
                      mark.bounds.insetBy(dx: -1, dy: -1).intersects(crop),
                      !mark.frameRanges(fps: fps, count: count).isEmpty else { continue }
                accents.append(mark.color)
            }
        }
        var filter = "palettegen=max_colors=\(colors - accents.count):reserve_transparent=1"
        // FFmpeg pads the 16 × 16 palette with copies of its last color.
        // Replace padding from right to left, leaving pixel (15, 15) transparent.
        for (index, color) in accents.enumerated() {
            let rgb = color.cgColor.components!.prefix(3).map { String(format: "%02x", Int(($0 * 255).rounded())) }
            filter += ",drawbox=x=\(14 - index):y=15:w=1:h=1:color=0x\(rgb.joined()):t=fill"
        }
        return filter
    }
}
