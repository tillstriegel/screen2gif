/// Sample the latest screen at a fixed frame rate. A delayed tick may skip
/// frames, but cannot extend the recording past the requested stop time.
struct RecordingClock {
    private let fps: Int64
    private let limit: Int64
    private var start: Double?
    private var offset: Int64 = 0
    private var frames: Int64 = 0
    private(set) var paused = false
    var finished: Bool { frames == limit }
    var recordedDuration: Double { Double(frames) / Double(fps) }

    init(fps: Int, duration: Int) {
        self.fps = Int64(fps)
        limit = duration == 0 ? .max : Int64(duration * fps)
    }

    mutating func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        offset = frames
        start = nil
    }

    /// The encoder can decline a frame when it is busy. Retry the last frame
    /// until it is accepted, even when the time limit has already passed.
    mutating func tick(at now: Double, append: (Int64) throws -> Bool) rethrows -> Double? {
        guard !paused, !finished else { return nil }
        let elapsed = max(0, now - (start ?? now))
        let index = min(limit - 1, offset + Int64((elapsed * Double(fps)).rounded()))
        guard index >= frames, try append(index) else { return nil }
        if start == nil { start = now }
        let previous = frames
        frames = index + 1
        // Refresh the display at 5 Hz, including after a missed timer event.
        guard previous == 0 || frames * 5 / fps > previous * 5 / fps || finished else { return nil }
        return recordedDuration
    }
}
