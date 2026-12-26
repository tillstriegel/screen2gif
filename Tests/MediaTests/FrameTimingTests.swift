import AVFoundation
import Foundation
import ImageIO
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
    func resumingSkipsPausedImagesAndTime(imageBeforeResume: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 30)
        let frames = RecordingFrames(writer: writer, fps: 30, duration: 0)
        func record(at time: Double, through count: Int) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            let target = Double(count) / 30
            while frames.recordedDuration < target {
                _ = try frames.tick(at: time)
                if frames.recordedDuration < target {
                    try #require(ContinuousClock.now < deadline)
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
        }

        frames.receive(try solid(0xffff0000))
        try await record(at: 0, through: 1)
        try await record(at: 5.0 / 30, through: 6)
        frames.setPaused(true)
        frames.receive(try solid(0xff00ff00))
        #expect(try frames.tick(at: 1800) == nil)
        let blue = try solid(0xff0000ff)
        if imageBeforeResume { frames.receive(blue) }
        frames.setPaused(false)
        if !imageBeforeResume { frames.receive(blue) }
        try await record(at: 3600, through: 7)
        try await record(at: 3600 + 5.0 / 30, through: 12)
        try await frames.finish()

        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        try #require(abs(duration - 0.4) < 0.001)
        var settings = ExportSettings()
        settings.fps = 30
        let result = try await Export.prepare(source: url, size: CGSize(width: 160, height: 90),
                                              timeline: Timeline(duration: duration, clipStarts: [0.2]),
                                              settings: settings, engine: .builtIn)
        defer { result.discard() }
        let gif = try await GIFFrames(preview: result)
        try #require(gif.delays.count == 12)
        for i in gif.delays.indices {
            let image = try await gif.image(at: i)
            #expect(try channel(image) == (i < 6 ? 0 : 2))
        }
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

    @Test func aMissingPictureIsReadAgainButAHoldReusesThePreviousPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 10, realTime: false)
        try await writer.appendWhenReady(try solid(0xffff0000), at: 0)
        try await writer.appendWhenReady(try solid(0xff00ff00), at: 10)
        try await writer.appendWhenReady(try solid(0xff0000ff), at: 20)
        try await writer.finish()
        let movie = try await MovieComposition(source: url)
        let source = try FrameSource(movie: movie, crop: movie.bounds, fps: 10, frameBytes: 160 * 90 * 4)
        let start = CMTime(value: 999, timescale: 1000)
        let held = try await movie.checkedSample(nil, after: .zero, at: start, source: source)
        #expect(held == nil)

        // A seek can clip the red sample to 0.999 s. If the decoder then
        // skips green, the next request must still show green at 1.001 s.
        let time = CMTime(value: 1001, timescale: 1000)
        let recovered = try await movie.checkedSample(nil, after: start, at: time, source: source)
        let pixel = try #require(recovered?.imageBuffer)
        try #require(CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let bytes = try #require(CVPixelBufferGetBaseAddress(pixel)?.assumingMemoryBound(to: UInt8.self))
        #expect(bytes[0] < 60 && bytes[1] > 200 && bytes[2] < 60)
    }

    @Test func steppingInAnImportedMoviePreservesTheFirstFrames() async throws {
        guard FFmpeg.executable != nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try FFmpeg.run(["-f", "lavfi", "-i", "color=red:size=160x90:rate=60:duration=1",
                        "-c:v", "libx264", "-bf", "3", url.path])
        var timeline = Timeline(duration: 1)
        timeline.apply(.cut, to: 0.125..<0.5)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let stepper = movie.stepper
        let samples = try #require(SampleTimes(movie))
        for i in [0, 40, 2, 1, 58] {
            let last = CMTime(value: Int64(i), timescale: 60)
            #expect(samples.missedPicture(after: last, at: last + CMTime(value: 1, timescale: 60)))
            #expect(!samples.missedPicture(after: last, at: last + CMTime(value: 1, timescale: 120)))
        }
        let first = (0..<8).map { Double($0) / 60 }
        let second = (0...30).map { 0.125 + Double($0) / 60 }
        checkSteps(stepper, times: first + second)
    }

    private func writeColors(to url: URL, fps: Int, frames: Int) async throws {
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: fps, realTime: false)
        let colors = try [0xffff0000, 0xff00ff00, 0xff0000ff].map(solid)
        for i in 0..<frames { try await writer.appendWhenReady(colors[i % colors.count]) }
        try await writer.finish()
    }

    @Test func playbackOrderKeepsShortClipsAndCoverBoundaries() throws {
        let legacy = Data(#"{"width":960,"fps":15,"colors":128,"dither":"bayer","loop":0,"endPause":0,"targetMB":0}"#.utf8)
        var settings = try JSONDecoder().decode(ExportSettings.self, from: legacy)
        #expect(settings.direction == .forward)
        settings.direction = .bounce
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(ExportSettings.self, from: saved) == settings)
        for count in 1...2 {
            #expect(ExportDirection.bounce.frameCount(for: count) == count)
            #expect(ExportDirection.bounce.backwardFrames(in: count).isEmpty)
        }
        #expect(ExportDirection.reverse.refreshFrames(at: [2, 5], count: 8) == [3, 6])
        #expect(ExportDirection.bounce.refreshFrames(at: [2, 5], count: 8) == [2, 5, 10, 13])
        settings.fps = 25
        settings.endPause = 0.25
        #expect(settings.outputDuration(for: 0.58, format: .mp4) == 1.12)
        #expect(settings.outputDuration(for: 0.58) == 1.37)
        #expect(settings.outputDuration(for: 0.01) == 0.29)
    }

    @Test(arguments: [ExportDirection.reverse, .bounce])
    func exportsUseTheEditedFrameOrder(_ direction: ExportDirection) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 10, frames: 10)
        var timeline = Timeline(duration: 1)
        timeline.apply(.trim, to: 0.1..<0.6)
        let expected = direction == .reverse ? [2, 1, 0, 2, 1] : [1, 2, 0, 1, 2, 1, 0, 2]
        var settings = ExportSettings()
        settings.direction = direction
        settings.fps = 10
        settings.endPause = 0.25
        let size = CGSize(width: 160, height: 90)
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            let gif = try await Export.prepare(source: url, size: size, timeline: timeline,
                                               settings: settings, engine: engine)
            defer { gif.discard() }
            let frames = try await GIFFrames(url: gif.url)
            var actual: [Int] = []
            for index in frames.delays.indices {
                actual.append(try channel(await frames.image(at: index)))
            }
            #expect(actual == expected)
            let duration = Double(expected.count) / 10
            let gifDuration = frames.delays.reduce(0, +)
            #expect(abs(gifDuration - duration - 0.25) < 0.001)
            let mp4 = try await Export.prepare(source: url, size: size, timeline: timeline, settings: settings,
                                               format: .mp4, engine: engine)
            defer { mp4.discard() }
            let movie = AVURLAsset(url: mp4.url)
            let length = try await movie.load(.duration).seconds
            #expect(abs(length - duration) < 0.001)
            let reader = AVAssetImageGenerator(asset: movie)
            reader.requestedTimeToleranceBefore = .zero
            reader.requestedTimeToleranceAfter = .zero
            actual = []
            for i in 0..<Int((length * 10).rounded()) {
                let frame = try await reader.image(at: CMTime(value: Int64(i), timescale: 10))
                actual.append(try channel(frame.image))
            }
            #expect(actual == expected)
        }
    }

    @Test func repeatingOneFrameFromAReorderedMovieKeepsItsPicture() async throws {
        guard FFmpeg.executable != nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let colors = folder.appendingPathComponent("colors.mov")
        let url = folder.appendingPathComponent("reordered.mp4")
        try await writeColors(to: colors, fps: 12, frames: 12)
        try FFmpeg.run(["-i", colors.path, "-c:v", "libx264", "-bf", "3",
                        "-x264-params", "b-adapt=0:scenecut=0", url.path])

        // Repeat the red frame just before the cut to green.
        var timeline = Timeline(duration: 1)
        timeline.apply(.trim, to: 0.25..<0.365)
        let length = timeline.duration
        timeline.apply(.duplicate, to: 0..<length)
        timeline.apply(.trim, to: 0..<(length + 1.0 / 12))
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let size = CGSize(width: 160, height: 90)
        var samples: [Int] = []
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 24, count: 5) { _, image in
            samples.append(try channel(image))
        }
        #expect(samples == [0, 0, 1, 0, 0])
        samples.removeAll()
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 24,
                                    count: 5, direction: .reverse) { _, image in
            samples.append(try channel(image))
        }
        #expect(samples == [0, 0, 1, 0, 0])
    }

    @Test func reversePlaybackContinuesAcrossDecodedBatches() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 247)
        let movie = try await MovieComposition(source: url)
        let size = CGSize(width: 160, height: 90)
        var samples: [Int] = []
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 30,
                                    count: 247, direction: .reverse) { index, image in
            #expect(index == samples.count)
            samples.append(try channel(image))
        }
        #expect(samples == (0..<247).reversed().map { $0 % 3 })
    }

    @Test func holdingOneFastFramePreservesTheNextPictureAndItsTiming() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 120, frames: 6)
        var timeline = Timeline(duration: 0.05)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let frame = try #require(movie.stepper.frameRange(at: 0.01))
        let range = timeline.holdFrame(frame, at: 0.01, adding: 1)
        let held = try #require(range)
        #expect(abs(timeline.duration - 1.05) < 1e-9)
        #expect(abs(held.upperBound - (1 + 2.0 / 120)) < 1e-9)
        let result = try await MovieComposition(source: url, timeline: timeline)
        let selection = try #require(result.stepper.frameRange(at: 0.7))
        #expect(abs(selection.lowerBound - frame.lowerBound) < 1e-9)
        #expect(abs(selection.upperBound - held.upperBound) < 1e-9)
        let crop = CGRect(x: 0, y: 0, width: 160, height: 90)
        var samples: [Int] = []
        try await result.videoFrames(crop: crop, size: crop.size, fps: 120, count: 126) { _, image in
            samples.append(try channel(image))
        }
        #expect(samples == [0] + Array(repeating: 1, count: 121) + [2, 0, 1, 2])
    }

    @Test func samplingAFastSourceDoesNotBorrowTheFollowingPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 120, frames: 480)
        var timeline = Timeline(duration: 4)
        timeline.split(at: 343.0 / 120)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let crop = CGRect(x: 6, y: 4, width: 148, height: 82)
        var colors: [Int] = []
        try await movie.videoFrames(crop: crop, size: crop.size, fps: 30, count: 120,
                                    direction: .reverse) { _, image in
            colors.append(try channel(image))
        }
        #expect(colors == (0..<120).reversed().map { ($0 * 4) % 3 })
    }

    @Test func aLongCutAndABackwardJumpRestartOnTheRightPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 10, frames: 40)
        var timeline = Timeline(duration: 4)
        timeline.apply(.cut, to: 0.25..<3.35)
        timeline.apply(.duplicate, to: 0..<0.25)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let crop = CGRect(x: 0, y: 0, width: 160, height: 90)
        var colors: [Int] = []
        try await movie.videoFrames(crop: crop, size: crop.size, fps: 20, count: 23) { _, image in
            colors.append(try channel(image))
        }
        let first = [0, 0, 1, 1, 2]
        let last = (67..<80).map { ($0 / 2) % 3 }
        #expect(colors == first + first + last)
    }

    @Test func currentFrameUsesTheEditedPlayheadIncludingBothEnds() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 12, frames: 12)
        var timeline = Timeline(duration: 1)
        timeline.apply(.moveToStart, to: (4.0 / 12)..<(7.0 / 12))
        timeline.apply(.speed(2), to: 0..<0.25)
        let stills = try await MovieComposition(source: url, timeline: timeline).stills
        let reader = stills.generator(maximumSize: CGSize(width: 80, height: 45))
        // A 60,000 Hz seek with one tick of tolerance crosses this boundary.
        let before = 1.0 / 24 - 0.000005
        let points = [0.0, before, 1.0 / 24, 2.0 / 24, 0.125, 0.125 + 1.0 / 12, timeline.duration]
        for (time, color) in zip(points, [1, 1, 2, 0, 0, 1, 2]) {
            let request = try #require(stills.time(at: time))
            let small = try await reader.image(at: request).image
            #expect(try channel(small) == color, "Filmstrip time \(time)")
            let data = try await Export.png(source: url, timeline: timeline, at: time)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(try channel(image) == color, "Edited time \(time)")
        }
    }

    @Test func mappedFramesChooseTheRightSideOfEveryCut() throws {
        var timeline = Timeline(duration: 1)
        timeline.apply(.duplicate, to: 0.1..<0.3)
        timeline.apply(.speed(2), to: 0.3..<0.5)
        timeline.apply(.moveToStart, to: 0.65..<0.75)
        let edits = ClipIndex(timeline)
        #expect(edits.ranges.count > 3)
        #expect(edits.index(at: 0, forward: false) == nil)
        #expect(edits.index(at: timeline.duration) == nil)
        #expect(edits.index(at: .nan) == nil)
        for (i, range) in edits.ranges.enumerated() {
            let clip = timeline.clips[i]
            #expect(edits.index(at: range.lowerBound) == i)
            #expect(edits.index(at: range.upperBound, forward: false) == i)
            let middle = (range.lowerBound + range.upperBound) / 2
            let source = try #require(edits.sourceFrame(at: middle))
            #expect(abs(source - (clip.start + clip.length / 2)) < 1e-7)
        }
        let last = try #require(edits.sourceFrame(at: timeline.duration))
        let clip = try #require(timeline.clips.last)
        #expect(last < clip.start + clip.length)
    }

    @Test func frameSelectionUsesEditedSampleTimesAndClockBoundaries() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 120, frames: 60)
        var timeline = Timeline(duration: 0.5)
        timeline.split(at: 0.1 + 0.2)
        #expect(timeline.clipRange(at: 0.3) == timeline.clipRanges[1])
        let stepper = try await MovieComposition(source: url, timeline: timeline).stepper
        let frame = try #require(stepper.frameRange(at: 0.3))
        #expect(abs(frame.lowerBound - 0.3) < 1e-9)
        #expect(abs(frame.upperBound - 37.0 / 120) < 1e-9)
        #expect(stepper.boundary(from: 0.3, forward: true) == 0.5)
        #expect(stepper.frameRange(at: -1) == nil)
        #expect(stepper.frameRange(at: 0.6) == nil)
        timeline.apply(.speed(16), to: 0..<0.5)
        let fast = try await MovieComposition(source: url, timeline: timeline).stepper
        let fastFrame = try #require(fast.frameRange(at: 0.0007))
        #expect(abs(fastFrame.lowerBound - 1.0 / 1920) < 1e-9)
        #expect(abs(fastFrame.upperBound - 2.0 / 1920) < 1e-9)
    }

    @Test func seekingToTheLastTickOfAHoldDoesNotShowTheNextPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 6)
        var timeline = Timeline(duration: 0.2)
        let range = timeline.holdFrame(0..<(1.0 / 30), at: 0, adding: 60)
        let end = try #require(range).upperBound
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let reader = AVAssetImageGenerator(asset: movie.asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        let last = end - 1 / Double(MovieComposition.editTimeScale)
        let before = try await reader.image(at: movie.stepper.playbackTime(at: last))
        let after = try await reader.image(at: movie.stepper.playbackTime(at: end))
        #expect(try channel(before.image) == 0)
        #expect(try channel(after.image) == 1)
    }

    @Test func seekingJustBeforeAFrameBoundaryKeepsThePreviousPicture() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 6)
        let movie = try await MovieComposition(source: url)
        let reader = AVAssetImageGenerator(asset: movie.asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        let next = 1.0 / 30
        let before = try await reader.image(at: movie.stepper.playbackTime(at: next - 0.00001))
        let after = try await reader.image(at: movie.stepper.playbackTime(at: next))
        #expect(try channel(before.image) == 0)
        #expect(try channel(after.image) == 1)
    }

    @Test func steppingShowsTheIntendedPixelsAtFractionalSpeeds() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 30)
        var timeline = Timeline(duration: 1)
        timeline.apply(.speed(0.75), to: 0..<1)
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let reader = AVAssetImageGenerator(asset: movie.asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        var position = 0.0
        for index in 0..<30 {
            let frame = try await reader.image(at: movie.stepper.playbackTime(at: position))
            #expect(try channel(frame.image) == index % 3)
            position = movie.stepper.step(from: position, forward: true)
        }

        timeline.apply(.trim, to: 0..<(1.0 / 22.5))
        for _ in 0..<7 { timeline.apply(.duplicate, to: 0..<timeline.duration) }
        let manyCuts = try await MovieComposition(source: url, timeline: timeline)
        let actual = try await manyCuts.asset.load(.duration).seconds
        #expect(abs(actual - timeline.duration) < 1 / 60_000.0)
    }

    @Test func aFractionalClipDurationKeepsTheLastFrameOnTime() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 12)
        var timeline = Timeline(duration: 0.4)
        timeline.apply(.speed(0.75), to: 0..<(4.0 / 30))
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let size = CGSize(width: 160, height: 90)
        var samples: [Int] = []
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 15, count: 3) { _, image in
            samples.append(try channel(image))
        }
        // At 2/15 seconds the fourth source frame starts. It must be red.
        #expect(samples == [0, 1, 0])
    }

    @Test func fastMotionIncludesTheFrameAtARoundedSampleBoundary() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 12, frames: 48)
        var timeline = Timeline(duration: 4)
        timeline.apply(.speed(12), to: 1.5..<(67.0 / 30))
        let movie = try await MovieComposition(source: url, timeline: timeline)
        let size = CGSize(width: 160, height: 90)
        var samples: [Int] = []
        try await movie.videoFrames(crop: CGRect(origin: .zero, size: size), size: size, fps: 24, count: 38) { _, image in
            samples.append(try channel(image))
        }
        // At 37/24 seconds the source is exactly at 2 seconds, frame 24.
        #expect(samples.last == 0)
    }

    @Test func fullSizeMovieUsesTheSameFrameCountAsItsGIF() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 8, frames: 5)
        let size = CGSize(width: 160, height: 90)
        // 0.58 seconds at 25 fps is exactly 14.5 frames, even though
        // multiplying the two as floating-point numbers rounds it down.
        for (duration, fps, expected) in [(0.625, 5, 3), (0.58, 25, 15)] {
            let timeline = Timeline(duration: duration)
            var settings = ExportSettings()
            settings.fps = fps
            let movie = try await Export.prepare(source: url, size: size, timeline: timeline,
                                                 settings: settings, format: .mp4, engine: .builtIn)
            let gif = try await Export.prepare(source: url, size: size, timeline: timeline,
                                               settings: settings, engine: .builtIn)
            defer {
                movie.discard()
                gif.discard()
            }
            let frames = try await GIFFrames(url: gif.url)
            let seconds = try await AVURLAsset(url: movie.url).load(.duration).seconds
            #expect(frames.delays.count == expected)
            #expect(abs(seconds - frames.delays.reduce(0, +)) < 0.0001)
        }
    }

    @Test func aCutBesideASpeedChangeDoesNotDelayTheNextFrame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeColors(to: url, fps: 30, frames: 30)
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
        for (start, end) in zip(times, times.dropFirst()) {
            for time in [start, (start + end) / 2, end - 0.000002] {
                let selected = stepper.frameRange(at: time)
                #expect(abs((selected?.lowerBound ?? -1) - start) < 1e-9)
                #expect(abs((selected?.upperBound ?? -1) - end) < 1e-9)
            }
        }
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
