import AVFoundation
import ImageIO
import Media
import UniformTypeIdentifiers

/// The top half is colored. The bottom is white so an inverted crop fails.
private func makeImage(_ url: URL, channel: Int) {
    let context = CGContext(data: nil, width: 163, height: 99, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 163, height: 99))
    context.setFillColor(red: channel == 0 ? 1 : 0, green: channel == 1 ? 1 : 0,
                         blue: channel == 2 ? 1 : 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 50, width: 163, height: 49))
    let png = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(png, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(png))
}

private func checkColor(_ image: CGImage, channel: Int) {
    let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let pixel = context.data!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<3 {
        precondition(i == channel ? pixel[i] > 210 : pixel[i] < 55,
                     "Expected color channel \(channel), got \(pixel[0]), \(pixel[1]), \(pixel[2])")
    }
}

private func checkMovie(_ url: URL, size: CGSize, fps: Float, seconds: Double) async throws {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.load(.tracks)
    equal(tracks.map(\.mediaType), [.video])
    let (dimensions, interval, range) = try await tracks[0].load(.naturalSize, .minFrameDuration, .timeRange)
    equal(dimensions, size)
    // AVFoundation may hold the last sample until the end when upsampling.
    precondition(abs(interval.seconds - 1 / Double(fps)) < 0.0001, "Frame interval \(interval.seconds)")
    precondition(abs(range.duration.seconds - seconds) <= 1 / Double(fps), "Duration \(range.duration.seconds)")
}

/// This entire check, including the fixture, runs on a Mac without FFmpeg.
func checkNativeMedia() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let images = ["10", "2", "1"].map { dir.appendingPathComponent("Slide \($0).png") }
    for (url, channel) in zip(images, [1, 2, 0]) { makeImage(url, channel: channel) }
    let source = dir.appendingPathComponent("source.mov")
    try await ImportMedia.convert(images, to: source, imageFPS: 2, engine: .builtIn)
    let size = CGSize(width: 164, height: 100)
    try await checkMovie(source, size: size, fps: 2, seconds: 1.5)

    var timeline = Timeline(duration: 1.5)
    timeline.apply(.speed(2), to: 0.5..<1)
    timeline.crop = CGRect(x: 3, y: 7, width: 157, height: 37)
    let selection = timeline.excerpt(0.25..<1.25)!
    equal(selection.duration, 1)
    equal(selection.crop, timeline.crop)
    equal(selection.clips.map(\.start), [0.25, 0.5, 1])
    equal(timeline.excerpt(0.5..<0.5), nil)
    equal(timeline.excerpt(0..<2), nil)
    var settings = ExportSettings()
    settings.width = 91
    settings.loop = -1
    settings.endPause = 0.25
    let gif = dir.appendingPathComponent("test.gif")
    let result = try await Export.render(source: source, size: size, timeline: selection, settings: settings,
                                         destination: gif, engine: .builtIn)
    let image = CGImageSourceCreateWithURL(gif as CFURL, nil)!
    equal(CGImageSourceGetCount(image), 15)
    equal(result.size, CGSize(width: 91, height: 21))
    let global = CGImageSourceCopyProperties(image, nil) as! [CFString: Any]
    let properties = global[kCGImagePropertyGIFDictionary] as? [CFString: Any]
    equal(properties?[kCGImagePropertyGIFLoopCount] as? Int, 1)
    let bytes = try Data(contentsOf: gif)
    precondition(bytes.range(of: Data("NETSCAPE2.0".utf8)) == nil)
    var duration = 0.0
    for frame in 0..<15 {
        let data = CGImageSourceCopyPropertiesAtIndex(image, frame, nil) as! [CFString: Any]
        let info = data[kCGImagePropertyGIFDictionary] as! [CFString: Any]
        duration += info[kCGImagePropertyGIFUnclampedDelayTime] as! Double
    }
    precondition(abs(duration - 1.25) < 0.001)
    for (index, channel) in [(0, 0), (5, 2), (12, 1)] {
        let frame = CGImageSourceCreateImageAtIndex(image, index, nil)!
        equal(frame.width, 91)
        equal(frame.height, 21)
        checkColor(frame, channel: channel)
    }
    print("Built-in GIF crop, image order, play-once timing and selection across speeds passed")

    let mp4 = dir.appendingPathComponent("test.mp4")
    _ = try await Export.render(source: source, size: size, timeline: selection, settings: settings,
                                destination: mp4, engine: .builtIn)
    let mp4Size = CGSize(width: 90, height: 20)
    try await checkMovie(mp4, size: mp4Size, fps: 15, seconds: 1)
    let fromMovie = dir.appendingPathComponent("video-import.mov")
    try await ImportMedia.convert([mp4], to: fromMovie, imageFPS: 5, engine: .builtIn)
    try await checkMovie(fromMovie, size: mp4Size, fps: 15, seconds: 1)
    let fromGIF = dir.appendingPathComponent("gif-import.mov")
    try await ImportMedia.convert([gif], to: fromGIF, imageFPS: 5, engine: .builtIn)
    // At 15 fps the GIF alternates six and seven hundredths per frame.
    try await checkMovie(fromGIF, size: CGSize(width: 92, height: 22), fps: 1 / 0.06, seconds: 1.25)
    print("Built-in MP4, silent movie import and GIF reimport passed")

    var highRate = ExportSettings()
    highRate.fps = 50
    highRate.loop = 1
    let preview = try await Export.prepare(source: mp4, size: mp4Size, timeline: Timeline(duration: 1),
                                           settings: highRate, engine: .builtIn)
    let animation = CGImageSourceCreateWithURL(preview.url as CFURL, nil)!
    equal(CGImageSourceGetCount(animation), 50)
    let loop = (CGImageSourceCopyProperties(animation, nil)! as NSDictionary)[kCGImagePropertyGIFDictionary] as! NSDictionary
    equal(loop[kCGImagePropertyGIFLoopCount] as? Int, 2)
    print("Upsampling and finite repeats passed")

    let original = try Data(contentsOf: gif)
    equal(original.count, result.bytes)
    settings.targetMB = 0.000001
    do {
        _ = try await Export.render(source: source, size: size, timeline: selection, settings: settings,
                                    destination: gif, engine: .builtIn)
        preconditionFailure("An impossible size limit succeeded")
    } catch is MediaError {}
    equal(try Data(contentsOf: gif), original)
    settings.targetMB = 0
    let cancelled = Task {
        try await Export.render(source: source, size: size, timeline: selection, settings: settings,
                                destination: gif, engine: .builtIn) { _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    do {
        _ = try await cancelled.value
        preconditionFailure("A cancelled export succeeded")
    } catch is CancellationError {}
    equal(try Data(contentsOf: gif), original)
    print("Failed and cancelled renders preserved the previous export")
}

/// Supply a phone-style rotation and an audio track that must not enter the library.
func checkRotatedImport() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let movie = dir.appendingPathComponent("landscape.mp4")
    let rotated = dir.appendingPathComponent("portrait.mp4")
    try FFmpeg.run(["-f", "lavfi", "-i", "color=red:s=240x120:r=24:d=1",
                    "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
                    "-vf", "drawbox=x=120:y=0:w=120:h=120:color=blue:t=fill",
                    "-c:v", "libx264", "-c:a", "aac", "-metadata", "title=Private recording", "-t", "1", movie.path])
    try FFmpeg.run(["-display_rotation:v:0", "90", "-i", movie.path, "-c", "copy", rotated.path])
    for engine in [MediaEngine.builtIn, .ffmpeg] {
        let output = dir.appendingPathComponent("imported-\(engine).mov")
        try await ImportMedia.convert([rotated], to: output, imageFPS: 10, engine: engine)
        try await checkMovie(output, size: CGSize(width: 120, height: 240), fps: 24, seconds: 1)
        let asset = AVURLAsset(url: output)
        let metadata = try await asset.load(.commonMetadata)
        precondition(!metadata.contains { $0.commonKey == .commonKeyTitle })
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: .zero).image
        checkColor(frame.cropping(to: CGRect(x: 10, y: 10, width: 100, height: 100))!, channel: 2)
        checkColor(frame.cropping(to: CGRect(x: 10, y: 130, width: 100, height: 100))!, channel: 0)
    }
    print("Portrait movie orientation, frame rate, title and audio removal passed")
}
