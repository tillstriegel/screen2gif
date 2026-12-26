import AVFoundation

private extension CMTime {
    func frameCount(fps: Int) -> Int {
        guard let rate = Int32(exactly: fps), rate > 0 else { return 0 }
        return max(1, Int(convertScale(rate, method: .roundHalfAwayFromZero).value))
    }
}

extension Timeline {
    /// Round on the same clock as the encoder, including exact half frames.
    public func frameCount(fps: Int) -> Int {
        let scale = MovieComposition.editTimeScale
        guard let ticks = Int64(exactly: (duration * Double(scale)).rounded()), ticks > 0 else { return 0 }
        return CMTime(value: ticks, timescale: scale).frameCount(fps: fps)
    }
}

/// The player and exporters use the same cuts and speed changes. The player
/// uses a composition. Exporters read the matching original video samples.
public struct MovieComposition {
    // Keep frame boundaries exact at the editor's speeds, including 0.75×
    // at 30 fps and 16× at 24000/1001 fps. A longer rounded clip can make
    // the compositor repeat the previous frame at a sample boundary.
    public static let editTimeScale: CMTimeScale = 144_000_000
    public let asset: AVMutableComposition
    public let stepper: FrameStepper
    public let stills: MovieStills
    let originalTrack: AVAssetTrack
    let sampleOffset: CMTime?
    let originalEnd: CMTime
    let track: AVMutableCompositionTrack
    let duration: CMTime
    let decoderRestarts: [CMTime]
    let bounds: CGRect
    let hasColorPrimaries: Bool
    let isSRGB: Bool
    let uprightPixels: Bool
    let videoRangeH264: Bool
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
        originalTrack = input
        originalEnd = range.end
        let descriptions = try await input.load(.formatDescriptions)
        // Pixel offsets match the editor only for an untransformed track
        // with no padding or difference between storage and display size.
        uprightPixels = transform.isIdentity && !descriptions.isEmpty && descriptions.allSatisfy {
            let pixels = CMVideoFormatDescriptionGetDimensions($0)
            return CGSize(width: Int(pixels.width), height: Int(pixels.height)) == size &&
                CMVideoFormatDescriptionGetCleanAperture($0, originIsAtTopLeft: true) == CGRect(origin: .zero, size: size)
        }
        videoRangeH264 = descriptions.allSatisfy {
            CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_H264 &&
                CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool != true
        }
        let colors = descriptions.map { format in
            let primaries = kCMFormatDescriptionExtension_ColorPrimaries
            let transfer = kCMFormatDescriptionExtension_TransferFunction
            return (primaries: CMFormatDescriptionGetExtension(format, extensionKey: primaries) as? String,
                    transfer: CMFormatDescriptionGetExtension(format, extensionKey: transfer) as? String)
        }
        hasColorPrimaries = colors.contains { $0.primaries != nil }
        isSRGB = hasColorPrimaries && colors.allSatisfy {
            $0.primaries == AVVideoColorPrimaries_ITU_R_709_2 && $0.transfer == AVVideoTransferFunction_IEC_sRGB
        }
        let composition = AVMutableComposition()
        guard let output = composition.addMutableTrack(withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MediaError("Cannot create a video track.")
        }
        let edits = timeline ?? Timeline(duration: range.duration.seconds)
        let index = ClipIndex(edits)
        stills = MovieStills(asset: movie, start: range.start, index: index)
        // A movie edit list can offset reordered H.264 frames. Sample cursors
        // use media timestamps, while the composition uses track timestamps.
        let segments = (try? await input.load(.segments))?.filter { !$0.isEmpty } ?? []
        let fps = try? await input.load(.nominalFrameRate)
        let mediaStart = segments.first?.timeMapping.source.start ?? range.start
        // Check for missing pictures only when the direct reader and the
        // sample table have the same clock, apart from a constant offset.
        if uprightPixels, segments.count == 1, let map = segments.first?.timeMapping,
           map.source.duration == map.target.duration {
            sampleOffset = map.source.start - map.target.start
        } else {
            sampleOffset = nil
        }
        stepper = FrameStepper(track: input, start: mediaStart, fps: fps ?? 30, index: index)
        annotations = edits.annotations
        // Use the same clock for cuts, playback and export.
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
        var previousEnd = CMTime.zero
        var restarts: [CMTime] = []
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
            // Read the original track forwards between cuts. Seek back for
            // repeats and skip decoding long sections the user removed.
            if cursor > .zero, start < previousEnd || (start - previousEnd).seconds > 1 {
                restarts.append(cursor)
            }
            previousEnd = stop
            let length = max(CMTime(value: 1, timescale: scale), stop - start)
            try output.insertTimeRange(CMTimeRange(start: range.start + start, duration: length), of: input, at: cursor)
            if duration != length {
                output.scaleTimeRange(CMTimeRange(start: cursor, duration: length), toDuration: duration)
            }
            cursor = end
        }
        guard cursor > .zero else { throw MediaError("Select a longer section of the movie.") }
        decoderRestarts = restarts
        asset = composition
        track = output
        duration = cursor
        orientation = transform
        bounds = CGRect(origin: .zero, size: size).applying(transform)
    }

    func sourceRect(for crop: CGRect) -> CGRect {
        crop.offsetBy(dx: bounds.minX, dy: bounds.minY).applying(orientation.inverted()).integral
    }

    func displayRect(for rect: CGRect) -> CGRect {
        rect.applying(orientation).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    func instructions(for input: AVAssetTrack, through end: CMTime, crop: CGRect, size: CGSize,
                      fps: Int) -> AVMutableVideoComposition {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: input)
        let transform = orientation
            .concatenating(CGAffineTransform(translationX: -bounds.minX - crop.minX, y: -bounds.minY - crop.minY))
            .concatenating(CGAffineTransform(scaleX: size.width / crop.width, y: size.height / crop.height))
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: end)
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: Int32(fps))
        video.sourceTrackIDForFrameTiming = input.trackID
        video.instructions = [instruction]
        return video
    }

    /// Keep the compressed samples for a compatible, upright camera or screen
    /// movie. The composition already contains just the video track.
    func copyVideo(to url: URL) async throws -> Bool {
        guard orientation.isIdentity, bounds.width.truncatingRemainder(dividingBy: 2) == 0,
              bounds.height.truncatingRemainder(dividingBy: 2) == 0,
              let (formats, decodable) = try? await track.load(.formatDescriptions, .isDecodable),
              decodable, !formats.isEmpty, formats.allSatisfy({
                  let codec = CMFormatDescriptionGetMediaSubType($0)
                  return codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC
              }),
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
        else { return false }
        session.metadata = []
        do {
            try await session.export(to: url, as: url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
            return true
        } catch {
            try Task.checkCancellation()
            // Some containers cannot be copied to MOV. Retry with the encoder.
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return false
        }
    }

    /// Bake rotation into the library copy but preserve variable frame timing.
    func normalizeVideo(to url: URL) async throws {
        let size = CGSize(width: ceil(bounds.width / 2) * 2, height: ceil(bounds.height / 2) * 2)
        let video = instructions(for: track, through: duration, crop: CGRect(origin: .zero, size: size),
                                 size: size, fps: 30)
        try await encode(video, to: url)
    }

    func frameCount(fps: Int) -> Int {
        duration.frameCount(fps: fps)
    }

    func writeMovie(to url: URL, crop: CGRect, size: CGSize, fps: Int, backdrop: Backdrop? = nil,
                    direction: ExportDirection = .forward,
                    progress: (MediaProgress) -> Void = { _ in }) async throws {
        let writer = try FrameWriter(url: url, width: Int(size.width), height: Int(size.height),
                                     fps: fps, realTime: false)
        defer { writer.cancel() }
        try await append(to: writer, crop: crop, size: size, fps: fps, backdrop: backdrop, direction: direction) { index, count in
            progress(.frame("Encoding MP4", index: index, count: count))
        }
        try await writer.finish()
    }

    func append(to writer: FrameWriter, crop: CGRect, size: CGSize, fps: Int, backdrop: Backdrop?,
                direction: ExportDirection = .forward, whiteMargins: Bool = false,
                progress: (Int, Int) -> Void) async throws {
        let count = frameCount(fps: fps)
        let total = direction.frameCount(for: count)
        func report(_ index: Int) {
            if index % max(1, fps / 3) == 0 || index == total - 1 {
                progress(index, total)
            }
        }
        // Other color spaces need the same conversion to sRGB as the GIF.
        if direction == .forward, isSRGB, backdrop == nil, annotations.isEmpty,
           crop == bounds, crop.size == size, writer.size == size {
            try await sampledFrames(crop: crop, size: size, fps: fps, count: count, decode: { $0 }) { index, buffer in
                report(index)
                try await writer.appendWhenReady(buffer)
            }
        } else {
            try await composedFrames(crop: crop, size: size, fps: fps, count: count,
                                     backdrop: backdrop, direction: direction) { index, frame in
                report(index)
                try await writer.drawFrame(size: size, whiteMargins: whiteMargins, frame.draw)
            }
        }
    }

    private func encode(_ video: AVVideoComposition, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MediaError("Cannot start the movie encoder.")
        }
        session.videoComposition = video
        session.shouldOptimizeForNetworkUse = true
        try Task.checkCancellation()
        try await session.export(to: url, as: url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
    }
}
