import Foundation
import Media
func equal<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) {
    precondition(a == b, "Line \(line): \(a) != \(b)")
}

struct TimelineTests {
    func testCutAcrossSpeeds() {
        var timeline = Timeline(duration: 10)
        timeline.apply(.speed(2), to: 2..<8)
        equal(timeline.duration, 7)
        timeline.apply(.cut, to: 1..<4)
        equal(timeline.clips, [
            Clip(start: 0, length: 1), Clip(start: 6, length: 2, rate: 2), Clip(start: 8, length: 2)
        ])
        timeline.apply(.trim, to: 0.5..<2.5)
        equal(timeline.duration, 2)
        equal(timeline.clips.last?.length, 0.5)
    }

    func testNonDestructiveReorder() {
        var timeline = Timeline(duration: 4)
        timeline.apply(.cut, to: 0..<4)
        equal(timeline.duration, 4)
        timeline.apply(.moveToEnd, to: 0..<1)
        equal(timeline.clips.map(\.start), [1, 0])
        timeline.apply(.duplicate, to: 3..<4)
        equal(timeline.duration, 5)
        timeline.apply(.moveToStart, to: 4..<5)
        equal(timeline.clips, [Clip(start: 0, length: 4), Clip(start: 0, length: 1)])
    }
}

TimelineTests().testCutAcrossSpeeds()
TimelineTests().testNonDestructiveReorder()
var split = Timeline(duration: 10)
split.split(at: 4)
equal(split.clipRange(at: 4), 4..<10)
equal(split.clipRange(at: 3), 0..<4)
split.apply(.move(to: 6), to: 2..<4)
equal(split.clips.map(\.start), [0, 4, 2, 6])
split.apply(.move(to: 2), to: 4..<6)
equal(split, Timeline(duration: 10))
print("Timeline checks passed")

import ImageIO

func checkExport() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let movie = dir.appendingPathComponent("test source.mov")
    try FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=size=320x200:rate=30:duration=4",
                    "-c:v", "libx264", movie.path])
    var timeline = Timeline(duration: 4)
    timeline.apply(.cut, to: 1..<2)
    timeline.apply(.speed(2), to: 1..<3)
    timeline.crop = CGRect(x: 20, y: 30, width: 240, height: 150)
    var settings = ExportSettings()
    settings.fps = 10
    settings.width = 160
    settings.endPause = 0.5
    let gif = dir.appendingPathComponent("result.gif")
    let size = CGSize(width: 320, height: 200)
    let result = try Export.render(source: movie, size: size, timeline: timeline,
                                   settings: settings, destination: gif)
    let image = CGImageSourceCreateWithURL(gif as CFURL, nil)!
    equal(CGImageSourceGetCount(image), 20)
    let first = CGImageSourceCreateImageAtIndex(image, 0, nil)!
    equal(first.width, 160)
    equal(first.height, 100)
    let props = CGImageSourceCopyPropertiesAtIndex(image, 19, nil)! as NSDictionary
    let info = props[kCGImagePropertyGIFDictionary] as! NSDictionary
    equal(info[kCGImagePropertyGIFDelayTime] as! Double, 0.6)
    settings.targetMB = Double(result.bytes) / 1_500_000
    let small = try Export.render(source: movie, size: size, timeline: timeline, settings: settings,
                                  destination: dir.appendingPathComponent("small.gif"))
    precondition(Double(small.bytes) <= settings.targetMB * 1_000_000)
    print("GIF passed: \(result.bytes) bytes, optimized to \(small.bytes)")
    let mp4 = try Export.render(source: movie, size: size, timeline: timeline, settings: settings,
                                destination: dir.appendingPathComponent("test.mp4"))
    precondition(mp4.bytes > 100)
    print("MP4 passed")
}
try checkExport()

import AVFoundation
func checkWriter() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: file) }
    let writer = try FrameWriter(url: file, width: 320, height: 200, fps: 20)
    var buffer: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    equal(CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA, attrs, &buffer), kCVReturnSuccess)
    for index in 0..<40 {
        try writer.append(buffer!, at: Int64(index))
        Thread.sleep(forTimeInterval: 0.01)
    }
    let done = DispatchSemaphore(value: 0)
    writer.finish { error in
        precondition(error == nil, error?.localizedDescription ?? "")
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 10) == .success)
    equal(writer.duration, 2)
    try FFmpeg.run(["-v", "error", "-xerror", "-i", file.path, "-f", "null", "-"])
    print("Frame writer passed")
}
if !CommandLine.arguments.contains("--software-only") { try checkWriter() }

func checkImport() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let images = ["10", "2", "1"].map { dir.appendingPathComponent("frame \($0).png") }
    for (image, color) in zip(images, ["red", "blue", "green"]) {
        try FFmpeg.run(["-f", "lavfi", "-i", "color=\(color):size=320x200", "-frames:v", "1", "-update", "1", image.path])
    }
    let movie = dir.appendingPathComponent("import.mov")
    try ImportMedia.convert(images, to: movie, imageFPS: 5)
    let gif = dir.appendingPathComponent("reimport.gif")
    try FFmpeg.run(["-i", movie.path, "-vf", "fps=10", gif.path])
    equal(CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!), 6)
    try ImportMedia.convert([gif], to: dir.appendingPathComponent("again.mov"), imageFPS: 5)
    print("Image sequence and GIF import passed")
}
try checkImport()

func checkCuts() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("rgb.mov")
    let gif = folder.appendingPathComponent("cut.gif")
    var args: [String] = []
    for color in ["red", "lime", "blue"] {
        args += ["-f", "lavfi", "-i", "color=\(color):s=240x120:r=30:d=1"]
    }
    try FFmpeg.run(args + ["-filter_complex", "[0:v][1:v][2:v]concat=n=3:v=1:a=0", "-c:v", "libx264", source.path])
    var timeline = Timeline(duration: 3)
    timeline.apply(.cut, to: 1..<2)
    timeline.apply(.speed(2), to: 1..<2)
    timeline.apply(.moveToStart, to: 1..<1.5)
    var settings = ExportSettings()
    settings.fps = 10
    settings.loop = -1
    settings.dither = .none
    _ = try Export.render(source: source, size: CGSize(width: 240, height: 120), timeline: timeline,
                          settings: settings, destination: gif)
    let raw = folder.appendingPathComponent("frames.rgb")
    try FFmpeg.run(["-i", gif.path, "-vf", "scale=1:1", "-pix_fmt", "rgb24", "-f", "rawvideo", raw.path])
    let bytes = try Data(contentsOf: raw)
    equal(bytes.count, 45)
    for frame in 0..<15 {
        let expected = frame < 5 ? 2 : 0
        precondition(bytes[frame * 3 + expected] > 230)
        precondition(bytes[frame * 3 + 1] < 15)
    }
    print("Frame colors confirm cut, speed and reorder")
    var tail = Timeline(duration: 3)
    tail.apply(.trim, to: 2.995..<3)
    _ = try Export.render(source: source, size: CGSize(width: 240, height: 120), timeline: tail,
                          settings: settings, destination: gif)
    equal(CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!), 1)
    print("Sub-frame tail trim passed")
}
try checkCuts()

if let flag = CommandLine.arguments.firstIndex(of: "--project") {
    let dir = URL(fileURLWithPath: CommandLine.arguments[flag+1])
    let output = URL(fileURLWithPath: CommandLine.arguments[flag+2])
    try checkSavedProject(directory: dir, output: output)
}

func checkArea() {
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let box = CGRect(x: 100, y: 150, width: 400, height: 200)
    let selected = Area.drag(previous: .zero, from: CGPoint(x: 500, y: 350), to: CGPoint(x: 100, y: 150),
                             in: bounds, locked: false, square: false)
    equal(selected, box)
    let moved = Area.drag(previous: box, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 1500, y: 1200),
                          in: bounds, locked: false, square: false)
    equal(moved, CGRect(x: 800, y: 600, width: 400, height: 200))
    let resized = Area.drag(previous: box, from: CGPoint(x: 500, y: 350), to: CGPoint(x: 800, y: 450),
                            in: bounds, locked: true, square: false)
    equal(resized, CGRect(x: 100, y: 150, width: 600, height: 300))
    let square = Area.drag(previous: .zero, from: CGPoint(x: 100, y: 70), to: CGPoint(x: -50, y: 200),
                           in: bounds, locked: false, square: true)
    equal(square, CGRect(x: 0, y: 70, width: 100, height: 100))
    print("Area selection, movement, aspect ratio and edge clamping passed")
}
checkArea()
