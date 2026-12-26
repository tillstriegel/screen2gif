import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension Export {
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
        guard let time = timeline.sourceFrame(at: position),
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError("Cannot read the current video frame.")
        }
        let start = try await track.load(.timeRange).start
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let requested = start + CMTime(seconds: time, preferredTimescale: MovieComposition.editTimeScale)
        let frame = try await generator.image(at: requested).image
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
