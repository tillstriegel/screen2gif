import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import Media

struct ImageImportTests {
    private var engines: [MediaEngine] {
        FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
    }

    private func image(_ index: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors: [CGColor] = [
            CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1),
            CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        ]
        context.setFillColor(colors[index % 3])
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        return try #require(context.makeImage())
    }

    private func check(_ input: [URL], durations: [Double], fps: Int = 10) async throws {
        for engine in engines {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: url) }
            try await ImportMedia.convert(input, to: url, imageFPS: fps, engine: engine)
            let movie = try await MovieComposition(source: url)
            let output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            var times: [Double] = []
            var channels: [Int] = []
            try await movie.readSamples(from: output) { next in
                while let sample = try await next() {
                    let buffer = try #require(sample.imageBuffer)
                    try #require(CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess)
                    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                    let data = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
                    channels.append(data[2] > 170 ? 0 : data[1] > 170 ? 1 : 2)
                    times.append(sample.presentationTimeStamp.seconds)
                }
            }
            #expect(channels == durations.indices.map { $0 % 3 })
            #expect(times.count == durations.count)
            var cursor = 0.0
            let expected = durations.map { duration in
                defer { cursor += duration }
                return cursor
            }
            #expect(zip(times, expected).allSatisfy { abs($0 - $1) < 0.000001 })
            #expect(abs(movie.duration.seconds - cursor) < 0.000001)
        }
    }

    @Test func aSequenceKeepsEveryPictureOnceAtTheChosenRate() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (1...12).map { number in
            let type: UTType = number.isMultiple(of: 2) ? .jpeg : .png
            let url = folder.appendingPathComponent("Frame \(number)").appendingPathExtension(for: type)
            let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(target, try image(number - 1), nil)
            try #require(CGImageDestinationFinalize(target))
            return url
        }
        try await check(files.reversed(), durations: Array(repeating: 1.0 / 29, count: 12), fps: 29)
        try await check(files.reversed(), durations: Array(repeating: 1.0 / 2, count: 12), fps: 2)
    }

    @Test func gifFramesKeepShortFlashesAndTheLastHold() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let delays = [0.01, 0.02, 0.05, 0.02, 0.03, 0.07, 0.02, 1.51]
        let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                                  delays.count, nil))
        for (index, delay) in delays.enumerated() {
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
            CGImageDestinationAddImage(target, try image(index), properties as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(target))
        try await check([url], durations: delays)
    }
}
