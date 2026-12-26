import AVFoundation
import Foundation
import Testing
@testable import Media
@testable import Studio

struct RecordingTests {
    private let files = FileManager.default
    private var folder: URL { files.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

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
