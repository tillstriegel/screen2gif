import SwiftUI
import Media

struct CropControls: View {
    @ObservedObject var studio: Studio

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 6) {
                Text("X")
                field(\.origin.x, "Left edge")
                Text("Y")
                field(\.origin.y, "Top edge")
                Divider().frame(height: 15)
                field(\.size.width, "Crop width")
                Text("×")
                field(\.size.height, "Crop height")
                Text("px").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Reset") { studio.crop(nil) }.help("Remove the crop")
                Button("Cancel") { studio.cropping = false }
                Button("Apply") { studio.crop(studio.cropRect) }.buttonStyle(.borderedProminent)
            }.controlSize(proxy.size.width < 570 ? .small : .regular)
                .monospacedDigit()
        }.frame(height: 24)
    }

    private func field(_ key: WritableKeyPath<CGRect, CGFloat>, _ label: String) -> some View {
        let value = Binding<Int>(get: { Int(studio.cropRect[keyPath: key]) }, set: { number in
            var rect = studio.cropRect
            rect[keyPath: key] = CGFloat(number)
            studio.positionCrop(rect)
        })
        return TextField(label, value: value, format: .number.grouping(.never))
            .frame(width: 46).multilineTextAlignment(.trailing).help(label + " in pixels")
    }
}

struct CropOverlay: View {
    @Binding var rect: CGRect
    let size: CGSize
    let viewport: CGRect
    @State private var initial: CGRect?
    @State private var cursor = NSCursor.crosshair

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / viewport.width
            let bounds = CGRect(origin: .zero, size: size)
            let toView = CGAffineTransform(translationX: -viewport.minX, y: -viewport.minY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            let area = rect.applying(toView)
            Canvas { context, viewSize in
                var mask = Path(CGRect(origin: .zero, size: viewSize))
                mask.addRect(area)
                context.fill(mask, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
                context.stroke(Path(area), with: .color(.selectionMint), lineWidth: 2)
                for i in 1...2 {
                    var grid = Path()
                    let x = area.minX + area.width * CGFloat(i) / 3
                    let y = area.minY + area.height * CGFloat(i) / 3
                    grid.move(to: CGPoint(x: x, y: area.minY))
                    grid.addLine(to: CGPoint(x: x, y: area.maxY))
                    grid.move(to: CGPoint(x: area.minX, y: y))
                    grid.addLine(to: CGPoint(x: area.maxX, y: y))
                    context.stroke(grid, with: .color(.white.opacity(0.5)), lineWidth: 0.5)
                }
                if rect != bounds {
                    for x in [area.minX, area.maxX] {
                        for y in [area.minY, area.maxY] {
                            let dot = Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
                            context.fill(dot, with: .color(.selectionMint))
                            context.stroke(dot, with: .color(.stage), lineWidth: 1)
                        }
                    }
                }
            }.overlay {
                DragSurface(cursor: cursor, changed: { drag in
                    guard scale > 0 else { return }
                    let old = initial ?? (rect == bounds ? .zero : rect)
                    initial = old
                    guard abs(drag.translation.width) >= 1 || abs(drag.translation.height) >= 1 else { return }
                    let pixels = toView.inverted()
                    let start = drag.startLocation.applying(pixels)
                    let resizing = Area.nearCorner(start, of: old, radius: 10 / scale)
                    let shift = NSEvent.modifierFlags.contains(.shift)
                    let box = Area.drag(previous: old, from: start, to: drag.location.applying(pixels),
                                        in: bounds, locked: shift && resizing, square: shift && !resizing,
                                        cornerRadius: 10 / scale)
                    if box.width >= 2 && box.height >= 2 { rect = box }
                }, ended: { _ in initial = nil }, moved: { point in
                    let move = rect != bounds && area.contains(point) && !Area.nearCorner(point, of: area, radius: 10)
                    cursor = move ? .openHand : .crosshair
                })
            }
        }.help("Drag to crop. Move the crop or drag a corner to resize it. Use arrows to move by one pixel, or Shift and arrows for ten.")
    }
}
