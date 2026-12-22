import CoreGraphics
import Foundation

public struct Clip: Codable, Equatable, Sendable {
    public var start: Double
    public var length: Double
    public var rate: Double = 1
    public var duration: Double { length / rate }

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

    public mutating func split(at time: Double) {
        guard time > 0.00001, time < duration - 0.00001 else { return }
        clips = slice(0..<time) + slice(time..<duration)
    }

    public func clipRange(at time: Double) -> Range<Double> {
        var cursor = 0.0
        for (index, clip) in clips.enumerated() {
            let end = cursor + clip.duration
            if time < end || index == clips.count - 1 { return cursor..<end }
            cursor = end
        }
        return 0..<duration
    }

    public enum Edit {
        case trim, cut, duplicate, moveToStart, moveToEnd, move(to: Double), speed(Double)
    }

    public mutating func apply(_ edit: Edit, to selection: Range<Double>) {
        guard selection.lowerBound >= 0, selection.upperBound <= duration + 0.00001 else { return }
        let before = slice(0..<selection.lowerBound)
        let part = slice(selection)
        guard !part.isEmpty else { return }
        let after = slice(min(duration, selection.upperBound)..<duration)
        let updated: [Clip]
        switch edit {
        case .trim: updated = part
        case .cut: updated = before + after
        case .duplicate: updated = before + part + part + after
        case .moveToStart: updated = part + before + after
        case .moveToEnd: updated = before + after + part
        case .move(let destination):
            guard destination >= 0, destination <= duration else { return }
            if destination < selection.lowerBound {
                updated = slice(0..<destination) + part + slice(destination..<selection.lowerBound) + after
            } else if destination > selection.upperBound {
                updated = before + slice(selection.upperBound..<destination) + part + slice(destination..<duration)
            } else { return }
        case .speed(let rate):
            guard (0.1...16).contains(rate) else { return }
            updated = before + part.map { Clip(start: $0.start, length: $0.length, rate: rate) } + after
        }
        guard !updated.isEmpty else { return }
        clips = []
        for clip in updated {
            if let last = clips.last, last.rate == clip.rate,
               abs(last.start + last.length - clip.start) < 0.00001 {
                clips[clips.count - 1].length += clip.length
            } else {
                clips.append(clip)
            }
        }
    }
}
