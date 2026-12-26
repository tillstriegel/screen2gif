import SwiftUI

struct TimelineRuler: View {
    @ObservedObject var playback: Playback

    // Space labels by at least 60 points and keep the interval easy to read.
    static func interval(duration: Double, width: CGFloat, spacing: CGFloat = 60) -> Double {
        let minimum = duration * spacing / max(width, 1)
        let ticks = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30,
                     60, 120, 300, 600, 900, 1800, 3600]
        return ticks.first { $0 >= minimum } ?? (minimum / 3600).rounded(.up) * 3600
    }

    var body: some View {
        let window = playback.timelineWindow
        GeometryReader { proxy in
            Canvas { graphics, size in
                guard window.length > 0 else { return }
                let spacing: CGFloat = window.range.upperBound >= 3600 ? 80 : 60
                let interval = Self.interval(duration: window.length, width: size.width, spacing: spacing)
                let step = interval / 5
                let start = Int(window.range.lowerBound / step)
                let end = Int(window.range.upperBound / step)
                for index in start...end {
                    let seconds = Double(index) * step
                    let x = window.x(seconds, width: size.width)
                    guard x >= 0 else { continue }
                    let major = index.isMultiple(of: 5)
                    let tick = CGRect(x: x, y: major ? 14 : 18, width: 1, height: major ? 8 : 4)
                    graphics.fill(Path(tick), with: .color(.secondary.opacity(major ? 0.8 : 0.35)))
                    if major && x + spacing - 7 < size.width {
                        let label = Text(timecode(seconds)).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                        graphics.draw(label, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                    }
                }
            }
            DragSurface(cursor: .pointingHand, changed: { drag in
                playback.pause()
                playback.seek(window.time(at: drag.location.x, width: proxy.size.width))
            })
        }.frame(height: 22).help("Drag along the ruler to scrub without changing the selection.")
    }
}
