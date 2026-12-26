import AVFoundation
import Testing
@testable import Media

struct ColorTests {
    @Test func aCropKeepsTheSamePixelsAsTheFullPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        func canvas(_ rect: CGRect) throws -> CGContext {
            try #require(CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
                                   bytesPerRow: Int(rect.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let context = try canvas(bounds)
        for i in 0..<32 {
            context.setFillColor(red: CGFloat(i % 5) / 5, green: CGFloat(i) / 32, blue: 0.3, alpha: 1)
            context.fill(CGRect(x: i * 10, y: 0, width: 10, height: 180))
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 6, y: 112, width: 284, height: 2))
        let writer = try FrameWriter(url: url, width: 320, height: 180, fps: 15, realTime: false)
        let picture = try #require(context.makeImage())
        try await writer.appendWhenReady(picture)
        try await writer.finish()
        let movie = try await MovieComposition(source: url)
        func first(_ crop: CGRect) async throws -> CGImage {
            var result: CGImage?
            try await movie.videoFrames(crop: crop, size: crop.size, fps: 15, count: 1) { _, image in result = image }
            return try #require(result)
        }
        let full = try await first(bounds)
        for rect in [CGRect(x: 8, y: 4, width: 160, height: 90), CGRect(x: 17, y: 31, width: 163, height: 87)] {
            func pixels(_ image: CGImage) throws -> Data {
                let context = try canvas(rect)
                context.draw(image, in: CGRect(origin: .zero, size: rect.size))
                return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
            }
            let crop = try await first(rect)
            let expected = try #require(full.cropping(to: rect))
            #expect(try pixels(crop) == pixels(expected))
        }
    }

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

    @Test(arguments: [320, 1920])
    func screenColorsSurviveMP4Export(width: Int) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let height = width * 9 / 16
        let size = CGSize(width: width, height: height)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(red: 0.08, green: 0.21, blue: 0.36, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let frame = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: width, height: height, fps: 15, realTime: false)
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
                                                 settings: ExportSettings(), format: .mp4, engine: engine)
            defer { video.discard() }
            let result = try await sample(video.url)
            for (input, output) in zip(original, result) {
                #expect(abs(input - output) <= 4, "Color shift with \(engine)")
            }
        }
    }
}
