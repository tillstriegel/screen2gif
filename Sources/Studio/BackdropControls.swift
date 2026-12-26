import SwiftUI
import Media

extension Studio {
    func setBackdrop(_ value: Backdrop?) {
        update { project in
            project.settings.backdrop = value
            project.settings.width = min(project.settings.width, project.originalWidth)
        }
    }
}

struct BackdropControls: View {
    @Binding var style: Backdrop?
    @State private var last = Backdrop()

    var body: some View {
        Toggle("Background", isOn: Binding(get: { style != nil }, set: { enabled in
            if let style { last = style }
            style = enabled ? last : nil
        })).help("Add a background around the picture in previews and exports")
        if let frame = Binding($style) {
            HStack(spacing: 3) {
                ForEach(Backdrop.Fill.presets, id: \.self) { fill in
                    swatch(fill, selection: frame.fill)
                }
                Spacer(minLength: 0)
                ColorPicker("Custom color", selection: color(frame.fill), supportsOpacity: false)
                    .labelsHidden().controlSize(.small).help("Choose a solid background color")
            }
            HStack {
                Text("Canvas")
                Spacer()
                Picker("Canvas", selection: frame.canvas) {
                    Text("Automatic").tag(nil as CanvasAspect?)
                    Divider()
                    ForEach(CanvasAspect.allCases, id: \.self) { shape in
                        Text(shape.title).tag(Optional(shape))
                    }
                }.labelsHidden().frame(width: 114)
                    .help("Fit the whole picture inside a fixed aspect ratio")
            }
            HStack {
                Text("Padding")
                Spacer()
                Picker("Padding", selection: frame.padding) {
                    Text("Small").tag(Backdrop.Padding.small)
                    Text("Medium").tag(Backdrop.Padding.medium)
                    Text("Large").tag(Backdrop.Padding.large)
                }.labelsHidden().frame(width: 114)
            }
            HStack {
                Toggle("Round corners", isOn: frame.rounded)
                Spacer()
                Toggle("Shadow", isOn: frame.shadow)
            }.controlSize(.small)
        }
    }

    private func swatch(_ fill: Backdrop.Fill, selection: Binding<Backdrop.Fill>) -> some View {
        let active = fill == selection.wrappedValue
        let colors = fill.colors.map { Color(cgColor: $0) }
        return Button { selection.wrappedValue = fill } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.16)) }
                .frame(width: 18, height: 18).padding(2.5)
                .overlay {
                    if active { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.studio, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain).help(fill.title).accessibilityLabel(fill.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func color(_ fill: Binding<Backdrop.Fill>) -> Binding<Color> {
        Binding(get: { Color(cgColor: fill.wrappedValue.colors[0]) }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> UInt32 { UInt32((min(1, max(0, component)) * 255).rounded()) }
            let hex = byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
            fill.wrappedValue = .custom(hex)
        })
    }
}

private extension Backdrop.Fill {
    var title: String {
        switch self {
        case .white: "White"
        case .charcoal: "Charcoal"
        case .mist: "Mist"
        case .tide: "Tide"
        case .iris: "Iris"
        case .sunset: "Sunset"
        case .custom: "Custom color"
        }
    }
}
