import AVFoundation
import VideoToolbox

/// Read upright footage without a compositor. Rendering a crop in the
/// compositor can change both fine lines and the picture at a timestamp.
struct FrameSource {
    let fps: Int
    let converter: PixelConverter?
    private let video: AVVideoComposition?
    private let copySamples: Bool

    init(movie: MovieComposition, crop: CGRect, fps: Int, frameBytes: Int) throws {
        self.fps = fps
        if movie.uprightPixels {
            video = nil
            // From 1080p up, a queue of BGRA pictures can cost hundreds of MiB.
            let pixels = movie.bounds.width * movie.bounds.height
            if movie.isSRGB, movie.videoRangeH264, pixels >= 2_000_000 {
                converter = try PixelConverter(size: movie.bounds.size)
            } else {
                converter = nil
            }
        } else {
            // Let AVFoundation apply the orientation and display aperture.
            video = movie.instructions(for: movie.originalTrack, through: movie.originalEnd,
                                       crop: crop, size: crop.size, fps: fps)
            converter = nil
        }
        copySamples = converter == nil && frameBytes >= 16 * 1024 * 1024
    }

    /// A cut can restart the reader. Each reader needs its own output.
    func output(for track: AVAssetTrack) -> AVAssetReaderOutput {
        let format = converter == nil ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let settings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        let output: AVAssetReaderOutput
        if let video {
            let composed = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: settings)
            composed.videoComposition = video
            output = composed
        } else {
            output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        }
        output.alwaysCopiesSampleData = copySamples
        return output
    }
}

/// Keep large recordings in the decoder's compact YUV format. Convert only
/// the samples that reach the export and reuse the same pool across cuts.
struct PixelConverter {
    private let transfer: VTPixelTransferSession
    private let pool: CVPixelBufferPool

    init(size: CGSize) throws {
        var session: VTPixelTransferSession?
        var buffers: CVPixelBufferPool?
        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
              let session, CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &buffers) == kCVReturnSuccess,
              let buffers else { throw MediaError("Cannot prepare the video colors.") }
        transfer = session
        pool = buffers
    }

    func convert(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
        var image: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &image) == kCVReturnSuccess, let image,
              VTPixelTransferSessionTransferImage(transfer, from: source, to: image) == noErr else {
            throw MediaError("Cannot convert this picture to RGB.")
        }
        return image
    }
}
