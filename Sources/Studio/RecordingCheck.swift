#if DEBUG
import AppKit
import AVFoundation
import ScreenCaptureKit
import Media

/// Integration check confined to this process's own solid-color test window.
@MainActor
func checkRecording() async {
    let window = NSPanel(contentRect: CGRect(x: -30000, y: -30000, width: 480, height: 240),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.hasShadow = true
    let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
    canvas.wantsLayer = true
    window.contentView = canvas
    func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
        let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        window.backgroundColor = color
        canvas.layer?.backgroundColor = color.cgColor
        window.display()
        CATransaction.flush()
    }
    fill(1, 0, 0)
    window.setFrameOrigin(CGPoint(x: -30000, y: -30000))
    window.orderBack(nil)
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
        try await checkWindowShadows(target: target, content: content, options: options)
        try await checkLowSpace(target: target, content: content, options: options, pause: false)
        try await checkLowSpace(target: target, content: content, options: options, pause: true)
        let recorder = try Recorder(target: .window(target), content: content, options: options, url: movie)
        recorder.onError = { print("Stream error: \($0)") }
        try await recorder.begin()
        try await Task.sleep(for: .milliseconds(850))
        recorder.setPaused(true)
        let split = recorder.recordedDuration
        fill(0, 1, 0)
        try await Task.sleep(for: .milliseconds(600))
        fill(0, 0, 1)
        try await Task.sleep(for: .milliseconds(150))
        guard split > 0, split == recorder.recordedDuration else {
            throw MediaError("The clip boundary moved while paused.")
        }
        recorder.setPaused(false)
        try await Task.sleep(for: .milliseconds(850))
        try await recorder.finish()
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard (1.2...2.1).contains(duration) else { throw MediaError("Unexpected duration \(duration)") }
        let timeline = Timeline(duration: duration, clipStarts: [split])
        guard timeline.clips.count == 2, abs(duration - recorder.recordedDuration) < 0.00001 else {
            throw MediaError("The clip boundary does not match the recorded frames.")
        }
        print("Recording split at \(split) s matched the pause and the final duration")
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
                                             timeline: timeline, settings: settings, engine: .builtIn)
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
    } catch {
        print("Capture check failed: \(error)")
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            print("The main display is asleep. ScreenCaptureKit may deliver only the first frame.")
        }
        exit(1)
    }
    exit(0)
}

@MainActor
private func checkWindowShadows(target: SCWindow, content: SCShareableContent, options: CaptureOptions) async throws {
    let scale = CGFloat(SCContentFilter(desktopIndependentWindow: target).pointPixelScale)
    for retina in [false, true] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var settings = options
        settings.shadows = true
        settings.retina = retina
        let recorder = try Recorder(target: .window(target), content: content, options: settings, url: url)
        var duration = 0.0
        recorder.onTime = { duration = $0 }
        try await recorder.begin()
        let deadline = ContinuousClock.now + .seconds(5)
        while duration < 0.6 && .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try await recorder.finish()
        guard duration >= 0.6 else { throw MediaError("The test window did not appear.") }
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        // Check the first frame too. The window should never jump into place.
        for time in [0.0, 0.5] {
            let image = try await reader.image(at: time.mediaTime).image
            let width = image.width
            let context = CGContext(data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: -image.height / 2, width: width, height: image.height))
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            let red = (0..<width).filter { bytes[$0 * 4] > 190 && bytes[$0 * 4 + 2] < 60 }
            let expected = Int(target.frame.width * (retina ? scale : 1))
            guard let left = red.first, let right = red.last,
                  abs(red.count - expected) <= 2, abs(left - (width - right - 1)) <= 2,
                  bytes[0] > 220, bytes[(width - 1) * 4] > 220 else {
                throw MediaError("Expected a centered \(expected) px window on white. Measured \(red.count) px.")
            }
        }
    }
    print("Window shadows keep the recording centered at standard and Retina resolution")
}

@MainActor
private func checkLowSpace(target: SCWindow, content: SCShareableContent, options: CaptureOptions, pause: Bool) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    // Simulate a full disk without using up real space on the Mac.
    var readings = 0
    let recorder = try Recorder(target: .window(target), content: content, options: options, url: url) { _ in
        // Initial reading, then every 0.2 s while recording.
        readings += 1
        return readings <= 4 ? 100_000_000 : 48_000_000
    }
    var status = recorder.initialStorage
    guard status?.isLow == true else { throw MediaError("Missing low space warning.") }
    recorder.onStorage = { status = $0 }
    var problem: Error?
    recorder.onError = { problem = $0 }
    try await recorder.begin()
    let deadline = ContinuousClock.now + .seconds(5)
    var pausedAt: Double?
    if pause {
        while recorder.recordedDuration < 0.4 && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        recorder.setPaused(true)
        pausedAt = recorder.recordedDuration
        while status?.free != 48_000_000 && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        guard problem == nil, status?.free == 48_000_000 else {
            throw MediaError("The recorder did not update free space during a pause.")
        }
        recorder.setPaused(false)
    }
    while problem == nil && .now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    try await recorder.finish()
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let correctEnd = pausedAt.map { abs(duration - $0) < 0.00001 } ?? (0.8...1.0).contains(duration)
    guard problem?.localizedDescription.contains("disk is almost full") == true, correctEnd else {
        throw MediaError("The recorder did not stop safely when space ran low.")
    }
    let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
    try checkPixels(frame, red: true)
    print("Low disk space stopped recording and kept a playable movie (paused: \(pause))")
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
