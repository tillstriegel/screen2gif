import AVFoundation
import Testing
@testable import Media

struct LargeGIFTests {
    @Test func flatBackgroundsAndSmallDistantChangesStayReadable() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let width = 3200, height = 1800
        let size = CGSize(width: width, height: height)
        let canvas = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let writer = try FrameWriter(url: url, width: width, height: height, fps: 2, realTime: false)
        for frame in 0..<3 {
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fill(CGRect(origin: .zero, size: size))
            if frame == 1 {
                canvas.setFillColor(gray: 0, alpha: 1)
                canvas.fill(CGRect(x: 0, y: height - 16, width: 16, height: 16))
                canvas.fill(CGRect(x: width - 16, y: 0, width: 16, height: 16))
            }
            try await writer.appendWhenReady(try #require(canvas.makeImage()))
        }
        try await writer.finish()

        var settings = ExportSettings()
        settings.width = width
        settings.fps = 2
        settings.loop = 1
        settings.endPause = 0.75
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            let file = try await Export.prepare(source: url, size: size, timeline: Timeline(duration: 1.5),
                                                settings: settings, engine: engine)
            defer { file.discard() }
            let gif = try await GIFFrames(url: file.url)
            #expect(gif.bytes == file.result.bytes)
            #expect(gif.size == size)
            #expect(gif.playCount == 2)
            #expect(gif.delays == [0.5, 0.5, 1.25])
            let canvas = try GIFCanvas(data: Data(contentsOf: file.url), size: size, count: gif.delays.count)
            for index in 0..<3 {
                let frame = try await gif.image(at: index)
                let preview = try canvas.image(at: index)
                #expect(try isWhite(preview, x: 8, y: 8) == (index != 1))
                #expect(try isWhite(preview, x: width - 8, y: height - 8) == (index != 1))
                #expect(try isWhite(frame, x: 8, y: 8) == (index != 1))
                #expect(try isWhite(frame, x: width - 8, y: height - 8) == (index != 1))
                #expect(try isWhite(frame, x: width / 2, y: height / 2))
            }
        }
    }

    private func isWhite(_ frame: CGImage, x: Int, y: Int) throws -> Bool {
        let sample = try #require(frame.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let value = try #require(context.data).load(as: UInt8.self)
        #expect(value < 15 || value > 240)
        return value > 240
    }
}
