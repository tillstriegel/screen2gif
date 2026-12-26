import CoreGraphics
import CoreText
import Foundation

extension Annotation.Color {
    public var cgColor: CGColor {
        switch self {
        case .black: CGColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
        case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        case .red: CGColor(srgbRed: 1, green: 0.28, blue: 0.25, alpha: 1)
        case .yellow: CGColor(srgbRed: 1, green: 0.8, blue: 0.13, alpha: 1)
        case .mint: CGColor(srgbRed: 0.11, green: 0.91, blue: 0.71, alpha: 1)
        case .blue: CGColor(srgbRed: 0.12, green: 0.36, blue: 0.88, alpha: 1)
        }
    }

    public var contrast: CGColor {
        self == .black || self == .blue ? Self.white.cgColor : Self.black.cgColor
    }
}

/// The editor, thumbnails and both encoders share top-left source coordinates.
public enum AnnotationRenderer {
    public static func image(_ marks: [Annotation], crop: CGRect, size: CGSize,
                             over background: CGImage? = nil) throws -> CGImage {
        guard crop.width > 0, crop.height > 0, size.width >= 1, size.height >= 1,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw MediaError("Cannot draw the markup. Try a smaller output size.")
        }
        let pixels = CGSize(width: context.width, height: context.height)
        try render(marks, crop: crop, size: pixels, over: background, in: context)
        guard let image = context.makeImage() else { throw MediaError("Cannot render the markup.") }
        return image
    }

    static func render(_ marks: [Annotation], crop: CGRect, size: CGSize, over background: CGImage?,
                       in context: CGContext) throws {
        let canvas = CGRect(origin: .zero, size: size)
        if let background { context.draw(background, in: canvas) }
        else { context.clear(canvas) }
        guard !marks.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setBlendMode(.normal)
        context.translateBy(x: 0, y: canvas.height)
        context.scaleBy(x: 1, y: -1)
        guard marks.allSatisfy(\.isValid) else { throw MediaError("Check the markup before exporting.") }
        draw(marks, crop: crop, size: canvas.size, in: context)
    }

    /// Draw in a context that already has its origin at the top left.
    public static func draw(_ marks: [Annotation], crop: CGRect, size: CGSize, in context: CGContext) {
        guard !crop.isEmpty, size.width > 0, size.height > 0 else { return }
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        context.scaleBy(x: size.width / crop.width, y: size.height / crop.height)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        let spotlights = marks.filter { $0.dimsBackground && $0.isValid && $0.bounds.intersects(crop) }
        if !spotlights.isEmpty {
            context.saveGState()
            // Clip out each window separately so overlapping highlights
            // stay bright. Draw the shade once, beneath every mark.
            for mark in spotlights {
                context.addRect(crop)
                context.addPath(highlight(mark.bounds).path)
                context.clip(using: .evenOdd)
            }
            context.setFillColor(gray: 0, alpha: 0.55)
            context.fill(crop)
            context.restoreGState()
        }
        for mark in marks where mark.isValid {
            context.saveGState()
            draw(mark, in: context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    private static func highlight(_ rect: CGRect) -> (path: CGPath, thickness: CGFloat) {
        let thickness = max(1, min(9, min(rect.width, rect.height) * 0.085))
        let radius = min(14, min(rect.width, rect.height) * 0.2)
        let path = CGPath(roundedRect: rect.insetBy(dx: thickness / 2, dy: thickness / 2),
                          cornerWidth: radius, cornerHeight: radius, transform: nil)
        return (path, thickness)
    }

    private static func draw(_ mark: Annotation, in context: CGContext) {
        let rect = mark.bounds
        context.setFillColor(mark.color.cgColor)
        switch mark.kind {
        case .cover:
            // Fill every output pixel touched by the rectangle, including edges
            // that fall between pixels after a crop or a change of scale.
            context.setShouldAntialias(false)
            let pixels = context.convertToDeviceSpace(rect).integral
            context.fill(context.convertToUserSpace(pixels))
        case .highlight:
            let (path, thickness) = highlight(rect)
            context.setStrokeColor(mark.color.contrast.copy(alpha: 0.55)!)
            context.addPath(path)
            context.setLineWidth(thickness * 1.45)
            context.strokePath()
            context.setStrokeColor(mark.color.cgColor)
            context.setLineWidth(thickness)
            context.addPath(path)
            context.strokePath()
        case .arrow:
            let dx = mark.to.x - mark.from.x, dy = mark.to.y - mark.from.y
            let length = hypot(dx, dy)
            let width = min(16, max(2, length * 0.055))
            let head = min(length * 0.6, width * 3.5)
            context.translateBy(x: mark.from.x, y: mark.from.y)
            context.rotate(by: atan2(dy, dx))
            context.setLineJoin(.round)
            context.setLineWidth(max(1, width * 0.22))
            context.setStrokeColor(mark.color.contrast.copy(alpha: 0.6)!)
            context.move(to: CGPoint(x: 0, y: -width / 2))
            context.addLine(to: CGPoint(x: length - head, y: -width / 2))
            context.addLine(to: CGPoint(x: length - head, y: -head * 0.58))
            context.addLine(to: CGPoint(x: length, y: 0))
            context.addLine(to: CGPoint(x: length - head, y: head * 0.58))
            context.addLine(to: CGPoint(x: length - head, y: width / 2))
            context.addLine(to: CGPoint(x: 0, y: width / 2))
            context.closePath()
            context.drawPath(using: .fillStroke)
        case .caption:
            let radius = min(14, min(rect.width, rect.height) * 0.18)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
            drawText(mark.text, in: rect, color: mark.color.contrast, context: context)
        case .step:
            let rim = rect.width * 0.05
            context.setLineWidth(rim)
            context.setStrokeColor(mark.color.contrast)
            context.addEllipse(in: rect.insetBy(dx: rim / 2, dy: rim / 2))
            context.drawPath(using: .fillStroke)
            let label = rect.insetBy(dx: rect.width * 0.11, dy: rim)
            drawText(mark.text, in: label, color: mark.color.contrast, context: context)
        }
    }

    /// Scale text as a block so it looks the same at every export width.
    private static func drawText(_ text: String, in rect: CGRect, color: CGColor, context: CGContext) {
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 100, nil) else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
            CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attributes))
        }
        let widths = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }
        guard let width = widths.max(), width > 0 else { return }
        let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        let height = lineHeight * CGFloat(lines.count)
        let scale = min(rect.width * 0.88 / width, rect.height * 0.78 / height)
        context.clip(to: rect)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        for index in lines.indices {
            let y = height / 2 - CTFontGetAscent(font) - CGFloat(index) * lineHeight
            context.textPosition = CGPoint(x: -widths[index] / 2, y: y)
            CTLineDraw(lines[index], context)
        }
    }
}
