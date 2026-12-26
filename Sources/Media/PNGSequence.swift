import Foundation

/// A numbered folder represents one pass at a fixed frame rate. A pause at
/// the end, a repeat count and an animation size limit do not apply to PNGs.
public struct PNGSequence: Sendable {
    private let source: URL
    private let timeline: Timeline
    private let settings: ExportSettings
    private let crop: CGRect
    private let samples: Int

    public let size: CGSize
    public let count: Int

    public init(source: URL, size: CGSize, timeline: Timeline, settings: ExportSettings) throws {
        let bounds = CGRect(origin: .zero, size: size)
        let crop = timeline.crop ?? bounds
        guard bounds.contains(crop), crop.width >= 2, crop.height >= 2,
              (1...50).contains(settings.fps), settings.width >= 2 else {
            throw MediaError("Check the crop, output width and frame rate.")
        }
        let samples = timeline.frameCount(fps: settings.fps)
        guard samples > 0 else { throw MediaError("Select a longer range on the timeline.") }
        self.source = source
        self.timeline = timeline
        self.settings = settings
        self.crop = crop
        self.samples = samples
        self.size = settings.outputSize(for: crop.size)
        count = settings.direction.frameCount(for: samples)
    }

    /// The caller can move the finished folder to its final name. Never
    /// replace or remove files in a folder that was already there.
    public func write(to folder: URL, progress: (MediaProgress) -> Void = { _ in }) async throws {
        try Task.checkCancellation()
        let movie = try await MovieComposition(source: source, timeline: timeline)
        guard movie.bounds.contains(crop) else { throw MediaError("Check the source size and crop.") }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            do {
                try await render(movie, in: folder, progress: progress)
            } catch is FrameReadTimeout {
                try Task.checkCancellation()
                progress(MediaProgress("Retrying after a slow video frame"))
                try await render(movie, in: folder, progress: progress)
            }
            try Task.checkCancellation()
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    private func render(_ movie: MovieComposition, in folder: URL,
                        progress: (MediaProgress) -> Void) async throws {
        let digits = max(4, String(count).count)
        try await movie.videoFrames(crop: crop, size: size, fps: settings.fps, count: samples,
                                    backdrop: settings.backdrop, direction: settings.direction) { index, image in
            try Task.checkCancellation()
            try autoreleasepool {
                let number = String(index + 1)
                let zeros = String(repeating: "0", count: digits - number.count)
                let url = folder.appendingPathComponent("Frame-\(zeros)\(number).png", isDirectory: false)
                let png = try Export.pngData(image)
                // A long export can fill a drive even when each image is small.
                let space = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)
                if let free = space?[.systemFreeSize] as? NSNumber, free.intValue < png.count + 64_000_000 {
                    throw MediaError("The disk is almost full. Choose a different folder or a shorter range.")
                }
                try png.write(to: url)
            }
            if index % max(1, settings.fps / 3) == 0 || index == count - 1 {
                progress(.frame("Exporting PNG sequence", index: index, count: count))
            }
        }
    }
}
