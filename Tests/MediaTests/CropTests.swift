import CoreGraphics
import Media
import Testing
@testable import Studio

struct CropTests {
    private let landscape = CGSize(width: 1920, height: 1080)

    @Test func dragEachSideWithoutMovingTheOppositeSide() {
        let frame = CGRect(x: 10, y: 30, width: 300, height: 200)
        let old = CGRect(x: 40, y: 60, width: 200, height: 100)
        let cases: [(CGPoint, CGRect)] = [
            (CGPoint(x: 42, y: 90), CGRect(x: 100, y: 60, width: 140, height: 100)),
            (CGPoint(x: 238, y: 120), CGRect(x: 40, y: 60, width: 60, height: 100)),
            (CGPoint(x: 90, y: 62), CGRect(x: 40, y: 130, width: 200, height: 30)),
            (CGPoint(x: 190, y: 162), CGRect(x: 40, y: 60, width: 200, height: 70))
        ]
        for (start, expected) in cases {
            #expect(Area.drag(previous: old, from: start, to: CGPoint(x: 100, y: 130), in: frame) == expected)
        }
    }

    @Test func lockedSideKeepsTheCenterAndStaysInsideTheFrame() {
        let bounds = CGRect(x: 10, y: 30, width: 300, height: 200)
        let old = CGRect(x: 40, y: 60, width: 200, height: 100)
        let right = Area.drag(previous: old, from: CGPoint(x: 240, y: 110), to: CGPoint(x: 100, y: 45),
                              in: bounds, ratio: 2)
        #expect(right == CGRect(x: 40, y: 95, width: 60, height: 30))
        let bottom = Area.drag(previous: old, from: CGPoint(x: 90, y: 160), to: CGPoint(x: 800, y: 270),
                               in: bounds, ratio: 2)
        #expect(bottom == CGRect(x: 10, y: 60, width: 300, height: 150))
    }

    @Test func presetsKeepTheCenterAndScaleWhenSwitchingFormats() throws {
        let portrait = try #require(FrameAspect.presets.first { $0.title == "9:16" })
        let wide = try #require(FrameAspect.presets.first { $0.title == "16:9" })
        let full = CGRect(origin: .zero, size: landscape)
        let tall = portrait.adjusted(full, in: landscape)
        #expect(tall == CGRect(x: 656, y: 0, width: 608, height: 1080))
        #expect(wide.adjusted(tall, in: landscape) == full)
        let half = CGRect(x: 480, y: 270, width: 960, height: 540)
        let narrow = portrait.adjusted(half, in: landscape)
        #expect(narrow == CGRect(x: 808, y: 270, width: 304, height: 540))
        #expect(wide.adjusted(narrow, in: landscape) == half)
        #expect(FrameAspect.free.adjusted(half, in: landscape) == half)
    }

    @Test func repeatedPixelEditsKeepTheOriginalRatio() {
        var size = landscape
        let lock = FrameAspect.locked(to: size)
        for _ in 0..<640 { size = lock.resizing(size, \.width, to: size.width - 1) }
        #expect(size == CGSize(width: 1280, height: 720))
        let smaller = lock.resizing(size, \.height, to: 360)
        #expect(smaller == CGSize(width: 640, height: 360))
        #expect(FrameAspect.free.resizing(smaller, \.width, to: 480) == CGSize(width: 480, height: 360))
    }

    @Test func aLockedCornerUsesTheNearestPixelOnEitherSide() {
        let bounds = CGRect(origin: .zero, size: landscape)
        let old = CGRect(x: 200, y: 200, width: 160, height: 90)
        let forward = Area.drag(previous: old, from: CGPoint(x: 360, y: 290),
                                to: CGPoint(x: 400, y: 500), in: bounds, ratio: 16.0 / 9)
        #expect(forward == CGRect(x: 200, y: 200, width: 200, height: 113))
        let backward = Area.drag(previous: old, from: CGPoint(x: 200, y: 200),
                                 to: CGPoint(x: 158, y: 30), in: bounds, ratio: 16.0 / 9)
        #expect(backward == CGRect(x: 158, y: 176, width: 202, height: 114))
        let small = Area.drag(previous: old, from: CGPoint(x: 360, y: 290),
                              to: CGPoint(x: 318, y: 300), in: bounds, ratio: 16.0 / 9)
        #expect(small == CGRect(x: 200, y: 200, width: 118, height: 66))
    }
}
