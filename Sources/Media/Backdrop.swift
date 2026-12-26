import CoreGraphics
import Foundation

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
    public var padding = Padding.medium
    public var rounded = true
    public var shadow = true

    public init() {}

    private func margin(for source: CGSize) -> CGFloat {
        max(1, (min(source.width, source.height) * CGFloat(padding.rawValue) / 100).rounded())
    }

    public func originalSize(for source: CGSize) -> CGSize {
        let extra = 2 * margin(for: source)
        return CGSize(width: source.width + extra, height: source.height + extra)
    }

    public struct Layout: Equatable, Sendable {
        public let size: CGSize
        public let content: CGRect
        public let radius: CGFloat

        var path: CGPath { CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil) }
    }

    public func layout(for source: CGSize, in size: CGSize) -> Layout {
        let bounds = CGRect(origin: .zero, size: size)
        let margin = (margin(for: source) * size.width / originalSize(for: source).width).rounded()
        let inset = min(margin, max(0, floor((min(size.width, size.height) - 2) / 2)))
        let content = bounds.insetBy(dx: inset, dy: inset)
        let radius = rounded ? min(inset * 0.55, min(content.width, content.height) * 0.045) : 0
        return Layout(size: size, content: content, radius: radius)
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
        let margin = layout.content.minY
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
