import AVFoundation
import AppKit
import Foundation
import Testing
@testable import Media
@testable import Studio

struct RecordingTests {
    private let files = FileManager.default
    private var folder: URL { files.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    @Test func recordingDimensionsUseDisplayScaleAndKeepTheLongEdgeAtTheLimit() {
        var options = CaptureOptions()
        let points = CGSize(width: 481, height: 271)
        #expect(options.pixelSize(for: points, displayScale: 2) == CGSize(width: 480, height: 270))
        options.retina = true
        #expect(options.pixelSize(for: points, displayScale: 2) == CGSize(width: 962, height: 542))
        #expect(options.pixelSize(for: points, displayScale: 1) == CGSize(width: 480, height: 270))
        let result = options.pixelSize(for: CGSize(width: 2215, height: 900), displayScale: 2)
        #expect(result == CGSize(width: 4096, height: 1664))
        let tall = options.pixelSize(for: CGSize(width: 1080, height: 4320), displayScale: 2)
        #expect(tall == CGSize(width: 1024, height: 4096))
    }

    @Test func recordingSizesUsePixelsAndFitInsideTheCurrentDisplay() throws {
        let screen = CGSize(width: 1280, height: 800)
        var options = CaptureOptions()
        let fullHD = CGSize(width: 1920, height: 1080)
        let standard = CaptureSize.choices(in: screen, options: options, displayScale: 2)
        #expect(!standard.contains { $0.pixels == fullHD })
        options.retina = true
        let retina = CaptureSize.choices(in: screen, options: options, displayScale: 2)
        let size = try #require(retina.first { $0.pixels == fullHD })
        #expect(size.centered(on: .zero, in: screen) == CGRect(x: 160, y: 130, width: 960, height: 540))
        let edge = CGRect(x: 1220, y: 750, width: 48, height: 42)
        #expect(size.centered(on: edge, in: screen) == CGRect(x: 320, y: 260, width: 960, height: 540))
        for scale: CGFloat in [1, 1.5, 2] {
            for choice in CaptureSize.choices(in: screen, options: options, displayScale: scale) {
                let area = choice.centered(on: edge, in: screen)
                #expect(CGRect(origin: .zero, size: screen).contains(area))
                #expect(options.pixelSize(for: area.size, displayScale: scale) == choice.pixels)
            }
        }
    }

    @Test func pinnedAreasKeepTheirLocationOnOneDisplay() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let first = CGRect(x: 4, y: 10, width: 640, height: 360)
        let second = first.offsetBy(dx: 720, dy: 80)
        var pins = AreaPins(display: "left", defaults: defaults)
        for rect in [first, second, first, .zero, first.offsetBy(dx: -10, dy: 0)] {
            pins.pin(rect, in: bounds)
        }
        var saved = AreaPins(display: "left", defaults: defaults)
        #expect(saved.areas == [second, first])
        #expect(AreaPins(display: "right", defaults: defaults).areas.isEmpty)
        saved.remove(second)
        #expect(AreaPins(display: "left", defaults: defaults).areas == [first])
    }

    @Test @MainActor func cancelSelectionWhileWaitingForScreenAccess() async {
        let notices = NotificationCenter()
        let session = CaptureSession(notifications: notices)
        session.phase = .selecting
        session.stop()
        #expect(session.phase == .idle)

        session.phase = .selecting
        notices.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(session.phase == .idle)
        #expect(!session.pausedForSleep)
    }

    @Test @MainActor func sleepPausesRecordingUntilAnExplicitResume() async {
        let notices = NotificationCenter()
        let session = CaptureSession(notifications: notices)
        func notify(_ name: Notification.Name) async {
            notices.post(name: name, object: nil)
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
        session.phase = .countdown
        await notify(NSWorkspace.screensDidSleepNotification)
        #expect(session.phase == .idle)
        session.phase = .recording
        await notify(NSWorkspace.willSleepNotification)
        #expect(session.phase == .paused)
        #expect(session.pausedForSleep)
        await notify(NSWorkspace.screensDidSleepNotification)
        await notify(NSWorkspace.didWakeNotification)
        #expect(session.phase == .paused)
        session.pause()
        #expect(session.phase == .recording)
        #expect(!session.pausedForSleep)
        session.pause()
        await notify(NSWorkspace.screensDidSleepNotification)
        #expect(session.phase == .paused)
        #expect(!session.pausedForSleep)
        session.phase = .finishing
        await notify(NSWorkspace.willSleepNotification)
        #expect(session.phase == .finishing)
    }

    @Test @MainActor func discardingRequiresAChoiceAndKeepsThePreviousPauseState() async {
        let notices = NotificationCenter()
        let session = CaptureSession(notifications: notices)
        session.askToDiscard(restart: true)
        #expect(session.discardRequest == nil)
        session.phase = .recording
        session.askToDiscard(restart: true)
        #expect(session.phase == .paused && session.discardRequest?.restart == true)
        session.askToDiscard(restart: false)
        session.pause()
        #expect(session.phase == .paused && session.discardRequest?.restart == true)
        session.keepTake()
        #expect(session.phase == .recording && session.discardRequest == nil)
        session.pause()
        session.askToDiscard(restart: false)
        #expect(session.discardRequest?.restart == false)
        session.keepTake()
        #expect(session.phase == .paused && session.discardRequest == nil)
        session.pause()
        session.askToDiscard(restart: true)
        notices.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        session.keepTake()
        #expect(session.discardRequest == nil && session.pausedForSleep)
        #expect(session.phase == .paused)
    }

    @Test func checkStorageBeforeCaptureAndOncePerActiveSecond() throws {
        var sizes: [Int?] = [nil, 800_000_000, 63_000_000]
        var storage = RecordingSpace { sizes.removeFirst() }
        let unknownReading = try storage.check(at: 0)
        let unknown = try #require(unknownReading)
        #expect(!unknown.isLow && unknown.summary == nil)
        #expect(try storage.check(at: 0.8) == nil)
        let normalReading = try storage.check(at: 1.01)
        let normal = try #require(normalReading)
        #expect(normal.free == 800_000_000 && !normal.isLow)
        #expect(try storage.check(at: 1.99) == nil)
        #expect(sizes.count == 1)
        #expect(throws: MediaError.self) { try storage.check(at: 2) }
        var full = RecordingSpace { 0 }
        #expect(throws: MediaError.self) { try full.check(at: 0) }
    }

    @Test(arguments: [10, 15, 20, 24, 25, 30, 50, 60])
    func lowSpaceStopsRecordingBeforeAnotherLargeWriteFillsTheDisk(fps: Int) throws {
        var free = 190_000_000
        var disk = RecordingSpace { free }
        try disk.check(at: 0)
        // A separate writer consumes 200 MB per second.
        for frame in 1...fps {
            free = max(0, 190_000_000 - 200_000_000 * frame / fps)
            do {
                try disk.check(at: Double(frame) / Double(fps))
            } catch is MediaError {
                #expect(free > 0 && free < 64_000_000)
                return
            }
        }
        Issue.record("The recording did not stop.")
    }

    @Test func storageShowsTheGrowingMovieAndWarnsBeforeStopping() throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: movie) }
        var sizes = [500_000_000, 499_999_999, 64_000_000, 63_999_999]
        var disk = RecordingSpace(movie: movie) { sizes.removeFirst() }
        let startReading = try disk.check(at: 0)
        let start = try #require(startReading)
        #expect(!start.isLow && start.written == nil)
        try Data(count: 4096).write(to: movie)
        let firstReading = try disk.check(at: 1)
        let first = try #require(firstReading)
        #expect(first.isLow && first.written == 4096)
        #expect(first.summary?.contains("Movie") == true && first.summary?.contains("free") == true)
        try Data(count: 8192).write(to: movie)
        let secondReading = try disk.check(at: 2)
        let second = try #require(secondReading)
        #expect(second.isLow && second.written == 8192)
        #expect(throws: MediaError.self) { try disk.check(at: 3) }
    }

    @Test func diskUpdatesDuringPauseAndUsesRecordingTimeAgainOnResume() throws {
        var sizes = [800_000_000, 45_000_000, 30_000_000, 730_000_000, 50_000_000, 50_000_000]
        var disk = RecordingSpace { sizes.removeFirst() }
        try disk.check(at: 0)
        let pausedReading = try disk.check(at: 500.1, paused: true)
        let paused = try #require(pausedReading)
        #expect(paused.isLow)
        #expect(try disk.check(at: 500.9, paused: true) == nil)
        #expect(try disk.check(at: 501, paused: true)?.free == 30_000_000)
        let resumedReading = try disk.check(at: 0.6)
        let resumed = try #require(resumedReading)
        #expect(!resumed.isLow)
        #expect(try disk.check(at: 513, paused: true)?.isLow == true)
        #expect(throws: MediaError.self) { try disk.check(at: 0.8) }
        #expect(sizes.isEmpty)
    }

    @Test(arguments: [10, 15, 20, 24, 25, 30, 50, 60])
    func automaticStopIncludesExactlyTheRequestedFrames(fps: Int) {
        var clock = RecordingClock(fps: fps, duration: 5)
        var indices: [Int64] = []
        var times: [Double] = []
        for i in 0...6 * fps {
            if let time = clock.tick(at: 30 + Double(i) / Double(fps), append: { index in
                indices.append(index)
                return true
            }) {
                times.append(time)
            }
        }
        #expect(clock.finished)
        #expect(indices == Array(0..<Int64(5 * fps)))
        #expect(times.count == 26)
        #expect(times.last == 5)
    }

    @Test func pauseAndBackPressureDoNotCountAsRecordedTime() {
        var clock = RecordingClock(fps: 10, duration: 2)
        #expect(clock.tick(at: 0) { _ in false } == nil)
        #expect(clock.tick(at: 0.8) { $0 == 0 } == 0.1)
        #expect(clock.tick(at: 0.82) { _ in Issue.record("Duplicate frame"); return true } == nil)
        #expect(clock.tick(at: 1.2) { $0 == 4 } == 0.5)
        clock.setPaused(true)
        #expect(clock.tick(at: 100) { _ in Issue.record("Paused frame"); return true } == nil)
        clock.setPaused(false)
        #expect(clock.tick(at: 105) { $0 == 5 } == 0.6)
        #expect(clock.tick(at: 107) { _ in false } == nil)
        #expect(!clock.finished)
        #expect(clock.tick(at: 108) { $0 == 19 } == 2)
        #expect(clock.finished)
    }

    @Test func splitsFollowAcceptedFramesBetweenDisplayUpdates() {
        var clock = RecordingClock(fps: 60, duration: 0)
        #expect(clock.recordedDuration == 0)
        _ = clock.tick(at: 100) { $0 == 0 }
        #expect(clock.tick(at: 100.05) { $0 == 3 } == nil)
        #expect(clock.recordedDuration == 4.0 / 60)
        _ = clock.tick(at: 100.1) { _ in false }
        #expect(clock.recordedDuration == 4.0 / 60)
        clock.setPaused(true)
        _ = clock.tick(at: 900) { _ in true }
        #expect(clock.recordedDuration == 4.0 / 60)
        clock.setPaused(false)
        _ = clock.tick(at: 1000) { $0 == 4 }
        #expect(clock.recordedDuration == 5.0 / 60)
    }

    @Test func recordingSplitsSurviveInterruptionAndIgnoreEmptyClips() throws {
        let root = folder
        defer { try? files.removeItem(at: root) }
        var recording: RecordingDraft? = try RecordingDraft.start(in: root)
        let url = try #require(recording?.movie)
        try Data([1]).write(to: url)
        for time in [0, 0.125, 0.125, 0.1, 0.25, Double.infinity, 0.5] {
            recording?.split(at: time)
        }
        #expect(recording?.splits == [0.125, 0.25, 0.5])
        recording?.undoSplit()
        recording?.split(at: 0.75)
        recording = nil
        let recovered = try #require(try RecordingDraft.unfinished(in: root).first)
        #expect(recovered.splits == [0.125, 0.25, 0.75])
        let timeline = Timeline(duration: 0.5, clipStarts: recovered.splits)
        #expect(timeline.clipRanges == [0..<0.125, 0.125..<0.25, 0.25..<0.5])
        #expect(timeline.clips.map(\.start) == [0, 0.125, 0.25])
        try recovered.discard()
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func activeAndDiscardedRecordingsStayOutOfRecovery() throws {
        let root = folder
        defer { try? files.removeItem(at: root) }
        var active: RecordingDraft? = try RecordingDraft.start(in: root)
        let url = try #require(active?.movie)
        try Data("unfinished".utf8).write(to: url)
        #expect(try RecordingDraft.unfinished(in: root).isEmpty)
        active = nil
        let pending = try RecordingDraft.unfinished(in: root)
        try #require(pending.count == 1)
        #expect(pending.first?.movie.resolvingSymlinksInPath() == url.resolvingSymlinksInPath())
        #expect(try RecordingDraft.unfinished(in: root).isEmpty)
        try pending.first?.discard()
        #expect(!files.fileExists(atPath: url.deletingLastPathComponent().path))
        #expect(try RecordingDraft.unfinished(in: root).isEmpty)
    }

    @Test func recoveryIgnoresOtherFilesAndLinks() throws {
        let root = folder
        defer { try? files.removeItem(at: root) }
        func createDraft() throws -> URL { try RecordingDraft.start(in: root).movie }
        let url = try createDraft()
        let other = root.appendingPathComponent("another.mov")
        try Data("other".utf8).write(to: other)
        try files.createSymbolicLink(at: url, withDestinationURL: other)
        let empty = try createDraft()
        try Data().write(to: empty)
        let folderLink = root.appendingPathComponent(UUID().uuidString)
        try files.createSymbolicLink(at: folderLink, withDestinationURL: root)
        #expect(try RecordingDraft.unfinished(in: root).isEmpty)
        #expect(try Data(contentsOf: other) == Data("other".utf8))
    }

    @Test func interruptedCapturesHavePlayableSectionsBeforeTheWriterFinishes() async throws {
        let root = folder
        let draft = try RecordingDraft.start(in: root)
        defer { try? files.removeItem(at: root) }
        let writer = try FrameWriter(url: draft.movie, width: 120, height: 80, fps: 10)
        let context = try #require(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        for _ in 0..<126 { try await writer.appendWhenReady(image) }
        let snapshot = root.appendingPathComponent("interrupted.mov")
        try files.copyItem(at: draft.movie, to: snapshot)
        try await writer.finish()

        let asset = AVURLAsset(url: snapshot)
        let duration = try await asset.load(.duration).seconds
        try #require(duration > 0 && duration < 12.6)
        let reader = AVAssetImageGenerator(asset: asset)
        let frame = try await reader.image(at: CMTime(seconds: duration - 0.1, preferredTimescale: 10))
        #expect(frame.image.width == 120)
        let full = try await AVURLAsset(url: draft.movie).load(.duration).seconds
        #expect(abs(full - 12.6) < 0.001)
    }
}
