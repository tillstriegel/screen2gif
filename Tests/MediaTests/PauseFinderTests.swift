import AVFoundation
import Testing
@testable import Media
@testable import Studio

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

    @Test func thePreviewMatchesTheFinalCutAndIncludesTheActionOnBothSides() throws {
        var timeline = Timeline(duration: 16)
        timeline.setAnnotation(caption, during: 7..<12)
        let project = Project(id: UUID(), title: "Test", created: .now, size: CGSize(width: 160, height: 90),
                              seconds: 16, timeline: timeline)
        let edits = PauseEdits(pauses: [1..<5, 8..<12], keeping: 1)
        #expect(edits.cuts == [1.5..<4.5, 8.5..<11.5])
        #expect(edits.saved == 6)
        #expect(edits.position(1) == 1)
        #expect(edits.position(7) == 4)
        #expect(edits.position(9) == 5.5)
        #expect(edits.position(16) == 10)
        let preview = try #require(edits.preview(project, around: 8..<12))
        #expect(preview.timeline.duration == 2.5)
        #expect(preview.timeline.clips.map(\.start) == [7.25, 11.5])
        #expect(preview.timeline.annotations.first?.ranges == [0..<1.75])
        let original = try #require(PauseEdits(pauses: [], keeping: 0).preview(project, around: 8..<12))
        #expect(original.timeline.duration == 5.5)
        #expect(original.timeline.clips.map(\.start) == [7.25])
        #expect(project.timeline == timeline)
    }

    @Test func onlyCheckedAndVisiblePausesAreShortened() {
        let first = 0.2..<2.5
        let last = 3.0..<7.5
        let pauses = [first, last]
        var choices = PauseChoices()
        #expect(choices.selection(in: pauses).edits.cuts.count == 2)
        choices.skipped.insert(first)
        #expect(choices.selection(in: pauses).edits.cuts == [3.5..<7.0])
        choices.skipped = [last]
        #expect(choices.selection(in: pauses).edits.cuts == [0.7..<2.0])
        choices.minimum = 3
        #expect(choices.selection(in: pauses).visible == [last])
        #expect(choices.selection(in: pauses).edits.cuts.isEmpty)
        choices.skipped.removeAll()
        choices.keep = 0.5
        #expect(choices.selection(in: pauses).edits.cuts == [3.25..<7.25])
    }

    @Test func severalCutsCanShareAClipOrSpanRepeatedSections() throws {
        var timeline = Timeline(duration: 6)
        timeline.setAnnotation(caption, during: 1..<2)
        timeline.apply(.duplicate, to: 0..<3)
        timeline.apply(.duplicate, to: 0..<6)
        #expect(timeline.annotations.first?.ranges == [1..<2, 4..<5, 7..<8, 10..<11])

        let cuts = [0..<0.5, 1.25..<1.75, 2.5..<3.5, 6.0..<9, 11.5..<12, 13..<14.5]
        var edited = try #require(timeline.removing(cuts))
        #expect(edited.duration == 8)
        #expect(edited.clips.map(\.start) == [0.5, 1.75, 0.5, 0, 3, 5.5])
        #expect(edited.annotations.first?.ranges == [0.5..<1, 2..<3, 5..<6])
        edited.apply(.moveToEnd, to: 0..<1.5)
        #expect(edited.annotations.first?.ranges == [0.5..<1.5, 3.5..<4.5, 7..<7.5])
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
