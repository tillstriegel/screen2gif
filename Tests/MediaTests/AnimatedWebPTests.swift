import AVFoundation
import ImageIO
import Testing
@testable import Media

struct AnimatedWebPTests {
    @Test func webPRequiresFFmpeg() async throws {
        #expect(!ExportFormat.available(using: .builtIn).contains(.webp))
        #expect(ExportFormat.available(using: .ffmpeg).contains(.webp))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            _ = try await Export.prepare(source: missing, size: CGSize(width: 160, height: 90),
                                         timeline: Timeline(duration: 1), settings: ExportSettings(),
                                         format: .webp, engine: .builtIn)
            Issue.record("WebP was available without FFmpeg")
        } catch {
            #expect(error.localizedDescription.contains("FFmpeg"))
        }
    }

    @Test(arguments: [-1, 0, 2])
    func repeatedImagesKeepTheirDelaysAndRepeatCount(loop: Int) async throws {
        guard FFmpeg.executable != nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: movie, width: 160, height: 90, fps: 1, realTime: false)
        let size = CGSize(width: 160, height: 90)
        let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8,
                                             bytesPerRow: 640, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        try await writer.appendWhenReady(try #require(context.makeImage()))
        try await writer.finish()

        var settings = ExportSettings()
        settings.loop = loop
        settings.endPause = 0.25
        for fps in [1, 15] {
            settings.fps = fps
            let draft = try await Export.prepare(source: movie, size: size, timeline: Timeline(duration: 1),
                                                 settings: settings, format: .webp, engine: .ffmpeg)
            let source = try #require(CGImageSourceCreateWithURL(draft.url as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == fps)
            let info = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
            let webP = info?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
            #expect(webP?[kCGImagePropertyWebPLoopCount] as? Int == (loop < 0 ? 1 : loop == 0 ? 0 : loop + 1))
            var elapsed = 0.0
            for index in 0..<fps {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                elapsed += try #require(ImportMedia.animationDelay(in: properties))
                let expected = Double(index + 1) / Double(fps) + (index == fps - 1 ? 0.25 : 0)
                #expect(abs(elapsed - expected) <= 0.0005)
            }
        }
    }
}
