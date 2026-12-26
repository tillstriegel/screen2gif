import AppKit
import ScreenCaptureKit
import Media

struct CaptureOptions: Codable, Equatable {
    var fps = 30
    var cursor = true
    var clicks = true
    var retina = false
    var shadows = false
    var countdown = 3
    var duration = 0
    var hideDesktop = false

    /// The selection is in display points. The encoder needs even pixel
    /// dimensions, with the longer edge at most 4096 pixels.
    func pixelSize(for size: CGSize, displayScale: CGFloat) -> CGSize {
        let scale = retina ? displayScale : 1
        let longest = max(size.width, size.height)
        func even(_ points: CGFloat) -> CGFloat {
            // Divide last so the longest edge stays exactly 4096.
            let pixels = longest * scale > 4096 ? 4096 * points / longest : points * scale
            return max(2, floor(pixels / 2) * 2)
        }
        return CGSize(width: even(size.width), height: even(size.height))
    }
}

enum CaptureTarget {
    case area(CGDirectDisplayID, CGRect)
    case window(SCWindow)
}

/// Leave space for the pending movie fragments, poster and project metadata.
/// The highest recording bitrate uses about 10 MB per second.
struct RecordingSpace {
    private let available: () -> Int?
    private var nextCheck = 0.0

    static func freeBytes(in folder: URL) -> Int? {
        let values = try? FileManager.default.attributesOfFileSystem(forPath: folder.path)
        return (values?[.systemFreeSize] as? NSNumber)?.intValue
    }

    init(available: @escaping () -> Int?) { self.available = available }

    mutating func check(at seconds: Double) throws {
        guard seconds >= nextCheck else { return }
        nextCheck = seconds.rounded(.down) + 1
        guard let bytes = available(), bytes < 64_000_000 else { return }
        if seconds == 0 { throw MediaError("The disk is almost full. Free up space before recording.") }
        throw MediaError("Recording stopped because the disk is almost full. Free up space before recording again.")
    }
}

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    // SCStreamConfiguration does not retain its background color.
    private static let shadowBackground = CGColor(gray: 1, alpha: 1)
    private let queue = DispatchQueue(label: "screen2gif.frames", qos: .userInitiated)
    private var stream: SCStream?
    private var windowLayout: SCStreamConfiguration?
    private let frames: RecordingFrames
    private var space: RecordingSpace
    private var timer: DispatchSourceTimer?
    private var stopped = false
    private let fps: Int
    var onError: ((Error) -> Void)?
    var onTime: ((Double) -> Void)?

    init(target: CaptureTarget, content: SCShareableContent, options: CaptureOptions, url: URL,
         capacity: @escaping (URL) -> Int? = RecordingSpace.freeBytes) throws {
        guard (1...60).contains(options.fps), (0...(Int.max / options.fps)).contains(options.duration) else {
            throw MediaError("Check the recording frame rate and stop time.")
        }
        var space = RecordingSpace { capacity(url.deletingLastPathComponent()) }
        try space.check(at: 0)
        self.space = space
        let config = SCStreamConfiguration()
        let filter: SCContentFilter
        var size: CGSize
        switch target {
        case let .area(id, rect):
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw MediaError("The selected display is no longer available.")
            }
            let excluded = content.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier ||
                (options.hideDesktop && $0.bundleIdentifier == "com.apple.finder")
            }
            filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            config.sourceRect = rect
            size = rect.size
        case let .window(window):
            filter = SCContentFilter(desktopIndependentWindow: window)
            config.ignoreShadowsSingleWindow = !options.shadows
            size = window.frame.size
            if options.shadows {
                // Leave room for the shadow. H.264 cannot keep a transparent
                // background, so composite the shadow on white during capture.
                size.width += 96
                size.height += 96
                config.captureResolution = options.retina ? .best : .nominal
                config.scalesToFit = false
                config.backgroundColor = Self.shadowBackground
                config.shouldBeOpaque = true
                windowLayout = config
            }
        }
        let pixels = options.pixelSize(for: size, displayScale: CGFloat(filter.pointPixelScale))
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = options.cursor
        config.showMouseClicks = options.clicks
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(options.fps))
        config.queueDepth = 5
        fps = options.fps
        let writer = try FrameWriter(url: url, width: config.width, height: config.height, fps: fps)
        frames = RecordingFrames(writer: writer, fps: fps, duration: options.duration)
        super.init()
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = capture
    }

    func begin() async throws {
        try await stream?.startCapture()
        queue.sync {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1 / Double(fps))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard !stopped, type == .screen,
              let info = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let frame = info.first, let status = frame[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        if let config = windowLayout {
            guard centerWindow(stream, config: config, frame: frame) else { return }
            windowLayout = nil
        }
        frames.receive(buffer)
    }

    /// The window frame excludes the shadow. The first stream sample tells
    /// us its actual extent. Let ScreenCaptureKit place subsequent frames
    /// directly in the encoder surface, without copying each image.
    private func centerWindow(_ stream: SCStream, config: SCStreamConfiguration,
                              frame: [SCStreamFrameInfo: Any]) -> Bool {
        guard let value = frame[.contentRect] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: value), !rect.isEmpty,
              let scale = frame[.scaleFactor] as? CGFloat, scale > 0 else { return true }
        if !config.destinationRect.isEmpty {
            // Frames queued before the update still start in the top left.
            return rect.origin != .zero
        }
        let width = min(CGFloat(config.width), (rect.width * scale).rounded())
        let height = min(CGFloat(config.height), (rect.height * scale).rounded())
        let x = floor((CGFloat(config.width) - width) / 2)
        let y = floor((CGFloat(config.height) - height) / 2)
        guard x > 0 || y > 0 else { return true }
        config.destinationRect = CGRect(x: x, y: y, width: width, height: height)
        stream.updateConfiguration(config) { [weak self] error in
            if let error { self?.stream(stream, didStopWithError: error) }
        }
        return false
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError?(error) }
    }

    private func tick() {
        guard !stopped else { return }
        do {
            if let seconds = try frames.tick(at: ProcessInfo.processInfo.systemUptime) {
                if frames.finished { timer?.cancel() }
                else { try space.check(at: seconds) }
                DispatchQueue.main.async { self.onTime?(seconds) }
            }
        } catch {
            timer?.cancel()
            DispatchQueue.main.async { self.onError?(error) }
        }
    }

    // The timer in the controls refreshes at 5 Hz. Split at the end of the
    // last accepted frame, even when the display has not caught up yet.
    var recordedDuration: Double { queue.sync { frames.recordedDuration } }

    func setPaused(_ value: Bool) {
        queue.sync {
            if !stopped { frames.setPaused(value) }
        }
    }

    func finish() async throws {
        queue.sync {
            stopped = true
            timer?.cancel()
        }
        try? await stream?.stopCapture()
        stream = nil
        try await frames.finish()
    }
}
