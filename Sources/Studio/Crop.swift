import SwiftUI
import Media

enum CropFit {
    case still, full, fitted(previous: CGRect)

    var hint: String {
        switch self {
        case .still: "No motion detected inside this crop."
        case .full: "No smaller crop fits the motion and markup."
        case .fitted: "Check the edges before you apply. Small changes can be missed."
        }
    }
}

extension Studio {
    func fitCropToMotion() {
        guard available, cropping, let project = current else { return }
        playback.pause()
        let previous = cropRect
        let aspect = cropAspect
        var timeline = project.timeline
        timeline.crop = previous
        busy = MediaProgress("Finding motion", fraction: 0)
        work = Task {
            do {
                let fit = try await withProgress { progress in
                    try await MotionCrop.suggest(in: project.movie, timeline: timeline,
                                                 ratio: aspect.ratio, progress: progress)
                }
                try Task.checkCancellation()
                if cropping, selected == project.id, cropRect == previous, cropAspect == aspect {
                    if let fit, fit != previous {
                        cropRect = fit
                        cropFit = .fitted(previous: previous)
                    } else {
                        cropFit = fit == nil ? .still : .full
                    }
                }
                complete()
            } catch { complete(error) }
        }
    }
}

struct CropInspector: View {
    @ObservedObject var studio: Studio
    let project: Project

    private var rect: CGRect { studio.cropRect }
    private var source: CGSize { project.size }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Crop").font(.headline)
                Spacer()
                Button("Cancel") { studio.cropping = false }.help("Discard crop changes (Esc)")
                Button("Apply") { studio.crop(rect) }
                    .buttonStyle(.borderedProminent).tint(.studio).help("Apply crop (Return)")
            }.padding(.horizontal, 16).frame(height: 48)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Aspect ratio").font(.subheadline.weight(.semibold))
                    AspectMenu(aspect: $studio.cropAspect, rect: $studio.cropRect, bounds: source)
                    HStack {
                        if case let .fitted(previous) = studio.cropFit {
                            Button("Undo Fit") { studio.cropRect = previous }
                        } else {
                            Button("Fit to Motion") { studio.fitCropToMotion() }
                                .help("Suggest a crop around changes and markup across the edited timeline")
                        }
                        Spacer()
                        Button("Reset Crop") {
                            studio.cropAspect = .free
                            studio.cropRect = CGRect(origin: .zero, size: source)
                        }.buttonStyle(.borderless).help("Select the entire frame")
                    }
                    Text(studio.cropFit?.hint ?? "Fit around motion and markup across the timeline.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text("Size in pixels").font(.subheadline.weight(.semibold))
                    dimension("Width", \.width)
                    dimension("Height", \.height)
                    Divider()
                    HStack {
                        Text("Position").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Center") {
                            studio.positionCrop(CGRect(x: (source.width - rect.width) / 2,
                                                       y: (source.height - rect.height) / 2,
                                                       width: rect.width, height: rect.height))
                        }.help("Center the crop in the original frame")
                    }
                    position("Left", \.origin.x, maximum: source.width - rect.width)
                    position("Top", \.origin.y, maximum: source.height - rect.height)
                    Divider()
                    Text("Drag an edge or corner to resize. Use the arrow keys to move one pixel, or hold Shift to move ten.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            Divider()
            let output = project.settings.outputSize(for: rect.size)
            HStack {
                Text("GIF size")
                Spacer()
                Text("\(Int(output.width)) × \(Int(output.height)) px").monospacedDigit()
            }.padding(16)
        }.frame(width: 242)
    }

    private func dimension(_ label: String, _ path: WritableKeyPath<CGSize, CGFloat>) -> some View {
        let maximum = studio.cropAspect.ratio.map { Area.size(fitting: $0, in: source) } ?? source
        let limit = max(2, Int(maximum[keyPath: path]))
        let value = Binding<Int>(get: { Int(rect.size[keyPath: path]) }, set: { number in
            var size = studio.cropAspect.resizing(rect.size, path, to: CGFloat(number))
            if let ratio = studio.cropAspect.ratio, size.width > source.width || size.height > source.height {
                size = Area.size(fitting: ratio, in: source)
            }
            studio.positionCrop(CGRect(origin: rect.origin, size: size))
        })
        return field(label, value, range: 2...limit)
    }

    private func position(_ label: String, _ path: WritableKeyPath<CGRect, CGFloat>, maximum: CGFloat) -> some View {
        let value = Binding<Int>(get: { Int(rect[keyPath: path]) }, set: { number in
            var next = rect
            next[keyPath: path] = CGFloat(number)
            studio.positionCrop(next)
        })
        return field(label, value, range: 0...max(0, Int(maximum)))
    }

    private func field(_ label: String, _ value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: value, format: .number.grouping(.never))
                .frame(width: 76).multilineTextAlignment(.trailing).monospacedDigit()
            Stepper(label, value: value, in: range).labelsHidden()
        }
    }
}

struct CropOverlay: View {
    @Binding var rect: CGRect
    let size: CGSize
    let viewport: CGRect
    var ratio: CGFloat?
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
                for grip in Area.grips(in: area) {
                    let handle = Path(roundedRect: grip, cornerRadius: 4)
                    context.fill(handle, with: .color(.selectionMint))
                    context.stroke(handle, with: .color(.stage), lineWidth: 1)
                }
            }.overlay {
                DragSurface(cursor: cursor, changed: { drag in
                    guard scale > 0 else { return }
                    let pixels = toView.inverted()
                    let start = drag.startLocation.applying(pixels)
                    let resizing = Area.handle(at: start, of: initial ?? rect, radius: 10 / scale) != nil
                    let old = initial ?? (rect == bounds && !resizing ? .zero : rect)
                    initial = old
                    guard abs(drag.translation.width) >= 1 || abs(drag.translation.height) >= 1 else { return }
                    let shift = NSEvent.modifierFlags.contains(.shift)
                    let shiftRatio = resizing ? old.width / old.height : 1
                    let box = Area.drag(previous: old, from: start, to: drag.location.applying(pixels),
                                        in: bounds, ratio: ratio ?? (shift ? shiftRatio : nil), radius: 10 / scale)
                    if box.width >= 2 && box.height >= 2 { rect = box }
                }, ended: { _ in initial = nil }, moved: { point in
                    switch Area.handle(at: point, of: area) {
                    case .leftOrRight: cursor = .resizeLeftRight
                    case .topOrBottom: cursor = .resizeUpDown
                    case .corner: cursor = .crosshair
                    case nil: cursor = rect != bounds && area.contains(point) ? .openHand : .crosshair
                    }
                })
            }
        }.help("Drag to crop. Move the crop or drag an edge to resize it. Use arrows to move by one pixel, or Shift and arrows for ten.")
    }
}
