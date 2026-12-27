import AVFoundation
import Media

/// The recorder owns this on its frame queue. ScreenCaptureKit sends new
/// images as the screen changes, so a still screen can reuse the last image.
final class RecordingFrames {
    private let writer: FrameWriter
    private var clock: RecordingClock
    private let holdInterval: Int64
    private var latest: CVPixelBuffer?
    private var changed = false
    private var lastWritten: Int64 = 0
    private var held: (buffer: CVPixelBuffer, index: Int64)?
    private var lastProgress: Double?
    var paused: Bool { clock.paused }
    var finished: Bool { clock.finished }
    var recordedDuration: Double { clock.recordedDuration }

    init(writer: FrameWriter, fps: Int, duration: Int) {
        self.writer = writer
        clock = RecordingClock(fps: fps, duration: duration)
        // Keep seeks near any cut, even on a completely static screen.
        holdInterval = Int64(max(1, fps / 3))
    }

    func receive(_ buffer: CVPixelBuffer) {
        latest = buffer
        changed = true
    }

    func setPaused(_ value: Bool) {
        clock.setPaused(value)
        lastProgress = nil
    }

    func tick(at now: Double) throws -> Double? {
        guard !clock.paused, !finished else { return nil }
        if lastProgress == nil { lastProgress = now }
        if let latest, let time = try clock.tick(at: now, append: { index in
            if !changed && index - lastWritten < holdInterval {
                held = (latest, index)
                return true
            }
            guard try writer.append(latest, at: index) else { return false }
            changed = false
            lastWritten = index
            held = nil
            return true
        }) {
            lastProgress = now
            return time
        }
        if let lastProgress, now - lastProgress > 8 {
            throw MediaError(latest == nil
                ? "No frames arrived. Check the selected window and screen recording permission."
                : "The movie encoder stopped responding. Check the available disk space.")
        }
        return nil
    }

    /// The sample at the last tick determines the duration for other players.
    /// Use the visible frame from that tick, even if a new image arrived on pause.
    func finish() async throws {
        latest = nil
        if let held {
            try await writer.appendWhenReady(held.buffer, at: held.index)
            self.held = nil
        }
        try await writer.finish()
    }
}
