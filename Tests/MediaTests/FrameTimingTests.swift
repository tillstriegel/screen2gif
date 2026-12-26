import AVFoundation
import Foundation
import Testing
@testable import Media
@testable import Studio

struct FrameTimingTests {
    private func solid(_ bgra: UInt32) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        let status = CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, attributes, &buffer)
        try #require(status == kCVReturnSuccess)
        let pixel = try #require(buffer)
        try #require(CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(pixel))
        for y in 0..<90 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pixel))
            row.assumingMemoryBound(to: UInt32.self).update(repeating: bgra, count: 160)
        }
        return pixel
    }

    private func channel(_ image: CGImage) throws -> Int {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return try #require((0..<3).first { pixel[$0] > 200 })
    }

    @Test func stoppingWhilePausedKeepsTheLastVisibleScreen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 30)
        let frames = RecordingFrames(writer: writer, fps: 30, duration: 0)
        frames.receive(try solid(0xffff0000))
        let deadline = ContinuousClock.now + .seconds(5)
        while try frames.tick(at: 0) == nil {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        for i in 1...8 { _ = try frames.tick(at: Double(i) / 30) }
        frames.setPaused(true)
        frames.receive(try solid(0xff00ff00))
        #expect(try frames.tick(at: 50) == nil)
        try await frames.finish()

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 0.3) < 0.001)
        let reader = AVAssetImageGenerator(asset: asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        let last = try await reader.image(at: CMTime(value: 8, timescale: 30))
        #expect(try channel(last.image) == 0)
    }

    @Test(arguments: [false, true])
    func repeatedFramesStayAtTheirPresentationTimes(sparse: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: source, width: 160, height: 90, fps: 10, realTime: false)
        let colors = try [0xffff0000, 0xff00ff00, 0xff0000ff].map(solid)
        for i in 0..<30 {
            if sparse {
                if [0, 10, 20, 29].contains(i) {
                    try await writer.appendWhenReady(colors[i / 10], at: Int64(i))
                }
            } else {
                try await writer.appendWhenReady(colors[i / 10])
            }
        }
        try await writer.finish()

        var timeline = Timeline(duration: 3)
        timeline.apply(.speed(0.5), to: 1..<2)
        let holds = try await PauseFinder.find(in: source, timeline: timeline)
        #expect(holds == [1..<3])
        let stepper = try await MovieComposition(source: source, timeline: timeline).stepper
        let indices = sparse ? [0, 10, 20, 29] : Array(0..<30)
        let times = indices.map { index -> Double in
            let sourceTime = Double(index) / 10
            if index < 10 { return sourceTime }
            if index < 20 { return 1 + (sourceTime - 1) * 2 }
            return 1 + sourceTime
        } + [4]
        checkSteps(stepper, times: times)
        #expect(stepper.boundary(from: 1.5, forward: true) == 3)
        #expect(stepper.boundary(from: 1, forward: false) == 0)
        var settings = ExportSettings()
        settings.fps = 20
        let result = try await Export.prepare(source: source, size: CGSize(width: 160, height: 90),
                                              timeline: timeline, settings: settings, engine: .builtIn)
        let gif = try await GIFFrames(url: result.url)
        try #require(gif.delays.count == 80)
        var changes: [Int] = []
        var previous: Int?
        for i in gif.delays.indices {
            let color = try channel(await gif.image(at: i))
            if color != previous {
                changes.append(i)
                previous = color
            }
        }
        #expect(changes == [0, 20, 60])
    }

    @Test func steppingInAnImportedMoviePreservesTheFirstFrames() async throws {
        guard FFmpeg.executable != nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try FFmpeg.run(["-f", "lavfi", "-i", "color=red:size=160x90:rate=60:duration=1",
                        "-c:v", "libx264", "-bf", "3", url.path])
        var timeline = Timeline(duration: 1)
        timeline.apply(.cut, to: 0.125..<0.5)
        let stepper = try await MovieComposition(source: url, timeline: timeline).stepper
        let first = (0..<8).map { Double($0) / 60 }
        let second = (0...30).map { 0.125 + Double($0) / 60 }
        checkSteps(stepper, times: first + second)
    }

    @Test func steppingShowsTheIntendedPixelsAtFractionalSpeeds() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 30, realTime: false)
        let colors = try [0xffff0000, 0xff00ff00, 0xff0000ff].map(solid)
        for i in 0..<30 { try await writer.appendWhenReady(colors[i % 3]) }
        try await writer.finish()
        var timeline = Timeline(duration: 1)
        timeline.apply(.speed(0.75), to: 0..<1)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let reader = AVAssetImageGenerator(asset: movie.asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        var position = 0.0
        for index in 0..<30 {
            let frame = try await reader.image(at: position.frameTime)
            #expect(try channel(frame.image) == index % 3)
            position = movie.stepper.step(from: position, forward: true)
        }

        timeline.apply(.trim, to: 0..<(1.0 / 22.5))
        for _ in 0..<7 { timeline.apply(.duplicate, to: 0..<timeline.duration) }
        let manyCuts = try await MovieComposition(source: url, timeline: timeline)
        let actual = try await manyCuts.asset.load(.duration).seconds
        #expect(abs(actual - timeline.duration) < 1 / 60_000.0)
    }

    @Test func aCutBesideASpeedChangeDoesNotDelayTheNextFrame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 30, realTime: false)
        let colors = try [0xffff0000, 0xff00ff00, 0xff0000ff].map(solid)
        for i in 0..<30 { try await writer.appendWhenReady(colors[i % 3]) }
        try await writer.finish()
        var timeline = Timeline(duration: 1)
        timeline.apply(.speed(1.5), to: 0.185..<0.95)
        timeline.apply(.moveToStart, to: 0.051..<0.163)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let size = CGSize(width: 160, height: 90)
        var samples: [Int] = []
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 30, count: 6) { _, image in
            samples.append(try channel(image))
        }
        // The sixth frame is just past the moved section. It must still be blue.
        #expect(samples == [1, 2, 0, 1, 0, 2])
    }

    private func checkSteps(_ stepper: FrameStepper, times: [Double]) {
        var position = 0.0
        for expected in times.dropFirst() {
            position = stepper.step(from: position, forward: true)
            #expect(abs(position - expected) < 0.000001)
        }
        for expected in times.reversed().dropFirst() {
            position = stepper.step(from: position, forward: false)
            #expect(abs(position - expected) < 0.000001)
        }
    }
}
