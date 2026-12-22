import SwiftUI
import AVFoundation
import Media

@MainActor
final class Playback: ObservableObject {
    let player = AVPlayer()
    @Published var position = 0.0
    @Published var playing = false
    @Published var frames: [NSImage] = []
    @Published var selection = 0.0..<1.0
    @Published var loop = true
    private var observer: Any?
    private var end: NSObjectProtocol?
    private var loading: Task<Void, Never>?
    private var duration = 0.0
    private var pendingSeek = 0.0

    init() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) {
            [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.playing, time.seconds.isFinite else { return }
                self.position = min(time.seconds, self.duration)
            }
        }
    }

    func load(_ project: Project?, at time: Double = 0, failed: @escaping (Error) -> Void) {
        pause()
        loading?.cancel()
        if let end { NotificationCenter.default.removeObserver(end) }
        player.replaceCurrentItem(with: nil)
        frames = []
        duration = project?.timeline.duration ?? 0
        selection = 0..<duration
        pendingSeek = min(time, duration)
        position = pendingSeek
        guard let project else { return }
        loading = Task {
            do {
                let source = AVURLAsset(url: project.movie)
                guard let track = try await source.loadTracks(withMediaType: .video).first else {
                    throw MediaError("The source movie is unavailable.")
                }
                try Task.checkCancellation()
                let composition = AVMutableComposition()
                guard let output = composition.addMutableTrack(withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MediaError("Cannot create a video track.") }
                var cursor = CMTime.zero
                for clip in project.timeline.clips {
                    let range = CMTimeRange(start: clip.start.mediaTime, duration: clip.length.mediaTime)
                    try output.insertTimeRange(range, of: track, at: cursor)
                    output.scaleTimeRange(CMTimeRange(start: cursor, duration: range.duration),
                                          toDuration: clip.duration.mediaTime)
                    cursor = cursor + clip.duration.mediaTime
                }
                let item = AVPlayerItem(asset: composition)
                player.replaceCurrentItem(with: item)
                seek(pendingSeek)
                end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                    object: item, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self, self.playing else { return }
                            if self.loop { self.seek(0); self.player.play() }
                            else { self.pause(); self.position = self.duration }
                        }
                    }
                let generator = AVAssetImageGenerator(asset: composition)
                generator.maximumSize = CGSize(width: 200, height: 128)
                generator.requestedTimeToleranceAfter = 0.08.mediaTime
                generator.requestedTimeToleranceBefore = 0.08.mediaTime
                for i in 0..<14 {
                    try Task.checkCancellation()
                    let t = duration * (Double(i) + 0.25) / 14
                    let image = try await generator.image(at: t.mediaTime).image
                    try Task.checkCancellation()
                    frames.append(NSImage(cgImage: image, size: .zero))
                }
            } catch {
                if !Task.isCancelled && player.currentItem == nil { failed(error) }
            }
        }
    }

    func seek(_ time: Double) {
        position = min(max(0, time), duration)
        pendingSeek = position
        let safeTime = min(position, max(0, duration - 0.001))
        player.seek(to: safeTime.mediaTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func mark(_ seconds: Double, start: Bool) {
        guard seconds.isFinite, duration > 0 else { return }
        pause()
        let gap = min(1.0 / 60, duration)
        if start {
            let t = max(0, min(seconds, selection.upperBound - gap))
            selection = t..<selection.upperBound
            seek(t)
        } else {
            let t = min(duration, max(seconds, selection.lowerBound + gap))
            selection = selection.lowerBound..<t
            seek(t)
        }
    }

    func pause() { player.pause(); playing = false }

    func toggle() {
        if playing { pause(); return }
        guard player.currentItem != nil else { return }
        if position >= duration - 0.01 { seek(0) }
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
        let scale = bounds.width / visible.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = CGRect(x: -visible.minX * scale, y: -(size.height - visible.maxY) * scale,
                             width: size.width * scale, height: size.height * scale)
        CATransaction.commit()
    }
}

struct MovieSurface: NSViewRepresentable {
    let player: AVPlayer
    let size: CGSize
    let crop: CGRect?
    func makeNSView(context: Context) -> MovieView { MovieView(frame: .zero) }
    func updateNSView(_ view: MovieView, context: Context) {
        view.video.player = player
        view.size = size
        view.crop = crop
        view.needsLayout = true
    }
}
