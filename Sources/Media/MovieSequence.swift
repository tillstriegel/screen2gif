import AVFoundation

/// Render full edits into a new, silent source. Each input starts on an
/// output frame so that a later cut can separate the projects exactly.
public struct MovieSequence: Sendable {
    public struct Part: Sendable {
        public let source: URL
        public let title: String
        public let size: CGSize
        public let timeline: Timeline
        public let backdrop: Backdrop?

        public init(source: URL, title: String, size: CGSize, timeline: Timeline, backdrop: Backdrop?) {
            self.source = source
            self.title = title
            self.size = size
            self.timeline = timeline
            self.backdrop = backdrop
        }

        public var picture: CGSize {
            let crop = timeline.crop?.size ?? size
            return backdrop?.originalSize(for: crop) ?? crop
        }
    }

    public let parts: [Part]
    public let size: CGSize
    public let fps: Int
    public let whiteMargins: Bool

    public init(parts: [Part], size: CGSize, fps: Int, whiteMargins: Bool = false) {
        self.parts = parts
        self.size = size
        self.fps = fps
        self.whiteMargins = whiteMargins
    }

    func fit(_ picture: CGSize) -> CGSize {
        let scale = min(size.width / picture.width, size.height / picture.height)
        return CGSize(width: max(2, (picture.width * scale).rounded()),
                      height: max(2, (picture.height * scale).rounded()))
    }

    /// The caller owns the temporary file. Return the clip boundaries for
    /// the editor, without the start or end of the movie.
    public func write(to url: URL, progress: (MediaProgress) -> Void = { _ in }) async throws -> [Double] {
        try Task.checkCancellation()
        guard parts.count >= 2, (1...60).contains(fps),
              let width = Int(exactly: size.width), let height = Int(exactly: size.height),
              (2...4096).contains(width), (2...4096).contains(height),
              width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw MediaError("Choose at least two projects and an even movie size.")
        }
        let total = parts.reduce(0.0) { $0 + $1.timeline.duration }
        guard total.isFinite, total > 0 else { throw MediaError("Check the project durations.") }
        let writer = try FrameWriter(url: url, width: width, height: height, fps: fps, realTime: false)
        defer { writer.cancel() }
        var cuts: [Double] = []
        var elapsed = 0.0
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            if index > 0 { cuts.append(writer.duration) }
            let title = "Combining \(index + 1) of \(parts.count)"
            progress(MediaProgress(title, detail: part.title, fraction: elapsed / total))
            do {
                let movie = try await MovieComposition(source: part.source, timeline: part.timeline)
                let bounds = CGRect(origin: .zero, size: part.size)
                let crop = part.timeline.crop ?? bounds
                guard movie.bounds.size == part.size, bounds.contains(crop), crop.width >= 2, crop.height >= 2 else {
                    throw MediaError("Check the source size and crop.")
                }
                let duration = part.timeline.duration
                try await movie.append(to: writer, crop: crop, size: fit(part.picture), fps: fps,
                                       backdrop: part.backdrop, whiteMargins: whiteMargins) { frame, count in
                    let time = elapsed + Double(frame + 1) / Double(count) * duration
                    progress(MediaProgress(title, detail: part.title, fraction: min(1, time / total)))
                }
            } catch {
                try Task.checkCancellation()
                throw MediaError("Could not add “\(part.title)”. \(error.localizedDescription)")
            }
            elapsed += part.timeline.duration
        }
        try Task.checkCancellation()
        try await writer.finish()
        try Task.checkCancellation()
        return cuts
    }
}
