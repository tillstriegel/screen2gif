import AVFoundation

/// The edited composition cannot supply sample cursors. Step on the source
/// track, then map the timestamp back through the active clip's speed.
public struct FrameStepper {
    private let track: AVAssetTrack
    private let sourceStart: CMTime
    private let fallbackFPS: Double
    private let clips: [Clip]
    private let ranges: [Range<Double>]

    init(track: AVAssetTrack, start: CMTime, fps: Float, timeline: Timeline) {
        self.track = track
        sourceStart = start
        fallbackFPS = fps.isFinite && fps > 0 ? Double(fps) : 30
        clips = timeline.clips
        ranges = timeline.clipRanges
    }

    // A time typed into the editor and an accumulated clip boundary can
    // represent the same movie tick with slightly different doubles.
    private func clipIndex(at position: Double, forward: Bool) -> Int? {
        let scale = Double(MovieComposition.editTimeScale)
        let tick = (position * scale).rounded()
        if forward { return ranges.firstIndex { ($0.upperBound * scale).rounded() > tick } }
        return ranges.lastIndex { ($0.lowerBound * scale).rounded() < tick }
    }

    public func boundary(from position: Double, forward: Bool) -> Double {
        guard let index = clipIndex(at: position, forward: forward) else { return position }
        return forward ? ranges[index].upperBound : ranges[index].lowerBound
    }

    /// Include the entire displayed sample, bounded by the current edit.
    /// At the end of playback, select the last visible frame.
    public func frameRange(at position: Double) -> Range<Double>? {
        guard let duration = ranges.last?.upperBound, (0...duration).contains(position) else { return nil }
        let end = step(from: position, forward: true)
        let start = step(from: end, forward: false)
        return end - start > 0.00001 ? start..<end : nil
    }

    public func step(from position: Double, forward: Bool) -> Double {
        guard let index = clipIndex(at: position, forward: forward) else { return position }
        let range = ranges[index]
        let clip = clips[index]
        let source = clip.start + (position - range.lowerBound) * clip.rate
        let end = abs(position - range.upperBound) < 1 / Double(MovieComposition.editTimeScale)
        let edge = forward ? range.upperBound : range.lowerBound
        // A rounded timestamp such as 0.033333333 can fall just before
        // the intended 1/30 s sample. Look slightly inside its interval.
        let tolerance = 0.0000001
        let time = sourceStart + CMTime(seconds: source + tolerance, preferredTimescale: 1_000_000_000)
        let sample: Double
        if let cursor = track.makeSampleCursor(presentationTimeStamp: time) {
            // At a cut, the previous clip can end in the middle of a frame.
            let inside = (cursor.presentationTimeStamp - sourceStart).seconds < source - tolerance
            if !end || !inside {
                let step: Int64 = forward ? 1 : -1
                guard cursor.stepInPresentationOrder(byCount: step) == step else { return edge }
            }
            sample = (cursor.presentationTimeStamp - sourceStart).seconds
        } else {
            let frame = source * fallbackFPS
            sample = (forward ? floor(frame + 0.000001) + 1 : ceil(frame - 0.000001) - 1) / fallbackFPS
        }
        let result = range.lowerBound + (sample - clip.start) / clip.rate
        guard result.isFinite else { return edge }
        if result >= range.upperBound - tolerance { return range.upperBound }
        if result <= range.lowerBound + tolerance { return range.lowerBound }
        return result
    }
}
