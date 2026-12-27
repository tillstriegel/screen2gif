import Foundation
import Testing
import Media
@testable import Studio

struct LibraryListTests {
    private func project(_ title: String, seconds: Double, created: Double, pinned: Bool = false) -> Project {
        Project(id: UUID(), title: title, created: Date(timeIntervalSince1970: created),
                size: CGSize(width: 640, height: 360), seconds: seconds,
                timeline: Timeline(duration: seconds), pinned: pinned)
    }

    @Test func orderingRespectsPinsNaturalNumbersAndEditedLengths() {
        let pinned = project("Pinned", seconds: 1, created: 0, pinned: true)
        var ten = project("Take 10", seconds: 30, created: 3)
        ten.timeline.apply(.trim, to: 0..<4)
        let two = project("Take 2", seconds: 5, created: 2)
        let three = project("Take 3", seconds: 15, created: 1)
        let sort = LibrarySort()
        let list = [pinned, ten, two, three]
        let sizes: [UUID: Int64] = [ten.id: 12, three.id: 14, pinned.id: 2]
        #expect(sort.arrange(list, by: .newest, sizes: sizes) == list)
        #expect(sort.arrange(list, by: .oldest, sizes: sizes) == [pinned, three, two, ten])
        #expect(sort.arrange(list, by: .name, sizes: sizes) == [pinned, two, three, ten])
        #expect(sort.arrange(list, by: .duration, sizes: sizes) == [pinned, three, two, ten])
        #expect(sort.arrange(list, by: .size, sizes: sizes) == [pinned, three, ten, two])
        let ties = [ten.id: Int64(12), two.id: 12, three.id: 12]
        #expect(sort.arrange(list, by: .size, sizes: ties) == list)
    }

    @Test func sortingUsesCurrentDataAfterEditsFilteringAndRefresh() {
        let sort = LibrarySort()
        var a = project("B", seconds: 10, created: 2)
        var b = project("A", seconds: 4, created: 1)
        #expect(sort.arrange([a, b], by: .name, sizes: [:]) == [b, a])
        a.settings.width = 124
        #expect(sort.arrange([a, b], by: .name, sizes: [:]) == [b, a])
        #expect(sort.arrange([b], by: .name, sizes: [:]) == [b])
        #expect(sort.arrange([a, b], by: .name, sizes: [:]) == [b, a])
        b.title = "C"
        #expect(sort.arrange([a, b], by: .name, sizes: [:]) == [a, b])
        b.pinned = true
        #expect(sort.arrange([a, b], by: .name, sizes: [:]) == [b, a])
        b.pinned = false
        #expect(sort.arrange([a, b], by: .duration, sizes: [:]) == [a, b])
        a.timeline.apply(.trim, to: 0..<2)
        #expect(sort.arrange([a, b], by: .duration, sizes: [:]) == [b, a])
        #expect(sort.arrange([a, b], by: .size, sizes: [a.id: 12, b.id: 6]) == [a, b])
        #expect(sort.arrange([a, b], by: .size, sizes: [a.id: 12, b.id: 15]) == [b, a])
    }

    @Test func removingTheCurrentProjectUsesItsVisibleNeighbors() {
        let a = project("A", seconds: 2, created: 3)
        let b = project("B", seconds: 4, created: 2)
        let c = project("C", seconds: 6, created: 1)
        #expect(ProjectRemoval(a, in: [b, a, c]).next == c.id)
        #expect(ProjectRemoval(a, in: [c, a]).next == c.id)
        #expect(ProjectRemoval(a, in: [a]).next == nil)
        #expect(ProjectRemoval(a, in: [b, c]).next == nil)
    }

    @Test func countsOnlyKnownSourcesAndRefreshesAfterChanges() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let a = project("A", seconds: 10, created: 2)
        let b = project("B", seconds: 20, created: 1)
        let missing = project("Missing", seconds: 3, created: 0)
        func add(_ project: Project, length: Int) throws -> URL {
            let folder = root.appendingPathComponent(project.id.uuidString)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 500).write(to: folder.appendingPathComponent("Poster.jpg"))
            let url = folder.appendingPathComponent("Source.mov")
            try Data(count: length).write(to: url)
            return url
        }
        let source = try add(a, length: 2055)
        _ = try add(b, length: 127)
        let ids = [a.id, b.id, missing.id]
        let first = try await LibraryStorage.read(ids, in: root)
        #expect(first.sizes == [a.id: 2055, b.id: 127])
        #expect(first.total(for: [a, b]) == 2182)
        #expect(first.total(for: [b]) == 127)
        #expect(first.total(for: [a, missing]) == nil)
        #expect(first.freeBytes != nil)
        try Data(count: 240).write(to: source)
        let next = try await LibraryStorage.read(ids, in: root)
        #expect(next.total(for: [a, b]) == 367)
    }

    @Test func ignoresLinkedSourcesAndLinkedProjectFolders() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let real = UUID(), linked = UUID(), alias = UUID()
        let folder = root.appendingPathComponent(real.uuidString)
        let second = root.appendingPathComponent(linked.uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.createDirectory(at: second, withIntermediateDirectories: false)
        let source = folder.appendingPathComponent("Source.mov")
        try Data(count: 411).write(to: source)
        try files.createSymbolicLink(at: second.appendingPathComponent("Source.mov"), withDestinationURL: source)
        try files.createSymbolicLink(at: root.appendingPathComponent(alias.uuidString), withDestinationURL: folder)
        let result = try await LibraryStorage.read([real, linked, alias], in: root)
        #expect(result.sizes == [real: 411])
    }
}
