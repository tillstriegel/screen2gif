import SwiftUI
import Media

extension Clip {
    static let speedOptions = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16]
}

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
                Canvas { context, size in
                    for index in visible {
                        let range = ranges[index].clamped(to: window.range)
                        let x = window.x(range.lowerBound, width: size.width)
                        let width = (range.upperBound - range.lowerBound) * scale
                        let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                        drawClip(index, selected: selection == ranges[index], rect: rect, in: &context)
                    }
                }
                .accessibilityChildren {
                    HStack(spacing: 0) {
                        ForEach(visible, id: \.self) { index in
                            let range = ranges[index]
                            let part = range.clamped(to: window.range)
                            let duration = timecode(range.upperBound - range.lowerBound)
                            let rate = timeline.clips[index].rate.formatted(.number.precision(.significantDigits(1...3)))
                            Button { select(range) } label: {
                                Color.clear.frame(width: (part.upperBound - part.lowerBound) * scale, height: 22)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clip \(index + 1), \(duration), \(rate)×")
                            .accessibilityAddTraits(range == selection ? .isSelected : [])
                            .accessibilityAction(named: "Move earlier") { studio.moveClip(index, before: index - 1) }
                            .accessibilityAction(named: "Move later") { studio.moveClip(index, before: index + 2) }
                        }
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
            .help("Click a clip to select it. Press Z to zoom in or drag to move it.")
    }

    private func drawClip(_ index: Int, selected: Bool, rect: CGRect, in context: inout GraphicsContext) {
        // A project can contain thousands of cuts. Keep the row a single
        // drawing surface and only lay out labels that have room to appear.
        context.opacity = dragged == index ? 0.55 : 1
        if rect.width < 5 {
            let color = index.isMultiple(of: 2) ? Color.primary.opacity(0.12) : .primary.opacity(0.22)
            context.fill(Path(rect), with: .color(selected ? .studio : color))
            return
        }
        let box = rect.insetBy(dx: 1, dy: 0.5)
        let path = Path(roundedRect: box, cornerRadius: min(5, box.width / 3))
        context.fill(path, with: .color(selected ? .studio.opacity(0.24) : .primary.opacity(0.08)))
        if selected { context.stroke(path, with: .color(.studio)) }
        guard rect.width > 24 else { return }
        let grip = Image(systemName: "line.3.horizontal")
        let clip = timeline.clips[index]
        let label: Text
        if rect.width > 136 && clip.rate != 1 {
            let detail = Clip.speedOptions.contains(clip.rate) ? "\(clip.rate.formatted())×" :
                timecode(clip.duration, milliseconds: true)
            label = Text("\(grip)  Clip \(index + 1)  \(detail)")
        } else if rect.width > 74 {
            label = Text("\(grip)  Clip \(index + 1)")
        } else {
            label = Text(grip).foregroundColor(.secondary)
        }
        context.draw(label.font(.caption.weight(.medium)), at: CGPoint(x: rect.midX, y: rect.midY))
    }

    private func select(_ range: Range<Double>) {
        studio.playback.pause()
        studio.playback.selection = range
        studio.playback.seek(range.lowerBound)
    }
}
