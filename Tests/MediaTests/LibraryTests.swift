import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Media
@testable import Studio

struct LibraryTests {
    private func project() -> Project {
        Project(id: UUID(), title: "Test", created: .now, size: CGSize(width: 640, height: 360),
                seconds: 4, timeline: Timeline(duration: 4))
    }

    @Test func invalidEditsDoNotReachThePlayerOrHideHealthyProjects() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        func add(_ modify: (inout [String: Any]) -> Void) throws -> Project {
            let item = project()
            let directory = root.appendingPathComponent(item.id.uuidString)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data([1]).write(to: directory.appendingPathComponent("Source.mov"))
            let data = try JSONEncoder().encode(item)
            var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            modify(&json)
            try JSONSerialization.data(withJSONObject: json).write(to: directory.appendingPathComponent("Project.json"))
            return item
        }
        let healthy = try add { _ in }
        _ = try add { $0["timeline"] = ["clips": []] }
        _ = try add { $0["timeline"] = ["clips": [["start": 0, "length": 1, "rate": 0]]] }
        _ = try add { $0["timeline"] = ["clips": [["start": 0, "length": -1, "rate": 1]]] }
        _ = try add { $0["timeline"] = ["clips": [["start": 3, "length": 2, "rate": 1]]] }
        _ = try add { $0["timeline"] = ["clips": [["start": 0, "length": 2, "rate": 1]], "crop": [[0, 0], [0, 9]]] }
        _ = try add { $0["size"] = [1e100, 1e100] }
        _ = try add { $0["id"] = UUID().uuidString }
        _ = try add { $0 = [:] }
        let library = try ProjectLibrary(root: root)
        #expect(library.projects == [healthy])
        #expect(library.unavailable.count == 8)
        #expect(library.unavailable.allSatisfy { $0.backup == nil })
    }

    @Test func theLibraryIgnoresLinksToOtherProjects() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let first = project(), second = project()
        let source = root.appendingPathComponent(first.id.uuidString)
        let other = root.appendingPathComponent(second.id.uuidString)
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        let movie = source.appendingPathComponent("Source.mov")
        try Data([1]).write(to: movie)
        try JSONEncoder().encode(first).write(to: source.appendingPathComponent("Project.json"))
        try JSONEncoder().encode(second).write(to: other.appendingPathComponent("Project.json"))
        try files.createSymbolicLink(at: other.appendingPathComponent("Source.mov"), withDestinationURL: movie)
        try files.createSymbolicLink(at: root.appendingPathComponent(UUID().uuidString), withDestinationURL: source)

        let library = try ProjectLibrary(root: root)
        #expect(library.projects == [first])
        #expect(library.unavailable.count == 1)
        #expect(library.unavailable.first?.hasMovie == false)
    }

    @Test(arguments: [false, true])
    func recoverMovieWhenNeitherSettingsFileIsReadable(damaged: Bool) async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let movie = folder.appendingPathComponent("Source.mov")
        let writer = try FrameWriter(url: movie, width: 120, height: 80, fps: 10)
        let context = try #require(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        for _ in 0..<12 { try await writer.appendWhenReady(image) }
        try await writer.finish()
        let original = try Data(contentsOf: movie)
        let metadata = folder.appendingPathComponent("Project.json")
        let backup = folder.appendingPathComponent("Backup.json")
        if damaged {
            try Data("damaged settings".utf8).write(to: metadata)
            try Data("damaged backup".utf8).write(to: backup)
        }
        let entry = try #require(ProjectLibrary(root: root).unavailable.first)
        #expect(entry.hasMovie && entry.backup == nil)
        let recovered = try await entry.restore()
        #expect(recovered.id == id && recovered.size == CGSize(width: 120, height: 80))
        #expect(recovered.seconds == 1.2 && recovered.timeline == Timeline(duration: 1.2))
        #expect(recovered.settings.width == 120 && recovered.lastExport == nil && recovered.exportInfo == nil)
        #expect(try Data(contentsOf: movie) == original)
        #expect(try JSONDecoder().decode(Project.self, from: Data(contentsOf: backup)) == recovered)
        #expect(try ProjectLibrary(root: root).projects == [recovered])
        let copies = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Unreadable-") }
        let archived = try copies.map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(archived.sorted() == (damaged ? ["damaged backup", "damaged settings"] : []))
        await #expect(throws: MediaError.self) { try await entry.restore() }
    }

    @Test func failedMovieRecoveryLeavesDamagedSettingsInPlace() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let metadata = folder.appendingPathComponent("Project.json")
        let damaged = Data("damaged settings".utf8)
        try damaged.write(to: metadata)
        let movie = folder.appendingPathComponent("Source.mov")
        try Data("damaged movie".utf8).write(to: movie)
        let entry = try #require(ProjectLibrary(root: root).unavailable.first)
        await #expect(throws: (any Error).self) { try await entry.restore() }
        #expect(try Data(contentsOf: metadata) == damaged)
        #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["Project.json", "Source.mov"])
    }

    @Test func restoreRequiresTheCorrectSourceAndPreservesDamagedMetadata() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        var item = project()
        item.timeline.crop = CGRect(x: 44, y: 30, width: 400, height: 254)
        item.timeline.setAnnotation(Annotation(kind: .cover, from: .zero, to: CGPoint(x: 150, y: 92), color: .white))
        let folder = root.appendingPathComponent(item.id.uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = root.appendingPathComponent("demo.gif")
        try Data([1]).write(to: output)
        item.recordExport(output, bytes: 1, size: item.size, selectionOnly: false)
        let damaged = Data("damaged project".utf8)
        let metadata = folder.appendingPathComponent("Project.json")
        let backup = folder.appendingPathComponent("Backup.json")
        try damaged.write(to: metadata)
        try JSONEncoder().encode(item).write(to: backup)
        let missing = try #require(ProjectLibrary(root: root).unavailable.first)
        #expect(!missing.hasMovie && missing.backup == nil)
        try Data([1]).write(to: folder.appendingPathComponent("Source.mov"))
        let entry = try #require(ProjectLibrary(root: root).unavailable.first)
        #expect(entry.backup == item)
        try JSONEncoder().encode(project()).write(to: backup)
        await #expect(throws: MediaError.self) { try await entry.restore() }
        #expect(try Data(contentsOf: metadata) == damaged)
        try JSONEncoder().encode(item).write(to: backup)
        let recovered = try await entry.restore()
        #expect(recovered.timeline == item.timeline)
        #expect(recovered.lastExport == nil && recovered.exportForSharing == nil)
        #expect(try ProjectLibrary(root: root).projects == [recovered])
        await #expect(throws: MediaError.self) { try await entry.restore() }
        let names = try files.contentsOfDirectory(atPath: folder.path)
        let copy = try #require(names.first { $0.hasPrefix("Unreadable-") })
        #expect(try Data(contentsOf: folder.appendingPathComponent(copy)) == damaged)
    }

    @Test func restoreRejectsMovieReplacementWhileTheSheetIsOpen() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let item = project()
        let folder = root.appendingPathComponent(item.id.uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let movie = folder.appendingPathComponent("Source.mov")
        let backup = folder.appendingPathComponent("Backup.json")
        try JSONEncoder().encode(item).write(to: backup)
        try Data([1]).write(to: movie)
        let entry = try #require(ProjectLibrary(root: root).unavailable.first)
        try Data([2]).write(to: movie, options: .atomic)
        await #expect(throws: MediaError.self) { try await entry.restore() }
        #expect(!files.fileExists(atPath: folder.appendingPathComponent("Project.json").path))
        #expect(try Data(contentsOf: movie) == Data([2]))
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

    @Test func searchFindsProjectNamesAndCaptions() {
        var item = project()
        item.title = "Résumé"
        item.timeline.setAnnotation(Annotation(kind: .caption, from: .zero, to: CGPoint(x: 150, y: 92),
                                               color: .white, text: "Send the handoff"), during: 1..<2)
        #expect(item.matches("resume"))
        #expect(item.matches("HANDOFF"))
        #expect(!item.matches("unrelated"))
        item.timeline.apply(.cut, to: 1..<2)
        #expect(!item.matches("handoff"))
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

    @Test func previousExportDatesStillMatchAfterReload() throws {
        struct EarlierExport: Encodable {
            let bytes = 5
            let size = CGSize(width: 320, height: 240)
            let selectionOnly = false
            let modified: Date
        }
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? files.removeItem(at: url) }
        try Data("saved".utf8).write(to: url)
        for i in 0..<20 {
            let date = Date(timeIntervalSinceReferenceDate: 750_000_000 + Double(i) / 5_000)
            try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            let values = try files.attributesOfItem(atPath: url.path)
            let stored = try #require(values[.modificationDate] as? Date)
            let data = try JSONEncoder().encode(EarlierExport(modified: stored))
            let record = try JSONDecoder().decode(SavedExport.self, from: data)
            #expect(record.matches(url))
        }
    }

    @Test func aSameSizeReplacementCannotBeSharedEvenIfItKeepsTheDate() throws {
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? files.removeItem(at: url) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("saved".utf8).write(to: url)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        var item = project()
        item.recordExport(url, bytes: 5, size: item.size, selectionOnly: false)
        let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(item))
        #expect(reopened.exportForSharing == url)
        try Data("other".utf8).write(to: url, options: .atomic)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        #expect(reopened.exportForSharing == nil)
        #expect(reopened.previousExport == url)
    }

    @Test func aDelayedDragChecksTheFileWhenTheReceiverRequestsIt() async throws {
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? files.removeItem(at: url) }
        try Data("movie".utf8).write(to: url)
        var item = project()
        item.recordExport(url, bytes: 5, size: item.size, selectionOnly: false)
        func read(_ provider: NSItemProvider) async -> URL? {
            await withCheckedContinuation { result in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    result.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                }
            }
        }
        #expect(await read(item.dragExport()) == url)
        let pending = item.dragExport()
        try Data("unrelated file".utf8).write(to: url, options: .atomic)
        #expect(await read(pending) == nil)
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
