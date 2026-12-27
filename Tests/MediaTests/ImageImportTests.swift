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
            try await checkMovie(url, durations: durations)
        }
        if input.count == 1 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: url) }
            try await ImportMedia.convertImage(Data(contentsOf: input[0]), to: url)
            try await checkMovie(url, durations: durations)
        }
    }

    private func checkMovie(_ url: URL, durations: [Double]) async throws {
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

    @Test(arguments: [UTType.png, .tiff, .jpeg])
    func aPastedStillProducesOneTwoSecondPicture(type: UTType) async throws {
        let data = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try image(0), nil)
        try #require(CGImageDestinationFinalize(writer))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ImportMedia.convertImage(data as Data, to: url)
        try await checkMovie(url, durations: [2])
    }

    @Test func invalidImageDataDoesNotCreateAMovie() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: MediaError.self) {
            try await ImportMedia.convertImage(Data("Not a picture".utf8), to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func animatedPNGsKeepTheirTimingAndStayOutOfStillSequences() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let animated = folder.appendingPathComponent("animation.png")
        let still = folder.appendingPathComponent("still.png")
        let delays = [0.025, 0.125, 0.375, 0.4]
        for (url, count) in [(animated, delays.count), (still, 1)] {
            let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString,
                                                                     count, nil))
            for index in 0..<count {
                let info = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delays[index]]]
                CGImageDestinationAddImage(target, try image(index), info as CFDictionary)
            }
            try #require(CGImageDestinationFinalize(target))
        }
        let groups = try await ImportMedia.groups([still, animated, still], combineImages: true)
        #expect(groups == [[still, still], [animated]])
        try await check([animated], durations: delays)
    }

    @Test func animatedWebPUsesMillisecondDelays() async throws {
        // A lossless 24 fps WebP with red, green and blue frames. ImageIO can
        // decode this format but cannot create the test file on every Mac.
        let fixture = """
        UklGRsYAAABXRUJQVlA4WAoAAAACAAAAnwAAWQAAQU5JTQYAAAD/////AQBBTk1GLgAAAAAAAAAA
        AJ8AAFkAACkAAAJWUDhMFgAAAC+fQBYABxD1j/6HAUgI//8rEf1PDQJBTk1GLgAAAAAAAAAAAJ8A
        AFkAACoAAABWUDhMFgAAAC+fQBYAB9D/yP6HAUgI//8rEf1PDQJBTk1GLgAAAAAAAAAAAJ8AAFkA
        ACkAAABWUDhMFgAAAC+fQBYABxDR//6HAUgI//8rEf1PDQI=
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".webp")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try #require(Data(base64Encoded: fixture, options: .ignoreUnknownCharacters))
        try data.write(to: url)
        try await check([url], durations: [0.041, 0.042, 0.041])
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
        try await check(files.reversed(), durations: Array(repeating: 1.0 / 50, count: 12), fps: 50)
        try await check(files.reversed(), durations: Array(repeating: 1.0 / 2, count: 12), fps: 2)
    }

    @Test func aFolderOpensAsOneOrderedSequenceWithoutFollowingLinksOrSubfolders() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let nested = folder.appendingPathComponent("Nested.png", isDirectory: true)
        try files.createDirectory(at: nested, withIntermediateDirectories: false)
        for (number, color) in [(10, 2), (1, 0), (2, 1)] {
            let type: UTType = color == 0 ? .jpeg : .png
            let url = folder.appendingPathComponent("Frame \(number)").appendingPathExtension(for: type)
            let writer = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(writer, try image(color), nil)
            try #require(CGImageDestinationFinalize(writer))
        }
        let still = folder.appendingPathComponent("Frame 2.png")
        try files.copyItem(at: still, to: nested.appendingPathComponent("Frame 4.png"))
        try files.copyItem(at: still, to: folder.appendingPathComponent(".hidden.png"))
        try files.createSymbolicLink(at: folder.appendingPathComponent("Frame 3.png"), withDestinationURL: still)
        try Data("Notes".utf8).write(to: folder.appendingPathComponent("Read me.txt"))
        let bare = URL(fileURLWithPath: folder.path, isDirectory: false)
        let groups = try await ImportMedia.groups([still, bare, still, folder], combineImages: true)
        #expect(groups == [[still, still], [bare], [folder]])
        for input in [folder, bare] {
            let output = folder.appendingPathComponent("result.mov")
            defer { try? files.removeItem(at: output) }
            try await ImportMedia.convert([input], to: output, imageFPS: 50, engine: .builtIn)
            try await checkMovie(output, durations: [0.02, 0.02, 0.02])
        }
    }

    @Test func emptyFoldersPackagesAndAnimationsGiveActionableErrors() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let output = folder.appendingPathComponent("result.mov")
        func reject(_ item: URL, contains reason: String) async throws {
            do {
                try await ImportMedia.convert([item], to: output, imageFPS: 15, engine: .builtIn)
                Issue.record("Unexpectedly imported \(item.lastPathComponent)")
            } catch let error as MediaError {
                #expect(error.localizedDescription.localizedCaseInsensitiveContains(reason))
            }
            #expect(!files.fileExists(atPath: output.path))
        }
        try await reject(folder, contains: "no images")
        let package = folder.appendingPathComponent("Demo.app", isDirectory: true)
        try files.createDirectory(at: package, withIntermediateDirectories: false)
        let link = folder.appendingPathComponent("Alias", isDirectory: true)
        try files.createSymbolicLink(at: link, withDestinationURL: package)
        let still = package.appendingPathComponent("Icon.png")
        let writer = try #require(CGImageDestinationCreateWithURL(still as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, try image(1), nil)
        try #require(CGImageDestinationFinalize(writer))
        try await reject(package, contains: "folder")
        try await reject(link, contains: "folder")
        let animation = folder.appendingPathComponent("Intro.png")
        let target = try #require(CGImageDestinationCreateWithURL(animation as CFURL, UTType.png.identifier as CFString, 2, nil))
        for index in 0..<2 {
            let info = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.3]]
            CGImageDestinationAddImage(target, try image(index), info as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(target))
        try await reject(folder, contains: "Intro.png")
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
