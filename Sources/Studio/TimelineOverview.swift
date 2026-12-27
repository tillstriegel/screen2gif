import SwiftUI

/// The small track always spans the full movie. Dragging its outlined window
/// moves the view without changing the selection or the playhead.
struct TimelineOverview: View {
    @ObservedObject var playback: Playback
    @State private var draft: TimelineWindow?
    private var window: TimelineWindow { playback.timelineWindow }

    var body: some View {
        let visible = draft ?? window
        HStack(spacing: 10) {
            Button { playback.zoom(by: 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Zoom out (⌘−)").accessibilityLabel("Zoom out")
            Text(timecode(visible.range.lowerBound))
            overview(visible)
            Text(timecode(visible.range.upperBound))
            Button { playback.zoom(by: 2) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(!window.canZoomIn).help("Zoom in (⌘+)").accessibilityLabel("Zoom in")
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .buttonStyle(.borderless).frame(height: 20)
    }

    private func overview(_ visible: TimelineWindow) -> some View {
        let full = TimelineWindow(duration: window.duration)
        return GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let scale = width / max(0.001, full.duration)
            let span = min(width, max(10, window.length * scale))
            let center = (visible.range.lowerBound + visible.length / 2) * scale
            let left = min(width - span, max(0, center - span / 2))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12)).frame(height: 6)
                Capsule().fill(Color.studio.opacity(0.55)).frame(
                    width: (playback.selection.upperBound - playback.selection.lowerBound) * scale, height: 6
                ).offset(x: playback.selection.lowerBound * scale)
                RoundedRectangle(cornerRadius: 4).fill(Color.studio.opacity(0.15))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studio, lineWidth: 1.5) }
                    .frame(width: span, height: 16).offset(x: left)
                Rectangle().fill(.primary).frame(width: 2, height: 12).offset(x: playback.position * scale - 1)
            }
            .frame(width: width, height: 20)
            .overlay {
                DragSurface(cursor: draft == nil ? .openHand : .closedHand, changed: { drag in
                    if draft == nil { playback.pause() }
                    let start = full.time(at: drag.startLocation.x, width: width)
                    let time = full.time(at: drag.location.x, width: width)
                    let current = window.range.lowerBound + window.length / 2
                    let inside = abs(start - current) * scale <= span / 2
                    draft = window.centered(at: inside ? current + time - start : time)
                }, ended: { _ in
                    if let draft { playback.show(draft) }
                    draft = nil
                })
            }
        }
        .help("Drag to move along the timeline. The selection stays in place.")
        .accessibilityElement()
        .accessibilityLabel("Visible timeline")
        .accessibilityValue("\(timecode(visible.range.lowerBound)) to \(timecode(visible.range.upperBound))")
        .accessibilityAdjustableAction { direction in
            let center = window.range.lowerBound + window.length / 2
            let step = direction == .increment ? window.length / 2 : -window.length / 2
            playback.show(window.centered(at: center + step))
        }
    }
}
