import AVFoundation
import Accelerate
import VideoToolbox

struct FrameReadTimeout: LocalizedError {
    var errorDescription: String? { "The video stopped responding. Try another export or a shorter selection." }
}

/// A task cancellation check between frames cannot interrupt a blocked
/// copyNextSampleBuffer(). Use the reader's cancellation API on another queue.
final class FrameReadWatchdog: @unchecked Sendable {
    private let timer = DispatchSource.makeTimerSource()
    private let limit: DispatchTimeInterval
    private let lock = NSLock()
    private var stopReader: (() -> Void)?

    init(limit: DispatchTimeInterval = .seconds(30), interrupt: @escaping () -> Void) {
        self.limit = limit
        stopReader = interrupt
        timer.setEventHandler { [weak self] in self?.finish() }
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

    /// Timeout, task cancellation and normal cleanup can overlap. Calling
    /// cancelReading() from two threads at once can crash AVFoundation.
    func finish() {
        timer.cancel()
        lock.withLock {
            stopReader?()
            stopReader = nil
        }
    }

    deinit { timer.cancel() }
}

extension MovieComposition {
    /// Analysis reads individual source frames. Export samples the same
    /// composition at the requested rate. Both must be interruptible.
    func readSamples<T>(from output: AVAssetReaderOutput,
                        run: (_ next: () throws -> CMSampleBuffer?) async throws -> T) async throws -> T {
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else { throw MediaError("Cannot read the edited movie.") }
        reader.add(output)
        let watchdog = FrameReadWatchdog { reader.cancelReading() }
        defer { watchdog.finish() }
        return try await withTaskCancellationHandler {
            guard try watchdog.read({ reader.startReading() }) else {
                if reader.status == .cancelled { throw FrameReadTimeout() }
                throw reader.error ?? MediaError("Cannot start reading the movie.")
            }
            let result = try await run {
                if reader.status == .reading, let sample = try watchdog.read({ output.copyNextSampleBuffer() }) {
                    return sample
                }
                try Task.checkCancellation()
                if reader.status == .cancelled { throw FrameReadTimeout() }
                guard reader.status == .completed else {
                    throw reader.error ?? MediaError("The movie ended before the selected range.")
                }
                return nil
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            watchdog.interrupt()
        }
    }

    func videoFrames(crop: CGRect, size: CGSize, fps: Int, count: Int, backdrop: Backdrop? = nil,
                     consume: (Int, CGImage) async throws -> Void) async throws {
        let border = try backdrop.map { try BackdropRenderer($0, source: crop.size, size: size) }
        let contentSize = border?.layout.content.size ?? size
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        // Keep the crop at source resolution. The system compositor can
        // skip thin lines entirely when it reduces a screen to a small GIF.
        output.videoComposition = instructions(crop: crop, size: crop.size, fps: fps)
        try await readSamples(from: output) { next in
            let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
            let schedule = annotations.map { (mark: $0, ranges: $0.frameRanges(fps: fps, count: count)) }
            var latest: CGImage?
            var pending: CMSampleBuffer?
            for index in 0..<count {
                try Task.checkCancellation()
                let time = CMTime(value: Int64(index), timescale: Int32(fps))
                try autoreleasepool {
                    // The compositor can omit repeats, especially during slow
                    // motion. Keep the current image until the next sample is due.
                    while true {
                        if pending == nil { pending = try next() }
                        guard let sample = pending else { break }
                        let timestamp = sample.presentationTimeStamp
                        if timestamp > time && latest != nil { break }
                        pending = nil
                        var frame: CGImage?
                        guard let buffer = sample.imageBuffer,
                              VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr,
                              let frame else { throw MediaError("Cannot read a video frame.") }
                        // Small untagged videos can inherit an NTSC profile.
                        let tagged = hasColorPrimaries ? frame : (frame.copy(colorSpace: sRGB) ?? frame)
                        latest = try scaled(tagged, from: buffer, to: contentSize)
                        if timestamp >= time { break }
                    }
                }
                guard let image = latest else { throw MediaError("No video frames in the selected range.") }
                let visible = schedule.compactMap { entry in
                    entry.ranges.contains { $0.contains(index) } ? entry.mark : nil
                }
                let frame = try autoreleasepool {
                    let marked = visible.isEmpty ? image :
                        try AnnotationRenderer.image(visible, crop: crop, size: contentSize, over: image)
                    return try border?.image(around: marked) ?? marked
                }
                try await consume(index, frame)
            }
        }
    }

    /// Scale the four interleaved BGRA channels before drawing text and shapes.
    private func scaled(_ frame: CGImage, from buffer: CVPixelBuffer, to size: CGSize) throws -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        if width == frame.width && height == frame.height { return frame }
        let error = MediaError("Cannot resize the video frame. Try a smaller width.")
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: frame.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw error }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let source = CVPixelBufferGetBaseAddress(buffer), let destination = context.data else { throw error }
        var input = vImage_Buffer(data: source, height: vImagePixelCount(frame.height), width: vImagePixelCount(frame.width),
                                  rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        var output = vImage_Buffer(data: destination, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                   rowBytes: context.bytesPerRow)
        guard vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
              let result = context.makeImage() else { throw error }
        return result
    }
}
