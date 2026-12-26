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
}
