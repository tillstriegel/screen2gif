import AVFoundation
import VideoToolbox

struct FrameReadTimeout: LocalizedError {
    var errorDescription: String? { "The video stopped responding. Try another export or a shorter selection." }
}

/// A task cancellation check between frames cannot interrupt a blocked
/// copyNextSampleBuffer(). Use the reader's cancellation API on another queue.
final class FrameReadWatchdog: @unchecked Sendable {
    // All scheduling, including interruption from a different thread, uses the
    // thread-safe dispatch source. There is no shared mutable Swift state.
    private let timer = DispatchSource.makeTimerSource()
    private let limit: DispatchTimeInterval

    init(limit: DispatchTimeInterval = .seconds(30), interrupt: @escaping () -> Void) {
        self.limit = limit
        timer.setEventHandler(handler: interrupt)
        timer.resume()
    }

    func read<Value>(_ operation: () -> Value) throws -> Value {
        timer.schedule(deadline: .now() + limit)
        defer { timer.schedule(deadline: .distantFuture) }
        // Check after scheduling so a concurrent cancellation cannot be overwritten.
        try Task.checkCancellation()
        let value = operation()
        try Task.checkCancellation()
        return value
    }

    func interrupt() { timer.schedule(deadline: .now()) }

    deinit { timer.cancel() }
}

extension MovieComposition {
    /// AVFoundation samples the edited timeline at the requested frame rate.
    func videoFrames(crop: CGRect, size: CGSize, fps: Int, count: Int,
                     consume: (Int, CGImage) async throws -> Void) async throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.videoComposition = instructions(crop: crop, size: size, fps: fps)
        guard reader.canAdd(output) else { throw MediaError("Cannot read the edited movie.") }
        reader.add(output)
        let watchdog = FrameReadWatchdog { reader.cancelReading() }
        defer { reader.cancelReading() }
        try await withTaskCancellationHandler {
            guard try watchdog.read({ reader.startReading() }) else {
                if reader.status == .cancelled { throw FrameReadTimeout() }
                throw reader.error ?? MediaError("Cannot start reading the movie.")
            }
            let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
            let schedule = annotations.map { (mark: $0, ranges: $0.frameRanges(fps: fps, count: count)) }
            var latest: CGImage?
            for index in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    // When upsampling, AVFoundation can extend the last sample.
                    // Hold it only after a clean EOF.
                    if reader.status == .reading, let sample = try watchdog.read({ output.copyNextSampleBuffer() }) {
                        var frame: CGImage?
                        guard let buffer = sample.imageBuffer,
                              VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
                              let frame else { throw MediaError("Cannot read a video frame.") }
                        // Small untagged videos can inherit an NTSC profile.
                        latest = hasColorPrimaries ? frame : (frame.copy(colorSpace: sRGB) ?? frame)
                    } else if reader.status == .cancelled {
                        throw FrameReadTimeout()
                    } else if reader.status != .completed {
                        throw reader.error ?? MediaError("The movie ended before the selected range.")
                    }
                }
                guard let image = latest else { throw MediaError("No video frames in the selected range.") }
                let visible = schedule.compactMap { entry in
                    entry.ranges.contains { $0.contains(index) } ? entry.mark : nil
                }
                let frame = try autoreleasepool {
                    visible.isEmpty ? image : try AnnotationRenderer.image(visible, crop: crop, size: size, over: image)
                }
                try await consume(index, frame)
            }
            try Task.checkCancellation()
        } onCancel: {
            watchdog.interrupt()
        }
    }
}
