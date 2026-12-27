import AVFoundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Media

struct GIFTests {
    private let size = CGSize(width: 31, height: 17)

    private func image(dot: CGPoint?, background: Int = 0) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: CGFloat(background) / 255, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        if let dot {
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: dot.x, y: size.height - 1 - dot.y, width: 1, height: 1))
        }
        return try #require(context.makeImage())
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try #require(CGContext(data: nil, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try #require(context.data), count: image.width * image.height * 4)
    }

    @Test func savedPreviewKeepsReviewedBytesEvenWithoutAChecksum() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFStream(url: url, loop: 0)
        let changes = try AnimationChanges(size: size, mode: .gif)
        try writer.append(changes.next(image(dot: nil)), delay: 10)
        try writer.append(changes.next(image(dot: .zero)), delay: 20)
        try writer.finish()
        let original = try Data(contentsOf: url)
        let frames = try await GIFFrames(url: url, matching: nil)

        try Data("Replacement".utf8).write(to: url, options: .atomic)
        #expect(frames.previewData == original)
        let last = try await frames.image(at: 1)
        #expect(try pixels(last) == pixels(image(dot: .zero)))
    }

    @Test(arguments: [-1, 0, 3])
    func movingSinglePixelLeavesNoTrail(loop: Int) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFStream(url: url, loop: loop)
        let changes = try AnimationChanges(size: size, mode: .gif)
        let dots: [CGPoint?] = [nil, CGPoint(x: 30, y: 16), CGPoint(x: 30, y: 16),
                               CGPoint(x: 2, y: 1), CGPoint(x: 0, y: 0), nil]
        for (index, dot) in dots.enumerated() {
            let frame = try changes.next(image(dot: dot))
            if index == 1 {
                #expect(frame.rect.origin == dot)
                #expect(frame.image.width == 1)
                #expect(frame.image.height == 1)
            }
            try writer.append(frame, delay: index == 5 ? 312 : 2)
            #expect(try Data(contentsOf: url).count == writer.bytesWritten)
        }
        try writer.finish()
        let gif = try await GIFFrames(url: url)
        #expect(gif.bytes == writer.bytesWritten)
        #expect(gif.size == size)
        #expect(gif.playCount == (loop == 0 ? 0 : loop < 0 ? 1 : loop + 1))
        #expect(gif.delays == [0.02, 0.02, 0.02, 0.02, 0.02, 3.12])
        #expect(gif.starts == [0, 0.02, 0.04, 0.06, 0.08, 0.1])
        #expect(gif.duration == 3.22)
        #expect(gif.frameIndex(at: 0) == 0)
        #expect(gif.frameIndex(at: 0.0999) == 4)
        #expect(gif.frameIndex(at: 0.1) == 5)
        #expect(gif.frameIndex(at: 2) == 5)
        #expect(gif.frameIndex(at: gif.duration) == 5)
        // The preview also seeks backwards and jumps between non-adjacent frames.
        for index in [5, 2, 0, 3, 1, 4] {
            let actual = try await gif.image(at: index)
            let expected = try image(dot: dots[index])
            #expect(try pixels(actual) == pixels(expected))
        }
    }

    @Test func distantChangesKeepTheirPositionsAndThePixelsInBetween() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 768, height: 432)
        let context = try #require(CGContext(data: nil, width: 768, height: 432, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let blank = try #require(context.makeImage())
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 18, y: 401, width: 1, height: 1))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 705, y: 17, width: 23, height: 31))
        let marked = try #require(context.makeImage())

        let writer = try GIFStream(url: url, loop: 0)
        let changes = try AnimationChanges(size: size, mode: .gif, refreshFrames: [4])
        let images = [blank, marked, marked, blank, marked]
        for (index, image) in images.enumerated() {
            let frame = try changes.next(image)
            if index == 1 || index == 3 {
                #expect(frame.rect == CGRect(x: 18, y: 30, width: 710, height: 385))
                #expect(frame.positions.count == 714)
                #expect(frame.positions.first == 0)
                #expect(frame.positions.last == 710 * 385 - 1)
                #expect(frame.image.height == 2)
            } else {
                #expect(frame.positions.isEmpty)
            }
            try writer.append(frame, delay: index + 2)
        }
        try writer.finish()
        let gif = try await GIFFrames(url: url)
        #expect(gif.delays == [0.02, 0.03, 0.04, 0.05, 0.06])
        let canvas = try GIFCanvas(data: Data(contentsOf: url), size: size, count: images.count)
        for index in [4, 2, 0, 3, 1] {
            let decoded = try await gif.image(at: index)
            let original = try pixels(images[index])
            #expect(try pixels(decoded) == original)
            #expect(try pixels(canvas.image(at: index)) == original)
        }
    }

    @Test func expandingTransparentRunsChecksThePaletteAndOffsets() throws {
        // The codes are clear, 0 (transparent), 1, 2, end.
        let compact = GIFLZW(blocks: Data([2, 0x44, 0x54, 0]), minimum: 2, count: 3)
        let blocks = try compact.expanded(at: [20, 90_000], to: 100_000, transparent: 0)
        let frame = GIFLZW(blocks: blocks, minimum: 2, count: 100_000)
        var expected = [UInt8](repeating: 0, count: frame.count)
        expected[20] = 1
        expected[90_000] = 2
        #expect(try frame.decoded() == expected)
        for offsets in [[-1, 5], [2, 2], [4, 1], [1, 8], [2, 3, 4]] {
            #expect(throws: MediaError.self) { try compact.expanded(at: offsets, to: 8, transparent: 0) }
        }
        #expect(throws: MediaError.self) { try compact.expanded(at: [1, 6], to: 8, transparent: 1) }
    }

    @Test func previewSeeksAcrossFullAndTransparentFramesWithoutChangingOlderPictures() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFStream(url: url, loop: 0)
        let changes = try AnimationChanges(size: size, mode: .gif)
        for i in 0..<124 {
            let point = CGPoint(x: i * 7 % 31, y: i * 5 % 17)
            try writer.append(changes.next(image(dot: point)), delay: 4)
        }
        try writer.finish()
        let gif = try await GIFFrames(url: url)
        let canvas = try GIFCanvas(data: Data(contentsOf: url), size: size, count: gif.delays.count)
        // Begin after a full refresh, then seek through cached and uncached frames.
        let retained = try canvas.image(at: 122)
        for index in [122, 8, 0, 57, 91, 52, 48, 47, 49, 60, 59, 120, 10, 123, 123] {
            let expected = try await gif.image(at: index)
            #expect(try pixels(canvas.image(at: index)) == pixels(expected))
        }
        let original = try await gif.image(at: 122)
        #expect(try pixels(retained) == pixels(original))
    }

    @Test func aGradualFadeCannotDisappearIntoTheNoiseFilter() throws {
        let changes = try AnimationChanges(size: size, mode: .gif)
        _ = try changes.next(image(dot: nil))
        var updates = 0
        for value in 1...40 {
            let frame = try changes.next(image(dot: nil, background: value))
            if frame.image.width == Int(size.width) { updates += 1 }
        }
        #expect(updates >= 7)
        #expect(updates < 40)
    }

    @Test func fullFramesResetThePixelHistory() throws {
        let changes = try AnimationChanges(size: size, mode: .gif)
        let background = try image(dot: nil)
        let marker = try image(dot: CGPoint(x: 24, y: 7))
        for index in 0..<124 {
            let frame = try changes.next(index == 60 ? marker : background)
            #expect(frame.fullFrame == index.isMultiple(of: 60))
            if frame.fullFrame {
                #expect(frame.image.width == background.width)
                #expect(frame.image.height == background.height)
            } else if index == 61 {
                #expect(frame.rect.origin == CGPoint(x: 24, y: 7))
            } else {
                #expect(frame.image.width == 1)
                #expect(frame.image.height == 1)
            }
        }
    }

    @Test func aCoverBoundaryOverridesTheNoiseFilter() throws {
        let changes = try AnimationChanges(size: size, mode: .gif, refreshFrames: [2])
        _ = try changes.next(image(dot: nil))
        let noise = try changes.next(image(dot: nil, background: 2))
        #expect(noise.image.width == 1)
        let actual = try changes.next(image(dot: nil, background: 3))
        #expect(actual.fullFrame)
        #expect(try pixels(actual.image) == pixels(image(dot: nil, background: 3)))
    }

    @Test func aStillScreenFitsWithoutResizingOrDroppingFrames() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = directory.appendingPathComponent("pattern.png")
        let movie = directory.appendingPathComponent("source.mov")
        let size = CGSize(width: 480, height: 240)
        let context = try #require(CGContext(data: nil, width: 480, height: 240, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for i in 0..<900 {
            let x = i * 137 % 480, y = i * 31 % 240
            context.setFillColor(red: CGFloat(x) / 480, green: CGFloat(y) / 240, blue: 0.6, alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 18, height: 12))
        }
        let destination = try #require(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        try await ImportMedia.convert([png], to: movie, imageFPS: 1, engine: .builtIn)

        var settings = ExportSettings()
        settings.width = 480
        settings.fps = 50
        settings.endPause = 0.45
        settings.targetMB = 0.4
        let gif = try await Export.prepare(source: movie, size: size, timeline: Timeline(duration: 1),
                                           settings: settings, engine: .builtIn)
        let frames = try await GIFFrames(url: gif.url)
        #expect(frames.size == size)
        #expect(frames.bytes <= 400_000)
        #expect(frames.delays.count == 50)
        #expect(abs(frames.delays.reduce(0, +) - 1.45) < 0.001)
        #expect(frames.playCount == 0)
        let preview = try await GIFFrames(preview: gif)
        let saved = try await frames.image(at: 49)
        let displayed = try await preview.image(at: 49)
        #expect(try pixels(displayed) == pixels(saved))

        let url = directory.appendingPathComponent("saved.gif")
        try gif.save(to: url)
        let checksum = try #require(gif.result.gifSHA256)
        let reopened = try await GIFFrames(url: url, matching: checksum)
        var changed = try Data(contentsOf: url)
        changed[changed.count / 2] ^= 1
        try changed.write(to: url)
        await #expect(throws: MediaError.self) { try await GIFFrames(url: url, matching: checksum) }
        #expect(reopened.previewData == preview.previewData)
        let retained = try await reopened.image(at: 49)
        #expect(try pixels(retained) == pixels(saved))
    }

    @Test func aSmallSizeOverrunKeepsMostOfTheRequestedWidth() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let movie = directory.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: movie, width: 320, height: 180, fps: 10, realTime: false)
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for frame in 0..<10 {
            for y in stride(from: 0, to: 180, by: 4) {
                for x in stride(from: 0, to: 320, by: 4) {
                    let value = CGFloat((x * 17 + y * 31 + frame * 53) % 251) / 250
                    context.setFillColor(red: value, green: CGFloat(y) / 180, blue: CGFloat(x) / 320, alpha: 1)
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
            try await writer.appendWhenReady(try #require(context.makeImage()))
        }
        try await writer.finish()
        var settings = ExportSettings()
        settings.width = 288
        settings.fps = 10
        let size = CGSize(width: 320, height: 180)
        let timeline = Timeline(duration: 1)
        let reference = try await Export.prepare(source: movie, size: size, timeline: timeline,
                                                 settings: settings, engine: .builtIn)
        let limit = reference.result.bytes - 1
        settings.targetMB = Double(limit) / 1_000_000
        let fitted = try await Export.prepare(source: movie, size: size, timeline: timeline,
                                              settings: settings, engine: .builtIn)
        let decoded = try await GIFFrames(url: fitted.url)
        #expect(decoded.bytes <= limit)
        #expect(decoded.size.width >= 270)
        #expect(decoded.delays.count == 10)

        let original = Data("Keep this file".utf8)
        settings.targetMB = 0.000001
        for suffix in ["gif", "png"] {
            let destination = directory.appendingPathComponent("existing." + suffix)
            try original.write(to: destination)
            var progress: [MediaProgress] = []
            await #expect(throws: MediaError.self) {
                try await Export.render(source: movie, size: size, timeline: timeline, settings: settings,
                                        destination: destination, engine: .builtIn) { progress.append($0) }
            }
            #expect(try Data(contentsOf: destination) == original)
            // Even the first frame exceeds one byte. Retry at a smaller
            // width without writing the rest of each failed attempt.
            #expect(progress.contains { $0.title.hasPrefix("Trying a smaller") })
            #expect(!progress.contains { $0.fraction == 1 })
        }
    }
}
