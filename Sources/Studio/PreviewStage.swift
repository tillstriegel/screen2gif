import SwiftUI
import Media

struct PreviewScaleMenu: View {
    @Binding var zoom: PreviewZoom
    let focus: CGPoint
    let editing: Bool

    var body: some View {
        if editing && zoom.scale != nil {
            Toggle(isOn: $zoom.hand) { Image(systemName: "hand.raised") }
                .toggleStyle(.button).tint(.studio)
                .accessibilityLabel("Pan preview")
                .help("Drag to pan. Turn off to resume editing.")
        }
        Menu {
            Button("Fit Preview") { zoom = PreviewZoom() }
            Divider()
            ForEach([50, 100, 200, 400, 800], id: \.self) { percent in
                Button(percent == 100 ? "Actual Pixels (100%)" : "\(percent)%") {
                    if zoom.scale == nil { zoom.center = focus }
                    zoom.scale = CGFloat(percent) / 100
                }
            }
        } label: {
            let percent = zoom.scale.map { Int(($0 * 100).rounded()) }
            Label(percent.map { "\($0)%" } ?? "Fit", systemImage: "magnifyingglass")
        }
        .menuStyle(.borderlessButton).fixedSize().monospacedDigit()
        .accessibilityLabel("Preview zoom")
        .help("Pinch to zoom. Scroll or drag to pan. Fit shows the full preview.")
    }
}

struct PreviewStage: View {
    @ObservedObject var studio: Studio
    let project: Project
    let source: CGRect
    let position: Double
    @Binding var zoom: PreviewZoom

    var body: some View {
        let editing = studio.cropping || studio.markup != nil
        PreviewCanvas(source: source, settings: studio.cropping ? nil : project.settings, editing: editing,
                      zoom: $zoom) { visible, radius in
            MovieSurface(player: studio.playback.player, size: project.size, crop: visible, cornerRadius: radius)
                .overlay {
                    MarkupOverlay(studio: studio, project: project, viewport: visible, position: position)
                        .id(studio.markup != nil)
                    if studio.cropping {
                        CropOverlay(rect: $studio.cropRect, size: project.size, viewport: visible,
                                    ratio: studio.cropAspect.ratio)
                    }
                }
        }
        .onChange(of: project.id) { zoom = PreviewZoom() }
        // Pixel zoom hides the surrounding canvas. Show a change as soon as it is made.
        .onChange(of: project.settings.backdrop) { zoom = PreviewZoom() }
        .onChange(of: studio.cropping) { zoom.hand = false }
        .onChange(of: studio.markup != nil) { zoom.hand = false }
        .onChange(of: studio.markup?.tool) { zoom.hand = false }
    }
}

/// Use the same pixel scale, pinch location and pan limits in the editor
/// and in the encoded GIF. The GIF already includes its background.
struct PreviewCanvas<Content: View>: View {
    let source: CGRect
    let settings: ExportSettings?
    let editing: Bool
    @Binding var zoom: PreviewZoom
    @ViewBuilder let content: (CGRect, CGFloat) -> Content
    @Environment(\.displayScale) private var displayScale
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let visible = zoom.viewport(in: source, available: proxy.size, displayScale: displayScale)
            let frame = zoom.scale.map { scale in
                CGSize(width: visible.width * scale / displayScale, height: visible.height * scale / displayScale)
            } ?? proxy.size
            let style = zoom.scale == nil ? settings : nil
            FramedPreview(source: visible.size, settings: style) { radius in
                GeometryReader { image in
                    let scale = image.size.width / visible.width
                    ZStack {
                        content(visible, radius)
                        if !editing || zoom.hand { pan(visible: visible, scale: scale) }
                    }
                    .environment(\.previewGestures, gestures(visible: visible, scale: scale, size: proxy.size))
                    .clipped()
                }
            }
            .frame(width: frame.width, height: frame.height)
            .shadow(color: style?.backdrop == nil ? .black.opacity(0.35) : .clear, radius: 12, y: 4)
            .overlay(alignment: .bottom) {
                if visible.width < source.width {
                    PreviewScroller(axis: .horizontal, source: source, visible: visible, zoom: $zoom)
                        .frame(height: 14).offset(y: 16)
                }
            }
            .overlay(alignment: .trailing) {
                if visible.height < source.height {
                    PreviewScroller(axis: .vertical, source: source, visible: visible, zoom: $zoom)
                        .frame(width: 14).offset(x: 16)
                }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .padding(18)
        .background(Color.stage)
        .clipped()
        .onChange(of: source) { zoom = PreviewZoom() }
    }

    private func pan(visible: CGRect, scale: CGFloat) -> some View {
        let cursor: NSCursor = zoom.scale == nil ? .arrow : dragStart == nil ? .openHand : .closedHand
        return DragSurface(cursor: cursor, changed: { drag in
            guard zoom.scale != nil else { return }
            let start = dragStart ?? CGPoint(x: visible.midX, y: visible.midY)
            dragStart = start
            zoom.pan(from: start, by: drag.translation, in: source, visible: visible.size, pointsPerPixel: scale)
        }, ended: { _ in dragStart = nil })
    }

    private func gestures(visible: CGRect, scale: CGFloat, size: CGSize) -> PreviewGestures {
        let fit = min(size.width / source.width, size.height / source.height) * displayScale
        return PreviewGestures(scroll: { delta in
            guard zoom.scale != nil else { return }
            zoom.pan(from: zoom.center, by: delta, in: source,
                     visible: visible.size, pointsPerPixel: scale)
        }, magnify: { factor, point in
            zoom.magnify(by: factor, at: point, in: visible, pointsPerPixel: scale, displayScale: displayScale, fit: fit)
        }, smartMagnify: { point in
            if zoom.scale != nil { zoom = PreviewZoom() }
            else {
                zoom.magnify(by: 2, at: point, in: visible, pointsPerPixel: scale, displayScale: displayScale, fit: fit)
            }
        })
    }
}

/// Keep a handle in the margin so a mouse can pan while a drawing tool is active.
private struct PreviewScroller: View {
    let axis: Axis
    let source: CGRect
    let visible: CGRect
    @Binding var zoom: PreviewZoom
    @State private var anchor: CGFloat?
    @State private var hovering = false

    private var horizontal: Bool { axis == .horizontal }
    private var length: CGFloat { horizontal ? source.width : source.height }
    private var span: CGFloat { horizontal ? visible.width : visible.height }
    private var start: CGFloat { horizontal ? source.minX : source.minY }
    private var progress: CGFloat { ((horizontal ? visible.minX : visible.minY) - start) / (length - span) }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let distance = horizontal ? size.width : size.height
            let thumb = max(min(22, distance), distance * span / length)
            let travel = distance - thumb
            let origin = travel * progress
            let middle = origin + thumb / 2
            Capsule()
                .fill(.white.opacity(hovering || anchor != nil ? 0.75 : 0.4))
                .frame(width: horizontal ? thumb : 5, height: horizontal ? 5 : thumb)
                .position(x: horizontal ? middle : size.width / 2, y: horizontal ? size.height / 2 : middle)
            DragSurface(cursor: anchor == nil ? .openHand : .closedHand, changed: { drag in
                guard travel > 0 else { return }
                let down = horizontal ? drag.startLocation.x : drag.startLocation.y
                let location = horizontal ? drag.location.x : drag.location.y
                let offset = anchor ?? ((origin...origin + thumb).contains(down) ? down - origin : thumb / 2)
                anchor = offset
                pan(to: (location - offset) / travel)
            }, ended: { _ in anchor = nil })
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(horizontal ? "Horizontal preview position" : "Vertical preview position")
        .accessibilityValue(Text(Double(progress), format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            pan(to: progress + (direction == .increment ? 0.1 : -0.1))
        }
    }

    private func pan(to value: CGFloat) {
        let center = start + span / 2 + min(1, max(0, value)) * (length - span)
        if horizontal { zoom.center.x = center }
        else { zoom.center.y = center }
    }
}
