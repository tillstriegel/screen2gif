import AVFoundation

/// The player and the built-in exporter use the same cuts and speed changes.
/// Only the video track is copied, including when importing a movie with audio.
public struct MovieComposition {
    public static let editTimeScale: CMTimeScale = 6_000_000
    public let asset: AVMutableComposition
    public let stepper: FrameStepper
    let track: AVMutableCompositionTrack
    let duration: CMTime
    let bounds: CGRect
    let hasColorPrimaries: Bool
    let annotations: [Annotation]
    private let orientation: CGAffineTransform

    public init(source: URL, timeline: Timeline? = nil) async throws {
        let movie = AVURLAsset(url: source)
        guard let input = try await movie.loadTracks(withMediaType: .video).first else {
            throw MediaError("Cannot read the video track. Try a different movie or install FFmpeg.")
        }
        let (range, size, transform) = try await input.load(.timeRange, .naturalSize, .preferredTransform)
        guard range.duration.seconds.isFinite, range.duration.seconds > 0 else {
            throw MediaError("The video is empty.")
        }
        let descriptions = try await input.load(.formatDescriptions)
        hasColorPrimaries = descriptions.contains {
            CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) != nil
        }
        let composition = AVMutableComposition()
        guard let output = composition.addMutableTrack(withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MediaError("Cannot create a video track.")
        }
        let edits = timeline ?? Timeline(duration: range.duration.seconds)
        // A movie edit list can offset reordered H.264 frames. Sample cursors
        // use media timestamps, while the composition uses track timestamps.
        let segments = try? await input.load(.segments)
        let fps = try? await input.load(.nominalFrameRate)
        let mediaStart = segments?.first(where: { !$0.isEmpty })?.timeMapping.source.start ?? range.start
        stepper = FrameStepper(track: input, start: mediaStart, fps: fps ?? 30, timeline: edits)
        annotations = edits.annotations
        // Keep sub-frame edits more precise than the 60,000 Hz player clock.
        let scale = Self.editTimeScale
        func boundary(_ seconds: Double) throws -> CMTime {
            // CMTime(seconds:) can truncate 0.02199999999999999 by one tick.
            // A shortened source segment stretches the preceding video frame.
            let ticks = (seconds * Double(scale)).rounded()
            guard let value = Int64(exactly: ticks), value >= 0 else {
                throw MediaError("Check the start and end times of each clip.")
            }
            return CMTime(value: value, timescale: scale)
        }
        var cursor = CMTime.zero
        var elapsed = 0.0
        for clip in edits.clips {
            try Task.checkCancellation()
            // Round cumulative boundaries so fractional ticks do not add up
            // across many short cuts or speed changes.
            elapsed += clip.duration
            let end = try boundary(elapsed)
            let duration = end - cursor
            guard duration > .zero else { continue }
            let start = try boundary(clip.start)
            // Rounding past the source by a fraction of a tick can make
            // AVFoundation append an extra black frame (for example at 29 fps).
            let stop = min(range.duration, try boundary(clip.start + clip.length))
            let length = max(CMTime(value: 1, timescale: scale), stop - start)
            try output.insertTimeRange(CMTimeRange(start: range.start + start, duration: length), of: input, at: cursor)
            if duration != length {
                output.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: duration)
            }
            cursor = end
        }
        guard cursor > .zero else { throw MediaError("Select a longer section of the movie.") }
        asset = composition
        track = output
        duration = cursor
        orientation = transform
        bounds = CGRect(origin: .zero, size: size).applying(transform)
    }

    func sourceRect(for crop: CGRect) -> CGRect {
        crop.offsetBy(dx: bounds.minX, dy: bounds.minY).applying(orientation.inverted()).integral
    }

    func instructions(crop: CGRect, size: CGSize, fps: Int) -> AVVideoComposition {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        let transform = orientation
            .concatenating(CGAffineTransform(translationX: -bounds.minX - crop.minX, y: -bounds.minY - crop.minY))
            .concatenating(CGAffineTransform(scaleX: size.width / crop.width, y: size.height / crop.height))
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: Int32(fps))
        video.instructions = [instruction]
        return video
    }

    func writeMovie(to url: URL, crop: CGRect, size: CGSize, fps: Int,
                    progress: (MediaProgress) -> Void = { _ in }) async throws {
        if !annotations.isEmpty || crop.size != size {
            let writer = try FrameWriter(url: url, width: Int(size.width), height: Int(size.height),
                                         fps: fps, realTime: false)
            defer { writer.cancel() }
            let count = max(1, Int((duration.seconds * Double(fps)).rounded()))
            try await videoFrames(crop: crop, size: size, fps: fps, count: count) { index, image in
                if index % max(1, fps / 3) == 0 || index == count - 1 {
                    progress(.frame("Encoding MP4", index: index, count: count))
                }
                try await writer.appendWhenReady(image)
            }
            try await writer.finish()
            return
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaError("Cannot start the movie encoder.")
        }
        session.videoComposition = instructions(crop: crop, size: size, fps: fps)
        session.shouldOptimizeForNetworkUse = true
        try Task.checkCancellation()
        try await session.export(to: url, as: url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
    }
}
