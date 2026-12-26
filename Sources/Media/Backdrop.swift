import CoreGraphics
import Foundation

/// Use the same proportions for a recording area, a crop, or a padded canvas.
public enum CanvasAspect: String, CaseIterable, Codable, Sendable {
    case square, fourByThree, threeByTwo, sixteenByNine
    case fourByFive, threeByFour, twoByThree, nineBySixteen

    private var units: (width: Int, height: Int) {
        switch self {
        case .square: (1, 1)
        case .fourByThree: (4, 3)
        case .threeByTwo: (3, 2)
        case .sixteenByNine: (16, 9)
        case .fourByFive: (4, 5)
        case .threeByFour: (3, 4)
        case .twoByThree: (2, 3)
        case .nineBySixteen: (9, 16)
        }
    }

    public var title: String { "\(units.width):\(units.height)" }
    public var ratio: CGFloat { CGFloat(units.width) / CGFloat(units.height) }

    /// Keep every source pixel at original size. Round up in whole
    /// multiples of the ratio so the canvas edges land on pixels.
    func enclosing(_ size: CGSize) -> CGSize {
        let w = CGFloat(units.width), h = CGFloat(units.height)
        let count = ceil(max(size.width / w, size.height / h))
        return CGSize(width: w * count, height: h * count)
    }
}

/// A frame around the visible part of a recording. The output width includes
/// the padding. Crop and markup coordinates stay in the original image.
public struct Backdrop: Codable, Equatable, Sendable {
    public enum Fill: Codable, Hashable, Sendable {
        case white, charcoal, mist, tide, iris, sunset, custom(UInt32)

        public static let presets: [Self] = [.white, .charcoal, .mist, .tide, .iris, .sunset]

        public var colors: [CGColor] {
            func rgb(_ value: UInt32) -> CGColor {
                CGColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                        blue: CGFloat(value & 255) / 255, alpha: 1)
            }
            switch self {
            case .white: return [rgb(0xFFFFFF)]
            case .charcoal: return [rgb(0x22262E)]
            case .mist: return [rgb(0xF5F7FA), rgb(0xB5C4D5)]
            case .tide: return [rgb(0x82E9C9), rgb(0x1977AF)]
            case .iris: return [rgb(0xCED2FF), rgb(0x6944BE)]
            case .sunset: return [rgb(0xFFDA99), rgb(0xE56B84)]
            case .custom(let color): return [rgb(color)]
            }
        }
    }

    public enum Padding: Int, Codable, CaseIterable, Sendable {
        case small = 4, medium = 8, large = 14
    }

    public var fill = Fill.tide
    public var canvas: CanvasAspect?
    public var padding = Padding.medium
    public var rounded = true
    public var shadow = true

    public init() {}

    private func margin(for source: CGSize) -> CGFloat {
        max(1, (min(source.width, source.height) * CGFloat(padding.rawValue) / 100).rounded())
    }

    public func originalSize(for source: CGSize) -> CGSize {
        let extra = 2 * margin(for: source)
        let padded = CGSize(width: source.width + extra, height: source.height + extra)
        return canvas?.enclosing(padded) ?? padded
    }

    public struct Layout: Equatable, Sendable {
        public let size: CGSize
        public let content: CGRect
        public let radius: CGFloat

        var path: CGPath { CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil) }
    }

    public func layout(for source: CGSize, in size: CGSize) -> Layout {
        let content = contentRect(for: source, in: size)
        let inset = min(content.minX, content.minY)
        let radius = rounded ? min(inset * 0.55, min(content.width, content.height) * 0.045) : 0
        return Layout(size: size, content: content, radius: radius)
    }

    private func contentRect(for source: CGSize, in size: CGSize) -> CGRect {
        let original = originalSize(for: source)
        if canvas != nil {
            let scale = min(size.width / original.width, size.height / original.height)
            let w = min(size.width, max(2, (source.width * scale).rounded()))
            let h = min(size.height, max(2, (source.height * scale).rounded()))
            return CGRect(x: floor((size.width - w) / 2), y: floor((size.height - h) / 2), width: w, height: h)
        }
        let bounds = CGRect(origin: .zero, size: size)
        let margin = (margin(for: source) * size.width / original.width).rounded()
        let inset = min(margin, max(0, floor((min(size.width, size.height) - 2) / 2)))
        return bounds.insetBy(dx: inset, dy: inset)
    }

    /// The editor and both encoders use the same gradient and shadow.
    public func background(_ layout: Layout) throws -> CGImage {
        let context = try Self.context(for: layout.size)
        let bounds = CGRect(origin: .zero, size: layout.size)
        let colors = fill.colors
        if colors.count > 1, let gradient = CGGradient(colorsSpace: context.colorSpace, colors: colors as CFArray,
                                                       locations: nil) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY),
                                       end: CGPoint(x: bounds.maxX, y: 0), options: [])
        } else {
            context.setFillColor(colors[0])
            context.fill(bounds)
        }
        let margin = min(layout.content.minX, layout.content.minY)
        if shadow && margin > 0 {
            let shade = CGColor(srgbRed: 0.02, green: 0.03, blue: 0.07, alpha: 0.36)
            context.setShadow(offset: CGSize(width: 0, height: -margin * 0.16), blur: margin * 0.6, color: shade)
            context.setFillColor(gray: 0, alpha: 1)
            context.addPath(layout.path)
            context.fillPath()
        }
        guard let image = context.makeImage() else { throw MediaError("Cannot draw the background.") }
        return image
    }

    fileprivate static func context(for size: CGSize) throws -> CGContext {
        guard let width = Int(exactly: size.width), let height = Int(exactly: size.height),
              (1...65535).contains(width), (1...65535).contains(height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw MediaError("Cannot draw the background. Try a smaller output size.")
        }
        return context
    }
}

/// Render the static part once per pass. Clip after applying markup so a
/// rounded corner never shows an unmarked pixel under a cover.
struct BackdropRenderer {
    let layout: Backdrop.Layout
    private let background: CGImage
    private let context: CGContext

    init(_ backdrop: Backdrop, source: CGSize, size: CGSize) throws {
        layout = backdrop.layout(for: source, in: size)
        background = try backdrop.background(layout)
        context = try Backdrop.context(for: size)
    }

    func draw(around frame: CGImage, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.normal)
        context.draw(background, in: CGRect(origin: .zero, size: layout.size))
        if layout.radius > 0 {
            context.addPath(layout.path)
            context.clip()
        }
        context.draw(frame, in: layout.content)
        context.restoreGState()
    }

    func image(around frame: CGImage) throws -> CGImage {
        draw(around: frame, in: context)
        guard let result = context.makeImage() else { throw MediaError("Cannot draw this video frame.") }
        return result
    }
}
