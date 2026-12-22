import AVFoundation

/// Owned by one serial queue. ScreenCaptureKit may send no new pixels on a static screen.
public final class FrameWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let fps: Int32
    private var frames: Int64 = 0
    public var duration: Double { Double(frames) / Double(fps) }

    public init(url: URL, width: Int, height: Int, fps: Int) throws {
        self.fps = Int32(fps)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(800_000, min(80_000_000, width * height * fps / 3)),
                AVVideoMaxKeyFrameIntervalKey: fps, AVVideoAllowFrameReorderingKey: false
            ]
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw MediaError("This recording size is unsupported.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaError("Cannot start the movie file.") }
        writer.startSession(atSourceTime: .zero)
    }

    public func append(_ buffer: CVPixelBuffer, at index: Int64) throws {
        if writer.status == .failed { throw writer.error ?? MediaError("Recording failed.") }
        guard input.isReadyForMoreMediaData, index >= frames else { return }
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: fps)) else {
            throw writer.error ?? MediaError("Cannot write a video frame.")
        }
        frames = index + 1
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
