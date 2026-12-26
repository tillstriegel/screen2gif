import AVFoundation
import Testing
@testable import Media

struct ColorTests {
    /// Midtones expose a missing transfer function. Saturated reds and blues
    /// alone can look correct after the decoder clamps their channels.
    private func sample(_ url: URL) async throws -> [Int] {
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let image = try await reader.image(at: .zero).image
        return try sample(image)
    }

    private func sample(_ image: CGImage) throws -> [Int] {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return (0..<3).map { Int(rgb[$0]) }
    }

    @Test func screenColorsSurviveMP4Export() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 320, height: 180)
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(red: 0.08, green: 0.21, blue: 0.36, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let frame = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: 320, height: 180, fps: 15, realTime: false)
        for _ in 0..<4 { try await writer.appendWhenReady(frame) }
        try await writer.finish()

        let original = try await sample(url)
        // Avoid caching one converted bitmap per frame. Full-size and
        // scaled recordings should both arrive in the drawing color space.
        let movie = try await MovieComposition(source: url)
        for output in [size, CGSize(width: 128, height: 72)] {
            try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: output, fps: 15,
                                        count: 4) { _, image in
                #expect(image.colorSpace?.name == CGColorSpace.sRGB)
                #expect(image.alphaInfo == .premultipliedFirst)
                for (input, pixel) in zip(original, try sample(image)) {
                    #expect(abs(input - pixel) <= 2)
                }
            }
        }
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            let video = try await Export.prepare(source: url, size: size, timeline: Timeline(duration: writer.duration),
                                                 settings: ExportSettings(), video: true, engine: engine)
            defer { video.discard() }
            let result = try await sample(video.url)
            for (input, output) in zip(original, result) {
                #expect(abs(input - output) <= 4, "Color shift with \(engine)")
            }
        }
    }
}
