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

public enum Export {
    /// Render clips separately so memory use stays bounded for long recordings.
    public static func render(source: URL, size: CGSize, timeline: Timeline,
                              settings: ExportSettings, destination: URL,
                              progress: (String) -> Void = { _ in }) throws -> ExportResult {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let video = destination.pathExtension.lowercased() == "mp4"
        let output = folder.appendingPathComponent(video ? "result.mp4" : "result.gif")
        let palette = folder.appendingPathComponent("colors.png")
        let list = folder.appendingPathComponent("clips.txt")
        let crop = timeline.crop ?? CGRect(origin: .zero, size: size)
        var current = settings
        var attempt = 1

        while true {
            var dimensions = current.outputSize(for: crop.size)
            if video {
                dimensions.width = floor(dimensions.width / 2) * 2
                dimensions.height = floor(dimensions.height / 2) * 2
            }
            let fps = current.fps
            let scale = "scale=\(Int(dimensions.width)):\(Int(dimensions.height)):flags=lanczos"
            var entries = ""
            var elapsed = 0.0
            var emitted = 0
            for (index, clip) in timeline.clips.enumerated() {
                progress("Rendering clip \(index + 1) of \(timeline.clips.count)")
                elapsed += clip.duration
                let count = max(1, Int((elapsed * Double(fps)).rounded()) - emitted)
                emitted += count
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
                try FFmpeg.run(["-ss", String(seek), "-i", source.path, "-an",
                                "-vf", filters.joined(separator: ","), "-frames:v", String(count),
                                "-c:v", "ffv1", "-pix_fmt", "bgr0", folder.appendingPathComponent(name).path])
                entries += "file '\(name)'\n"
            }
            try entries.write(to: list, atomically: true, encoding: .utf8)
            let input = ["-f", "concat", "-safe", "1", "-i", list.path]
            if video {
                progress("Encoding MP4")
                try FFmpeg.run(input + ["-c:v", "libx264", "-crf", "17", "-pix_fmt", "yuv420p",
                                        "-movflags", "+faststart", output.path])
            } else {
                progress("Choosing \(current.colors) colors")
                try FFmpeg.run(input + ["-vf", "palettegen=max_colors=\(current.colors):reserve_transparent=1",
                                        "-frames:v", "1", "-update", "1", palette.path])
                progress(attempt == 1 ? "Compressing GIF" : "Compressing GIF · Pass \(attempt)")
                let filter = "paletteuse=dither=\(current.dither.rawValue):diff_mode=rectangle"
                let delay = Int(((current.endPause + 1 / Double(fps)) * 100).rounded())
                try FFmpeg.run(input + ["-i", palette.path, "-lavfi", filter, "-gifflags", "+offsetting+transdiff",
                                        "-loop", String(current.loop), "-final_delay", String(delay), output.path])
            }
            let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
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
                continue
            }
            if !video && budget > 0 && Double(bytes) > budget {
                throw MediaError("The GIF still exceeds the limit. Reduce the frame rate or increase the target.")
            }
            try Task.checkCancellation()
            try Data(contentsOf: output, options: .mappedIfSafe).write(to: destination, options: .atomic)
            return ExportResult(bytes: bytes, size: dimensions, settings: current)
        }
    }
}
