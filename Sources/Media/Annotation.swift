import CoreGraphics
import Foundation

/// Positions use source pixels measured from the top left. Times follow the
/// edited movie. A move or a duplicate can leave one mark on several ranges.
public struct Annotation: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case cover, highlight, arrow, caption, step
    }

    public enum Color: String, Codable, CaseIterable, Sendable {
        case black, white, red, yellow, mint, blue
    }

    public let id: UUID
    public let kind: Kind
    public var from: CGPoint
    public var to: CGPoint
    public var color: Color
    public var text: String
    public internal(set) var ranges: [Range<Double>] = []
    // Older projects contain outline-only highlights.
    private var dimmed: Bool?
    public var dimsBackground: Bool {
        get { kind == .highlight && dimmed == true }
        set { dimmed = kind == .highlight && newValue ? true : nil }
    }

    public init(kind: Kind, from: CGPoint, to: CGPoint, color: Color, text: String = "") {
        id = UUID()
        self.kind = kind
        self.from = from
        self.to = to
        self.color = color
        self.text = text
    }

    public var bounds: CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y),
               width: abs(to.x - from.x), height: abs(to.y - from.y))
    }

    public static let stepNumbers = 1...999

    public var stepNumber: Int? {
        guard kind == .step, let number = Int(text), Self.stepNumbers.contains(number),
              text == String(number) else { return nil }
        return number
    }

    public var isValid: Bool {
        guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return false }
        if kind == .arrow { return from != to }
        if kind == .step && (stepNumber == nil || abs(bounds.width - bounds.height) > 0.0001) { return false }
        if kind == .caption && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return !bounds.isEmpty
    }

    public func isVisible(at time: Double) -> Bool {
        // A cut can turn 0.3 into 0.30000000000000004. Compare both
        // boundaries on the same clock as the rendered movie.
        let scale = Double(MovieComposition.editTimeScale)
        let tick = (time * scale).rounded()
        return ranges.contains {
            ($0.lowerBound * scale).rounded() <= tick && tick < ($0.upperBound * scale).rounded()
        }
    }

    /// Round covers outwards. A frame that straddles the start of a cover
    /// must not show the pixels beneath it, even at a low export frame rate.
    func frameRanges(fps: Int, count: Int) -> [Range<Int>] {
        ranges.compactMap { range in
            let start = min(Double(count), max(0, range.lowerBound * Double(fps)))
            let end = min(Double(count), max(0, range.upperBound * Double(fps)))
            let first = kind == .cover ? floor(start + 0.0000001) : ceil(start - 0.0000001)
            let last = ceil(end - 0.0000001)
            return first < last ? Int(first)..<Int(last) : nil
        }
    }

    /// Intersect with each retained piece in its new order, then account for
    /// any speed change. A cut discards only the part of the mark it removes.
    func retimed(along pieces: [ClipSlice]) -> Annotation? {
        var result = self
        result.ranges = []
        var cursor = 0.0
        var remaining = ranges[...]
        var previousEnd = 0.0
        for piece in pieces {
            let old = piece.range
            // Timing ranges are sorted. Only a move or a duplicate can take
            // us back to a range that we already passed.
            if old.lowerBound < previousEnd { remaining = ranges[...] }
            previousEnd = old.upperBound
            while let first = remaining.first, first.upperBound <= old.lowerBound { remaining.removeFirst() }
            let scale = piece.clip.duration / (old.upperBound - old.lowerBound)
            for range in remaining {
                guard range.lowerBound < old.upperBound else { break }
                let start = cursor + (max(range.lowerBound, old.lowerBound) - old.lowerBound) * scale
                let end = cursor + (min(range.upperBound, old.upperBound) - old.lowerBound) * scale
                // A cut at the end of a mark can leave a fraction of a
                // nanosecond after subtracting two rounded timestamps.
                guard end - start > 1e-9 else { continue }
                if let last = result.ranges.last, start - last.upperBound < 0.0000001 {
                    result.ranges[result.ranges.count - 1] = last.lowerBound..<max(last.upperBound, end)
                } else {
                    result.ranges.append(start..<end)
                }
            }
            cursor += piece.clip.duration
        }
        return result.ranges.isEmpty ? nil : result
    }
}
