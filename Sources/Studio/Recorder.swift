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
    private let queue = DispatchQueue(label: "screen2gif.frames", qos: .userInitiated)
    private var stream: SCStream?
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
                size.width += 96
                size.height += 96
            }
        }
        let scale = min(options.retina ? CGFloat(filter.pointPixelScale) : 1,
                        4096 / size.width, 4096 / size.height)
        config.width = max(2, Int(size.width * scale / 2) * 2)
        config.height = max(2, Int(size.height * scale / 2) * 2)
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
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sampleBuffer.imageBuffer else { return }
        frames.receive(buffer)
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
