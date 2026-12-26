import AppKit
import Testing
import Media
@testable import Studio

struct CopiedMarkTests {
    private let size = CGSize(width: 960, height: 540)
    private let target = CGSize(width: 480, height: 1080)

    @Test func aCopyHasNewIdentityAndUsesTheDestinationTiming() throws {
        for kind in Annotation.Kind.allCases {
            let text = kind == .step ? "3" : (kind == .caption ? "Nächster Schritt\n✓" : "")
            var original = Annotation(kind: kind, from: CGPoint(x: 28, y: 40), to: CGPoint(x: 88, y: 100),
                                      color: .yellow, text: text)
            original.dimsBackground = true
            var timeline = Timeline(duration: 5)
            timeline.setAnnotation(original, during: 1.2..<1.6)
            let mark = try #require(timeline.annotations.first)
            let data = try JSONEncoder().encode(CopiedMark(mark, size: size))
            let transfer = try JSONDecoder().decode(CopiedMark.self, from: data)
            let result = try transfer.place(in: size)
            #expect(result.id != original.id)
            #expect(result.ranges.isEmpty)
            #expect(result.kind == kind)
            #expect(result.color == original.color)
            #expect(result.text == text)
            #expect(result.dimsBackground == original.dimsBackground)
            #expect(result.from == original.from && result.to == original.to)
            timeline.setAnnotation(result, during: 3..<5)
            #expect(timeline.annotations.map(\.ranges) == [[1.2..<1.6], [3..<5]])
        }
    }

    @Test func positionsScaleAndStepsStayRoundAcrossAspectRatios() throws {
        let step = Annotation(kind: .step, from: .zero, to: CGPoint(x: 60, y: 60), color: .red, text: "12")
        let resized = try CopiedMark(step, size: size).place(in: target)
        #expect(resized.stepNumber == 12)
        #expect(resized.bounds == CGRect(x: 0, y: 45, width: 30, height: 30))
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 960, y: 540),
                               to: CGPoint(x: 960, y: 135), color: .blue)
        let copy = try CopiedMark(arrow, size: size).place(in: target)
        #expect(copy.from == CGPoint(x: 480, y: 1080))
        #expect(copy.to == CGPoint(x: 480, y: 270))
    }

    @Test func anExactScaleKeepsCoverEdgesOnWholePixels() throws {
        let cover = Annotation(kind: .cover, from: CGPoint(x: 58, y: 44),
                               to: CGPoint(x: 102, y: 84), color: .black)
        let transfer = CopiedMark(cover, size: CGSize(width: 159, height: 132))
        let doubled = try transfer.place(in: CGSize(width: 318, height: 264))
        #expect(doubled.bounds.integral == CGRect(x: 116, y: 88, width: 88, height: 80))
    }

    @Test func rejectsInvalidGeometryAndStepNumbers() {
        var mark = Annotation(kind: .step, from: .zero, to: CGPoint(x: 80, y: 80), color: .black, text: "0")
        #expect(throws: MediaError.self) { try CopiedMark(mark, size: size).place(in: target) }
        mark.text = "8"
        #expect(throws: MediaError.self) { try CopiedMark(mark, size: .zero).place(in: target) }
        #expect(throws: MediaError.self) { try CopiedMark(mark, size: size).place(in: .zero) }
        mark.from = CGPoint(x: -1, y: -1)
        #expect(throws: MediaError.self) { try CopiedMark(mark, size: size).place(in: target) }
        mark.from = .zero
        mark.to = CGPoint(x: 900, y: 900)
        #expect(throws: MediaError.self) { try CopiedMark(mark, size: size).place(in: target) }
    }

    @MainActor @Test func onlyCaptionsOfferPlainText() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let to = CGPoint(x: 60, y: 60)
        let caption = Annotation(kind: .caption, from: .zero, to: to, color: .black, text: "Choose Dusk")
        try CopiedMark(caption, size: size).write(to: board)
        #expect(board.string(forType: .string) == caption.text)
        let cover = Annotation(kind: .cover, from: .zero, to: to, color: .black)
        try CopiedMark(cover, size: size).write(to: board)
        #expect(board.types == [CopiedMark.type])
        let data = try #require(board.data(forType: CopiedMark.type))
        let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(keys.keys) == ["from", "to", "size", "kind", "color", "text", "dimmed"])
        #expect(keys["text"] as? String == "")
    }
}
