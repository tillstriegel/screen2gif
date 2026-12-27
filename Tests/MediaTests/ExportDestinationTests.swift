import Foundation
import Media
import Testing
@testable import Studio

struct ExportDestinationTests {
    private let files = FileManager.default
    private let output = Data("Finished frame".utf8)
    private let original = Data("Before".utf8)
    private let revised = Data("Edited".utf8)

    private func temporaryFolder() throws -> URL {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    @Test func aNewFileAndAnUnchangedReplacementCanBeSaved() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Frame.png")
        try await ExportDestination(url).write(.frame(original))
        #expect(try Data(contentsOf: url) == original)
        try await ExportDestination(url).write(.frame(output))
        #expect(try Data(contentsOf: url) == output)
        #expect(try files.contentsOfDirectory(atPath: folder.path) == ["Frame.png"])
    }

    @Test func aSaveNeverRecreatesOrReplacesAChangedFile() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Frame.png")
        let missing = ExportDestination(url)
        try original.write(to: url)
        await #expect(throws: MediaError.self) { try await missing.write(.frame(output)) }
        #expect(try Data(contentsOf: url) == original)

        let replaced = ExportDestination(url)
        try revised.write(to: url, options: .atomic)
        await #expect(throws: MediaError.self) { try await replaced.write(.frame(output)) }
        #expect(try Data(contentsOf: url) == revised)

        let modified = ExportDestination(url)
        try original.write(to: url)
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 123)], ofItemAtPath: url.path)
        await #expect(throws: MediaError.self) { try await modified.write(.frame(output)) }
        #expect(try Data(contentsOf: url) == original)

        let removed = ExportDestination(url)
        try files.removeItem(at: url)
        await #expect(throws: MediaError.self) { try await removed.write(.frame(output)) }
        #expect(!files.fileExists(atPath: url.path))
    }

    @Test @MainActor func retryKeepsTheFinishedBytesAndCanBeCancelled() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let first = folder.appendingPathComponent("Frame.png")
        let second = folder.appendingPathComponent("Missing/Frame.png")
        let third = folder.appendingPathComponent("Frame 2.png")
        let destination = ExportDestination(first)
        try revised.write(to: first)
        var attempts: [URL] = []
        let saved = await destination.save(.frame(output)) { url, _ in
            attempts.append(url)
            if attempts.count == 1 { return second }
            if attempts.count == 2 { return third }
            return nil
        }
        #expect(attempts == [first, second])
        #expect(saved == third)
        #expect(try Data(contentsOf: third) == output)
        let cancelled = await destination.save(.frame(output)) { _, _ in nil }
        #expect(cancelled == nil)
        #expect(try Data(contentsOf: first) == revised)
    }

    @Test func aSameSizeEditCanKeepTheOriginalModificationDate() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Frame.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try original.write(to: url)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let destination = ExportDestination(url)
        try revised.write(to: url)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        await #expect(throws: MediaError.self) { try await destination.write(.frame(output)) }
        #expect(try Data(contentsOf: url) == revised)
    }

    @Test func concurrentNewFilesCannotOverwriteEachOther() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Frame.png")
        let destination = ExportDestination(url)
        let winners = await withTaskGroup(of: Data?.self) { group in
            for byte in UInt8(0)..<8 {
                group.addTask {
                    let data = Data([byte])
                    do {
                        try await destination.write(.frame(data))
                        return data
                    } catch { return nil }
                }
            }
            var results: [Data] = []
            for await result in group {
                if let result { results.append(result) }
            }
            return results
        }
        #expect(try winners == [Data(contentsOf: url)])
    }

    @Test func foldersAndLinksAreLeftAlone() async throws {
        let folder = try temporaryFolder()
        defer { try? files.removeItem(at: folder) }
        let target = folder.appendingPathComponent("Keep.png")
        let link = folder.appendingPathComponent("Link.png")
        try original.write(to: target)
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        for url in [link, folder] {
            await #expect(throws: MediaError.self) { try await ExportDestination(url).write(.frame(output)) }
        }
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try Data(contentsOf: target) == original)
    }
}
