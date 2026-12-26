import Foundation

/// The part of the timeline shown on screen. Changing it never changes the
/// selected material or the export range.
struct TimelineWindow: Codable, Equatable {
    static let minimumSpan = 0.25
    let duration: Double
    let range: Range<Double>
    var length: Double { range.upperBound - range.lowerBound }
    var zoomed: Bool { length < duration }
    var canZoomIn: Bool { length > Self.minimumSpan }

    init(duration: Double) {
        self.duration = duration
        range = 0..<duration
    }

    private init(duration: Double, length: Double, center: Double) {
        self.duration = duration
        let span = min(duration, max(Self.minimumSpan, length))
        let start = min(duration - span, max(0, center - span / 2))
        range = start..<(start == duration - span ? duration : start + span)
    }

    func zoom(by factor: Double, around time: Double) -> Self {
        let center = shows(time) ? time : (range.lowerBound + range.upperBound) / 2
        return Self(duration: duration, length: length / factor, center: center)
    }

    func focus(on selection: Range<Double>) -> Self {
        let span = selection.upperBound - selection.lowerBound
        let padding = min(span * 0.2, (duration - span) / 2)
        return Self(duration: duration, length: span + padding, center: selection.lowerBound + span / 2)
    }

    func centered(at time: Double) -> Self {
        Self(duration: duration, length: length, center: time)
    }

    func afterEdit(duration: Double, playhead: Double) -> Self {
        if self.duration == duration && shows(playhead) { return self }
        if !zoomed { return Self(duration: duration) }
        return Self(duration: duration, length: length, center: playhead)
    }

    func shows(_ time: Double) -> Bool {
        range.lowerBound <= time && time <= range.upperBound
    }

    /// Keep offscreen handle positions outside the view for hit testing.
    func x(_ time: Double, width: CGFloat) -> CGFloat {
        guard length > 0 else { return 0 }
        return (time - range.lowerBound) / length * width
    }

    func time(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, x > 0 else { return range.lowerBound }
        guard x < width else { return range.upperBound }
        return range.lowerBound + length * x / width
    }
}
