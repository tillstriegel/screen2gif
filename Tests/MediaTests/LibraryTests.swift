import Foundation
import Testing
import UniformTypeIdentifiers
import Media
@testable import Studio

struct LibraryTests {
    private func project() -> Project {
        Project(id: UUID(), title: "Test", created: .now, size: CGSize(width: 640, height: 360),
                seconds: 4, timeline: Timeline(duration: 4))
    }

    @Test func sharingNeverFallsBackToTheSourceMovie() {
        var item = project()
        item.timeline.apply(.trim, to: 1..<2)
        item.timeline.crop = CGRect(x: 24, y: 30, width: 168, height: 128)
        #expect(item.exportForSharing == nil)
        #expect(item.dragExport().registeredTypeIdentifiers.isEmpty)
        item.lastExport = item.movie
        #expect(item.exportForSharing == nil)
    }

    @Test func aReplacedOrMissingFileCannotBeDragged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("saved".utf8)
        try bytes.write(to: url)
        var item = project()
        item.recordExport(url, bytes: bytes.count, size: item.size, selectionOnly: true)
        let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(item))
        #expect(reopened.exportForSharing == url)
        #expect(reopened.exportInfo?.selectionOnly == true)
        #expect(reopened.dragExport().hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: url.path)
        #expect(reopened.exportForSharing == nil)
        #expect(reopened.dragExport().registeredTypeIdentifiers.isEmpty)
        try Data("other project".utf8).write(to: url, options: .atomic)
        #expect(reopened.exportForSharing == nil)
        #expect(reopened.previousExport == url)
        try FileManager.default.removeItem(at: url)
        #expect(reopened.previousExport == nil)
        #expect(reopened.exportForSharing == nil)
    }

    @Test func anOlderProjectCanStillRevealItsExport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("video".utf8).write(to: url)
        var item = project()
        item.lastExport = url
        let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(item))
        #expect(reopened.previousExport == url)
        #expect(reopened.exportForSharing == nil)
    }
}
