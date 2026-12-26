import SwiftUI
import Media

/// A separate row lets the filmstrip keep its ordinary drag-to-select behavior.
struct ClipStrip: View {
    let studio: Studio
    let timeline: Timeline
    let selection: Range<Double>
    let window: TimelineWindow
    @State private var dragged: Int?
    @State private var insertion: Int?

    var body: some View {
        let ranges = timeline.clipRanges
        let visible = ranges.indices.filter { window.range.overlaps(ranges[$0]) }
        GeometryReader { proxy in
            let scale = proxy.size.width / window.length
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(visible, id: \.self) { index in
                        let range = ranges[index].clamped(to: window.range)
                        let width = (range.upperBound - range.lowerBound) * scale
                        clip(index, range: ranges[index], width: width)
                    }
                }
                if let insertion {
                    let time = insertion < ranges.count ? ranges[insertion].lowerBound : timeline.duration
                    let x = window.x(time, width: proxy.size.width)
                    Capsule().fill(Color.studio).frame(width: 4, height: 28)
                        .offset(x: min(proxy.size.width, max(0, x)) - 2)
                }
            }.frame(width: proxy.size.width, height: 22)
                .overlay {
                    DragSurface(cursor: dragged == nil ? .openHand : .closedHand, changed: { drag in
                        guard scale > 0 else { return }
                        let start = window.time(at: drag.startLocation.x, width: proxy.size.width)
                        guard let index = visible.first(where: { ranges[$0].contains(start) }),
                              let last = visible.last else { return }
                        if dragged == nil { studio.playback.pause() }
                        dragged = index
                        let time = window.time(at: drag.location.x, width: proxy.size.width)
                        let boundary = visible.first {
                            let range = ranges[$0].clamped(to: window.range)
                            return time < (range.lowerBound + range.upperBound) / 2
                        } ?? (last + 1)
                        insertion = boundary == index || boundary == index + 1 ? nil : boundary
                    }, ended: { drag in
                        defer { dragged = nil; insertion = nil }
                        guard let dragged, ranges.indices.contains(dragged) else { return }
                        if abs(drag.translation.width) < 4 {
                            select(ranges[dragged])
                        } else if let insertion {
                            studio.moveClip(dragged, before: insertion)
                        }
                    })
                }
        }.frame(height: 22)
            .help("Click a clip to select it. Drag it to a new position.")
    }

    private func clip(_ index: Int, range: Range<Double>, width: CGFloat) -> some View {
        let selected = range == selection
        let rate = timeline.clips[index].rate
        return Button { select(range) } label: {
            HStack(spacing: 5) {
                if width > 24 { Image(systemName: "line.3.horizontal").foregroundStyle(.secondary) }
                if width > 74 { Text("Clip \(index + 1)") }
                if width > 120 && rate != 1 { Text("\(rate.formatted())×").foregroundStyle(.secondary) }
            }.font(.caption.weight(.medium)).lineLimit(1)
                .frame(width: max(0, width - 2), height: 22)
                .background(selected ? Color.studio.opacity(0.24) : Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 5))
                .overlay { if selected { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.studio) } }
                .opacity(dragged == index ? 0.55 : 1)
                .frame(width: width)
        }.buttonStyle(.plain)
            .accessibilityLabel("Clip \(index + 1), \(timecode(range.upperBound - range.lowerBound)), \(rate.formatted())×")
            .accessibilityAction(named: "Move earlier") { studio.moveClip(index, before: index - 1) }
            .accessibilityAction(named: "Move later") { studio.moveClip(index, before: index + 2) }
    }

    private func select(_ range: Range<Double>) {
        studio.playback.pause()
        studio.playback.selection = range
        studio.playback.seek(range.lowerBound)
    }
}
