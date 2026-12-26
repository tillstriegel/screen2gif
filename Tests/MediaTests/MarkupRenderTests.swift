import AVFoundation
import Foundation
import Testing
@testable import Media

struct MarkupRenderTests {
    private let size = CGSize(width: 320, height: 180)
    private let crop = CGRect(x: 40, y: 10, width: 240, height: 160)
    private let output = CGSize(width: 120, height: 80)
    private let cover = Annotation(kind: .cover, from: CGPoint(x: 180.5, y: 82.4),
                                   to: CGPoint(x: 100.3, y: 30.25), color: .black)

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return Array(UnsafeBufferPointer(start: data, count: 4))
    }

    @Test func aCoverReachesTheOuterPixelsOfAFractionalCrop() throws {
        let layer = try AnnotationRenderer.image([cover], crop: crop, size: output)
        for (x, y) in [(30, 10), (70, 10), (70, 36), (30, 36)] {
            let rgba = try pixel(layer, x, y)
            #expect(rgba[3] == 255)
            #expect(rgba[1] < 30)
        }
        for (x, y) in [(29, 10), (71, 10), (70, 37), (30, 9)] {
            let rgba = try pixel(layer, x, y)
            #expect(rgba[3] == 0)
        }
    }

    @Test func reducingToOneThirdKeepsThinLines() async throws {
        // A one-pixel vertical line every three pixels should become gray.
        // Sampling just the center column turns the screen almost white.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(data: nil, width: 240, height: 120, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
        context.setFillColor(gray: 1, alpha: 1)
        for x in stride(from: 1, to: 240, by: 3) {
            context.fill(CGRect(x: x, y: 0, width: 1, height: 120))
        }
        let image = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: 240, height: 120, fps: 10, realTime: false)
        for _ in 0..<4 { try await writer.appendWhenReady(image) }
        try await writer.finish()
        var settings = ExportSettings()
        settings.width = 80
        settings.fps = 10
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            for video in [false, true] {
                let file = try await Export.prepare(source: url, size: CGSize(width: 240, height: 120),
                                                    timeline: Timeline(duration: 0.4), settings: settings,
                                                    video: video, engine: engine)
                let first: CGImage
                if video {
                    let movie = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
                    first = try await movie.image(at: .zero).image
                } else {
                    first = try await GIFFrames(url: file.url).image(at: 0)
                }
                let intensity = try pixel(first, 40, 20)[0]
                #expect((50...125).contains(intensity), "Engine \(engine), video \(video)")
            }
        }
    }

    @Test func frameBoundariesRoundOutForCoversOnly() throws {
        var timeline = Timeline(duration: 2)
        timeline.setAnnotation(cover, during: 0.35..<1.22)
        timeline.setAnnotation(Annotation(kind: .highlight, from: cover.from, to: cover.to, color: .red),
                               during: 0.35..<1.22)
        #expect(timeline.annotations[0].frameRanges(fps: 10, count: 20) == [3..<13])
        #expect(timeline.annotations[1].frameRanges(fps: 10, count: 20) == [4..<13])
        timeline.setAnnotation(cover, during: 0.3..<1.2)
        #expect(timeline.annotations[0].frameRanges(fps: 10, count: 20) == [3..<12])
    }

    @Test func everyExportedFrameHonorsTheCoverAcrossACut() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: source, width: 320, height: 180, fps: 10, realTime: false)
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let image = try #require(context.makeImage())
        for _ in 0..<24 { try await writer.appendWhenReady(image) }
        try await writer.finish()

        var timeline = Timeline(duration: 2.4)
        timeline.apply(.cut, to: 0.8..<1.2)
        timeline.setAnnotation(cover, during: 0.35..<1.22)
        timeline.crop = crop
        var settings = ExportSettings()
        settings.width = Int(output.width)
        settings.fps = 10
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            for video in [false, true] {
                var progress: [MediaProgress] = []
                let file = try await Export.prepare(source: source, size: size, timeline: timeline,
                                                    settings: settings, video: video, engine: engine) {
                    progress.append($0)
                }
                let fractions = progress.compactMap(\.fraction)
                #expect(fractions == fractions.sorted())
                #expect(fractions.last == 1)
                if engine == .ffmpeg && !video {
                    #expect(fractions.contains(0.5))
                    #expect(progress.first?.title != progress.last?.title)
                }
                let gif = video ? nil : try await GIFFrames(url: file.url)
                let movie = video ? AVAssetImageGenerator(asset: AVURLAsset(url: file.url)) : nil
                movie?.requestedTimeToleranceBefore = .zero
                movie?.requestedTimeToleranceAfter = .zero
                if let gif { try #require(gif.delays.count == 20) }
                var hidden: [Int] = []
                for index in 0..<20 {
                    let frame: CGImage
                    if let movie {
                        frame = try await movie.image(at: CMTime(value: Int64(index), timescale: 10)).image
                    } else {
                        frame = try await #require(gif).image(at: index)
                    }
                    let inside = try pixel(frame, 50, 20)
                    let outside = try pixel(frame, 50, 60)
                    if inside[1] < 60 { hidden.append(index) }
                    #expect(outside[1] > 200)
                }
                #expect(hidden == Array(3..<13), "Engine \(engine), video \(video)")
            }
        }
    }
}
