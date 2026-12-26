import AVFoundation

/// The player and the built-in exporter use the same cuts and speed changes.
/// Only the video track is copied, including when importing a movie with audio.
public struct MovieComposition {
    public let asset: AVMutableComposition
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
        annotations = edits.annotations
        var cursor = CMTime.zero
        for clip in edits.clips {
            try Task.checkCancellation()
            let start = range.start + CMTime(seconds: clip.start, preferredTimescale: 60_000)
            let length = CMTime(seconds: clip.length, preferredTimescale: 60_000)
            let duration = CMTime(seconds: clip.duration, preferredTimescale: 60_000)
            try output.insertTimeRange(CMTimeRange(start: start, duration: length), of: input, at: cursor)
            if clip.rate != 1 {
                output.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: duration)
            }
            cursor = cursor + duration
        }
        asset = composition
        track = output
        duration = cursor
        orientation = transform
        bounds = CGRect(origin: .zero, size: size).applying(transform)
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
                    progress: (String) -> Void = { _ in }) async throws {
        if !annotations.isEmpty {
            let writer = try FrameWriter(url: url, width: Int(size.width), height: Int(size.height),
                                         fps: fps, realTime: false)
            defer { writer.cancel() }
            let count = max(1, Int((duration.seconds * Double(fps)).rounded()))
            try await videoFrames(crop: crop, size: size, fps: fps, count: count) { index, image in
                if index % fps == 0 || index == count - 1 {
                    progress("Encoding MP4 · Frame \(index + 1) of \(count)")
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
