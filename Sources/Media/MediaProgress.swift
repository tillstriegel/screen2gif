import Foundation

/// A stage can have an unknown length, for example while opening a movie.
public struct MediaProgress: Equatable, Sendable {
    public let title: String
    public var detail: String?
    public let fraction: Double?

    public init(_ title: String, detail: String? = nil, fraction: Double? = nil) {
        self.title = title
        self.detail = detail
        self.fraction = fraction
    }

    /// The palette and compression passes each read the whole movie. Report
    /// both on the same scale so the bar does not jump back after the first.
    static func frame(_ title: String, index: Int, count: Int, pass: Int = 1, passes: Int = 1) -> Self {
        let completed = index + 1
        let fraction = (Double(pass - 1) + Double(completed) / Double(count)) / Double(passes)
        return Self(title, detail: "Frame \(completed) of \(count)", fraction: fraction)
    }
}
