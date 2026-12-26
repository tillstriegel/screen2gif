import SwiftUI
import Media

extension CGSize {
    /// Keep pixel counts ungrouped, as in the width and height fields.
    var pixelDimensions: String { "\(Int(width)) × \(Int(height))" }
}

/// An optional bound on either side. Keep the existing width-based export
/// settings so all formats and saved presets use the same dimensions.
struct ExportBounds {
    var width = ""
    var height = ""

    func fit(_ project: Project) -> CGSize? {
        let source = project.contentSize
        let original = project.settings.originalSize(for: source)
        guard let maxWidth = limit(width, original: original.width),
              let maxHeight = limit(height, original: original.height) else { return nil }

        let scale = min(maxWidth / original.width, maxHeight / original.height)
        var settings = project.settings
        settings.width = max(2, Int((original.width * scale).rounded()))
        // Rounding the width up by half a pixel can add several pixels
        // to the height of a portrait recording.
        if settings.outputSize(for: source).height > maxHeight { settings.width -= 1 }
        guard settings.width >= 2 else { return nil }
        return settings.outputSize(for: source)
    }

    private func limit(_ text: String, original: CGFloat) -> CGFloat? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return original }
        guard let pixels = Int(value), pixels >= 2 else { return nil }
        return min(CGFloat(pixels), original)
    }
}

struct ExportSize: View {
    let project: Project
    let apply: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var limits = ExportBounds()
    @FocusState private var focusWidth: Bool

    var body: some View {
        let original = project.settings.originalSize(for: project.contentSize)
        let result = limits.fit(project)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Fit to size").font(.headline)
                Spacer()
                Menu("Quick sizes") {
                    ForEach([640, 960, 1280, 1920, 3840], id: \.self) { width in
                        let height = width * 9 / 16
                        let pixels = CGSize(width: width, height: height)
                        Button("\(pixels.pixelDimensions) px") {
                            limits = ExportBounds(width: String(width), height: String(height))
                        }
                    }
                    Divider()
                    Button("1080 × 1080 px") { limits = ExportBounds(width: "1080", height: "1080") }
                    Button("1080 × 1920 px") { limits = ExportBounds(width: "1080", height: "1920") }
                }.fixedSize()
            }
            Text("Set one or both limits. The whole picture fits without cropping or stretching.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Max width").font(.subheadline)
                    TextField(String(Int(original.width)), text: $limits.width)
                        .accessibilityLabel("Maximum width in pixels").focused($focusWidth)
                }
                Button {
                    limits = ExportBounds(width: limits.height, height: limits.width)
                } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("Swap width and height limits").accessibilityLabel("Swap width and height limits")
                VStack(alignment: .leading, spacing: 5) {
                    Text("Max height").font(.subheadline)
                    TextField(String(Int(original.height)), text: $limits.height)
                        .accessibilityLabel("Maximum height in pixels")
                }
            }.monospacedDigit()
            if let result {
                Label("\(result.pixelDimensions) px", systemImage: "rectangle.dashed")
                    .font(.body.monospacedDigit())
            } else {
                Text("Use at least 2 whole pixels per side.").foregroundStyle(.red)
            }
            if project.settings.targetMB > 0 {
                Text("The file size limit can reduce the dimensions further.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let size = limits.fit(project) else { return }
                    apply(Int(size.width))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(result == nil)
            }
        }
        .controlSize(.regular).padding(18).frame(width: 300)
        .onAppear { focusWidth = true }
    }
}
