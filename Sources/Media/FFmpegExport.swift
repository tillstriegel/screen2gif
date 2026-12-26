import CoreGraphics
import Foundation

extension MovieComposition {
    /// Stream the same edited pixels as the built-in encoder. A GIF needs two
    /// passes, one for its palette and one for the final file. No clip movies
    /// or full-size markup images need to be written to disk.
    func writeWithFFmpeg(to output: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                         video: Bool, progress: (MediaProgress) -> Void) async throws {
        let fps = settings.fps
        let count = frameCount(fps: fps)
        let width = Int(size.width), height = Int(size.height)
        var input = ["-f", "rawvideo", "-video_size", "\(width)x\(height)", "-pixel_format", "bgra",
                     "-framerate", String(fps)]
        if video {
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

        func run(_ title: String, _ arguments: [String], pass: Int = 1) async throws {
            // Choose the GIF palette once from each source frame. A return
            // trip does not introduce new colors.
            let direction: ExportDirection = !video && pass == 1 ? .forward : settings.direction
            let total = direction.frameCount(for: count)
            try await FFmpeg.stream(input + arguments) { pipe in
                try await videoFrames(crop: crop, size: size, fps: fps, count: count,
                                      backdrop: settings.backdrop, direction: direction) { index, image in
                    if index % max(1, fps / 3) == 0 || index == total - 1 {
                        progress(.frame(title, index: index, count: total, pass: pass, passes: video ? 1 : 2))
                    }
                    try autoreleasepool {
                        context.setFillColor(gray: 0, alpha: 1)
                        context.fill(canvas)
                        context.draw(image, in: canvas)
                        try pipe.write(data, count: width * height * 4)
                    }
                }
            }
        }

        if video {
            try await run("Encoding MP4", ["-vf", "scale=out_color_matrix=bt709:out_range=tv",
                                           "-c:v", "libx264", "-crf", "17", "-pix_fmt", "yuv420p",
                                           "-movflags", "+faststart", output.path])
        } else {
            let palette = output.deletingLastPathComponent().appendingPathComponent("colors.png")
            let colors = "palettegen=max_colors=\(settings.colors):reserve_transparent=1"
            try await run("Choosing \(settings.colors) colors", ["-vf", colors, "-frames:v", "1",
                                                                 "-update", "1", palette.path])
            let filter = "paletteuse=dither=\(settings.dither.rawValue):diff_mode=rectangle"
            let total = settings.direction.frameCount(for: count)
            let delay = settings.gifDelay(at: total - 1, count: total)
            try await run("Compressing GIF", ["-i", palette.path, "-lavfi", filter, "-gifflags", "+offsetting+transdiff",
                                               "-loop", String(settings.loop), "-final_delay", String(delay), output.path],
                          pass: 2)
        }
    }
}
