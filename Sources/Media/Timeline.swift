import CoreGraphics
import Foundation

public struct Clip: Codable, Equatable, Sendable {
    public var start: Double
    public var length: Double
    public var rate: Double = 1
    public var duration: Double { length / rate }

    fileprivate func continues(_ previous: Clip) -> Bool {
        rate == previous.rate && abs(previous.start + previous.length - start) < 0.00001
    }

    public init(start: Double, length: Double, rate: Double = 1) {
        self.start = start
        self.length = length
        self.rate = rate
    }
}

public struct Timeline: Codable, Equatable, Sendable {
    public private(set) var clips: [Clip]
    public var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    /// Pixel coordinates in the oriented source, measured from the top left.
    public var crop: CGRect?

    public init(duration: Double) {
        clips = [Clip(start: 0, length: duration)]
    }

    public func slice(_ range: Range<Double>) -> [Clip] {
        var offset = 0.0
        var result: [Clip] = []
        for clip in clips {
            let lower = max(0, range.lowerBound - offset)
            let upper = min(clip.duration, range.upperBound - offset)
            if upper - lower > 0.00001 {
                result.append(Clip(start: clip.start + lower * clip.rate,
                                   length: (upper - lower) * clip.rate, rate: clip.rate))
            }
            offset += clip.duration
        }
        return result
    }

    /// Exporting an empty range must never fall back to the full movie.
    public func excerpt(_ range: Range<Double>) -> Timeline? {
        guard range.lowerBound >= 0, range.upperBound <= duration + 0.00001 else { return nil }
        var result = self
        result.clips = slice(range)
        return result.clips.isEmpty ? nil : result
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
        let ranges = clipRanges
        return ranges.first { time < $0.upperBound } ?? ranges.last ?? 0..<duration
    }

    /// The insertion boundary refers to the order before the drag. Moving a
    /// whole clip keeps every explicit split, even between adjacent source times.
    public mutating func moveClip(at index: Int, before boundary: Int) -> Range<Double>? {
        guard clips.indices.contains(index), (0...clips.count).contains(boundary),
              boundary != index, boundary != index + 1 else { return nil }
        let destination = boundary > index ? boundary - 1 : boundary
        let clip = clips.remove(at: index)
        clips.insert(clip, at: destination)
        return clipRanges[destination]
    }

    public enum Edit {
        case trim, cut, duplicate, moveToStart, moveToEnd, move(to: Double), speed(Double)
    }

    /// Return the new location of the edited material, or nil if it was cut.
    @discardableResult
    public mutating func apply(_ edit: Edit, to selection: Range<Double>) -> Range<Double>? {
        guard selection.lowerBound >= 0, selection.upperBound <= duration + 0.00001 else { return nil }
        var before = slice(0..<selection.lowerBound)
        var part = slice(selection)
        guard !part.isEmpty else { return nil }
        var after = slice(min(duration, selection.upperBound)..<duration)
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
                before = slice(0..<destination)
                after = slice(destination..<selection.lowerBound) + after
            } else if destination > selection.upperBound {
                before += slice(selection.upperBound..<destination)
                after = slice(destination..<duration)
            } else { return nil }
        case .speed(let rate):
            guard (0.1...16).contains(rate) else { return nil }
            for index in part.indices { part[index].rate = rate }
        }
        let updated = before + part + after
        guard !updated.isEmpty else { return nil }
        // Merge newly joined fragments, but leave existing splits available for dragging.
        let splits = Set(zip(clips, clips.dropFirst()).compactMap { previous, next in
            next.continues(previous) ? next.start : nil
        })
        clips = []
        for clip in updated {
            if let last = clips.last, clip.continues(last), !splits.contains(clip.start) {
                clips[clips.count - 1].length += clip.length
            } else {
                clips.append(clip)
            }
        }
        guard !part.isEmpty else { return nil }
        let start = before.reduce(0) { $0 + $1.duration }
        let end = after.isEmpty ? duration : part.reduce(start) { $0 + $1.duration }
        return start..<min(end, duration)
    }
}
