import AVFoundation

/// Owned by one serial queue. ScreenCaptureKit may send no new pixels on a static screen.
public final class FrameWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let fps: Int32
    private var frames: Int64 = 0
    public var duration: Double { Double(frames) / Double(fps) }

    public init(url: URL, width: Int, height: Int, fps: Int, realTime: Bool = true) throws {
        self.fps = Int32(fps)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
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
                AVVideoMaxKeyFrameIntervalKey: fps, AVVideoAllowFrameReorderingKey: false
            ]
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = realTime
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw MediaError("This recording size is unsupported.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError("Cannot start the movie file.") }
        writer.startSession(atSourceTime: .zero)
    }

    public func append(_ buffer: CVPixelBuffer, at index: Int64) throws {
        if writer.status == .failed { throw writer.error ?? MediaError("Recording failed.") }
        guard input.isReadyForMoreMediaData, index >= frames else { return }
        try write(buffer, at: index)
    }

    private func write(_ buffer: CVPixelBuffer, at index: Int64) throws {
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: fps)) else {
            throw writer.error ?? MediaError("Cannot write a video frame.")
        }
        frames = index + 1
    }

    /// Imports must wait for the encoder. Live capture can skip a frame instead.
    func appendWhenReady(_ buffer: CVPixelBuffer) async throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? MediaError("Cannot write the movie.") }
            try await Task.sleep(for: .milliseconds(5))
        }
        try Task.checkCancellation()
        try write(buffer, at: frames)
    }

    func finish() async throws {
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
        writer.endSession(atSourceTime: CMTime(value: frames, timescale: fps))
        input.markAsFinished()
        writer.finishWriting { [writer] in completion(writer.error) }
    }
}
