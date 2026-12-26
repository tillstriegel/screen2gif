import Accelerate
import AVFoundation

/// Decode the edited movie once. Both pause detection and crop suggestions
/// need to see a single-frame change even on a variable-rate recording.
struct ScreenScan {
    enum Purpose { case pauses, motion }

    let movie: MovieComposition
    let crop: CGRect
    let rect: CGRect
    let width: Int
    let height: Int
    private let duration: Double

    init(source: URL, timeline: Timeline, purpose: Purpose) async throws {
        let movie = try await MovieComposition(source: source, timeline: timeline)
        let bounds = CGRect(origin: .zero, size: movie.bounds.size)
        let crop = timeline.crop ?? bounds
        guard bounds.contains(crop), !crop.isEmpty else { throw MediaError("Check the movie crop.") }
        self.movie = movie
        self.crop = crop
        rect = movie.sourceRect(for: crop)
        switch purpose {
        case .pauses:
            width = min(320, Int(rect.width))
            height = min(180, Int(rect.height))
        case .motion:
            // Keep at least three source pixels per sample, even in a
            // small crop. Otherwise compression artifacts look like motion.
            let scale = max(3, max(rect.width, rect.height) / 768)
            width = max(1, Int((rect.width / scale).rounded()))
            height = max(1, Int((rect.height / scale).rounded()))
        }
        duration = timeline.duration
    }

    /// The caller can swap in an empty buffer to keep a reference picture.
    /// Return false when later pictures cannot change the result.
    func read(_ stage: String, progress: (MediaProgress) -> Void,
              visit: (Double, inout [UInt8]) -> Bool) async throws {
        let output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        var lastUpdate = -1.0
        var current: [UInt8] = []
        try await movie.readSamples(from: output) { next in
            while let sample = try await next() {
                let timestamp = sample.presentationTimeStamp.seconds
                guard timestamp.isFinite else { throw MediaError("The movie has an invalid timestamp.") }
                let time = min(duration, max(0, timestamp))
                guard let pixels = sample.imageBuffer else { throw MediaError("Cannot check a movie frame.") }
                try copy(pixels, into: &current)
                if time - lastUpdate >= 0.5 {
                    progress(MediaProgress(stage, fraction: time / duration))
                    lastUpdate = time
                }
                try Task.checkCancellation()
                if !visit(time, &current) { return }
            }
        }
    }

    private func copy(_ image: CVPixelBuffer, into current: inout [UInt8]) throws {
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
        if current.isEmpty { current = Array(repeating: 0, count: width * height * 4) }
        try current.withUnsafeMutableBytes { bytes in
            var small = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(height),
                                      width: vImagePixelCount(width), rowBytes: width * 4)
            guard vImageScale_ARGB8888(&source, &small, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                throw error
            }
        }
    }
}
