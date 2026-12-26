import AVFoundation
import Testing
@testable import Media

struct PauseFinderTests {
    private let caption = Annotation(kind: .caption, from: CGPoint(x: 10, y: 8), to: CGPoint(x: 70, y: 25),
                                     color: .white, text: "Next")

    @Test func aSingleFrameChangeAndEveryEditBoundaryBreakTheHold() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        let plain = try #require(context.makeImage())
        context.setFillColor(gray: 0, alpha: 1)
        // Align the change to a full H.264 block in top-left coordinates.
        context.fill(CGRect(x: 112, y: 10, width: 16, height: 16))
        let clicked = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: 160, height: 90, fps: 10, realTime: false)
        for i in 0..<80 { try await writer.appendWhenReady(i == 25 || i >= 50 ? clicked : plain) }
        try await writer.finish()

        var timeline = Timeline(duration: 8)
        let pauses = try await PauseFinder.find(in: url, timeline: timeline)
        #expect(pauses == [0..<2.5, 2.6..<5, 5..<8])
        timeline.crop = CGRect(x: 0, y: 0, width: 80, height: 90)
        let still = try await PauseFinder.find(in: url, timeline: timeline)
        #expect(still == [0..<8])
        timeline.split(at: 2)
        timeline.setAnnotation(caption, during: 3..<5.5)
        let edited = try await PauseFinder.find(in: url, timeline: timeline)
        #expect(edited == [0..<2, 3..<5.5, 5.5..<8])

        let task = Task {
            try await PauseFinder.find(in: url, timeline: timeline) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func batchedCutsKeepTheOriginalCoordinatesAndMarkTiming() throws {
        var timeline = Timeline(duration: 12)
        timeline.apply(.speed(2), to: 4..<8)
        timeline.setAnnotation(caption, during: 2..<9)
        timeline.crop = CGRect(x: 4, y: 2, width: 100, height: 60)
        let edited = try #require(timeline.removing([1..<3, 4.5..<5, 6..<8]))
        #expect(edited.duration == 5.5)
        #expect(edited.crop == timeline.crop)
        #expect(edited.clips.map(\.start) == [0, 3, 4, 6, 10])
        #expect(edited.clips.map(\.rate) == [1, 1, 2, 2, 1])
        #expect(edited.annotations.first?.ranges == [1..<4.5])
        #expect(timeline.duration == 10)
        #expect(timeline.removing([0..<10]) == nil)
        #expect(timeline.removing([1..<4, 2..<5]) == nil)
        #expect(timeline.removing([7..<8, 1..<2]) == nil)
        #expect(timeline.removing([3..<11]) == nil)
        #expect(timeline.removing([]) == nil)
    }
}
