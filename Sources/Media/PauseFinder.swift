import Foundation

/// Suggest quiet sections of the edited movie. Never change the timeline here.
public enum PauseFinder {
    public static let minimum = 2.0

    public static func find(in source: URL, timeline: Timeline,
                            progress: (MediaProgress) -> Void = { _ in }) async throws -> [Range<Double>] {
        let duration = timeline.duration
        guard duration >= minimum else { return [] }
        let scan = try await ScreenScan(source: source, timeline: timeline, purpose: .pauses)
        let marks = timeline.annotations.flatMap(\.ranges).flatMap { [$0.lowerBound, $0.upperBound] }
        let boundaries = Set(timeline.clipRanges.map(\.upperBound) + marks).sorted()
        var boundary = 0
        var start: Double?
        var pauses: [Range<Double>] = []
        func split(at time: Double) {
            if let start, time - start >= minimum - 0.000001 { pauses.append(start..<time) }
            start = time
        }
        func splitAtEdits(through time: Double) {
            while boundary < boundaries.count && boundaries[boundary] <= time {
                if start != nil { split(at: boundaries[boundary]) }
                boundary += 1
            }
        }

        var reference: [UInt8] = []
        try await scan.read("Finding pauses", progress: progress) { time, pixels in
            splitAtEdits(through: time)
            if reference.isEmpty || differs(pixels, from: reference) {
                swap(&reference, &pixels)
                split(at: time)
            }
            return true
        }
        splitAtEdits(through: duration)
        return pauses
    }

    /// Compare to the start of the hold so gradual changes accumulate.
    private static func differs(_ current: [UInt8], from reference: [UInt8]) -> Bool {
        if current == reference { return false }
        // A keyframe can shift many colors slightly around text. Look for
        // one sharp change, a small cluster, or a wider change such as a fade.
        var cluster = 0, widespread = 0
        let threshold = max(8, current.count / 100)
        for index in current.indices {
            let difference = abs(Int(current[index]) - Int(reference[index]))
            if difference > 40 { return true }
            if difference > 20 {
                cluster += 1
                if cluster >= 12 { return true }
            }
            if difference > 8 {
                widespread += 1
                if widespread >= threshold { return true }
            }
        }
        return false
    }
}
