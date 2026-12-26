import AVFoundation
import Testing
@testable import Media
@testable import Studio

struct MovieSequenceTests {
    @Test func summaryCountsEachClipsLastFrame() {
        let project = Project(id: UUID(), title: "Test", created: Date(), size: CGSize(width: 720, height: 1280),
                              seconds: 0.58, timeline: Timeline(duration: 0.58))
        var plan = CombinedProject(title: " Demo / preview ", projects: [project, project])
        plan.fps = 25
        #expect(plan.name == "Demo - preview")
        #expect(plan.duration == 1.2)
    }

    private func write(_ url: URL, size: CGSize, color: CGColor) async throws {
        let w = Int(size.width), h = Int(size.height)
        let context = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: size))
        let image = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: w, height: h, fps: 12, realTime: false)
        for _ in 0..<12 { try await writer.appendWhenReady(image) }
        try await writer.finish()
    }

    private func pixel(_ frame: CGImage, at x: Int, _ y: Int) throws -> String {
        let point = try #require(frame.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let channels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        if channels[0] > 210 && channels[1] > 210 && channels[2] > 210 { return "white" }
        if channels[0] < 40 && channels[1] < 40 && channels[2] < 40 { return "black" }
        if channels[0] > 200 && channels[2] < 70 { return "red" }
        if channels[2] > 200 && channels[0] < 70 { return "blue" }
        return "\(channels[0]) \(channels[1]) \(channels[2])"
    }

    @Test func drawnFramesKeepTheirOwnPixelsWhileTheEncoderRuns() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 208, height: 112, fps: 50, realTime: false)
        defer { writer.cancel() }
        let context = try #require(CGContext(data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for index in 0..<100 {
            let red = index.isMultiple(of: 2)
            context.setFillColor(red: red ? 1 : 0, green: 0, blue: red ? 0 : 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 144, height: 96))
            let frame = try #require(context.makeImage())
            try await writer.appendWhenReady(frame, whiteMargins: index.isMultiple(of: 3))
        }
        try await writer.finish()
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.duration).seconds == 2)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for index in 0..<100 {
            let frame = try await generator.image(at: CMTime(value: Int64(index), timescale: 50)).image
            #expect(try pixel(frame, at: 104, 56) == (index.isMultiple(of: 2) ? "red" : "blue"))
            #expect(try pixel(frame, at: 12, 56) == (index.isMultiple(of: 3) ? "white" : "black"))
        }
    }

    @Test(arguments: [false, true])
    func aJoinKeepsEditsAndCentersUnlikeShapes(white: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("first.mov")
        let second = folder.appendingPathComponent("second.mov")
        let wide = CGSize(width: 320, height: 180)
        let tall = CGSize(width: 90, height: 180)
        try await write(first, size: wide, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        try await write(second, size: tall, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))

        var a = Timeline(duration: 1)
        a.crop = CGRect(x: 40, y: 0, width: 240, height: 180)
        a.apply(.speed(2), to: 0..<1)
        let mark = Annotation(kind: .cover, from: CGPoint(x: 130, y: 60), to: CGPoint(x: 190, y: 120), color: .black)
        a.setAnnotation(mark, during: 0.26..<0.5)
        var b = Timeline(duration: 1)
        b.apply(.trim, to: 0.25..<1)
        var frame = Backdrop()
        frame.fill = .white
        frame.shadow = false
        let red = MovieSequence.Part(source: first, title: "Wide", size: wide, timeline: a, backdrop: nil)
        let blue = MovieSequence.Part(source: second, title: "Tall", size: tall, timeline: b, backdrop: frame)
        let movie = MovieSequence(parts: [red, blue, red], size: wide, fps: 20, whiteMargins: white)
        let url = folder.appendingPathComponent("combined.mov")
        var fractions: [Double] = []
        let starts = try await movie.write(to: url) { fractions.append($0.fraction ?? -1) }
        #expect(starts == [0.5, 1.25])
        #expect(fractions == fractions.sorted())
        #expect(fractions.first == 0 && fractions.last == 1)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.duration).seconds == 1.75)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for i in 0..<35 {
            let frame = try await generator.image(at: CMTime(value: Int64(i), timescale: 20)).image
            #expect(frame.width == 320 && frame.height == 180)
            let tall = (10..<25).contains(i)
            let covered = (5..<10).contains(i) || i >= 30
            let expected = tall ? "blue" : (covered ? "black" : "red")
            #expect(try pixel(frame, at: 160, 90) == expected, "Frame \(i)")
            #expect(try pixel(frame, at: 10, 90) == (white ? "white" : "black"))
            #expect(try pixel(frame, at: 160, 2) == (tall ? "white" : "red"))
        }
    }
}
