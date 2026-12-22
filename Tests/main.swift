import Foundation
import Media
func equal<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) {
    precondition(a == b, "Line \(line): \(a) != \(b)")
}

struct TimelineTests {
    func testCutAcrossSpeeds() {
        var timeline = Timeline(duration: 10)
        timeline.apply(.speed(2), to: 2..<8)
        equal(timeline.duration, 7)
        timeline.apply(.cut, to: 1..<4)
        equal(timeline.clips, [
            Clip(start: 0, length: 1), Clip(start: 6, length: 2, rate: 2), Clip(start: 8, length: 2)
        ])
        timeline.apply(.trim, to: 0.5..<2.5)
        equal(timeline.duration, 2)
        equal(timeline.clips.last?.length, 0.5)
    }

    func testNonDestructiveReorder() {
        var timeline = Timeline(duration: 4)
        timeline.apply(.cut, to: 0..<4)
        equal(timeline.duration, 4)
        timeline.apply(.moveToEnd, to: 0..<1)
        equal(timeline.clips.map(\.start), [1, 0])
        timeline.apply(.duplicate, to: 3..<4)
        equal(timeline.duration, 5)
        timeline.apply(.moveToStart, to: 4..<5)
        equal(timeline.clips, [Clip(start: 0, length: 4), Clip(start: 0, length: 1)])
    }
}

TimelineTests().testCutAcrossSpeeds()
TimelineTests().testNonDestructiveReorder()
print("Timeline checks passed")
