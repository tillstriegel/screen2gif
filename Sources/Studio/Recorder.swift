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

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "screen2gif.frames", qos: .userInitiated)
    private var stream: SCStream?
    private let writer: FrameWriter
    private var latest: CVPixelBuffer?
    private var timer: DispatchSourceTimer?
    private var clock: RecordingClock
    private var lastProgress = 0.0
    private var stopped = false
    private let fps: Int
    var onError: ((Error) -> Void)?
    var onTime: ((Double) -> Void)?

    init(target: CaptureTarget, content: SCShareableContent, options: CaptureOptions, url: URL) throws {
        guard (1...60).contains(options.fps), (0...(Int.max / options.fps)).contains(options.duration) else {
            throw MediaError("Check the recording frame rate and stop time.")
        }
        clock = RecordingClock(fps: options.fps, duration: options.duration)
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
        writer = try FrameWriter(url: url, width: config.width, height: config.height, fps: fps)
        super.init()
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = capture
    }

    func begin() async throws {
        try await stream?.startCapture()
        queue.sync {
            lastProgress = ProcessInfo.processInfo.systemUptime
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
        latest = buffer
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError?(error) }
    }

    private func tick() {
        guard !clock.paused, !stopped else { return }
        let now = ProcessInfo.processInfo.systemUptime
        do {
            if let latest, let seconds = try clock.tick(at: now, append: { try writer.append(latest, at: $0) }) {
                lastProgress = now
                if clock.finished { timer?.cancel() }
                DispatchQueue.main.async { self.onTime?(seconds) }
            } else if now - lastProgress > 8 {
                throw MediaError(latest == nil
                    ? "No frames arrived. Check the selected window and screen recording permission."
                    : "The movie encoder stopped responding. Check the available disk space.")
            }
        } catch {
            timer?.cancel()
            DispatchQueue.main.async { self.onError?(error) }
        }
    }

    func setPaused(_ value: Bool) {
        queue.sync {
            clock.setPaused(value)
            lastProgress = ProcessInfo.processInfo.systemUptime
        }
    }

    func finish() async throws {
        queue.sync {
            stopped = true
            timer?.cancel()
            latest = nil
        }
        try? await stream?.stopCapture()
        stream = nil
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.sync {
                self.writer.finish { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
        }
    }
}
