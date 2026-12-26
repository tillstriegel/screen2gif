import AVFoundation

/// Owned by one serial queue. ScreenCaptureKit may send no new pixels on a static screen.
public final class FrameWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let timeScale: Int32
    let size: CGSize
    private var frames: Int64 = 0
    public var duration: Double { Double(frames) / Double(timeScale) }

    public init(url: URL, width: Int, height: Int, fps: Int, realTime: Bool = true, timeScale: Int32? = nil) throws {
        guard fps > 0, fps <= Int(Int32.max / 600), (timeScale ?? 1) > 0 else {
            throw MediaError("Check the movie frame rate.")
        }
        self.timeScale = timeScale ?? Int32(fps)
        size = CGSize(width: width, height: height)
        let type: AVFileType = url.pathExtension.lowercased() == "mp4" ? .mp4 : .mov
        writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.shouldOptimizeForNetworkUse = !realTime
        if realTime && type == .mov {
            // Write short, playable sections so even a failed save can leave
            // most of the take available for recovery.
            writer.movieFragmentInterval = CMTime(value: 1, timescale: 2)
            writer.initialMovieFragmentInterval = writer.movieFragmentInterval
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            // Capture and image imports both supply sRGB pixels. Without tags,
            // decoders can treat small screen recordings as SD television video.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(800_000, min(80_000_000, width * height * fps / 3)),
                AVVideoMaxKeyFrameIntervalKey: fps, AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                AVVideoAllowFrameReorderingKey: false
            ]
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = realTime
        // Animations have variable delays. A finer clock keeps their timing
        // independent of the nominal frame rate used for compression.
        if let timeScale {
            input.mediaTimeScale = timeScale
            writer.movieTimeScale = timeScale
        } else if 600 % fps != 0 {
            input.mediaTimeScale = 600 * Int32(fps)
            writer.movieTimeScale = input.mediaTimeScale
        }
        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else { throw MediaError("This recording size is unsupported.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError("Cannot start the movie file.") }
        writer.startSession(atSourceTime: .zero)
    }

    @discardableResult
    public func append(_ buffer: CVPixelBuffer, at index: Int64) throws -> Bool {
        guard writer.status == .writing else { throw writer.error ?? MediaError("Recording failed.") }
        guard input.isReadyForMoreMediaData, index >= frames else { return false }
        try write(buffer, at: index)
        return true
    }

    private func write(_ buffer: CVPixelBuffer, at index: Int64, holdingFor ticks: Int64 = 1) throws {
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: timeScale)) else {
            throw writer.error ?? MediaError("Cannot write a video frame.")
        }
        frames = index + ticks
    }

    /// Imports must wait for the encoder. Live capture can skip a frame instead.
    public func appendWhenReady(_ buffer: CVPixelBuffer, at index: Int64? = nil, holdingFor ticks: Int64 = 1) async throws {
        guard ticks > 0, (index ?? frames) >= frames, (index ?? frames) <= Int64.max - ticks else {
            throw MediaError("Check the duration of the image frame.")
        }
        let deadline = ContinuousClock.now + .seconds(30)
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? MediaError("Cannot write the movie.") }
            guard ContinuousClock.now < deadline else { throw MediaError("The movie encoder stopped responding.") }
            try await Task.sleep(for: .milliseconds(5))
        }
        try Task.checkCancellation()
        try write(buffer, at: index ?? frames, holdingFor: ticks)
    }

    func appendWhenReady(_ image: CGImage, whiteMargins: Bool = false) async throws {
        let frameSize = CGSize(width: image.width, height: image.height)
        try await drawFrame(size: frameSize, whiteMargins: whiteMargins) { context in
            context.draw(image, in: CGRect(origin: .zero, size: frameSize))
        }
    }

    func drawFrame(size frameSize: CGSize, whiteMargins: Bool,
                   _ draw: (CGContext) throws -> Void) async throws {
        let buffer = try autoreleasepool {
            var result: CVPixelBuffer?
            // The encoder can recycle its pool on a different queue. Give each
            // drawn frame its own storage until AVAssetWriter releases it.
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
            guard CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                                      attributes, &result) == kCVReturnSuccess,
                  let result, CVPixelBufferLockBaseAddress(result, []) == kCVReturnSuccess else {
                throw MediaError("Cannot allocate the movie frame.")
            }
            defer { CVPixelBufferUnlockBaseAddress(result, []) }
            let width = CVPixelBufferGetWidth(result), height = CVPixelBufferGetHeight(result)
            guard let bytes = CVPixelBufferGetBaseAddress(result),
                  let context = CGContext(data: bytes, width: width, height: height,
                                            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(result),
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                                CGBitmapInfo.byteOrder32Little.rawValue) else {
                throw MediaError("Cannot draw the movie frame.")
            }
            context.setBlendMode(.copy)
            if size != frameSize {
                context.setFillColor(gray: whiteMargins ? 1 : 0, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            let x = (width - Int(frameSize.width)) / 2
            let y = (height - Int(frameSize.height)) / 2
            context.translateBy(x: CGFloat(x), y: CGFloat(y))
            try draw(context)
            return result
        }
        try await appendWhenReady(buffer)
    }

    public func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            finish { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    public func finish(_ completion: @escaping (Error?) -> Void) {
        guard frames > 0, writer.status == .writing else {
            let error = writer.error ?? MediaError("No video frames arrived. Check Screen Recording access and try again.")
            if writer.status == .writing { writer.cancelWriting() }
            completion(error)
            return
        }
        writer.endSession(atSourceTime: CMTime(value: frames, timescale: timeScale))
        input.markAsFinished()
        writer.finishWriting { [writer] in completion(writer.error) }
    }
}
