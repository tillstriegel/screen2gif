import SwiftUI
import AVFoundation
import Media

private let editTick = CMTime(value: 1, timescale: MovieComposition.editTimeScale)

extension Double {
    var mediaTime: CMTime {
        let scale = MovieComposition.editTimeScale
        guard let ticks = Int64(exactly: (self * Double(scale)).rounded()) else { return .zero }
        return CMTime(value: ticks, timescale: scale)
    }

    // Use the composition clock so seeking just before a boundary does
    // not cross it. At a boundary, step one tick into the new picture.
    var frameTime: CMTime { self > 0 ? mediaTime + editTick : .zero }
}

@MainActor
final class Playback: ObservableObject {
    let player = AVPlayer()
    @Published var position = 0.0
    @Published var playing = false
    struct Thumbnail {
        let image: CGImage
        let time: Double
    }
    static let thumbnailCount = 14
    @Published private(set) var frames: [Int: Thumbnail] = [:]
    @Published private(set) var timelineWindow = TimelineWindow(duration: 0)
    @Published var selection = 0.0..<1.0 {
        didSet { if playingSelection && selection != oldValue { pause() } }
    }
    @Published private(set) var playingSelection = false
    @Published var loop = true
    private var observer: Any?
    private var end: NSObjectProtocol?
    private var loading: Task<Void, Never>?
    private var thumbnails: Task<Void, Never>?
    private var duration: Double { timelineWindow.duration }
    private var movie: MovieComposition?
    private var pendingSeek = 0.0

    init() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.playing, time.seconds.isFinite else { return }
                self.position = min(time.seconds, self.duration)
                self.revealPlayhead()
            }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
        if let end { NotificationCenter.default.removeObserver(end) }
    }

    func load(_ project: Project?, at time: Double = 0, window: TimelineWindow? = nil, thumbnails: Bool = true,
              failed: @escaping (Error) -> Void) {
        pause()
        loading?.cancel()
        self.thumbnails?.cancel()
        if let end { NotificationCenter.default.removeObserver(end) }
        end = nil
        player.replaceCurrentItem(with: nil)
        frames = [:]
        movie = nil
        let length = project?.timeline.duration ?? 0
        timelineWindow = window.flatMap { $0.duration == length ? $0 : nil } ?? TimelineWindow(duration: length)
        selection = 0..<duration
        pendingSeek = min(time, duration)
        position = pendingSeek
        guard let project else { return }
        loading = Task {
            do {
                let movie = try await MovieComposition(source: project.movie, timeline: project.timeline)
                try Task.checkCancellation()
                self.movie = movie
                let item = AVPlayerItem(asset: movie.asset)
                player.replaceCurrentItem(with: item)
                seek(pendingSeek, reveal: false)
                end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                    object: item, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self, self.playing else { return }
                            let range = self.playingSelection ? self.selection : 0..<self.duration
                            if self.loop {
                                self.seek(range.lowerBound)
                                self.player.play()
                            } else {
                                let stop = self.playingSelection ? self.lastInSelection : self.duration
                                self.pause()
                                self.seek(stop)
                            }
                        }
                    }
                if thumbnails { loadThumbnails() }
            } catch {
                if !Task.isCancelled && player.currentItem == nil { failed(error) }
            }
        }
    }

    private func loadThumbnails() {
        thumbnails?.cancel()
        frames = [:]
        guard let stills = movie?.stills else { return }
        let window = timelineWindow
        thumbnails = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let generator = stills.generator(maximumSize: CGSize(width: 200, height: 128))
            var images: [Int: Thumbnail] = [:]
            // Separate requests can share a source frame. A batch seek can
            // fail on the second request when a still lasts several seconds.
            for i in 0..<Self.thumbnailCount {
                guard !Task.isCancelled else { return }
                let offset = window.length * (Double(i) + 0.25) / Double(Self.thumbnailCount)
                let time = window.range.lowerBound + offset
                guard let request = stills.time(at: time),
                      let frame = try? await generator.image(at: request) else { continue }
                guard !Task.isCancelled else { return }
                images[i] = Thumbnail(image: frame.image, time: time)
                // Show the first picture immediately, then update in groups.
                if images.count == 1 || images.count.isMultiple(of: 4) { self?.frames = images }
            }
            if !Task.isCancelled { self?.frames = images }
        }
    }

    func show(_ window: TimelineWindow) {
        guard window.duration == duration, window != timelineWindow else { return }
        timelineWindow = window
        loadThumbnails()
    }

    func zoom(by factor: Double) { show(timelineWindow.zoom(by: factor, around: position)) }
    func zoomToSelection() { show(timelineWindow.focus(on: selection)) }
    func fitTimeline() { show(TimelineWindow(duration: duration)) }

    func toggleZoom() {
        if timelineWindow.zoomed { fitTimeline() }
        else if selection != 0..<duration { zoomToSelection() }
        else { zoom(by: 2) }
    }

    private func revealPlayhead() {
        if !timelineWindow.shows(position) { show(timelineWindow.centered(at: position)) }
    }

    func seek(_ time: Double, reveal: Bool = true) {
        position = min(max(0, time), duration)
        pendingSeek = position
        if reveal { revealPlayhead() }
        guard let movie else { return }
        player.seek(to: movie.stepper.playbackTime(at: position), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(_ count: Int) {
        guard let stepper = movie?.stepper else { return }
        pause()
        var target = position
        for _ in 0..<abs(count) {
            target = stepper.step(from: target, forward: count > 0)
        }
        seek(target)
    }

    var canSelectFrame: Bool { movie != nil }
    var currentFrame: Range<Double>? { movie?.stepper.frameRange(at: position) }

    func selectFrame() {
        pause()
        guard let range = currentFrame else { return }
        selection = range
        seek(range.lowerBound)
    }

    func jumpToCut(forward: Bool) {
        guard let stepper = movie?.stepper else { return }
        pause()
        seek(stepper.boundary(from: position, forward: forward))
    }

    func mark(_ seconds: Double? = nil, start: Bool) {
        pause()
        let requested = seconds ?? position
        guard requested.isFinite, duration > 0 else { return }
        let time = min(duration, max(0, requested))
        if start {
            guard selection.upperBound - time > 0.00001 else { return }
            selection = time..<selection.upperBound
        } else {
            guard time - selection.lowerBound > 0.00001 else { return }
            selection = selection.lowerBound..<time
        }
        seek(time)
    }

    func pause() {
        let moving = playing && player.timeControlStatus == .playing
        player.pause()
        playing = false
        if playingSelection {
            player.currentItem?.forwardPlaybackEndTime = .invalid
            playingSelection = false
        }
        // The last display update can be one or more pictures behind.
        // An exact seek also restores frames the player dropped at speed.
        if moving {
            let time = player.currentTime().seconds
            if time.isFinite { seek(time) }
        }
    }

    // The upper bound is the first time outside the selection. Stop
    // one microsecond inside it so an exact seek cannot cross a cut.
    private var lastInSelection: Double {
        max(selection.lowerBound, selection.upperBound - 0.000001)
    }

    func toggle(selectionOnly: Bool = false) {
        if playing && (!selectionOnly || playingSelection) { pause(); return }
        guard let item = player.currentItem else { return }
        if selectionOnly {
            playingSelection = true
            item.forwardPlaybackEndTime = lastInSelection.mediaTime
            seek(selection.lowerBound)
        } else if position >= duration - 0.01 {
            seek(0)
        }
        playing = true
        player.play()
    }
}

final class MovieView: NSView {
    let video = AVPlayerLayer()
    var size = CGSize.zero
    var crop: CGRect?
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        video.videoGravity = .resize
        layer?.addSublayer(video)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let visible = crop ?? CGRect(origin: .zero, size: size)
        guard visible.width > 0, visible.height > 0 else { return }
        let x = bounds.width / visible.width
        let y = bounds.height / visible.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = CGRect(x: -visible.minX * x, y: -(size.height - visible.maxY) * y,
                             width: size.width * x, height: size.height * y)
        CATransaction.commit()
    }
}

struct MovieSurface: NSViewRepresentable {
    let player: AVPlayer
    let size: CGSize
    let crop: CGRect?
    var cornerRadius: CGFloat = 0
    func makeNSView(context: Context) -> MovieView { MovieView(frame: .zero) }
    func updateNSView(_ view: MovieView, context: Context) {
        view.video.player = player
        view.size = size
        view.crop = crop
        view.layer?.cornerRadius = cornerRadius
        view.needsLayout = true
    }
}
