import Foundation
import Testing
@testable import Studio

struct TimelineWindowTests {
    @Test func aBookmarkMustFitTheRestoredEdit() throws {
        let full = TimelineWindow(duration: 100)
        func bookmark(at time: Double, range: Range<Double>) -> EditorPosition {
            EditorPosition(playhead: time, selection: range, selectionOnly: true, window: full.focus(on: 35..<45))
        }
        let marker = bookmark(at: 100, range: 37..<42)
        let data = try JSONEncoder().encode(marker)
        #expect(try JSONDecoder().decode(EditorPosition.self, from: data) == marker)
        #expect(marker.fits(duration: 100))
        #expect(!marker.fits(duration: 120))
        #expect(!bookmark(at: -1, range: 37..<42).fits(duration: 100))
        #expect(!bookmark(at: 101, range: 37..<42).fits(duration: 100))
        #expect(!bookmark(at: 37, range: -2..<38).fits(duration: 100))
        #expect(!bookmark(at: 37, range: 37..<101).fits(duration: 100))
        #expect(!bookmark(at: 37, range: 37..<37).fits(duration: 100))

        let short = TimelineWindow(duration: 0.08)
        let still = EditorPosition(playhead: 0, selection: short.range, selectionOnly: false, window: short)
        #expect(still.fits(duration: 0.08))
    }

    @Test func zoomClampsToBothEndsAndHasAMinimumSpan() {
        let full = TimelineWindow(duration: 100)
        let zoom = full.zoom(by: 4, around: 40)
        #expect(zoom.range == 27.5..<52.5)
        #expect(zoom.centered(at: -7).range == 0..<25)
        #expect(zoom.centered(at: 102).range == 75..<100)
        #expect(zoom.zoom(by: 0.1, around: 1) == full)
        #expect(zoom.zoom(by: 1000, around: 50).range == 49.875..<50.125)
        let short = TimelineWindow(duration: 0.125)
        #expect(!short.canZoomIn)
        #expect(short.zoom(by: 2, around: 0) == short)
    }

    @Test func focusLeavesContextAndKeepsTheWholeSelectionVisible() {
        let full = TimelineWindow(duration: 100)
        #expect(full.focus(on: 35..<45).range == 34..<46)
        #expect(full.focus(on: 99..<100).range == 98.8..<100)
        #expect(full.focus(on: 0..<100) == full)
        let zoom = full.focus(on: 0..<90)
        #expect(zoom.zoomed && zoom.shows(0) && zoom.shows(90))
    }

    @Test func screenTimeRoundTripIncludesTheOffset() {
        let zoom = TimelineWindow(duration: 40).zoom(by: 2, around: 18)
        #expect(zoom.range == 8..<28)
        #expect(zoom.x(12, width: 500) == 100)
        #expect(zoom.x(4, width: 500) < 0)
        #expect(zoom.time(at: 100, width: 500) == 12)
        #expect(zoom.time(at: 600, width: 500) == 28)
        #expect(zoom.time(at: -10, width: 500) == 8)
        #expect(zoom.afterEdit(duration: 25, playhead: 21).range == 5..<25)
        #expect(zoom.afterEdit(duration: 40, playhead: 26) == zoom)
    }
}
