import AVFoundation
import Accelerate
import VideoToolbox

struct FrameReadTimeout: LocalizedError {
    var errorDescription: String? { "The video stopped responding. Try another export or a shorter selection." }
}

/// Keep blocking AVFoundation calls off Swift's cooperative thread pool.
/// Cancelling a reader during copyNextSampleBuffer() can crash in CoreMedia.
/// Let the caller stop waiting, then close the reader on the same serial queue.
struct FrameReadQueue {
    private let queue = DispatchQueue(label: "screen2gif.frame-reader", autoreleaseFrequency: .workItem)
    var limit: DispatchTimeInterval = .seconds(30)

    func read<Value>(_ operation: @escaping () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let (values, result) = AsyncThrowingStream<Value, Error>.makeStream()
        let timer = DispatchSource.makeTimerSource()
        timer.setEventHandler { result.finish(throwing: FrameReadTimeout()) }
        timer.schedule(deadline: .now() + limit)
        timer.resume()
        defer { timer.cancel() }
        queue.async {
            do {
                result.yield(try operation())
                result.finish()
            } catch {
                result.finish(throwing: error)
            }
        }
        for try await value in values {
            try Task.checkCancellation()
            return value
        }
        throw CancellationError()
    }

    func finish(_ cleanup: @escaping () -> Void) {
        queue.async { cleanup() }
    }
}

extension MovieComposition {
    /// Analysis reads individual source frames. Export samples the same
    /// composition at the requested rate. Both must be interruptible.
    func readSamples<T>(from output: AVAssetReaderOutput, start: CMTime = .zero,
                        run: (_ next: () async throws -> CMSampleBuffer?) async throws -> T) async throws -> T {
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else { throw MediaError("Cannot read the edited movie.") }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
        let reads = FrameReadQueue()
        defer { reads.finish { reader.cancelReading() } }
        guard try await reads.read({ reader.startReading() }) else {
            throw reader.error ?? MediaError("Cannot start reading the movie.")
        }
        return try await run {
            try await reads.read {
                if reader.status == .reading, let sample = output.copyNextSampleBuffer() { return sample }
                guard reader.status == .completed else {
                    throw reader.error ?? MediaError("The movie ended before the selected range.")
                }
                return nil
            }
        }
    }

    /// Keep full-size movie frames in their pixel buffers. The other encoders
    /// turn each new buffer into an image for scaling, markup and backgrounds.
    func sampledFrames<Frame>(crop: CGRect, fps: Int, count: Int,
                              direction: ExportDirection = .forward, batchSize: Int = 1,
                              decode: (CVPixelBuffer) throws -> Frame,
                              consume: (Int, Frame) async throws -> Void) async throws {
        // Keep the crop at source resolution. The system compositor can
        // skip thin lines entirely when it reduces a screen to a small GIF.
        let video = instructions(crop: crop, size: crop.size, fps: fps)

        // When an edit repeats an earlier B-frame, a continuous reader can
        // omit it and hold the next picture. Restart on a backward cut.
        var cuts = decoderRestarts.map { time in
            min(count, Int(time.convertScale(Int32(fps), method: .roundTowardPositiveInfinity).value))
        }
        if direction != .reverse {
            var start = 0
            for end in cuts + [count] where end > start {
                try await readFrames(start..<end, video: video, decode: decode, consume: consume)
                start = end
            }
        }

        // Decoders work forwards. Read a bounded number of pictures at a
        // time, working back from the end without crossing a decoder restart.
        let backward = direction.backwardFrames(in: count)
        var end = backward.upperBound
        while end > backward.lowerBound {
            while let cut = cuts.last, cut >= end { cuts.removeLast() }
            let start = max(backward.lowerBound, cuts.last ?? 0, end - max(1, batchSize))
            var batch: [(Int, Frame)] = []
            try await readFrames(start..<end, video: video, decode: decode) { index, image in
                batch.append((index, image))
            }
            for (index, image) in batch.reversed() {
                try Task.checkCancellation()
                try await consume(index, image)
            }
            end = start
        }
    }

    private func readFrames<Frame>(_ indices: Range<Int>, video: AVVideoComposition,
                                   decode: (CVPixelBuffer) throws -> Frame,
                                   consume: (Int, Frame) async throws -> Void) async throws {
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.videoComposition = video
        // A retimed frame may start a fraction of a nanosecond late after
        // conversion to the reader clock. Sample one tick inside each frame.
        let tick = CMTime(value: 1, timescale: Self.editTimeScale)
        let offset = duration > tick ? tick : .zero
        let fps = video.frameDuration.timescale
        func frameTime(_ index: Int) -> CMTime {
            offset + CMTime(value: Int64(index), timescale: fps)
        }
        try await readSamples(from: output, start: frameTime(indices.lowerBound)) { next in
            var latest: Frame?
            var pending: CMSampleBuffer?
            for index in indices {
                try Task.checkCancellation()
                let time = frameTime(index)
                // The compositor can omit repeats, especially during slow
                // motion. Keep the current image until the next sample is due.
                while true {
                    if pending == nil { pending = try await next() }
                    guard let sample = pending else { break }
                    let timestamp = sample.presentationTimeStamp
                    if timestamp > time && latest != nil { break }
                    pending = nil
                    guard let buffer = sample.imageBuffer else { throw MediaError("Cannot read a video frame.") }
                    latest = try autoreleasepool { try decode(buffer) }
                    if timestamp >= time { break }
                }
                guard let latest else { throw MediaError("No video frames in the selected range.") }
                try await consume(index, latest)
            }
        }
    }

    func videoFrames(crop: CGRect, size: CGSize, fps: Int, count: Int, backdrop: Backdrop? = nil,
                     direction: ExportDirection = .forward,
                     consume: (Int, CGImage) async throws -> Void) async throws {
        let border = try backdrop.map { try BackdropRenderer($0, source: crop.size, size: size) }
        let contentSize = border?.layout.content.size ?? size
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let schedule = annotations.map { (mark: $0, ranges: $0.frameRanges(fps: fps, count: count)) }

        func image(_ buffer: CVPixelBuffer) throws -> CGImage {
            // Screen recordings already use sRGB. Drawing the decoder's
            // image directly can cache dozens of converted 4K bitmaps.
            // Untagged clips also use sRGB to avoid an inferred NTSC profile.
            var space = sRGB
            if hasColorPrimaries && !isSRGB {
                var frame: CGImage?
                guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
                      let frame else { throw MediaError("Cannot read a video frame.") }
                // Do not keep decoder buffers alive in a reversed batch.
                if direction == .forward, frame.width == Int(contentSize.width), frame.height == Int(contentSize.height) {
                    return frame
                }
                space = frame.colorSpace ?? sRGB
            }
            return try scaled(buffer, to: contentSize, space: space)
        }

        // Limit the return trip to about 64 MiB of scaled BGRA pixels.
        let batchSize = min(120, 64 * 1024 * 1024 / 4 / Int(contentSize.width) / Int(contentSize.height))
        var outputIndex = 0
        try await sampledFrames(crop: crop, fps: fps, count: count, direction: direction,
                                batchSize: batchSize, decode: image) { index, image in
            let visible = schedule.compactMap { entry in
                entry.ranges.contains { $0.contains(index) } ? entry.mark : nil
            }
            let frame = try autoreleasepool {
                let marked = visible.isEmpty ? image :
                    try AnnotationRenderer.image(visible, crop: crop, size: contentSize, over: image)
                return try border?.image(around: marked) ?? marked
            }
            try await consume(outputIndex, frame)
            outputIndex += 1
        }
    }

    /// Copy or scale the four interleaved BGRA channels before drawing text and shapes.
    private func scaled(_ buffer: CVPixelBuffer, to size: CGSize, space: CGColorSpace) throws -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        let error = MediaError("Cannot resize the video frame. Try a smaller width.")
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw error }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let source = CVPixelBufferGetBaseAddress(buffer), let destination = context.data else { throw error }
        var input = vImage_Buffer(data: source, height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
                                  width: vImagePixelCount(CVPixelBufferGetWidth(buffer)),
                                  rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        var output = vImage_Buffer(data: destination, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                   rowBytes: context.bytesPerRow)
        let flags = vImage_Flags(kvImageNoFlags)
        let status = input.width == output.width && input.height == output.height
            ? vImageCopyBuffer(&input, &output, 4, flags)
            : vImageScale_ARGB8888(&input, &output, nil, flags)
        guard status == kvImageNoError, let result = context.makeImage() else { throw error }
        return result
    }
}
