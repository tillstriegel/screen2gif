import SwiftUI
import Media

extension Area {
    /// Keep the handles inside the frame when the crop touches its edge.
    static func grips(in box: CGRect) -> [CGRect] {
        let dot = min(9, box.width / 3, box.height / 3)
        var result: [CGRect] = []
        for x in [box.minX, box.maxX - dot] {
            for y in [box.minY, box.maxY - dot] {
                result.append(CGRect(x: x, y: y, width: dot, height: dot))
            }
        }
        if box.height >= 52 && box.width >= 24 {
            for x in [box.minX, box.maxX - 5] {
                result.append(CGRect(x: x, y: box.midY - 11, width: 5, height: 22))
            }
        }
        if box.width >= 52 && box.height >= 24 {
            for y in [box.minY, box.maxY - 5] {
                result.append(CGRect(x: box.midX - 11, y: y, width: 22, height: 5))
            }
        }
        return result
    }
}

/// Keep the chosen ratio independent of the rounded pixel dimensions.
struct FrameAspect: Hashable {
    let title: String
    let ratio: CGFloat?

    static let free = FrameAspect(title: "Freeform", ratio: nil)
    static let presets = [(1, 1), (4, 3), (3, 2), (16, 9), (4, 5), (3, 4), (2, 3), (9, 16)].map { w, h in
        FrameAspect(title: "\(w):\(h)", ratio: CGFloat(w) / CGFloat(h))
    }

    static func locked(to size: CGSize) -> Self {
        guard size.width > 0, size.height > 0 else { return .free }
        return Self(title: "Custom", ratio: size.width / size.height)
    }

    /// Keep the same center and relative scale when changing formats.
    /// Switching between portrait and landscape must not shrink on every turn.
    func adjusted(_ rect: CGRect, in bounds: CGSize) -> CGRect {
        guard let ratio else { return rect }
        let fraction = max(rect.width / bounds.width, rect.height / bounds.height)
        let limit = CGSize(width: bounds.width * fraction, height: bounds.height * fraction)
        let size = Area.size(fitting: ratio, in: limit)
        return Area.clampedCrop(CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                       width: size.width, height: size.height), in: bounds)
    }

    func resizing(_ size: CGSize, _ dimension: WritableKeyPath<CGSize, CGFloat>, to value: CGFloat) -> CGSize {
        var next = size
        next[keyPath: dimension] = value
        if let ratio {
            if dimension == \.width { next.height = (value / ratio).rounded() }
            else { next.width = (value * ratio).rounded() }
        }
        return next
    }
}

struct AspectMenu: View {
    @Binding var aspect: FrameAspect
    @Binding var rect: CGRect
    let bounds: CGSize

    var body: some View {
        HStack(spacing: 5) {
            Menu {
                option(.free)
                option(FrameAspect(title: "Original", ratio: bounds.width / bounds.height))
                Divider()
                ForEach(FrameAspect.presets, id: \.self) { choice in option(choice) }
            } label: { Text(aspect.title) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Aspect ratio").accessibilityValue(aspect.title)
            .help("Choose the proportions of the selected area")
            Toggle(isOn: Binding(get: { aspect.ratio != nil }, set: { locked in
                aspect = locked ? .locked(to: rect.size) : .free
            })) {
                Image(systemName: aspect.ratio == nil ? "lock.open" : "lock")
            }
            .toggleStyle(.button)
            .accessibilityLabel(aspect.ratio == nil ? "Lock aspect ratio" : "Unlock aspect ratio")
            .help(aspect.ratio == nil ? "Keep these proportions when resizing" : "Resize freely")
        }
    }

    private func option(_ choice: FrameAspect) -> some View {
        Button {
            rect = choice.adjusted(rect, in: bounds)
            aspect = choice
        } label: {
            if aspect == choice { Label(choice.title, systemImage: "checkmark") }
            else { Text(choice.title) }
        }
    }
}
