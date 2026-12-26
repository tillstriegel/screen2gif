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
}
