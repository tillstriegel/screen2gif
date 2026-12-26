import Foundation
import Testing
@testable import Media

struct AnnotationTests {
    private let cover = Annotation(kind: .cover, from: CGPoint(x: 24, y: 8),
                                   to: CGPoint(x: 192, y: 64), color: .black)

    @Test func dimmingFollowsTheHighlightThroughCutsAndProjectReload() throws {
        var highlight = Annotation(kind: .highlight, from: cover.from, to: cover.to, color: .yellow)
        let legacy = try JSONEncoder().encode(highlight)
        #expect(!String(decoding: legacy, as: UTF8.self).contains("dimmed"))
        #expect(try !JSONDecoder().decode(Annotation.self, from: legacy).dimsBackground)
        var hidden = cover
        hidden.dimsBackground = true
        #expect(hidden == cover)

        highlight.dimsBackground = true
        var timeline = Timeline(duration: 5)
        timeline.setAnnotation(highlight, during: 2..<4)
        timeline.apply(.cut, to: 0..<1)
        let saved = try JSONEncoder().encode(timeline)
        let restored = try JSONDecoder().decode(Timeline.self, from: saved)
        #expect(restored.visibleAnnotations(at: 0.9).isEmpty)
        #expect(restored.visibleAnnotations(at: 1).first?.dimsBackground == true)
        #expect(restored.visibleAnnotations(at: 3).isEmpty)
    }

    @Test func layerChangesKeepNumbersAndTimingAcrossEditsAndReloads() throws {
        var timeline = Timeline(duration: 5)
        timeline.setAnnotation(cover)
        let step = Annotation(kind: .step, from: .zero, to: CGPoint(x: 72, y: 72), color: .blue, text: "11")
        timeline.setAnnotation(step, during: 1..<3)
        let front = timeline.annotations
        #expect(front.count == 2)
        timeline.moveAnnotation(step.id, to: 0)
        #expect(timeline.annotations == Array(front.reversed()))
        #expect(timeline.visibleAnnotations(at: 2).last?.id == cover.id)
        timeline.moveAnnotation(cover.id, to: -1)
        timeline.moveAnnotation(step.id, to: 2)
        timeline.moveAnnotation(UUID(), to: 0)
        #expect(timeline.annotations.first?.id == step.id)
        timeline.moveAnnotation(step.id, to: 1)
        #expect(timeline.annotations == front)
        let data = try JSONEncoder().encode(timeline)
        let saved = try JSONDecoder().decode(Timeline.self, from: data)
        #expect(saved.annotations == front)
        #expect(saved.annotations.last?.stepNumber == 11)
    }

    @Test func stepsRequireSquareBoundsAndPlainPositiveNumbers() {
        var step = Annotation(kind: .step, from: .zero, to: CGPoint(x: 44, y: 44), color: .red)
        for label in ["", "0", "012", "+8", "1000", "a", "1.5", "-1"] {
            step.text = label
            #expect(!step.isValid)
        }
        step.text = "999"
        #expect(step.isValid)
        step.to.y = 62
        #expect(!step.isValid)
    }

    @Test func legacyTimelinesOpenWithoutAnnotations() throws {
        let data = Data(#"{"clips":[{"start":0,"length":4,"rate":1}]}"#.utf8)
        let timeline = try JSONDecoder().decode(Timeline.self, from: data)
        #expect(timeline == Timeline(duration: 4))
        #expect(timeline.annotations.isEmpty)
    }

    @Test func holdingAFrameKeepsTheMarksVisibleAtThePlayhead() throws {
        var timeline = Timeline(duration: 4)
        timeline.setAnnotation(cover, during: 1.25..<1.75)
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 12, y: 8),
                               to: CGPoint(x: 80, y: 50), color: .red)
        timeline.setAnnotation(arrow, during: 1.5..<3)
        let held = timeline.holdFrame(1..<2, at: 1.5, adding: 2)
        #expect(held == 1.5..<3.75)
        #expect(timeline.duration == 6)
        #expect(timeline.annotations[0].ranges == [1.25..<3.75])
        #expect(timeline.annotations[1].ranges == [1.5..<5])
        #expect(timeline.visibleAnnotations(at: 3.75).map(\.kind) == [.arrow])
        let reopened = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(timeline))
        #expect(reopened == timeline)
        let again = timeline.holdFrame(3.75..<4, at: 3.75, adding: 0.5)
        #expect(again == 3.75..<4.5)
        #expect(timeline.annotations[0].ranges == [1.25..<3.75])
        #expect(timeline.annotations[1].ranges == [1.5..<5.5])
    }

    @Test func holdAtTheEndIncludesTheLastFrameAndRejectsBadTimes() {
        var timeline = Timeline(duration: 1)
        timeline.setAnnotation(cover, during: 0.5..<1)
        let original = timeline
        for value in [Double.nan, .infinity, -1, 0, 0.009, 61] {
            let result = timeline.holdFrame(0.75..<1, at: 1, adding: value)
            #expect(result == nil)
        }
        let wrongFrame = timeline.holdFrame(0.75..<1, at: 0.5, adding: 1)
        #expect(wrongFrame == nil)
        #expect(timeline == original)
        let held = timeline.holdFrame(0.75..<1, at: 1, adding: 60)
        #expect(held == 0.75..<61)
        #expect(timeline.annotations.first?.ranges == [0.5..<61])
    }

    @Test func editsDoNotChangeTimingOrLayerOrder() throws {
        var timeline = Timeline(duration: 5)
        timeline.setAnnotation(cover, during: 1..<3)
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 200, y: 50),
                               to: CGPoint(x: 80, y: 50), color: .red)
        timeline.setAnnotation(arrow)
        var changed = cover
        changed.color = .white
        timeline.setAnnotation(changed)
        #expect(timeline.annotations.map(\.id) == [cover.id, arrow.id])
        #expect(timeline.annotations[0].ranges == [1..<3])
        #expect(timeline.annotations[1].ranges == [0..<5])
        #expect(timeline.annotations[0].color == .white)
        #expect(timeline.annotations[1].bounds.minX == 80)
        #expect(timeline.annotations[1].isValid)
        let reopened = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(timeline))
        #expect(reopened == timeline)
        timeline.removeAnnotation(cover.id)
        #expect(timeline.annotations.map(\.id) == [arrow.id])
    }

    @Test func speedTrimReorderAndSelectionExport() throws {
        var timeline = Timeline(duration: 10)
        timeline.setAnnotation(cover, during: 2..<6)
        timeline.apply(.speed(2), to: 1..<9)
        #expect(timeline.annotations.first?.ranges == [1.5..<3.5])
        timeline.apply(.trim, to: 1..<4)
        #expect(timeline.annotations.first?.ranges == [0.5..<2.5])
        timeline.split(at: 1)
        #expect(timeline.moveClip(at: 1, before: 0) == 0..<2)
        #expect(timeline.annotations.first?.ranges == [0..<1.5, 2.5..<3])
        let selection = try #require(timeline.excerpt(1..<3))
        #expect(selection.annotations.first?.ranges == [0..<0.5, 1.5..<2])
        #expect(timeline.excerpt(1.5..<2.5)?.annotations.isEmpty == true)
        #expect(timeline.annotations.first?.ranges == [0..<1.5, 2.5..<3])
    }

    @Test func duplicatesCarryTheMarkAndCutsRemoveOnlyTheirOwnPortion() {
        var timeline = Timeline(duration: 12)
        timeline.setAnnotation(cover, during: 3..<5)
        timeline.apply(.duplicate, to: 2..<6)
        #expect(timeline.annotations.first?.ranges == [3..<5, 7..<9])
        timeline.apply(.moveToStart, to: 6..<10)
        #expect(timeline.annotations.first?.ranges == [1..<3, 7..<9])
        timeline.apply(.cut, to: 0..<4)
        #expect(timeline.annotations.first?.ranges == [3..<5])
        timeline.apply(.cut, to: 3..<5)
        #expect(timeline.annotations.isEmpty)
    }

    @Test func aWholeTimelineCoverRemainsContinuous() throws {
        var timeline = Timeline(duration: 7.3)
        timeline.setAnnotation(cover)
        timeline.apply(.speed(3), to: 1.1..<5.4)
        timeline.apply(.duplicate, to: 0.37..<1.58)
        timeline.split(at: 0.72)
        _ = timeline.moveClip(at: 0, before: timeline.clips.count)
        timeline.apply(.cut, to: 0.125..<0.475)
        let mark = try #require(timeline.annotations.first)
        #expect(mark.ranges.count == 1)
        #expect(mark.ranges[0].lowerBound == 0)
        #expect(abs(mark.ranges[0].upperBound - timeline.duration) < 0.000001)
    }

    @Test func playheadAndCoverUseTheSameFrameBoundariesAfterACut() {
        var timeline = Timeline(duration: 1)
        timeline.setAnnotation(cover, during: 0.4..<0.8)
        timeline.apply(.cut, to: 0..<0.1)
        #expect(timeline.visibleAnnotations(at: 0.3).first?.id == cover.id)
        #expect(timeline.visibleAnnotations(at: 0.7).isEmpty)
        timeline.setAnnotation(cover, during: 0.8..<timeline.duration)
        #expect(timeline.visibleAnnotations(at: timeline.duration).first?.id == cover.id)
    }

    @Test func cuttingAtTheEndOfACoverLeavesNoExtraRange() throws {
        var timeline = Timeline(duration: 1)
        timeline.setAnnotation(cover, during: 0.2..<0.4)
        timeline.apply(.cut, to: 0..<0.1)
        let excerpt = try #require(timeline.excerpt(0.3..<0.7))
        #expect(excerpt.annotations.isEmpty)
        timeline.apply(.cut, to: 0..<0.3)
        #expect(timeline.annotations.isEmpty)
    }

    @Test func reapplyingTheSameSpeedDoesNotCreateAnEdit() {
        var timeline = Timeline(duration: 4)
        timeline.apply(.speed(16), to: 2.1..<3.2)
        let original = timeline
        timeline.apply(.speed(16), to: timeline.clipRanges[1])
        #expect(timeline == original)
    }

    @Test func splittingFastMotionKeepsTheSourceFrameBoundary() {
        var timeline = Timeline(duration: 4)
        timeline.apply(.speed(16), to: 2.1..<3.2)
        timeline.split(at: 2.1 + 0.4 / 16)
        #expect(timeline.clips[2].start == 2.5)
        #expect(timeline.clips[1].start + timeline.clips[1].length == 2.5)
    }

    @Test func invalidMarksAndEmptyRangesCannotReplaceExistingTiming() {
        var timeline = Timeline(duration: 4)
        timeline.setAnnotation(cover, during: 1..<3)
        let original = timeline
        timeline.setAnnotation(cover, during: 4.000001..<4.000002)
        timeline.setAnnotation(cover, during: 2..<2)
        var invalid = cover
        invalid.to = invalid.from
        timeline.setAnnotation(invalid)
        timeline.setAnnotation(Annotation(kind: .caption, from: .zero, to: cover.to, color: .mint, text: "  "))
        #expect(timeline == original)
    }
}
