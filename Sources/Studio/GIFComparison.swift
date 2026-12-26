import SwiftUI
import Media

/// A saved GIF can use a different frame rate, width or selection from the
/// editor. Reconstruct the exported edit only when the mapping is complete.
struct GIFReference {
    private let source: PreviewSource
    private let movie: URL
    private let count: Int
    let timeline: Timeline
    let settings: ExportSettings

    init?(project: Project, source: PreviewSource, selectionOnly: Bool, frames: GIFFrames) {
        guard source.gifSHA256 != nil, source.sample(for: 0, count: frames.delays.count) != nil else { return nil }
        if selectionOnly {
            guard let end = source.selectionEnd, end > source.start,
                  let excerpt = project.timeline.excerpt(source.start..<end) else { return nil }
            timeline = excerpt
        } else {
            guard source.start == 0, source.selectionEnd == nil else { return nil }
            timeline = project.timeline
        }
        var settings = project.settings
        settings.fps = source.fps
        settings.direction = source.direction
        settings.width = Int(frames.size.width)
        guard timeline.frameCount(fps: source.fps) == source.samples,
              settings.outputSize(for: project.contentSize) == frames.size else { return nil }
        self.source = source
        movie = project.movie
        count = frames.delays.count
        self.settings = settings
    }

    func image(at frame: Int) async throws -> CGImage {
        guard let sample = source.sample(for: frame, count: count) else {
            throw MediaError("Cannot match this frame to the project.")
        }
        return try await Export.gifReferenceFrame(source: movie, timeline: timeline, settings: settings, at: sample)
    }
}

/// Place the edited picture over the left side of the GIF. Both images
/// follow the same viewport, so a zoomed pixel stays under the divider.
struct GIFComparison: View {
    let reference: GIFReference
    let frame: Int
    let visible: CGRect
    let interpolation: Image.Interpolation
    @Binding var comparing: Bool
    @Binding var error: String?
    @State private var pictures = PreviewPictures()
    @State private var fraction = 0.5

    var body: some View {
        ZStack {
            if let picture = pictures[frame]?.cropping(to: visible) {
                GeometryReader { proxy in
                    let size = proxy.size
                    let split = fraction * size.width
                    Image(decorative: picture, scale: 1).resizable().interpolation(interpolation)
                        .mask(alignment: .leading) { Rectangle().frame(width: split) }
                    if split > 88 {
                        badge("Before GIF")
                            .frame(width: split - 8, alignment: .trailing).offset(y: 8)
                    }
                    if size.width - split > 48 {
                        badge("GIF").offset(x: split + 8, y: 8)
                    }
                    Rectangle().fill(.white).frame(width: 2)
                        .shadow(radius: 2).position(x: split, y: size.height / 2)
                    Image(systemName: "arrow.left.and.right")
                        .foregroundStyle(.black).font(.caption.bold())
                        .frame(width: 26, height: 26).background(.white, in: Circle()).shadow(radius: 3)
                        .position(x: split, y: size.height / 2)
                    DragSurface(cursor: .resizeLeftRight) { drag in
                        fraction = min(1, max(0, drag.location.x / max(1, size.width)))
                    }
                    .help("Drag to compare the edited frame on the left with the GIF on the right")
                }
                .accessibilityRepresentation {
                    Slider(value: $fraction, in: 0...1, step: 0.05) { Text("Show frame before compression") }
                }
            } else {
                ProgressView().controlSize(.small).padding(10).background(.regularMaterial, in: Circle())
            }
        }
        .task(id: frame) {
            do {
                if let image = pictures[frame] {
                    pictures.show(image, at: frame)
                    return
                }
                // Skip intermediate positions while the playhead is moving.
                try await Task.sleep(for: .milliseconds(50))
                let image = try await reference.image(at: frame)
                try Task.checkCancellation()
                pictures.show(image, at: frame)
            } catch {
                if !Task.isCancelled {
                    comparing = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func badge(_ title: String) -> some View {
        Text(title).font(.caption.bold()).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
    }
}
