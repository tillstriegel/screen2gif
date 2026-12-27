import Testing
@testable import Studio

struct TimeEntryTests {
    @Test func clockCarriesIntoMinutesAndHours() {
        #expect(timecode(.infinity) == "--:--.--")
        #expect(timecode(0) == "00:00.00")
        #expect(timecode(59.999) == "01:00.00")
        #expect(timecode(3599.996) == "1:00:00.00")
        #expect(timecode(3661.01) == "1:01:01.01")
        #expect(timecode(10923.456, milliseconds: true) == "3:02:03.456")
        #expect(timecode(360000.007, milliseconds: true) == "100:00:00.007")
    }

    @Test func acceptsSecondsAndClockTimes() {
        for value in ["10923.456", "10923,456", " 182:03.456 ", "3:02:03,456"] {
            var field = TimeEntry(0)
            field.text = value
            #expect(field.seconds(upTo: 15000) == 10923.456)
        }
        var field = TimeEntry(0)
        field.text = ".5"
        #expect(field.seconds(upTo: 1) == 0.5)
    }

    @Test func invalidTimesNeverChangeTheSelection() {
        for value in ["", ":", "1:", ":01", "1::02", "1:1:1:1", "3:60", "1:60:00", "0:60:01",
                      "1.5:03", "1.2.3", "1e2", "nan", "∞", "-0.1", "+0.1", "3 4", "301"] {
            var field = TimeEntry(2)
            field.text = value
            #expect(field.seconds(upTo: 300) == nil, "Accepted \(value)")
        }
    }

    @Test func relativeJumpAndDurationRespectBothEnds() {
        var field = TimeEntry(2)
        field.text = "-0:15"
        #expect(field.seconds(upTo: 80, relativeTo: 18) == 3)
        #expect(field.seconds(upTo: 80, relativeTo: 14) == nil)
        field.text = "−5"
        #expect(field.seconds(upTo: 80, relativeTo: 18) == 13)
        field.text = "+2.5"
        #expect(field.seconds(upTo: 80, relativeTo: 20) == 22.5)
        #expect(field.seconds(upTo: 80, relativeTo: 78) == nil)
        #expect(TimeEntry(5).range(to: field, duration: 10) == 5..<7.5)
        #expect(TimeEntry(8).range(to: field, duration: 10) == nil)
        #expect(TimeEntry(5).range(to: TimeEntry(5), duration: 10) == nil)
        #expect(TimeEntry(5).range(to: TimeEntry(4), duration: 10) == nil)
    }

    @Test func keepsUntouchedFrameTimesExact() {
        let start = 1001.0 / 30000
        let end = start * 147
        var field = TimeEntry(start)
        #expect(field.text == "00:00.033")
        #expect(field.range(to: TimeEntry(end), duration: end) == start..<end)
        field.text = "0.5"
        #expect(field.range(to: TimeEntry(end), duration: end) == 0.5..<end)
        field.text = "+0.2"
        #expect(field.seconds(upTo: 0.3, relativeTo: 0.1) == 0.3)
    }
}
