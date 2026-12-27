import AVFoundation
import ImageIO
import Testing
@testable import Media

struct AnimatedPNGTests {
    private let size = CGSize(width: 247, height: 139)

    private func context(_ size: CGSize) throws -> CGContext {
        try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                               bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let surface = try context(size)
        surface.draw(image, in: CGRect(origin: .zero, size: size))
        return Data(bytes: try #require(surface.data), count: surface.bytesPerRow * surface.height)
    }

    @Test(arguments: [-1, 0, 3])
    func sparseUpdatesAreLosslessIncludingSmallColorChanges(loop: Int) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let canvas = try context(size)
        canvas.setFillColor(red: 0.6, green: 0.2, blue: 0.4, alpha: 1)
        canvas.fill(CGRect(origin: .zero, size: size))
        let first = try #require(canvas.makeImage())
        canvas.setFillColor(red: 154 / 255, green: 0.2, blue: 0.4, alpha: 1)
        canvas.fill(CGRect(x: 7, y: 29, width: 1, height: 1))
        let second = try #require(canvas.makeImage())
        #expect(try pixels(first) != pixels(second))
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 6, height: 7))
        canvas.fill(CGRect(x: 241, y: 132, width: 6, height: 7))
        let third = try #require(canvas.makeImage())
        let frames = [first, second, third, third, second, first]
        let changes = try AnimationChanges(size: size, mode: .lossless)
        var settings = ExportSettings()
        settings.loop = loop
        let writer = try APNGStream(url: file, size: size, count: frames.count, plays: settings.playCount)
        for (index, image) in frames.enumerated() {
            let frame = try changes.next(image)
            if index == 1 { #expect(frame.rect == CGRect(x: 7, y: 109, width: 1, height: 1)) }
            try writer.append(frame, fps: 24, pause: index == frames.count - 1 ? 0.25 : 0)
            #expect(try Data(contentsOf: file).count == writer.bytesWritten)
        }
        try writer.finish()
        #expect(try Data(contentsOf: file).count == writer.bytesWritten)

        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == frames.count)
        let info = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let png = info?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        #expect(png?[kCGImagePropertyAPNGLoopCount] as? Int == (loop < 0 ? 1 : loop == 0 ? 0 : loop + 1))
        for index in [3, 5, 1, 2, 0, 4] {
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            #expect(try pixels(decoded) == pixels(frames[index]))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let delay = try #require(ImportMedia.animationDelay(in: properties))
            let expected = 1.0 / 24 + (index == 5 ? 0.25 : 0)
            #expect(abs(delay - expected) < 0.000001)
        }
    }

    @Test func aSingleFrameRetainsTheEndPauseOnImport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("single.png")
        let writer = try APNGStream(url: url, size: size, count: 1, plays: 1)
        let changes = try AnimationChanges(size: size, mode: .lossless)
        let canvas = try context(size)
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(origin: .zero, size: size))
        let image = try #require(canvas.makeImage())
        try writer.append(changes.next(image), fps: 25, pause: 0.5)
        try writer.finish()
        let output = folder.appendingPathComponent("single.mov")
        try await ImportMedia.convert([url], to: output, imageFPS: 1, engine: .builtIn)
        let duration = try await AVURLAsset(url: output).load(.duration).seconds
        #expect(abs(duration - 0.54) < 0.00002)
    }

    @Test(arguments: ExportDirection.allCases, [ExportFormat.png, .webp])
    func timedExportCanBeImportedAgain(direction: ExportDirection, format: ExportFormat) async throws {
        if format == .webp && FFmpeg.executable == nil { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: movie, width: 160, height: 90, fps: 24, realTime: false)
        let dimensions = CGSize(width: 160, height: 90)
        let canvas = try context(dimensions)
        for i in 0..<24 {
            canvas.setFillColor(red: CGFloat(i) / 24, green: 0, blue: 0.7, alpha: 1)
            canvas.fill(CGRect(origin: .zero, size: dimensions))
            try await writer.appendWhenReady(try #require(canvas.makeImage()))
        }
        try await writer.finish()
        var settings = ExportSettings()
        settings.fps = 24
        settings.endPause = 0.25
        settings.direction = direction
        let animation = folder.appendingPathComponent("sample." + format.rawValue)
        let result = try await Export.render(source: movie, size: dimensions, timeline: Timeline(duration: 1),
                                             settings: settings, destination: animation)
        #expect(result.gifSHA256 == nil)
        #expect(result.bytes > 0)
        let copy = folder.appendingPathComponent("reopened.mov")
        try await ImportMedia.convert([animation], to: copy, imageFPS: 1, engine: .builtIn)
        let output = AVURLAsset(url: copy)
        let duration = try await output.load(.duration).seconds
        #expect(abs(duration - settings.outputDuration(for: 1, format: format)) < 0.00002)
        let source = try #require(CGImageSourceCreateWithURL(animation as CFURL, nil))
        let count = direction.frameCount(for: 24)
        #expect(CGImageSourceGetCount(source) == count)
        var order = Array(0..<24)
        if direction == .reverse { order.reverse() }
        if direction == .bounce { order.append(contentsOf: (1..<23).reversed()) }
        for (index, original) in order.enumerated() {
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            canvas.draw(image, in: CGRect(origin: .zero, size: dimensions))
            let red = try #require(canvas.data?.assumingMemoryBound(to: UInt8.self).pointee)
            #expect(abs(Int(red) - original * 255 / 24) <= 5)
        }
    }
}
