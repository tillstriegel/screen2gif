#if DEBUG
import AppKit
import AVFoundation
import ScreenCaptureKit
import Media

/// Integration check confined to this process's own solid-color test window.
@MainActor
func checkRecording() async {
    let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 480, height: 240),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
    canvas.wantsLayer = true
    window.contentView = canvas
    func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        window.backgroundColor = color
        canvas.layer?.backgroundColor = color.cgColor
        window.display()
    }
    fill(1, 0, 0)
    window.orderFrontRegardless()
    let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    do {
        defer {
            try? FileManager.default.removeItem(at: movie)
            window.orderOut(nil)
        }
        try await Task.sleep(for: .milliseconds(350))
        let content = try await SCShareableContent.currentProcess
        guard let target = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
            throw MediaError("The test window is unavailable.")
        }
        var options = CaptureOptions()
        options.cursor = false
        options.clicks = false
        let recorder = try Recorder(target: .window(target), content: content, options: options, url: movie)
        recorder.onError = { print("Stream error: \($0)") }
        try await recorder.begin()
        try await Task.sleep(for: .milliseconds(850))
        recorder.setPaused(true)
        fill(0, 1, 0)
        try await Task.sleep(for: .milliseconds(600))
        fill(0, 0, 1)
        try await Task.sleep(for: .milliseconds(150))
        recorder.setPaused(false)
        try await Task.sleep(for: .milliseconds(850))
        try await recorder.finish()
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard (1.2...2.1).contains(duration) else { throw MediaError("Unexpected duration \(duration)") }
        let reader = AVAssetImageGenerator(asset: asset)
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        for t in [0.25, duration - 0.2] {
            let image = try await reader.image(at: t.mediaTime).image
            let sample = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB)
            print("Frame at \(t) seconds: \(image.width) × \(image.height), \(String(describing: sample))")
            guard image.width == 480, image.height == 240,
                  let color = sample,
                  color.greenComponent < 0.2, (t < 0.5 ? color.redComponent : color.blueComponent) > 0.7
            else { throw MediaError("Unexpected captured pixels at \(t) seconds.") }
        }
        print("Live capture passed (\(duration) s), including pause and pixel colors")
    } catch {
        print("Capture check failed: \(error)")
        exit(1)
    }
    exit(0)
}
#endif
