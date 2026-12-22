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
    window.backgroundColor = .red
    window.orderFrontRegardless()
    let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    let gif = movie.deletingPathExtension().appendingPathExtension("gif")
    do {
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
            window.orderOut(nil)
        }
        try await Task.sleep(for: .milliseconds(350))
        let content = try await SCShareableContent.currentProcess
        guard let target = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
            throw MediaError("The test window is unavailable.")
        }
        var options = CaptureOptions()
        options.cursor = false
        let recorder = try Recorder(target: .window(target), content: content, options: options, url: movie)
        recorder.onError = { print("Stream error: \($0)") }
        try await recorder.begin()
        try await Task.sleep(for: .milliseconds(850))
        recorder.setPaused(true)
        window.backgroundColor = .green
        try await Task.sleep(for: .milliseconds(600))
        window.backgroundColor = .blue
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
            guard image.width == 480, image.height == 240,
                  let color = NSBitmapImageRep(cgImage: image).colorAt(x: 240, y: 120)?.usingColorSpace(.sRGB),
                  color.greenComponent < 0.2, (t < 0.5 ? color.redComponent : color.blueComponent) > 0.7
            else { throw MediaError("Unexpected captured pixels at \(t) seconds.") }
        }
        var timeline = Timeline(duration: duration)
        timeline.apply(.cut, to: 0.3..<0.5)
        timeline.apply(.speed(2), to: 0..<timeline.duration)
        let result = try Export.render(source: movie, size: CGSize(width: 480, height: 240),
                                       timeline: timeline, settings: ExportSettings(), destination: gif)
        print("Live window capture passed (\(duration) s), pause, pixel colors, cut, speed and GIF (\(result.bytes) bytes)")
    } catch {
        print("Capture check failed: \(error)")
        exit(1)
    }
    exit(0)
}
#endif
