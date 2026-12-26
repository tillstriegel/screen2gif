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
    public var backdrop: Backdrop?
    public init() {}

    public func originalSize(for source: CGSize) -> CGSize {
        backdrop?.originalSize(for: source) ?? source
    }

    public func outputSize(for source: CGSize) -> CGSize {
        let original = originalSize(for: source)
        let w = min(original.width, CGFloat(max(2, width)))
        return CGSize(width: w, height: max(2, (original.height * w / original.width).rounded()))
    }

    /// GIF uses hundredths of a second. Round timestamps instead of delays
    /// so the total stays accurate at rates such as 15 and 24 fps.
    func gifDelay(at index: Int, count: Int) -> Int {
        let start = (index * 100 + fps / 2) / fps
        let end = ((index + 1) * 100 + fps / 2) / fps
        let pause = index == count - 1 ? Int((endPause * 100).rounded()) : 0
        return end - start + pause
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

/// Own only the finished file. Scratch data is removed before a preview opens.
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
                              progress: (MediaProgress) -> Void = { _ in }) async throws -> ExportResult {
        let file = try await prepare(source: source, size: size, timeline: timeline, settings: settings,
                                     video: destination.pathExtension.lowercased() == "mp4",
                                     engine: engine, progress: progress)
        try file.save(to: destination)
        return file.result
    }

    public static func prepare(source: URL, size: CGSize, timeline: Timeline,
                               settings: ExportSettings, video: Bool = false,
                               engine: MediaEngine = .preferred,
                               progress: (MediaProgress) -> Void = { _ in }) async throws -> EncodedMedia {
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
        let composition = try await MovieComposition(source: source, timeline: timeline)
        var current = settings
        var attempt = 1
        var retriedRead = false

        while true {
            var dimensions = current.outputSize(for: crop.size)
            if video {
                dimensions.width = floor(dimensions.width / 2) * 2
                dimensions.height = floor(dimensions.height / 2) * 2
            }
            func report(_ stage: MediaProgress) {
                var status = stage
                let retry = attempt > 1 ? "Fit to size, attempt \(attempt)" : nil
                let size = "\(Int(dimensions.width)) × \(Int(dimensions.height))"
                status.detail = [retry, size, stage.detail].compactMap { $0 }.joined(separator: " · ")
                progress(status)
            }
            do {
                if engine == .ffmpeg {
                    try await composition.writeWithFFmpeg(to: output, crop: crop, size: dimensions,
                                                          settings: current, video: video, progress: report)
                } else if video {
                    report(MediaProgress("Encoding MP4"))
                    try await composition.writeMovie(to: output, crop: crop, size: dimensions,
                                                     fps: current.fps, backdrop: current.backdrop, progress: report)
                } else {
                    try await composition.writeGIF(to: output, crop: crop, size: dimensions,
                                                   settings: current, progress: report)
                }
            } catch is FrameReadTimeout where !retriedRead {
                try Task.checkCancellation()
                retriedRead = true
                if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
                report(MediaProgress("Retrying after a slow video frame"))
                continue
            }
            // URL resource values may still hold the previous pass's file size.
            let bytes = try files.attributesOfItem(atPath: output.path)[.size] as? Int ?? 0
            guard bytes > 0 else { throw MediaError("The selected range has no video frames.") }
            let budget = current.targetMB * 1_000_000
            if !video && budget > 0 && Double(bytes) > budget {
                let minimum = 64
                guard dimensions.width > CGFloat(minimum), attempt < 6 else {
                    throw MediaError("Cannot fit this clip in the target size. Increase the limit or trim the clip.")
                }
                // GIF size grows more slowly than pixel count on screen recordings.
                // Keep a small margin on a near miss. Shrink more aggressively
                // after repeated misses and reserve the last pass for the minimum.
                let exponent = 0.6 + Double(attempt - 1) * 0.1
                let factor = pow(budget / Double(bytes), exponent) * 0.98
                let nextWidth = attempt == 5 ? minimum : max(minimum, Int(dimensions.width * factor))
                current.width = nextWidth
                attempt += 1
                progress(MediaProgress("Trying a smaller GIF", detail: "Width \(nextWidth) px", fraction: 0))
                try files.removeItem(at: output)
                continue
            }
            try Task.checkCancellation()
            let result = ExportResult(bytes: bytes, size: dimensions, settings: current)
            return try EncodedMedia(output: output, result: result)
        }
    }
}
