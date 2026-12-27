import CoreGraphics
import Testing
@testable import Studio

struct PreviewZoomTests {
    private let source = CGRect(x: 140, y: 80, width: 1920, height: 1080)
    private let size = CGSize(width: 480, height: 270)

    @Test func fitAndActualPixelsRespectTheDisplay() {
        var zoom = PreviewZoom()
        #expect(zoom.viewport(in: source, available: size, displayScale: 2) == source)
        zoom.scale = 1
        zoom.center = CGPoint(x: source.midX, y: source.midY)
        let retina = zoom.viewport(in: source, available: size, displayScale: 2)
        #expect(retina == CGRect(x: 620, y: 350, width: 960, height: 540))
        let standard = zoom.viewport(in: source, available: size, displayScale: 1)
        #expect(standard == CGRect(x: 860, y: 485, width: 480, height: 270))
    }

    @Test func magnificationKeepsThePointerOnTheSameSourcePixel() {
        var zoom = PreviewZoom()
        let mouse = CGPoint(x: 60, y: 110)
        zoom.magnify(by: 4, at: mouse, in: source, pointsPerPixel: 0.25, displayScale: 2, fit: 0.5)
        let visible = zoom.viewport(in: source, available: size, displayScale: 2)
        #expect(visible.minX + mouse.x == source.minX + mouse.x * 4)
        #expect(visible.minY + mouse.y == source.minY + mouse.y * 4)
        zoom.magnify(by: 0.2, at: mouse, in: visible, pointsPerPixel: 1, displayScale: 2, fit: 0.5)
        #expect(zoom == PreviewZoom())
    }

    @Test func slowScrollingAccumulatesAndStopsAtTheCrop() {
        var zoom = PreviewZoom(scale: 8, center: CGPoint(x: source.minX, y: source.maxY))
        func area() -> CGRect { zoom.viewport(in: source, available: size, displayScale: 2) }
        let edge = area()
        #expect(edge.minX == source.minX && edge.maxY == source.maxY)
        for _ in 0..<4 {
            zoom.pan(from: zoom.center, by: CGSize(width: -1, height: 1), in: source,
                     visible: edge.size, pointsPerPixel: 4)
        }
        #expect(area() == edge.offsetBy(dx: 1, dy: -1))
        zoom.pan(from: zoom.center, by: CGSize(width: -20_000, height: 20_000), in: source,
                 visible: edge.size, pointsPerPixel: 4)
        #expect(area().maxX == source.maxX && area().minY == source.minY)
    }

    @Test func canInspectOneAxisWithoutMovingTheOther() {
        let zoom = PreviewZoom(scale: 2, center: CGPoint(x: -10, y: 4000))
        let short = CGRect(x: 200, y: 300, width: 540, height: 41)
        let visible = zoom.viewport(in: short, available: size, displayScale: 2)
        #expect(visible == CGRect(x: 200, y: 300, width: 480, height: 41))
    }
}
