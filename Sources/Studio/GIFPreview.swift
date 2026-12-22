import SwiftUI
import ImageIO

/// Decode the exported file so the preview includes its palette and timing.
struct GIFPreview: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            AnimatedImage(url: url).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.stage)
            HStack {
                Text(details).foregroundStyle(.secondary).font(.callout.monospacedDigit())
                Spacer()
                Button("Show in Finder") { reveal(url) }
                Button("Copy file") { copyFile(url) }
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }.padding()
        }.frame(width: 740, height: 510)
    }

    private var details: String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "" }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        return "\(width) × \(height)  ·  \(CGImageSourceGetCount(source)) frames  ·  \(size)"
    }
}

private struct AnimatedImage: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyDown
        view.animates = true
        view.image = NSImage(contentsOf: url)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
}
