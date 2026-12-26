import Media
import Foundation

struct PauseReview: Identifiable {
    let project: Project
    let scope: Range<Double>
    let pauses: [Range<Double>]
    var id: UUID { project.id }
}

struct PauseChoices {
    var minimum = PauseFinder.minimum
    var keep = 1.0
    var skipped = Set<Range<Double>>()

    func selection(in pauses: [Range<Double>]) -> (visible: [Range<Double>], edits: PauseEdits) {
        let visible = pauses.filter { $0.upperBound - $0.lowerBound >= minimum - 0.000001 }
        let included = visible.filter { !skipped.contains($0) }
        return (visible, PauseEdits(pauses: included, keeping: keep))
    }
}

/// Times refer to the original edit until the user applies all the cuts.
struct PauseEdits: Equatable {
    let cuts: [Range<Double>]

    init(pauses: [Range<Double>], keeping seconds: Double) {
        // Keep equal parts of the start and end of each pause.
        cuts = pauses.compactMap { pause in
            let start = pause.lowerBound + seconds / 2
            let end = pause.upperBound - seconds / 2
            return start < end ? start..<end : nil
        }
    }

    var saved: Double { cuts.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } }

    func position(_ time: Double) -> Double {
        var result = time
        for cut in cuts {
            if time <= cut.lowerBound { break }
            result -= min(time, cut.upperBound) - cut.lowerBound
        }
        return max(0, result)
    }

    /// Show a little of the action on both sides of the pause.
    func preview(_ project: Project, around pause: Range<Double>) -> Project? {
        var sample = project
        if !cuts.isEmpty {
            guard let shortened = project.timeline.removing(cuts) else { return nil }
            sample.timeline = shortened
        }
        let start = max(0, position(pause.lowerBound) - 0.75)
        let end = min(sample.timeline.duration, position(pause.upperBound) + 0.75)
        guard start < end, let excerpt = sample.timeline.excerpt(start..<end) else { return nil }
        sample.timeline = excerpt
        return sample
    }
}

extension Studio {
    var canFindPauses: Bool {
        available && current != nil && !cropping && markup == nil &&
            playback.selection.upperBound - playback.selection.lowerBound >= PauseFinder.minimum
    }

    func findPauses() {
        let scope = playback.selection
        guard canFindPauses, let project = current, let excerpt = project.timeline.excerpt(scope) else { return }
        playback.pause()
        busy = MediaProgress("Finding pauses", fraction: 0)
        work = Task {
            do {
                let ranges = try await withProgress { progress in
                    try await PauseFinder.find(in: project.movie, timeline: excerpt, progress: progress)
                }
                try Task.checkCancellation()
                let pauses = ranges.map { range in
                    (scope.lowerBound + range.lowerBound)..<min(scope.upperBound, scope.lowerBound + range.upperBound)
                }
                pauseReview = PauseReview(project: project, scope: scope, pauses: pauses)
                complete()
            } catch { complete(error) }
        }
    }

    func shortenPauses(_ edits: PauseEdits) {
        guard let review = pauseReview, review.project == current,
              edits.cuts.allSatisfy({ $0.lowerBound >= review.scope.lowerBound && $0.upperBound <= review.scope.upperBound }),
              let timeline = review.project.timeline.removing(edits.cuts) else { return }
        let end = review.scope.upperBound == review.project.timeline.duration
            ? timeline.duration : min(timeline.duration, edits.position(review.scope.upperBound))
        guard review.scope.lowerBound < end else { return }
        let selection = review.scope.lowerBound..<end
        pauseReview = nil
        replace(timeline, at: min(timeline.duration, edits.position(playback.position)), selection: selection)
    }
}
