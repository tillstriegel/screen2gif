import Foundation
import Media
import Testing
@testable import Studio

struct MarkupDragTests {
    private let viewport = CGRect(x: 40, y: 30, width: 440, height: 240)
    private let size = CGSize(width: 720, height: 360)

    @Test(arguments: Annotation.Kind.allCases)
    func clickNearCropEdgeStaysInsideTheVisibleArea(_ kind: Annotation.Kind) throws {
        let start = CGPoint(x: 475, y: 264)
        let drag = try #require(MarkupDrag(session: MarkupSession(tool: kind), marks: [], point: start,
                                            viewport: viewport, sourceSize: size, scale: 0.5))
        let mark = drag.update(at: start)
        #expect(viewport.contains(mark.bounds))
        #expect(mark.isValid)
    }

    @Test func aStepKeepsItsNumberAndStaysRoundWhenDrawnOrResized() throws {
        let start = CGPoint(x: 85, y: 126)
        let session = MarkupSession(tool: .step, color: .blue, stepNumber: 23)
        let draw = try #require(MarkupDrag(session: session, marks: [], point: start, viewport: viewport,
                                           sourceSize: size, scale: 0.5))
        let mark = draw.update(at: CGPoint(x: 310, y: 91))
        #expect(mark.stepNumber == 23)
        #expect(mark.bounds == CGRect(x: 85, y: 30, width: 96, height: 96))
        #expect(!mark.contains(mark.bounds.origin, tolerance: 9))
        #expect(mark.contains(CGPoint(x: 133, y: 78), tolerance: 9))
        let selection = MarkupSession(tool: nil, selected: mark.id)
        for (index, handle) in mark.handles.enumerated() {
            let drag = try #require(MarkupDrag(session: selection, marks: [mark], point: handle, viewport: viewport,
                                               sourceSize: size, scale: 1))
            let resized = drag.update(at: CGPoint(x: 156, y: 98))
            #expect(resized.handles.contains(mark.handles[(index + 2) % 4]))
            #expect(resized.bounds.width == resized.bounds.height)
            #expect(resized.stepNumber == 23)
        }
    }

    @Test func tinyMarksCanStillMoveAndUseTheNearestHandle() throws {
        let mark = Annotation(kind: .step, from: CGPoint(x: 60, y: 60), to: CGPoint(x: 70, y: 70),
                              color: .mint, text: "8")
        let select = MarkupSession(tool: nil, selected: mark.id)
        let drag = try #require(MarkupDrag(session: select, marks: [mark], point: CGPoint(x: 65, y: 65),
                                           viewport: viewport, sourceSize: size, scale: 0.2))
        #expect(drag.update(at: CGPoint(x: 80, y: 90)).bounds == mark.bounds.offsetBy(dx: 15, dy: 25))
        #expect(mark.handle(at: CGPoint(x: 68, y: 69), tolerance: 45) == 2)
    }

    @Test func stepNumbersFollowTheHighestNumberEvenWhenEarlierStepsAreHidden() {
        var timeline = Timeline(duration: 4)
        #expect(timeline.nextStepNumber == 1)
        for number in [1, 2, 8, 4, 3] {
            let mark = Annotation(kind: .step, from: .zero, to: CGPoint(x: 60, y: 60), color: .blue,
                                  text: String(number))
            timeline.setAnnotation(mark, during: 1..<2)
        }
        #expect(timeline.nextStepNumber == 9)
        timeline.setAnnotation(Annotation(kind: .step, from: .zero, to: CGPoint(x: 60, y: 60),
                                          color: .red, text: "999"))
        #expect(timeline.nextStepNumber == 5)
    }

    @Test func hitTestingRespectsTheArrowAndStackingOrder() throws {
        let cover = Annotation(kind: .cover, from: viewport.origin, to: CGPoint(x: 420, y: 240), color: .white)
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 80, y: 60), to: CGPoint(x: 180, y: 160), color: .red)
        let marks = [cover, arrow]
        func hit(_ point: CGPoint) -> Annotation? {
            MarkupDrag(session: MarkupSession(tool: nil), marks: marks, point: point,
                       viewport: viewport, sourceSize: size, scale: 1)?.original
        }
        #expect(hit(CGPoint(x: 124, y: 102)) == arrow)
        #expect(hit(CGPoint(x: 80, y: 140)) == cover)
        #expect(hit(CGPoint(x: 460, y: 250)) == nil)
    }

    @Test func movingAndResizingNeverInvertsAnArrowOrLosesTheOppositeCorner() throws {
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 260, y: 50), to: CGPoint(x: 70, y: 140), color: .red)
        let moved = arrow.moved(dx: -200, dy: 500, in: size)
        #expect(moved.to == CGPoint(x: 0, y: 360))
        #expect(moved.from == CGPoint(x: 190, y: 270))
        let box = Annotation(kind: .highlight, from: arrow.from, to: arrow.to, color: .yellow)
        for corner in box.handles.indices {
            let start = box.handles[corner]
            let session = MarkupSession(tool: nil, selected: box.id)
            let drag = try #require(MarkupDrag(session: session, marks: [box], point: start,
                                                viewport: viewport, sourceSize: size, scale: 1))
            #expect(drag.update(at: start) == box)
            let updated = drag.update(at: CGPoint(x: 230, y: 80))
            #expect(updated.handles.contains(box.handles[(corner + 2) % 4]))
        }
    }

    @Test func timingHandlesCannotCrossANeighborOrCollapseTheMark() throws {
        let ranges = [0.5..<1.0, 2.0..<4.0, 5.0..<5.5]
        func drag(_ time: Double) throws -> MarkTimingDrag {
            try #require(MarkTimingDrag(ranges: ranges, time: time, duration: 7, margin: 0.1))
        }
        #expect(try drag(2.05).range(after: -20) == 1..<4)
        #expect(try drag(2.05).range(after: 20) == 3.99..<4)
        #expect(try drag(3.96).range(after: 20) == 2..<5)
        #expect(try drag(3.96).range(after: -20) == 2..<2.01)
        #expect(try drag(3).range(after: 3) == 3..<5)
        #expect(try drag(3).range(after: -3) == 1..<3)
        #expect(MarkTimingDrag(ranges: ranges, time: 6, duration: 7, margin: 0.1) == nil)
    }

    @Test func movingOneOccurrenceLeavesTheOtherOneInPlace() throws {
        let mark = Annotation(kind: .cover, from: .zero, to: CGPoint(x: 140, y: 30), color: .white)
        var timeline = Timeline(duration: 5)
        timeline.setAnnotation(mark, during: 1..<2)
        timeline.apply(.duplicate, to: 0..<3)
        timeline.setTiming(3.5..<4.5, for: mark.id, at: 1)
        #expect(timeline.annotations.first?.ranges == [1..<2, 3.5..<4.5])
        let moved = timeline
        timeline.setTiming(1..<4, for: mark.id, at: 0)
        timeline.setTiming(2..<2, for: mark.id, at: 1)
        timeline.setTiming(1..<3, for: mark.id, at: 3)
        #expect(timeline == moved)
    }

    @Test @MainActor func rulerTicksStayReadableFromSubsecondsToHours() {
        #expect(TimelineRuler.interval(duration: 0.1, width: 600) == 0.01)
        #expect(TimelineRuler.interval(duration: 8, width: 600) == 1)
        #expect(TimelineRuler.interval(duration: 15, width: 600) == 2)
        #expect(TimelineRuler.interval(duration: 3600, width: 600) == 600)
        #expect(TimelineRuler.interval(duration: 3600, width: 1200) == 300)
    }
}
