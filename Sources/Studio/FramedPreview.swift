import SwiftUI
import Media

/// The inner view still works in source coordinates. Draw only the surrounding
/// plate at display resolution, even if the user will export a 4K movie.
struct FramedPreview<Content: View>: View {
    let source: CGSize
    let settings: ExportSettings?
    @ViewBuilder let content: (CGFloat) -> Content
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let settings, let style = settings.backdrop {
            GeometryReader { proxy in
                let pixels = CGSize(width: max(2, (proxy.size.width * scale).rounded()),
                                    height: max(2, (proxy.size.height * scale).rounded()))
                let layout = style.layout(for: source, in: pixels)
                let radius = layout.radius / scale
                Plate(style: style, layout: layout).equatable()
                content(radius)
                    .frame(width: layout.content.width / scale, height: layout.content.height / scale)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }.aspectRatio(settings.outputSize(for: source), contentMode: .fit)
        } else {
            content(0).aspectRatio(source, contentMode: .fit)
        }
    }

    private struct Plate: View, Equatable {
        let style: Backdrop
        let layout: Backdrop.Layout

        var body: some View {
            if let image = try? style.background(layout) {
                Image(decorative: image, scale: 1).resizable()
            }
        }
    }
}
