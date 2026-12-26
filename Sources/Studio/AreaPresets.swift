import SwiftUI
import Media

/// A size is in output pixels. A pin keeps the same part of one display,
/// in points, even when Retina recording is turned on or off.
struct CaptureSize: Identifiable {
    let pixels: CGSize
    let points: CGSize
    var id: String { "\(Int(pixels.width)) × \(Int(pixels.height)) px" }

    static func choices(in screen: CGSize, options: CaptureOptions, displayScale: CGFloat) -> [Self] {
        let scale = options.retina ? displayScale : 1
        let sizes = [(320, 180), (640, 360), (800, 600), (960, 540), (1280, 720), (1920, 1080), (3840, 2160),
                     (640, 640), (1080, 1080), (360, 640), (720, 1280), (1080, 1920)]
        return sizes.compactMap { width, height in
            let pixels = CGSize(width: width, height: height)
            let points = CGSize(width: ceil(pixels.width / scale), height: ceil(pixels.height / scale))
            guard points.width <= screen.width, points.height <= screen.height,
                  options.pixelSize(for: points, displayScale: displayScale) == pixels else { return nil }
            return Self(pixels: pixels, points: points)
        }
    }

    func centered(on selection: CGRect, in screen: CGSize) -> CGRect {
        let anchor = selection.isEmpty ? CGRect(origin: .zero, size: screen) : selection
        let origin = CGPoint(x: anchor.midX - points.width / 2, y: anchor.midY - points.height / 2)
        return Area.clampedCrop(CGRect(origin: origin, size: points), in: screen)
    }
}

struct AreaPins {
    private let defaults: UserDefaults
    private let key: String?
    private(set) var areas: [CGRect] = []

    init(display: String?, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = display.map { "\($0)-pins" }
        if let key, let data = defaults.data(forKey: key) {
            areas = (try? JSONDecoder().decode([CGRect].self, from: data)) ?? []
        }
    }

    mutating func pin(_ rect: CGRect, in bounds: CGRect) {
        guard rect.width >= 16, rect.height >= 16, bounds.contains(rect), !areas.contains(rect) else { return }
        areas.insert(rect, at: 0)
        save()
    }

    mutating func remove(_ rect: CGRect) {
        areas.removeAll { $0 == rect }
        save()
    }

    private func save() {
        guard let key else { return }
        defaults.set(try? JSONEncoder().encode(areas), forKey: key)
    }
}

struct AreaPresets: View {
    @Binding var pins: AreaPins
    let sizes: [CaptureSize]
    let rect: CGRect
    let bounds: CGRect
    let choose: (CGRect) -> Void

    var body: some View {
        let pinned = pins.areas.contains(rect)
        Menu {
            Button("Pin This Area") { pins.pin(rect, in: bounds) }
                .disabled(pinned || rect.width < 16 || rect.height < 16)
            if !pins.areas.isEmpty {
                Menu("Remove Pin") {
                    ForEach(pins.areas, id: \.self) { area in
                        Button(title(area)) { pins.remove(area) }
                    }
                }
                Section("Pinned on this display") {
                    ForEach(pins.areas, id: \.self) { area in
                        Button(title(area)) { choose(area) }
                            .disabled(!bounds.contains(area))
                    }
                }
            }
            Section("Recording size") {
                ForEach(sizes) { size in
                    Button(size.id) { choose(size.centered(on: rect, in: bounds.size)) }
                }
            }
        } label: {
            Image(systemName: pinned ? "pin.fill" : "rectangle.stack")
        }
        .menuStyle(.borderlessButton).frame(width: 36)
        .accessibilityLabel("Area sizes and pins")
        .help("Choose a recording size or pin this area on the display")
    }

    private func title(_ rect: CGRect) -> String {
        String(format: "%.0f × %.0f pt at %.0f, %.0f", rect.width, rect.height, rect.minX, rect.minY)
    }
}
