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
            guard image.width == 480, image.height == 240 else { throw MediaError("Unexpected capture size.") }
            try checkPixels(image, red: t < 0.5)
        }
        print("Live capture passed (\(duration) s), including pause and pixel colors")
        var settings = ExportSettings()
        settings.width = 240
        let draft = try await Export.prepare(source: movie, size: CGSize(width: 480, height: 240),
                                             timeline: Timeline(duration: duration), settings: settings, engine: .builtIn)
        let gif = try await GIFFrames(url: draft.url)
        guard gif.size == CGSize(width: 240, height: 120), gif.playCount == 0,
              abs(gif.delays.reduce(0, +) - duration) < 1 / Double(settings.fps) else {
            throw MediaError("The GIF does not match the recording.")
        }
        for index in [0, gif.delays.count - 1] {
            let frame = try await gif.image(at: index)
            try checkPixels(frame, red: index == 0)
        }
        print("Built-in recording to GIF passed (\(gif.delays.count) frames)")
        try await checkLowSpace(target: target, content: content, options: options)
    } catch {
        print("Capture check failed: \(error)")
        exit(1)
    }
    exit(0)
}

@MainActor
private func checkLowSpace(target: SCWindow, content: SCShareableContent, options: CaptureOptions) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    // Simulate a full disk without using up real space on the Mac.
    var started = false
    let recorder = try Recorder(target: .window(target), content: content, options: options, url: url) { _ in
        defer { started = true }
        return started ? 48_000_000 : 100_000_000
    }
    var problem: Error?
    recorder.onError = { problem = $0 }
    try await recorder.begin()
    let deadline = ContinuousClock.now + .seconds(5)
    while problem == nil && .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    try await recorder.finish()
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    guard problem?.localizedDescription.contains("disk is almost full") == true, (1...1.3).contains(duration) else {
        throw MediaError("The recorder did not stop safely when space ran low.")
    }
    let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
    try checkPixels(frame, red: false)
    print("Low disk space stopped recording and kept a playable movie")
}

private func checkPixels(_ frame: CGImage, red: Bool) throws {
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(frame, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let pixel = context.data!.assumingMemoryBound(to: UInt8.self)
    guard pixel[red ? 0 : 2] > 210, pixel[1] < 35, pixel[red ? 2 : 0] < 35 else {
        throw MediaError("Unexpected pixels: \(pixel[0]), \(pixel[1]), \(pixel[2])")
    }
}
#endif
