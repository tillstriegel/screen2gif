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
    private var paused = false
    private var startedWaiting = 0.0
    private var start: Double?
    private var offset = 0.0
    private var stopped = false
    private let fps: Int
    var onError: ((Error) -> Void)?
    var onTime: ((Double) -> Void)?

    init(target: CaptureTarget, content: SCShareableContent, options: CaptureOptions, url: URL) throws {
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
            self.startedWaiting = ProcessInfo.processInfo.systemUptime
            let clock = DispatchSource.makeTimerSource(queue: self.queue)
            clock.schedule(deadline: .now(), repeating: 1 / Double(self.fps))
            clock.setEventHandler { [weak self] in self?.tick() }
            self.timer = clock
            clock.resume()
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
        guard !paused, !stopped else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let latest else {
            if now - startedWaiting > 8 {
                timer?.cancel()
                DispatchQueue.main.async { self.onError?(MediaError("No frames arrived. Check the selected window and screen recording permission.")) }
            }
            return
        }
        if start == nil { start = now }
        let index = Int64(((offset + now - (start ?? now)) * Double(fps)).rounded())
        do {
            try writer.append(latest, at: index)
            if index % Int64(max(1, fps / 5)) == 0 {
                let seconds = writer.duration
                DispatchQueue.main.async { self.onTime?(seconds) }
            }
        } catch {
            timer?.cancel()
            DispatchQueue.main.async { self.onError?(error) }
        }
    }

    func setPaused(_ value: Bool) {
        queue.sync {
            self.paused = value
            self.offset = self.writer.duration
            self.start = nil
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
