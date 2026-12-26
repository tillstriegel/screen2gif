import SwiftUI

struct TimelineRuler: View {
    @ObservedObject var playback: Playback
    let duration: Double

    // Space labels by at least 60 points and keep the interval easy to read.
    static func interval(duration: Double, width: CGFloat) -> Double {
        let minimum = duration * 60 / max(width, 1)
        let ticks = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30,
                     60, 120, 300, 600, 900, 1800, 3600]
        return ticks.first { $0 >= minimum } ?? (minimum / 3600).rounded(.up) * 3600
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { graphics, size in
                guard duration.isFinite, duration > 0 else { return }
                let interval = Self.interval(duration: duration, width: size.width)
                let step = interval / 5
                let scale = size.width / duration
                for index in 0...Int(duration / step) {
                    let seconds = Double(index) * step
                    let x = seconds * scale
                    let major = index.isMultiple(of: 5)
                    let tick = CGRect(x: x, y: major ? 14 : 18, width: 1, height: major ? 8 : 4)
                    graphics.fill(Path(tick), with: .color(.secondary.opacity(major ? 0.8 : 0.35)))
                    if major && x + 53 < size.width {
                        let label = Text(timecode(seconds)).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                        graphics.draw(label, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                    }
                }
            }
            DragSurface(cursor: .pointingHand, changed: { drag in
                playback.pause()
                playback.seek(duration * drag.location.x / max(1, proxy.size.width))
            })
        }.frame(height: 22).help("Drag along the ruler to scrub without changing the selection.")
    }
}
