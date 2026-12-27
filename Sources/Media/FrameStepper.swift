import AVFoundation

/// The edited composition cannot supply sample cursors. Step on the source
/// track, then map the timestamp back through the active clip's speed.
public struct FrameStepper {
    private let track: AVAssetTrack
    private let sourceStart: CMTime
    private let fallbackFPS: Double
    private let edits: ClipIndex

    init(track: AVAssetTrack, start: CMTime, fps: Float, index: ClipIndex) {
        self.track = track
        sourceStart = start
        fallbackFPS = fps.isFinite && fps > 0 ? Double(fps) : 30
        edits = index
    }

    public func boundary(from position: Double, forward: Bool) -> Double {
        guard let index = edits.index(at: position, forward: forward) else { return position }
        return forward ? edits.ranges[index].upperBound : edits.ranges[index].lowerBound
    }

    /// Step one tick into the selected picture, but keep a full source tick
    /// before the next cut. A long hold can stretch that tick by thousands.
    public func playbackTime(at position: Double) -> CMTime {
        let scale = Double(MovieComposition.editTimeScale)
        let tick = min((position * scale).rounded(), (edits.duration * scale).rounded() - 1)
        guard tick > 0, let index = edits.index(at: tick / scale) else { return .zero }
        let range = edits.ranges[index]
        let margin = ceil(1 / edits.clips[index].rate)
        let last = max((range.lowerBound * scale).rounded(), (range.upperBound * scale).rounded() - margin)
        return CMTime(value: Int64(min(tick + 1, last)), timescale: MovieComposition.editTimeScale)
    }

    /// Include the entire displayed sample, bounded by the current edit.
    /// At the end of playback, select the last visible frame.
    public func frameRange(at position: Double) -> Range<Double>? {
        guard (0...edits.duration).contains(position) else { return nil }
        let end = step(from: position, forward: true)
        let start = step(from: end, forward: false)
        return end - start > 0.00001 ? start..<end : nil
    }

    public func step(from position: Double, forward: Bool) -> Double {
        guard let index = edits.index(at: position, forward: forward) else { return position }
        let range = edits.ranges[index]
        let clip = edits.clips[index]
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
