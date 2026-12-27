import CryptoKit
import Foundation
import CoreGraphics

public enum ExportFormat: String, CaseIterable, Sendable {
    case gif, mp4, png, webp

    public var title: String {
        switch self {
        case .gif: "GIF"
        case .mp4: "MP4"
        case .png: "Animated PNG"
        case .webp: "WebP"
        }
    }

    public static func available(using engine: MediaEngine) -> [Self] {
        allCases.filter { $0 != .webp || engine == .ffmpeg }
    }
}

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

public enum ExportDirection: String, CaseIterable, Codable, Sendable {
    case forward, reverse, bounce

    public func frameCount(for sourceCount: Int) -> Int {
        self == .bounce ? sourceCount + max(0, sourceCount - 2) : sourceCount
    }

    // Omit both endpoints on the return trip. A looping GIF should not
    // pause for an extra frame at either end.
    func backwardFrames(in count: Int) -> Range<Int> {
        switch self {
        case .forward: 0..<0
        case .reverse: 0..<count
        case .bounce: 1..<max(1, count - 1)
        }
    }

    func refreshFrames(at boundaries: [Int], count: Int) -> Set<Int> {
        var frames: Set<Int> = self == .reverse ? [] : Set(boundaries)
        let backward = backwardFrames(in: count)
        let first = self == .reverse ? 0 : count
        // Crossing from frame b to b - 1 changes the cover at boundary b.
        for b in boundaries where backward.contains(b - 1) {
            frames.insert(first + backward.upperBound - b)
        }
        return frames
    }
}

struct OversizedAnimation: Error {
    let bytes: Int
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
    // An older project has no playback preference.
    private var playback: ExportDirection?
    public var direction: ExportDirection {
        get { playback ?? .forward }
        set { playback = newValue == .forward ? nil : newValue }
    }

    public init() {}

    /// Abort a pass only when it already exceeds six times the budget.
    /// On closer misses, finishing gives a better size for the next attempt.
    func checkAnimationSize(_ bytes: Int) throws {
        guard targetMB > 0, Double(bytes) > 6 * targetMB * 1_000_000 else { return }
        throw OversizedAnimation(bytes: bytes)
    }

    public func originalSize(for source: CGSize) -> CGSize {
        backdrop?.originalSize(for: source) ?? source
    }

    public func outputSize(for source: CGSize) -> CGSize {
        let original = originalSize(for: source)
        let w = min(original.width, CGFloat(max(2, width)))
        return CGSize(width: w, height: max(2, (original.height * w / original.width).rounded()))
    }

    /// Length of one play, including the return trip and any end pause.
    public func outputDuration(for seconds: Double, format: ExportFormat = .gif) -> Double {
        guard (1...50).contains(fps), (0...654).contains(endPause) else { return .nan }
        let frames = Timeline(duration: seconds).frameCount(fps: fps)
        guard frames > 0 else { return 0 }
        let total = direction.frameCount(for: frames)
        if format == .mp4 { return Double(total) / Double(fps) }
        if format == .png { return Double(total) / Double(fps) + endPause }
        let scale = format == .webp ? 1000 : 100
        return Double(animationEnd(after: total, scale: scale)) / Double(scale)
    }

    var playCount: Int {
        if loop < 0 { return 1 }
        return loop == 0 ? 0 : loop + 1
    }

    private func animationEnd(after count: Int, scale: Int) -> Int {
        (count * scale + fps / 2) / fps + Int((endPause * Double(scale)).rounded())
    }

    /// Round timestamps so 15 and 24 fps stay accurate over a long clip.
    /// GIF uses hundredths of a second, WebP uses milliseconds.
    func delay(at index: Int, count: Int, scale: Int) -> Int {
        let start = (index * scale + fps / 2) / fps
        if index == count - 1 { return animationEnd(after: count, scale: scale) - start }
        return ((index + 1) * scale + fps / 2) / fps - start
    }
}

public struct ExportResult: Sendable {
    public let bytes: Int
    public let size: CGSize
    public let settings: ExportSettings
    public let gifSHA256: Data?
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
        let suffix = destination.pathExtension.lowercased()
        guard let format = ExportFormat(rawValue: suffix == "apng" ? "png" : suffix) else {
            throw MediaError("Choose a GIF, MP4, PNG or WebP destination.")
        }
        let file = try await prepare(source: source, size: size, timeline: timeline, settings: settings,
                                     format: format, engine: engine, progress: progress)
        try file.save(to: destination)
        return file.result
    }

    public static func prepare(source: URL, size: CGSize, timeline: Timeline,
                               settings: ExportSettings, format: ExportFormat = .gif,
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
        if format == .webp {
            guard engine == .ffmpeg else { throw MediaError("Select FFmpeg in Media settings to export WebP.") }
            guard settings.playCount <= 65535 else { throw MediaError("Choose fewer repeats for WebP.") }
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
        let output = folder.appendingPathComponent("result." + format.rawValue)
        let composition = try await MovieComposition(source: source, timeline: timeline)
        var current = settings
        var attempt = 1
        var completedPasses = 0
        var retriedRead = false

        while true {
            var dimensions = current.outputSize(for: crop.size)
            if format == .mp4 {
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
            let bytes: Int
            do {
                if format == .png {
                    try await composition.writeAPNG(to: output, crop: crop, size: dimensions,
                                                    settings: current, progress: report)
                } else if engine == .ffmpeg {
                    try await composition.writeWithFFmpeg(to: output, crop: crop, size: dimensions,
                                                          settings: current, format: format, progress: report)
                } else if format == .mp4 {
                    report(MediaProgress("Encoding MP4"))
                    try await composition.writeMovie(to: output, crop: crop, size: dimensions,
                                                     fps: current.fps, backdrop: current.backdrop,
                                                     direction: current.direction, progress: report)
                } else {
                    try await composition.writeGIF(to: output, crop: crop, size: dimensions,
                                                   settings: current, progress: report)
                }
                if format == .gif { try GIFOutput.finish(output, size: dimensions) }
                // URL resource values may still hold the previous pass's file size.
                bytes = try files.attributesOfItem(atPath: output.path)[.size] as? Int ?? 0
                completedPasses += 1
            } catch let overrun as OversizedAnimation {
                bytes = overrun.bytes
            } catch is FrameReadTimeout where !retriedRead {
                try Task.checkCancellation()
                retriedRead = true
                if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
                report(MediaProgress("Retrying after a slow video frame"))
                continue
            }
            try Task.checkCancellation()
            guard bytes > 0 else { throw MediaError("The selected range has no video frames.") }
            let budget = current.targetMB * 1_000_000
            if format != .mp4 && budget > 0 && Double(bytes) > budget {
                let minimum = 64
                guard dimensions.width > CGFloat(minimum), completedPasses < 6 else {
                    throw MediaError("Cannot fit this clip in the target size. Increase the limit or trim the clip.")
                }
                // Animation size usually grows more slowly than pixel count.
                // A partial pass gives a lower bound. Let the first full
                // pass set the scale before shrinking more aggressively.
                let exponent = 0.6 + Double(max(0, completedPasses - 1)) * 0.1
                let factor = pow(budget / Double(bytes), exponent) * 0.98
                let nextWidth = completedPasses == 5 ? minimum : max(minimum, Int(dimensions.width * factor))
                current.width = nextWidth
                attempt += 1
                let type = format == .png ? "PNG" : format.title
                progress(MediaProgress("Trying a smaller \(type)", detail: "Width \(nextWidth) px", fraction: 0))
                if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
                continue
            }
            let checksum = format == .gif ? try Data(SHA256.hash(data: Data(contentsOf: output, options: .mappedIfSafe))) : nil
            try Task.checkCancellation()
            let result = ExportResult(bytes: bytes, size: dimensions, settings: current, gifSHA256: checksum)
            return try EncodedMedia(output: output, result: result)
        }
    }
}
