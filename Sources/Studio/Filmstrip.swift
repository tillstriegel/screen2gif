import SwiftUI
import Media

struct Filmstrip: View {
    @ObservedObject var playback: Playback
    let timeline: Timeline
    let sourceSize: CGSize
    private enum DragMode { case start, end, range }
    @State private var mode: DragMode?
    private var window: TimelineWindow { playback.timelineWindow }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let left = window.x(playback.selection.lowerBound, width: width)
            let right = window.x(playback.selection.upperBound, width: width)
            let start = min(width, max(0, left))
            let end = min(width, max(0, right))
            ZStack(alignment: .leading) {
                thumbnails(width: width)
                Color.black.opacity(0.65).frame(width: start)
                Color.black.opacity(0.65).frame(width: width - end).offset(x: end)
                cuts
                if end > start {
                    VStack(spacing: 0) {
                        Rectangle().frame(height: 3)
                        Spacer()
                        Rectangle().frame(height: 3)
                    }.foregroundStyle(Color.selectionMint).frame(width: end - start).offset(x: start)
                }
                if window.shows(playback.position) {
                    Rectangle().fill(.white).frame(width: 2, height: 68)
                        .overlay(alignment: .top) { Circle().fill(.white).frame(width: 9).offset(y: -2) }
                        .shadow(radius: 2).offset(x: window.x(playback.position, width: width) - 1)
                }
                if window.shows(playback.selection.lowerBound) { handle.offset(x: left - 7) }
                if window.shows(playback.selection.upperBound) { handle.offset(x: right - 7) }
            }.frame(width: width, height: 60)
                .overlay {
                    DragSurface(cursor: .pointingHand, changed: { drag in
                        let x = drag.startLocation.x
                        if mode == nil {
                            let a = window.shows(playback.selection.lowerBound) ? abs(x - left) : .infinity
                            let b = window.shows(playback.selection.upperBound) ? abs(x - right) : .infinity
                            mode = min(a, b) <= 10 ? (a < b ? .start : .end) : .range
                        }
                        let time = window.time(at: drag.location.x, width: width)
                        if mode == .range {
                            playback.pause()
                            playback.seek(time)
                            let anchor = window.time(at: x, width: width)
                            if abs(drag.translation.width) > 3, abs(time - anchor) > 0.00001 {
                                playback.selection = min(time, anchor)..<max(time, anchor)
                            }
                        } else {
                            playback.mark(time, start: mode == .start)
                        }
                    }, ended: { _ in mode = nil })
                }
        }.frame(height: 60).padding(.horizontal, 6)
            .help("Click to seek. Drag across frames or move the green handles to select a range.")
    }

    private var cuts: some View {
        let ranges = timeline.clipRanges
        let window = window
        return Canvas { context, size in
            var previous = -CGFloat.infinity
            for i in ranges.indices.dropFirst() where window.shows(ranges[i].lowerBound) {
                let x = window.x(ranges[i].lowerBound, width: size.width)
                guard x - previous >= 4 else { continue }
                // When cuts are close together a full-height line at each
                // boundary can hide every thumbnail. Use short ticks instead.
                let left = window.x(ranges[i - 1].lowerBound, width: size.width)
                let right = window.x(ranges[i].upperBound, width: size.width)
                let packed = min(x - left, right - x) < 24
                let line = CGRect(x: x, y: 0, width: packed ? 1 : 2, height: packed ? 6 : size.height)
                context.fill(Path(line), with: .color(.orange))
                previous = x
            }
        }.allowsHitTesting(false)
    }

    private func thumbnails(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<Playback.thumbnailCount, id: \.self) { i in
                ZStack {
                    Color.stage
                    if let frame = playback.frames[i] {
                        EditedThumbnail(image: frame.image, time: frame.time, timeline: timeline,
                                        sourceSize: sourceSize, mode: .fill)
                    }
                }.frame(width: width / CGFloat(Playback.thumbnailCount), height: 60).clipped()
            }
        }.clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 5).fill(Color.selectionMint).frame(width: 14, height: 60)
            .overlay { Capsule().fill(Color.stage).frame(width: 2, height: 18) }
    }
}
