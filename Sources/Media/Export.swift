import Foundation
import CoreGraphics

public enum Dither: String, CaseIterable, Codable, Sendable {
    case none, bayer, sierra2_4a
    public var title: String {
        switch self {
        case .none: "None"
        case .bayer: "Ordered"
        case .sierra2_4a: "Diffusion"
        }
    }
}

public struct ExportSettings: Equatable, Codable, Sendable {
    public var width = 960
    public var fps = 15
    public var colors = 128
    public var dither = Dither.bayer
    public var loop = 0
    public var endPause = 0.0
    public var targetMB = 0.0
    public init() {}

    public func outputSize(for source: CGSize) -> CGSize {
        let w = min(source.width, CGFloat(max(2, width)))
        return CGSize(width: w, height: max(2, (source.height * w / source.width).rounded()))
    }
}

public struct ExportResult: Sendable {
    public let bytes: Int
    public let size: CGSize
    public let settings: ExportSettings
}

public enum MediaEngine: Sendable {
    case builtIn, ffmpeg

    public static var preferred: MediaEngine { FFmpeg.executable == nil ? .builtIn : .ffmpeg }
}

/// Own only the finished file. Scratch movies are removed before a preview opens.
public final class EncodedMedia: Sendable {
    public let url: URL
    public let result: ExportResult

    fileprivate init(output: URL, result: ExportResult) throws {
        self.result = result
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(output.pathExtension)
        try FileManager.default.moveItem(at: output, to: url)
    }

    public func save(to destination: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try Task.checkCancellation()
        try data.write(to: destination, options: .atomic)
    }

    public func discard() { try? FileManager.default.removeItem(at: url) }

    deinit { discard() }
}

public enum Export {
    public static func render(source: URL, size: CGSize, timeline: Timeline,
                              settings: ExportSettings, destination: URL,
                              engine: MediaEngine = .preferred,
                              progress: (String) -> Void = { _ in }) async throws -> ExportResult {
        let file = try await prepare(source: source, size: size, timeline: timeline, settings: settings,
                                     video: destination.pathExtension.lowercased() == "mp4",
                                     engine: engine, progress: progress)
        try file.save(to: destination)
        return file.result
    }

    public static func prepare(source: URL, size: CGSize, timeline: Timeline,
                               settings: ExportSettings, video: Bool = false,
                               engine: MediaEngine = .preferred,
                               progress: (String) -> Void = { _ in }) async throws -> EncodedMedia {
        try Task.checkCancellation()
        guard (1...50).contains(settings.fps), settings.width >= 2,
              settings.targetMB.isFinite, settings.targetMB >= 0 else {
            throw MediaError("Check the output width, frame rate and size limit.")
        }
        guard (-1...65535).contains(settings.loop), (0...654).contains(settings.endPause) else {
            throw MediaError("Check the repeat count and end pause.")
        }
        let bounds = CGRect(origin: .zero, size: size)
        let crop = timeline.crop ?? bounds
        guard crop.size.width >= 2, crop.size.height >= 2, bounds.contains(crop),
              timeline.duration.isFinite, timeline.duration > 0 else {
            throw MediaError("Check the crop and timeline duration.")
        }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let output = folder.appendingPathComponent(video ? "result.mp4" : "result.gif")
        let composition = engine == .builtIn ? try await MovieComposition(source: source, timeline: timeline) : nil
        var current = settings
        var attempt = 1
        var retriedRead = false

        while true {
            var dimensions = current.outputSize(for: crop.size)
            if video {
                dimensions.width = floor(dimensions.width / 2) * 2
                dimensions.height = floor(dimensions.height / 2) * 2
            }
            if let composition {
                do {
                    if video {
                        progress("Encoding MP4")
                        try await composition.writeMovie(to: output, crop: crop, size: dimensions,
                                                         fps: current.fps, progress: progress)
                    } else {
                        try await composition.writeGIF(to: output, crop: crop, size: dimensions,
                                                       settings: current, progress: progress)
                    }
                } catch is FrameReadTimeout where !retriedRead {
                    try Task.checkCancellation()
                    retriedRead = true
                    if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
                    progress("Retrying after a slow video frame")
                    continue
                }
            } else {
                try renderWithFFmpeg(source: source, timeline: timeline, crop: crop, dimensions: dimensions,
                                     settings: current, video: video, output: output, progress: progress)
            }
            // URL resource values may still hold the previous pass's file size.
            let bytes = try files.attributesOfItem(atPath: output.path)[.size] as? Int ?? 0
            guard bytes > 0 else { throw MediaError("The selected range has no video frames.") }
            let budget = current.targetMB * 1_000_000
            if !video && budget > 0 && Double(bytes) > budget && attempt < 6 {
                let factor = min(0.89, sqrt(budget / Double(bytes)) * 0.93)
                let nextWidth = max(64, Int(dimensions.width * factor))
                guard CGFloat(nextWidth) < dimensions.width else {
                    throw MediaError("Cannot fit this clip in the target size. Increase the limit or trim the clip.")
                }
                current.width = nextWidth
                attempt += 1
                progress("Trying a smaller GIF · Pass \(attempt)")
                try files.removeItem(at: output)
                continue
            }
            if !video && budget > 0 && Double(bytes) > budget {
                throw MediaError("The GIF still exceeds the limit. Reduce the frame rate or increase the target.")
            }
            try Task.checkCancellation()
            let result = ExportResult(bytes: bytes, size: dimensions, settings: current)
            return try EncodedMedia(output: output, result: result)
        }
    }

    /// Render clips separately so memory use stays bounded for long recordings.
    private static func renderWithFFmpeg(source: URL, timeline: Timeline, crop: CGRect, dimensions: CGSize,
                                         settings: ExportSettings, video: Bool, output: URL,
                                         progress: (String) -> Void) throws {
        let folder = output.deletingLastPathComponent()
        let palette = folder.appendingPathComponent("colors.png")
        let list = folder.appendingPathComponent("clips.txt")
        let fps = settings.fps
        let scale = "scale=\(Int(dimensions.width)):\(Int(dimensions.height)):flags=lanczos"
        let markup = try FFmpegMarkup(timeline: timeline, crop: crop, size: dimensions, fps: fps, folder: folder)
        var entries = ""
        var elapsed = 0.0
        var emitted = 0
        for (index, clip) in timeline.clips.enumerated() {
            progress("Rendering clip \(index + 1) of \(timeline.clips.count)")
            elapsed += clip.duration
            // Round the timeline once. Forcing a frame per cut stretches fast edits.
            let end = max(1, Int((elapsed * Double(fps)).rounded()))
            let count = end - emitted
            guard count > 0 else { continue }
            emitted = end
            let name = "\(index).mkv"
            // Decode a short lead-in to keep the frame visible at a sub-frame cut.
            let seek = max(0, clip.start - 0.5)
            let lead = clip.start - seek
            let filters = [
                "trim=end=\(lead + clip.length)",
                "crop=\(Int(crop.width)):\(Int(crop.height)):\(Int(crop.minX)):\(Int(crop.minY)):exact=1",
                scale, "setsar=1", "tpad=stop_mode=clone:stop_duration=2",
                "settb=AVTB", "setpts=(PTS-\(lead)/TB)/\(clip.rate)",
                "fps=\(fps):start_time=0:round=near"
            ]
            let graph = markup.arguments(filters: filters, clip: (end - count)..<end)
            try FFmpeg.run(["-ss", String(seek), "-i", source.path] + graph + [
                "-an", "-frames:v", String(count), "-c:v", "ffv1", "-pix_fmt", "bgr0",
                folder.appendingPathComponent(name).path
            ])
            entries += "file '\(name)'\n"
        }
        try entries.write(to: list, atomically: true, encoding: .utf8)
        let input = ["-f", "concat", "-safe", "1", "-i", list.path]
        if video {
            progress("Encoding MP4")
            try FFmpeg.run(input + ["-c:v", "libx264", "-crf", "17", "-pix_fmt", "yuv420p",
                                    "-movflags", "+faststart", output.path])
        } else {
            progress("Choosing \(settings.colors) colors")
            try FFmpeg.run(input + ["-vf", "palettegen=max_colors=\(settings.colors):reserve_transparent=1",
                                    "-frames:v", "1", "-update", "1", palette.path])
            progress("Compressing GIF")
            let filter = "paletteuse=dither=\(settings.dither.rawValue):diff_mode=rectangle"
            let delay = Int(((settings.endPause + 1 / Double(fps)) * 100).rounded())
            try FFmpeg.run(input + ["-i", palette.path, "-lavfi", filter, "-gifflags", "+offsetting+transdiff",
                                    "-loop", String(settings.loop), "-final_delay", String(delay), output.path])
        }
    }
}
