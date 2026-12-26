#if DEBUG
import AppKit

/// Exercise the real view off-screen. This needs neither a screen stream nor input monitoring.
@MainActor
func checkSelection() {
    let frame = CGRect(x: 0, y: 0, width: 1100, height: 760)
    let container = SelectionPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let surface = SelectionSurface(frame: frame, displayOrigin: CGPoint(x: -1100, y: 200),
                                   windows: [], mode: .area, options: CaptureOptions(), key: nil)
    container.contentView = surface
    surface.layoutSubtreeIfNeeded()
    let toolbar = surface.subviews[0]
    func verify(_ result: Bool, _ message: String) {
        if !result { print("Selection failed: " + message); exit(1) }
    }
    func hit(_ p: CGPoint) -> NSView? {
        surface.hitTest(surface.convert(p, to: surface.superview))
    }

    let start = CGPoint(x: 130, y: 110)
    let end = CGPoint(x: 670, y: 430)
    verify(toolbar.frame.width > 200 && toolbar.frame.height > 40, "initial toolbar size")
    verify(hit(start) === surface, "mouse down missed the canvas")
    surface.begin(at: start)
    surface.drag(to: end, flags: [])
    verify(toolbar.isHidden, "toolbar obstructs drag")
    verify(surface.rect == CGRect(x: 130, y: 110, width: 540, height: 320), "incorrect live rectangle")
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1100, pixelsHigh: 760,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    surface.draw(frame)
    NSGraphicsContext.restoreGraphicsState()
    let inside = bitmap.colorAt(x: 300, y: 400)!.alphaComponent
    let outside = bitmap.colorAt(x: 20, y: 400)!.alphaComponent
    verify(inside > 0 && inside < 0.1 && outside > 0.4, "missing visible selection or transparent hole")
    surface.end(at: end, flags: [])
    verify(!toolbar.isHidden, "toolbar did not return")
    verify(toolbar.frame.width > 350 && toolbar.frame.height > 40, "toolbar size")
    let button = CGPoint(x: toolbar.frame.maxX - 85, y: toolbar.frame.maxY - 29)
    verify(hit(button) !== surface && hit(button) != nil, "toolbar hit")
    let middle = CGPoint(x: 320, y: 280)
    verify(hit(middle) === surface, "selection interior")
    surface.begin(at: middle)
    surface.end(at: CGPoint(x: 420, y: 300), flags: [])
    verify(surface.rect == CGRect(x: 230, y: 130, width: 540, height: 320), "move")
    surface.begin(at: CGPoint(x: 770, y: 450))
    surface.end(at: CGPoint(x: 880, y: 700), flags: [])
    verify(surface.rect == CGRect(x: 230, y: 130, width: 650, height: 570), "resize across toolbar")
    surface.begin(at: CGPoint(x: 1050, y: 500))
    surface.end(at: CGPoint(x: 850, y: 200), flags: [.shift])
    verify(surface.rect == CGRect(x: 850, y: 300, width: 200, height: 200), "reverse square")
    surface.begin(at: CGPoint(x: 852, y: 350))
    surface.end(at: CGPoint(x: 650, y: 440), flags: [])
    verify(surface.rect == CGRect(x: 650, y: 300, width: 400, height: 200), "left edge")
    surface.aspect = .locked(to: surface.rect.size)
    surface.begin(at: CGPoint(x: 920, y: 498))
    surface.end(at: CGPoint(x: 920, y: 420), flags: [])
    verify(surface.rect == CGRect(x: 730, y: 300, width: 240, height: 120), "locked bottom edge")
    for width: CGFloat in [320, 360, 460, 640, 800, 960] {
        let screen = CGRect(x: 0, y: 0, width: width, height: 480)
        let narrow = SelectionSurface(frame: screen, displayOrigin: .zero, windows: [], mode: .area,
                                      options: CaptureOptions(), key: nil, displayScale: 2)
        let controls = narrow.subviews[0]
        verify(screen.contains(controls.frame), "initial controls outside the display")
        narrow.begin(at: CGPoint(x: 18, y: 45))
        narrow.end(at: CGPoint(x: width - 34, y: 337), flags: [])
        verify(screen.contains(controls.frame), "selection controls outside the display")
        verify(!narrow.rect.intersects(controls.frame), "controls obscure the bottom edge")
    }

    let key = "test-selection-\(UUID().uuidString)"
    UserDefaults.standard.set(NSStringFromRect(surface.rect), forKey: key)
    let restored = SelectionSurface(frame: frame, displayOrigin: .zero, windows: [], mode: .area,
                                    options: CaptureOptions(), key: key)
    UserDefaults.standard.removeObject(forKey: key)
    container.contentView = restored
    verify(restored.rect == surface.rect, "last selection was not restored")
    verify(container.initialFirstResponder === restored, "a dimension field took focus")
    container.makeFirstResponder(container.initialFirstResponder)
    restored.layoutSubtreeIfNeeded()
    let controls = restored.subviews[0]
    verify(controls.frame.width > 350 && controls.frame.height > 40, "restored controls collapsed")
    print("Selection surface passed")
    exit(0)
}
#endif
