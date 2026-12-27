import Foundation
import Media
import Testing
@testable import Studio

struct ProjectDocumentTests {
    private func fixture(_ test: (URL, Data) throws -> Void) throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let package = folder.appendingPathComponent("Demo.SCREEN2GIF", isDirectory: true)
        try files.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let document = ProjectDocument(version: 1, title: "Demo", seconds: 5, size: CGSize(width: 1280, height: 720),
                                       timeline: Timeline(duration: 5), settings: ExportSettings(),
                                       movieSHA256: Data(repeating: 0, count: 32))
        let data = try JSONEncoder().encode(document)
        try data.write(to: package.appendingPathComponent("Project.json"))
        try Data([1]).write(to: package.appendingPathComponent("Source.mov"))
        try test(package, data)
    }

    @Test func aCopyCannotSupplyALibraryIDOrExportPath() throws {
        try fixture { package, data in
            var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let id = UUID()
            json["id"] = id.uuidString
            json["pinned"] = true
            json["lastExport"] = "file:///example.gif"
            try JSONSerialization.data(withJSONObject: json).write(to: package.appendingPathComponent("Project.json"))
            let first = try ProjectDocument.read(package).project
            let second = try ProjectDocument.read(package).project
            #expect(first.id != id && first.id != second.id)
            #expect(first.lastExport == nil && first.exportInfo == nil && !first.isPinned)
            #expect(first.settings == ExportSettings() && first.timeline == Timeline(duration: 5))
        }
    }

    @Test func rejectIncompleteOrUnsupportedCopiesBeforeReadingMedia() throws {
        try fixture { package, data in
            func reject(_ change: (inout [String: Any]) -> Void) throws {
                var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                change(&json)
                try JSONSerialization.data(withJSONObject: json).write(to: package.appendingPathComponent("Project.json"))
                #expect(throws: MediaError.self) { try ProjectDocument.read(package) }
            }
            try reject { $0["version"] = 2 }
            try reject { $0["seconds"] = 1 }
            try reject { $0["title"] = " " }
            try reject { $0["movieSHA256"] = "" }
            try reject { $0["size"] = [1e99, 540] }
            try reject { $0["timeline"] = ["clips": [["start": 0, "length": 1, "rate": 0]]] }
            for field in ["width", "fps", "colors", "endPause", "loop", "targetMB"] {
                try reject { json in
                    var settings = json["settings"] as? [String: Any]
                    settings?[field] = -2
                    json["settings"] = settings
                }
            }
        }
    }

    @Test func doNotFollowLinksToOtherFilesOrPackages() throws {
        try fixture { package, _ in
            let files = FileManager.default
            let alias = package.deletingLastPathComponent().appendingPathComponent("Alias.screen2gif")
            try files.createSymbolicLink(at: alias, withDestinationURL: package)
            #expect(throws: MediaError.self) { try ProjectDocument.read(alias) }
            for name in ["Source.mov", "Project.json"] {
                let item = package.appendingPathComponent(name)
                let outside = package.deletingLastPathComponent().appendingPathComponent(name)
                try files.moveItem(at: item, to: outside)
                try files.createSymbolicLink(at: item, withDestinationURL: outside)
                #expect(throws: MediaError.self) { try ProjectDocument.read(package) }
                try files.removeItem(at: item)
                try files.moveItem(at: outside, to: item)
            }
        }
    }
}
