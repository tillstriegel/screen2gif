import Foundation
import Testing
@testable import Studio

struct BatchExportTests {
    @Test func filenamesAreVisibleAndStayInsideTheChosenFolder() {
        #expect(BatchExport.filename("  ... ") == "Recording")
        #expect(BatchExport.filename(" ../Final: Demo\n2 ") == "-Final- Demo-2")
        #expect(BatchExport.filename("/Users/Projects") == "-Users-Projects")
        let long = BatchExport.filename(String(repeating: "☀️", count: 300))
        #expect(!long.isEmpty && long.utf8.count <= 200)
        for word in ["ç", "c\u{0327}", "촬영", "🎯"] {
            let title = String(repeating: word, count: 150)
            let name = BatchExport.filename(title)
            #expect(!name.isEmpty && title.hasPrefix(name))
            #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 200)
        }
    }

    @Test func simultaneousExportsNeverReplaceExistingFilesOrLinks() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let name = "Review"
        let existing = folder.appendingPathComponent("Review.gif")
        let link = folder.appendingPathComponent("Review 2.gif")
        let source = folder.appendingPathComponent("sample.gif")
        let original = Data("Do not change".utf8)
        let content = Data("New export".utf8)
        try original.write(to: existing)
        try content.write(to: source)
        try files.createSymbolicLink(at: link, withDestinationURL: existing)
        let results = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<6 { group.addTask { try await BatchExport.save(source, named: name, in: folder) } }
            var urls: [URL] = []
            for try await url in group { urls.append(url) }
            return urls
        }
        #expect(Set(results.map(\.lastPathComponent)) == Set((3...8).map { "Review \($0).gif" }))
        #expect(try Data(contentsOf: existing) == original)
        #expect(try Data(contentsOf: link) == original)
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == existing.path)
        for file in results {
            #expect(try Data(contentsOf: file) == content)
        }
        #expect(try files.contentsOfDirectory(atPath: folder.path).count == 9)
    }
}
