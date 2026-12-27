import AVFoundation
import ImageIO
import Testing
@testable import Media

struct PNGSequenceTests {
    private let size = CGSize(width: 160, height: 90)

    private func makeSource(in folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let movie = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: movie, width: 160, height: 90, fps: 8, realTime: false)
        let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8,
                                             bytesPerRow: 640, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for index in 0..<8 {
            context.setFillColor(red: CGFloat(index) / 8, green: 0, blue: 0.7, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            try await writer.appendWhenReady(try #require(context.makeImage()))
        }
        try await writer.finish()
        return movie
    }

    @Test(arguments: ExportDirection.allCases)
    func editedFramesKeepTheirOrderAndCovers(direction: ExportDirection) async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let source = try await makeSource(in: folder)
        var settings = ExportSettings()
        settings.fps = 8
        settings.width = 80
        settings.endPause = 4
        settings.loop = 2
        settings.targetMB = 0.000001
        settings.direction = direction
        var style = Backdrop()
        style.canvas = .square
        settings.backdrop = style
        var timeline = Timeline(duration: 1)
        timeline.crop = CGRect(x: 10, y: 5, width: 140, height: 80)
        let cover = Annotation(kind: .cover, from: CGPoint(x: 50, y: 10), to: CGPoint(x: 110, y: 70), color: .white)
        timeline.setAnnotation(cover, during: 0.39..<0.6)
        let excerpt = try #require(timeline.excerpt(0.125..<0.875))
        let sequence = try PNGSequence(source: source, size: size, timeline: excerpt, settings: settings)
        let output = folder.appendingPathComponent("Frames")
        try await sequence.write(to: output)
        var order = Array(1...6)
        if direction == .reverse { order.reverse() }
        if direction == .bounce { order.append(contentsOf: (2...5).reversed()) }
        let names = try files.contentsOfDirectory(atPath: output.path).sorted()
        #expect(names.count == order.count && sequence.count == order.count)
        #expect(names.first == "Frame-0001.png")
        let pixel = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (name, index) in zip(names, order) {
            let frame = output.appendingPathComponent(name)
            let decoder = try #require(CGImageSourceCreateWithURL(frame as CFURL, nil))
            #expect(CGImageSourceGetCount(decoder) == 1)
            let image = try #require(CGImageSourceCreateImageAtIndex(decoder, 0, nil))
            #expect(image.width == 80 && image.height == 80)
            pixel.draw(image, in: CGRect(x: -40, y: -40, width: 80, height: 80))
            let red = try #require(pixel.data?.assumingMemoryBound(to: UInt8.self).pointee)
            let expected = (3...4).contains(index) ? 255 : index * 255 / 8
            #expect(abs(Int(red) - expected) <= 5)
        }
    }

    @Test func cancellationRemovesOnlyTheNewFolder() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let source = try await makeSource(in: root)
        let sequence = try PNGSequence(source: source, size: size, timeline: Timeline(duration: 1),
                                       settings: ExportSettings())
        await #expect(throws: (any Error).self) { try await sequence.write(to: root) }
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["source.mov"])

        let output = root.appendingPathComponent("Frames")
        let job = Task {
            try await sequence.write(to: output) { progress in
                if (progress.fraction ?? 0) > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(!files.fileExists(atPath: output.path))
        #expect(files.fileExists(atPath: source.path))
    }
}
