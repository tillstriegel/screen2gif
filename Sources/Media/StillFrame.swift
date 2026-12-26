import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Seek on the original video. A thumbnail and a saved still at the same
/// playhead position must agree, even after moving or retiming a short clip.
public struct MovieStills {
    let asset: AVURLAsset
    let start: CMTime
    let index: ClipIndex

    public func time(at position: Double) -> CMTime? {
        guard let time = index.sourceFrame(at: position) else { return nil }
        return start + CMTime(seconds: time, preferredTimescale: MovieComposition.editTimeScale)
    }

    public func generator(maximumSize: CGSize = .zero) -> AVAssetImageGenerator {
        let reader = AVAssetImageGenerator(asset: asset)
        reader.maximumSize = maximumSize
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        return reader
    }
}

extension Export {
    /// Render one picture before GIF compression, including the same resize,
    /// frame-based markup timing and background as a full export.
    public static func gifReferenceFrame(source: URL, timeline: Timeline, settings: ExportSettings,
                                         at index: Int) async throws -> CGImage {
        try Task.checkCancellation()
        let movie = try await MovieComposition(source: source, timeline: timeline)
        let bounds = CGRect(origin: .zero, size: movie.bounds.size)
        let crop = timeline.crop ?? bounds
        let fps = settings.fps
        let count = movie.frameCount(fps: fps)
        let error = MediaError("Cannot locate this GIF frame in the project.")
        guard (1...50).contains(fps), (0..<count).contains(index), settings.width >= 2,
              bounds.contains(crop), crop.width >= 2, crop.height >= 2 else { throw error }
        let size = settings.outputSize(for: crop.size)
        var image: CGImage?
        try await movie.composedFrames(crop: crop, size: size, fps: fps, count: count,
                                       backdrop: settings.backdrop, direction: settings.direction,
                                       onlyFrame: index) { _, frame in
            image = try frame.rendered()
        }
        try Task.checkCancellation()
        guard let image else { throw error }
        return image
    }

    /// Capture the edited playhead at the original pixel size. A still uses
    /// the marks visible at that instant, independent of the GIF frame rate.
    public static func png(source: URL, timeline: Timeline, at position: Double,
                           backdrop: Backdrop? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard position.isFinite, position >= 0, timeline.duration.isFinite,
              timeline.duration > 0, position <= timeline.duration else {
            throw MediaError("Choose a frame on the timeline.")
        }
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError("Cannot read the current video frame.")
        }
        let start = try await track.load(.timeRange).start
        let stills = MovieStills(asset: asset, start: start, index: ClipIndex(timeline))
        guard let time = stills.time(at: position) else { throw MediaError("Cannot locate this frame.") }
        let frame = try await stills.generator().image(at: time).image
        try Task.checkCancellation()
        let bounds = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        let crop = timeline.crop ?? bounds
        guard bounds.contains(crop), crop.width >= 2, crop.height >= 2,
              let cropped = frame.cropping(to: crop) else {
            throw MediaError("Check the crop before saving the frame.")
        }
        let marks = timeline.visibleAnnotations(at: position)
        var result = try AnnotationRenderer.image(marks, crop: crop, size: crop.size, over: cropped)
        if let backdrop {
            let size = backdrop.originalSize(for: crop.size)
            result = try BackdropRenderer(backdrop, source: crop.size, size: size).image(around: result)
        }
        try Task.checkCancellation()
        return try pngData(result)
    }

    static func pngData(_ result: CGImage) throws -> Data {
        let data = NSMutableData()
        let error = MediaError("Cannot create a PNG of this frame.")
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw error }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { throw error }
        try Task.checkCancellation()
        return data as Data
    }
}
