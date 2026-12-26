import SwiftUI
import Media

/// A mark may appear several times after a duplicate or a move. Drag just
/// the chosen interval, without moving a neighboring interval or the footage.
struct MarkTimingDrag {
    enum Edge { case start, end, both }

    let index: Int
    let edge: Edge
    let original: Range<Double>
    let limits: Range<Double>

    init?(ranges: [Range<Double>], time: Double, duration: Double, margin: Double) {
        guard let i = ranges.firstIndex(where: { $0.contains(time) }) ??
                ranges.firstIndex(where: { $0.lowerBound - margin <= time && time <= $0.upperBound + margin })
        else { return nil }
        index = i
        original = ranges[i]
        let radius = min(margin, (original.upperBound - original.lowerBound) / 3)
        if time <= original.lowerBound + radius { edge = .start }
        else if time >= original.upperBound - radius { edge = .end }
        else { edge = .both }
        let lower = i == 0 ? 0 : ranges[i - 1].upperBound
        let upper = i == ranges.count - 1 ? duration : ranges[i + 1].lowerBound
        limits = lower..<upper
    }

    func range(after offset: Double) -> Range<Double> {
        let start = original.lowerBound, end = original.upperBound
        let gap = min(0.01, end - start)
        let delta = (offset * 100).rounded() / 100
        switch edge {
        case .start:
            return min(end - gap, max(limits.lowerBound, start + delta))..<end
        case .end:
            return start..<max(start + gap, min(limits.upperBound, end + delta))
        case .both:
            let shift = min(limits.upperBound - end, max(limits.lowerBound - start, delta))
            return max(limits.lowerBound, start + shift)..<min(limits.upperBound, end + shift)
        }
    }
}

struct MarkupTrack: View {
    @ObservedObject var studio: Studio
    let mark: Annotation
    let window: TimelineWindow
    @State private var gesture: MarkTimingDrag?
    @State private var draft: Range<Double>?

    var body: some View {
        GeometryReader { proxy in
            let scale = max(proxy.size.width, 1) / window.length
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5).fill(.secondary.opacity(0.1))
                ForEach(mark.ranges.indices, id: \.self) { i in
                    let range = gesture?.index == i ? (draft ?? mark.ranges[i]) : mark.ranges[i]
                    let visible = range.clamped(to: window.range)
                    if !visible.isEmpty {
                        let width = max(2, (visible.upperBound - visible.lowerBound) * scale)
                        segment(range, width: width).offset(x: window.x(visible.lowerBound, width: proxy.size.width))
                    }
                }
                DragSurface(cursor: .openHand, changed: { drag in
                    if gesture == nil {
                        let time = window.time(at: drag.startLocation.x, width: proxy.size.width)
                        gesture = MarkTimingDrag(ranges: mark.ranges, time: time, duration: window.duration, margin: 8 / scale)
                        guard gesture != nil else { return }
                        studio.playback.pause()
                        studio.markup?.drawing = true
                    }
                    draft = gesture?.range(after: drag.translation.width / scale)
                }, ended: { drag in
                    defer {
                        gesture = nil
                        draft = nil
                        studio.markup?.drawing = false
                    }
                    guard let gesture, let draft, draft != gesture.original, abs(drag.translation.width) > 1,
                          var timeline = studio.current?.timeline else { return }
                    timeline.setTiming(draft, for: mark.id, at: gesture.index)
                    let time = gesture.edge == .end ? max(draft.lowerBound, draft.upperBound - 0.01) : draft.lowerBound
                    studio.replace(timeline, at: time, selection: studio.playback.selection)
                })
            }
        }.frame(height: 22)
            .help("Drag to move the mark in time. Drag either end to change when it appears.")
    }

    private func segment(_ range: Range<Double>, width: CGFloat) -> some View {
        let tint = mark.color == .white || mark.color == .black ? Color.studio : Color(cgColor: mark.color.cgColor)
        return RoundedRectangle(cornerRadius: 5).fill(tint.opacity(0.17))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(tint, lineWidth: 1) }
            .overlay {
                HStack(spacing: 3) {
                    if width > 16 && window.shows(range.lowerBound) { grip }
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        Label(mark.kind.title + "  " + timecode(range.lowerBound) + " – " + timecode(range.upperBound),
                              systemImage: mark.kind.symbol).fixedSize()
                        Label(mark.kind.title, systemImage: mark.kind.symbol).fixedSize()
                        Image(systemName: mark.kind.symbol)
                        Color.clear
                    }.font(.caption.weight(.medium).monospacedDigit())
                    Spacer(minLength: 0)
                    if width > 16 && window.shows(range.upperBound) { grip }
                }.padding(.horizontal, 4)
            }.frame(width: width).clipped()
    }

    private var grip: some View {
        Capsule().fill(.primary.opacity(0.65)).frame(width: 2, height: 10)
    }
}
