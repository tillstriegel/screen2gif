import AppKit

let folder = URL(fileURLWithPath: ".build/AppIcon.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let pixels = base * density
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        let scale = CGFloat(pixels) / 1024
        context.scaleBy(x: scale, y: scale)
        let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 188, yRadius: 188)
        let top = NSColor(srgbRed: 0.07, green: 0.81, blue: 0.66, alpha: 1)
        let bottom = NSColor(srgbRed: 0, green: 0.31, blue: 0.35, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 68)
        NSColor.white.setStroke()
        for i in 0..<4 {
            context.saveGState()
            context.translateBy(x: 512, y: 512)
            context.rotate(by: CGFloat(i) * .pi / 2)
            let corner = NSBezierPath()
            corner.move(to: CGPoint(x: 105, y: 248))
            corner.line(to: CGPoint(x: 170, y: 248))
            corner.curve(to: CGPoint(x: 248, y: 170), controlPoint1: CGPoint(x: 216, y: 248),
                         controlPoint2: CGPoint(x: 248, y: 216))
            corner.line(to: CGPoint(x: 248, y: 105))
            corner.lineWidth = 62
            corner.lineCapStyle = .round
            corner.stroke()
            context.restoreGState()
        }
        let play = NSBezierPath()
        play.move(to: CGPoint(x: 437, y: 638))
        play.line(to: CGPoint(x: 644, y: 512))
        play.line(to: CGPoint(x: 437, y: 386))
        play.close()
        play.lineJoinStyle = .round
        play.lineWidth = 54
        play.stroke()
        NSColor.white.setFill()
        play.fill()
        NSGraphicsContext.current = nil
        let suffix = density == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            folder.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}
