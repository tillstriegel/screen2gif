import CoreGraphics
import Foundation

public struct Clip: Codable, Equatable, Sendable {
    // Holding a single 120 fps picture for a minute takes a very low rate.
    public static let supportedRates = 0.000001...16.0

    public var start: Double
    public var length: Double
    public var rate: Double = 1
    public var duration: Double { length / rate }

    fileprivate func continues(_ previous: Clip) -> Bool {
        rate == previous.rate && abs(previous.start + previous.length - start) < 0.00001 * min(1, rate)
    }

    /// Repeated speed changes can amplify a rounding error at a cut. Restore
    /// an exact movie tick when the difference is less than a nanosecond.
    fileprivate func sourceTime(at offset: Double) -> Double {
        let time = start + offset * rate
        let scale = Double(MovieComposition.editTimeScale)
        let tick = (time * scale).rounded() / scale
        return abs(time - tick) < 1e-9 ? tick : time
    }

    public init(start: Double, length: Double, rate: Double = 1) {
        self.start = start
        self.length = length
        self.rate = rate
    }
}

/// The original timeline range travels with each cut until the edit is applied.
struct ClipSlice {
    let range: Range<Double>
    var clip: Clip
}

/// Locate an edited frame without walking every previous clip on each seek.
struct ClipIndex {
    let clips: [Clip]
    let ranges: [Range<Double>]
    var duration: Double { ranges.last?.upperBound ?? 0 }

    init(_ timeline: Timeline) {
        clips = timeline.clips
        ranges = timeline.clipRanges
    }

    // At a cut, stepping back starts in the preceding clip. Compare on the
    // movie clock so a typed time and an accumulated boundary agree.
    func index(at position: Double, forward: Bool = true) -> Int? {
        let scale = Double(MovieComposition.editTimeScale)
        let tick = (position * scale).rounded()
        guard tick.isFinite, forward ? tick >= 0 : tick > 0 else { return nil }
        var low = 0
        var high = ranges.count
        while low < high {
            let mid = low + (high - low) / 2
            let end = (ranges[mid].upperBound * scale).rounded()
            if end < tick || (forward && end == tick) { low = mid + 1 }
            else { high = mid }
        }
        return ranges.indices.contains(low) ? low : nil
    }

    /// Seek just inside the source sample without passing the end of the clip.
    func sourceFrame(at position: Double) -> Double? {
        let scale = Double(MovieComposition.editTimeScale)
        let tick = 1 / scale
        let time = min((position * scale).rounded() / scale, duration - tick)
        guard let i = index(at: time) else { return nil }
        let clip = clips[i]
        let source = clip.sourceTime(at: max(0, time - ranges[i].lowerBound))
        return max(clip.start, min(source + tick, clip.start + clip.length - tick))
    }
}

public struct Timeline: Codable, Equatable, Sendable {
    public private(set) var clips: [Clip]
    public var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    /// Pixel coordinates in the oriented source, measured from the top left.
    public var crop: CGRect?
    public private(set) var annotations: [Annotation] = []

    /// Build the initial clips in one pass. An interrupted recording can
    /// end before the last split saved by the recorder.
    public init(duration: Double, clipStarts: [Double] = []) {
        var start = 0.0
        clips = []
        for end in clipStarts where end > start + 0.00001 && end < duration - 0.00001 {
            clips.append(Clip(start: start, length: end - start))
            start = end
        }
        clips.append(Clip(start: start, length: duration - start))
    }

    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        clips = try data.decode([Clip].self, forKey: .clips)
        crop = try data.decodeIfPresent(CGRect.self, forKey: .crop)
        annotations = try data.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
    }

    /// New marks default to the whole timeline. Editing a mark keeps its timing
    /// unless the user explicitly assigns a new range.
    public mutating func setAnnotation(_ mark: Annotation, during range: Range<Double>? = nil) {
        guard mark.isValid else { return }
        var result = mark
        let index = annotations.firstIndex { $0.id == mark.id }
        if let range {
            guard range.lowerBound >= 0, range.lowerBound < duration, !range.isEmpty,
                  range.upperBound <= duration + 0.00001 else { return }
            result.ranges = [range.lowerBound..<min(range.upperBound, duration)]
        } else {
            result.ranges = index.map { annotations[$0].ranges } ?? [0..<duration]
        }
        if let index { annotations[index] = result }
        else { annotations.append(result) }
    }

    public mutating func removeAnnotation(_ id: UUID) {
        annotations.removeAll { $0.id == id }
    }

    /// Marks are drawn back to front. Reordering a mark keeps its timing.
    public mutating func moveAnnotation(_ id: UUID, to index: Int) {
        guard annotations.indices.contains(index), let old = annotations.firstIndex(where: { $0.id == id }),
              old != index else { return }
        let mark = annotations.remove(at: old)
        annotations.insert(mark, at: index)
    }

    /// At the end of playback the last frame remains on screen.
    public func visibleAnnotations(at position: Double) -> [Annotation] {
        guard !annotations.isEmpty else { return [] }
        let last = max(0, duration - 1 / Double(MovieComposition.editTimeScale))
        return annotations.filter { $0.isVisible(at: min(position, last)) }
    }

    public mutating func duplicateAnnotation(_ id: UUID, as copy: Annotation) {
        guard copy.isValid, !annotations.contains(where: { $0.id == copy.id }),
              let original = annotations.first(where: { $0.id == id }) else { return }
        var result = copy
        result.ranges = original.ranges
        annotations.append(result)
    }

    public mutating func setTiming(_ range: Range<Double>, for id: UUID, at index: Int) {
        guard let mark = annotations.firstIndex(where: { $0.id == id }) else { return }
        let ranges = annotations[mark].ranges
        guard ranges.indices.contains(index), !range.isEmpty else { return }
        let lower = index == 0 ? 0 : ranges[index - 1].upperBound
        let upper = index == ranges.count - 1 ? duration : ranges[index + 1].lowerBound
        guard range.lowerBound >= lower, range.upperBound <= upper else { return }
        annotations[mark].ranges[index] = range
    }

    public func slice(_ range: Range<Double>) -> [Clip] {
        pieces(in: range).map(\.clip)
    }

    private func pieces(in range: Range<Double>) -> [ClipSlice] {
        pieces(in: [range])
    }

    /// Walk the clips once for a sorted list of nonoverlapping ranges.
    private func pieces(in ranges: [Range<Double>]) -> [ClipSlice] {
        var index = 0
        var offset = 0.0
        var result: [ClipSlice] = []
        for range in ranges where !range.isEmpty {
            while index < clips.count && offset < range.upperBound {
                let clip = clips[index]
                let lower = max(offset, range.lowerBound)
                let end = offset + clip.duration
                let upper = min(end, range.upperBound)
                if upper - lower > 0.00001 {
                    var part = clip
                    if lower > offset || upper < end {
                        part.start = clip.sourceTime(at: lower - offset)
                        part.length = clip.sourceTime(at: upper - offset) - part.start
                    }
                    result.append(ClipSlice(range: lower..<upper, clip: part))
                }
                if end > range.upperBound { break }
                offset = end
                index += 1
            }
        }
        return result
    }

    /// Exporting an empty range must never fall back to the full movie.
    public func excerpt(_ range: Range<Double>) -> Timeline? {
        guard range.lowerBound >= 0, range.upperBound <= duration + 0.00001 else { return nil }
        var result = self
        let selected = pieces(in: range)
        result.clips = selected.map(\.clip)
        result.annotations = annotations.compactMap { $0.retimed(along: selected) }
        return result.clips.isEmpty ? nil : result
    }

    /// Remove several ranges in the original time coordinates. Applying one
    /// cut at a time would repeatedly retime the same clips and annotations.
    public func removing(_ cuts: [Range<Double>]) -> Timeline? {
        guard !cuts.isEmpty else { return nil }
        let length = duration
        var intervals: [Range<Double>] = []
        var cursor = 0.0
        for cut in cuts {
            guard !cut.isEmpty, cut.lowerBound >= cursor, cut.upperBound <= length else { return nil }
            if cursor < cut.lowerBound { intervals.append(cursor..<cut.lowerBound) }
            cursor = cut.upperBound
        }
        if cursor < length { intervals.append(cursor..<length) }
        let kept = pieces(in: intervals)
        guard !kept.isEmpty else { return nil }
        var result = self
        result.clips = kept.map(\.clip)
        result.annotations = annotations.compactMap { $0.retimed(along: kept) }
        return result
    }

    public mutating func split(at time: Double) {
        guard time > 0.00001, time < duration - 0.00001 else { return }
        clips = slice(0..<time) + slice(time..<duration)
    }

    public var clipRanges: [Range<Double>] {
        var cursor = 0.0
        return clips.map { clip in
            let start = cursor
            cursor += clip.duration
            return start..<cursor
        }
    }

    public func clipRange(at time: Double) -> Range<Double> {
        let index = ClipIndex(self)
        if let clip = index.index(at: max(0, time)) { return index.ranges[clip] }
        return index.ranges.last ?? 0..<duration
    }

    /// The insertion boundary refers to the order before the drag. Moving a
    /// whole clip keeps every explicit split, even between adjacent source times.
    public mutating func moveClip(at index: Int, before boundary: Int) -> Range<Double>? {
        guard clips.indices.contains(index), (0...clips.count).contains(boundary),
              boundary != index, boundary != index + 1 else { return nil }
        let destination = boundary > index ? boundary - 1 : boundary
        var pieces = zip(clipRanges, clips).map(ClipSlice.init)
        let piece = pieces.remove(at: index)
        pieces.insert(piece, at: destination)
        annotations = annotations.compactMap { $0.retimed(along: pieces) }
        clips = pieces.map(\.clip)
        return clipRanges[destination]
    }

    public enum Edit {
        case trim, cut, duplicate, moveToStart, moveToEnd, move(to: Double), speed(Double)
    }

    /// Stretch only the part of this source picture that has the same marks
    /// as the playhead. A cover may begin or end inside a long, still frame.
    public mutating func holdFrame(_ frame: Range<Double>, at position: Double, adding seconds: Double) -> Range<Double>? {
        guard (0.01...60).contains(seconds), (0...duration).contains(position) else { return nil }
        let scale = Double(MovieComposition.editTimeScale)
        let tick = min((position * scale).rounded(), (duration * scale).rounded() - 1)
        var start = frame.lowerBound
        var end = frame.upperBound
        guard (start * scale).rounded() <= tick, tick < (end * scale).rounded() else { return nil }
        for mark in annotations {
            for range in mark.ranges {
                for boundary in [range.lowerBound, range.upperBound] {
                    if (boundary * scale).rounded() <= tick { start = max(start, boundary) }
                    else { end = min(end, boundary) }
                }
            }
        }
        let part = slice(start..<end)
        guard part.count == 1, let clip = part.first else { return nil }
        return apply(.speed(clip.length / (clip.duration + seconds)), to: start..<end)
    }

    /// Return the new location of the edited material, or nil if it was cut.
    @discardableResult
    public mutating func apply(_ edit: Edit, to selection: Range<Double>) -> Range<Double>? {
        guard selection.lowerBound >= 0, selection.upperBound <= duration + 0.00001 else { return nil }
        var before = pieces(in: 0..<selection.lowerBound)
        var part = pieces(in: selection)
        guard !part.isEmpty else { return nil }
        var after = pieces(in: min(duration, selection.upperBound)..<duration)
        switch edit {
        case .trim:
            before = []
            after = []
        case .cut:
            part = []
        case .duplicate:
            before += part
        case .moveToStart:
            after = before + after
            before = []
        case .moveToEnd:
            before += after
            after = []
        case .move(let destination):
            guard destination >= 0, destination <= duration else { return nil }
            if destination < selection.lowerBound {
                before = pieces(in: 0..<destination)
                after = pieces(in: destination..<selection.lowerBound) + after
            } else if destination > selection.upperBound {
                before += pieces(in: selection.upperBound..<destination)
                after = pieces(in: destination..<duration)
            } else { return nil }
        case .speed(let rate):
            guard Clip.supportedRates.contains(rate) else { return nil }
            if part.allSatisfy({ $0.clip.rate == rate }) { return selection.clamped(to: 0..<duration) }
            for index in part.indices { part[index].clip.rate = rate }
        }
        let updated = before + part + after
        guard !updated.isEmpty else { return nil }
        // Merge newly joined fragments, but leave existing splits available for dragging.
        let splits = Set(zip(clips, clips.dropFirst()).compactMap { previous, next in
            next.continues(previous) ? next.start : nil
        })
        annotations = annotations.compactMap { $0.retimed(along: updated) }
        clips = []
        for piece in updated {
            let clip = piece.clip
            if let last = clips.last, clip.continues(last), !splits.contains(clip.start) {
                clips[clips.count - 1].length += clip.length
            } else {
                clips.append(clip)
            }
        }
        guard !part.isEmpty else { return nil }
        let start = before.reduce(0) { $0 + $1.clip.duration }
        let end = after.isEmpty ? duration : part.reduce(start) { $0 + $1.clip.duration }
        return start..<min(end, duration)
    }
}
