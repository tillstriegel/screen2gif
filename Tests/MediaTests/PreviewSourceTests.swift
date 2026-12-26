import Testing
@testable import Studio
import Media

struct PreviewSourceTests {
    @Test func previewFramesMapBackThroughTheSelectionAndPlaybackDirection() {
        let cases: [(ExportDirection, [Int])] = [
            (.forward, [0, 1, 2, 3]),
            (.reverse, [3, 2, 1, 0]),
            (.bounce, [0, 1, 2, 3, 2, 1])
        ]
        for (direction, order) in cases {
            let source = PreviewSource(start: 2.75, samples: 4, fps: 12, direction: direction)
            for (frame, sample) in order.enumerated() {
                #expect(source.time(for: frame, count: order.count) == 2.75 + Double(sample) / 12)
            }
            #expect(source.time(for: -1, count: order.count) == nil)
            #expect(source.time(for: order.count, count: order.count) == nil)
            #expect(source.time(for: 0, count: order.count - 1) == nil)
        }
    }

    @Test func shortBouncesHaveNoReturnTrip() {
        for count in 1...2 {
            let source = PreviewSource(start: 0.125, samples: count, fps: 50, direction: .bounce)
            #expect(source.time(for: 0, count: count) == 0.125)
            #expect(source.time(for: count, count: count) == nil)
        }
    }

    @Test func invalidSavedFrameCountsCannotOverflowOnTheReturnTrip() {
        let invalid = PreviewSource(start: 0, samples: Int.max, fps: 12, direction: .bounce)
        #expect(invalid.time(for: 0, count: 10) == nil)
        #expect(invalid.time(for: 0, count: Int.max) == nil)
    }
}
