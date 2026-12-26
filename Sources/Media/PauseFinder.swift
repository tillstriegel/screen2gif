import Accelerate
import AVFoundation

/// Suggest quiet sections of the edited movie. Never change the timeline here.
public enum PauseFinder {
    public static let minimum = 2.0

    public static func find(in source: URL, timeline: Timeline,
                            progress: (MediaProgress) -> Void = { _ in }) async throws -> [Range<Double>] {
        let duration = timeline.duration
        guard duration >= minimum else { return [] }
        let movie = try await MovieComposition(source: source, timeline: timeline)
        let crop = timeline.crop ?? CGRect(origin: .zero, size: movie.bounds.size)
        let rect = movie.sourceRect(for: crop)
        let output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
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

        // Read every decoded frame, including a one-frame click between two
        // identical screens. Use presentation times for variable-rate captures.
        var comparison = ScreenComparison()
        var lastUpdate = -1.0
        try await movie.readSamples(from: output) { next in
            while let sample = try await next() {
                let timestamp = sample.presentationTimeStamp.seconds
                guard timestamp.isFinite else { throw MediaError("The movie has an invalid timestamp.") }
                let time = min(duration, max(0, timestamp))
                guard let pixels = sample.imageBuffer else { throw MediaError("Cannot check a movie frame.") }
                splitAtEdits(through: time)
                if try comparison.changed(pixels, in: rect) { split(at: time) }
                if time - lastUpdate >= 0.5 {
                    progress(MediaProgress("Finding pauses", fraction: time / duration))
                    lastUpdate = time
                }
            }
        }
        splitAtEdits(through: duration)
        return pauses
    }
}

/// Compare each frame to the start of the hold so gradual changes accumulate.
/// Only two small images are kept, regardless of recording length.
private struct ScreenComparison {
    private var reference: [UInt8] = []
    private var current: [UInt8] = []

    mutating func changed(_ image: CVPixelBuffer, in rect: CGRect) throws -> Bool {
        let error = MediaError("Cannot check the selected part of the movie.")
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        guard bounds.contains(rect), !rect.isEmpty,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { throw error }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(image) else { throw error }
        let stride = CVPixelBufferGetBytesPerRow(image)
        let origin = data + Int(rect.minY) * stride + Int(rect.minX) * 4
        var source = vImage_Buffer(data: origin, height: vImagePixelCount(rect.height), width: vImagePixelCount(rect.width),
                                   rowBytes: stride)
        let width = min(320, Int(rect.width)), height = min(180, Int(rect.height))
        if current.isEmpty { current = Array(repeating: 0, count: width * height * 4) }
        try current.withUnsafeMutableBytes { bytes in
            var small = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(height),
                                      width: vImagePixelCount(width), rowBytes: width * 4)
            guard vImageScale_ARGB8888(&source, &small, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                throw error
            }
        }
        if reference.isEmpty || differs() {
            swap(&reference, &current)
            return true
        }
        return false
    }

    private func differs() -> Bool {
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
