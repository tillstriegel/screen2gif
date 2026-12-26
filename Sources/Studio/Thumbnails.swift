import SwiftUI
import AVFoundation
import ImageIO
import Media

/// Crop and draw the marks over the same source frame. A markup change updates
/// the thumbnail immediately without asking the video decoder for a new frame.
struct EditedThumbnail: View {
    let image: CGImage
    let time: Double
    let timeline: Timeline
    let sourceSize: CGSize
    let mode: ContentMode

    var body: some View {
        GeometryReader { proxy in
            let viewport = timeline.crop ?? CGRect(origin: .zero, size: sourceSize)
            let x = proxy.size.width / viewport.width
            let y = proxy.size.height / viewport.height
            let scale = mode == .fit ? min(x, y) : max(x, y)
            let marks = timeline.annotations.filter { $0.isVisible(at: time) }
            ZStack {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: sourceSize.width * scale, height: sourceSize.height * scale)
                    .position(x: (sourceSize.width / 2 - viewport.minX) * scale,
                              y: (sourceSize.height / 2 - viewport.minY) * scale)
                MarkupLayer(marks: marks, viewport: viewport).equatable()
            }
            .frame(width: viewport.width * scale, height: viewport.height * scale)
            .clipped()
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }.clipped().allowsHitTesting(false)
    }
}

struct ProjectPoster: View {
    let project: Project

    private struct Request: Equatable {
        let movie: URL
        let poster: URL
        let time: Double

        func read() async throws -> CGImage {
            if time == 0, let source = CGImageSourceCreateWithURL(poster as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return image
            }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
            generator.maximumSize = CGSize(width: 360, height: 220)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return try await generator.image(at: time.frameTime).image
        }
    }

    @State private var loaded: Request?
    @State private var image: CGImage?

    var body: some View {
        let request = Request(movie: project.movie, poster: project.thumbnail,
                              time: project.timeline.clips.first?.start ?? 0)
        Color.stage.overlay {
            if loaded == request, let image {
                FramedPreview(source: project.contentSize, settings: project.settings) { _ in
                    EditedThumbnail(image: image, time: 0, timeline: project.timeline, sourceSize: project.size, mode: .fill)
                }
            }
        }.task(id: request) {
            let frame = try? await request.read()
            guard !Task.isCancelled else { return }
            loaded = request
            image = frame
        }
    }
}
