import Foundation
import Media
import Testing
@testable import Studio

struct ExportSizeTests {
    private func project(_ width: Int, _ height: Int) -> Project {
        Project(id: UUID(), title: "Test", created: .now, size: CGSize(width: width, height: height),
                seconds: 4, timeline: Timeline(duration: 4))
    }

    @Test func eitherLimitCanDetermineTheWidth() {
        let landscape = project(1920, 1080)
        #expect(ExportBounds(width: " 640 ").fit(landscape) == CGSize(width: 640, height: 360))
        #expect(ExportBounds(height: "180").fit(landscape) == CGSize(width: 320, height: 180))
        #expect(ExportBounds(width: "326", height: "230").fit(landscape) == CGSize(width: 326, height: 183))
        #expect(ExportBounds(width: "900", height: "360").fit(landscape) == CGSize(width: 640, height: 360))
        #expect(ExportBounds(width: "4000", height: "2400").fit(landscape) == landscape.size)
        #expect(ExportBounds().fit(landscape) == landscape.size)
    }

    @Test func fitUsesTheCroppedPictureAndTheWholeCanvas() {
        var item = project(960, 540)
        item.timeline.crop = CGRect(x: 10, y: 20, width: 640, height: 480)
        #expect(ExportBounds(height: "300").fit(item) == CGSize(width: 400, height: 300))
        item.settings.backdrop = Backdrop()
        item.settings.backdrop?.canvas = .square
        #expect(ExportBounds(height: "300").fit(item) == CGSize(width: 300, height: 300))
        item.settings.backdrop?.canvas = .nineBySixteen
        #expect(ExportBounds(height: "641").fit(item) == CGSize(width: 360, height: 640))
        #expect(ExportBounds().fit(item) == item.settings.originalSize(for: item.contentSize))
    }

    @Test func tallPicturesNeverRoundPastTheHeightLimit() {
        let tall = project(300, 1800)
        #expect(ExportBounds(height: "202").fit(tall) == CGSize(width: 33, height: 198))
        #expect(ExportBounds(height: "12").fit(tall) == CGSize(width: 2, height: 12))
        #expect(ExportBounds(height: "11").fit(tall) == nil)
        for text in ["0", "1", "-2", "7.5", "four", String(repeating: "5", count: 25)] {
            #expect(ExportBounds(width: text).fit(tall) == nil)
            #expect(ExportBounds(height: text).fit(tall) == nil)
        }
    }
}
