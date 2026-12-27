#if DEBUG
import Foundation
import Media

/// The caller checks that the library and all test files use a new temporary home.
@MainActor
func checkProjectDocuments(_ studio: Studio, source: Project, in folder: URL, images: [URL]) async throws {
    let files = FileManager.default
    let package = folder.appendingPathComponent("Walkthrough.screen2gif", isDirectory: true)
    var sample = source
    sample.title = "Résumé – Walkthrough"
    sample.pinned = true
    sample.lastExport = folder.appendingPathComponent("Personal folder/demo.gif")
    sample.settings.width = 200
    sample.settings.fps = 8
    sample.settings.direction = .bounce
    sample.settings.backdrop = Backdrop()
    sample.timeline.crop = CGRect(x: 10, y: 8, width: 300, height: 200)
    sample.timeline.setAnnotation(Annotation(kind: .cover, from: .zero, to: CGPoint(x: 110, y: 88),
                                             color: .black), during: 0.3..<1.9)
    sample.timeline.apply(.speed(2), to: 1.5..<2.5)
    sample.timeline.apply(.duplicate, to: 0.5..<1)
    sample.timeline.apply(.cut, to: 0..<0.2)
    let selected = studio.current
    studio.saveProjectCopy(sample, to: package)
    await studio.work?.value
    if let error = studio.error { throw MediaError(error) }
    precondition(studio.current == selected && studio.exportNotice != nil)
    let names = try files.contentsOfDirectory(atPath: package.path)
    precondition(Set(names) == ["Source.mov", "Project.json"])
    let metadata = package.appendingPathComponent("Project.json")
    let initial = try Data(contentsOf: metadata)
    let json = String(decoding: initial, as: UTF8.self)
    precondition(!json.contains(sample.id.uuidString) && !json.contains("Personal folder"))

    sample.title = "Updated name"
    studio.saveProjectCopy(sample, to: package)
    studio.cancel()
    await studio.work?.value
    let unchanged = try Data(contentsOf: metadata)
    precondition(initial == unchanged && studio.error == nil)
    guard var changed = try JSONSerialization.jsonObject(with: initial) as? [String: Any] else {
        throw MediaError("The saved project is not a JSON object.")
    }
    changed["title"] = "Updated elsewhere"
    let newer = try JSONSerialization.data(withJSONObject: changed)
    var wroteNewer = false
    do {
        try await ProjectDocument.Destination(package).save(sample) { _ in
            if !wroteNewer { wroteNewer = (try? newer.write(to: metadata, options: .atomic)) != nil }
        }
    } catch is MediaError {}
    guard wroteNewer, try Data(contentsOf: metadata) == newer else {
        throw MediaError("The save replaced a project that changed during the copy.")
    }
    try initial.write(to: metadata, options: .atomic)
    let extra = package.appendingPathComponent("Keep.txt")
    try Data("Keep this file".utf8).write(to: extra)
    do {
        try await ProjectDocument.Destination(package).save(sample, progress: { _ in })
        preconditionFailure("Replaced a folder that contained an unrelated file.")
    } catch is MediaError {}
    let retained = try Data(contentsOf: metadata)
    precondition(retained == initial && files.fileExists(atPath: extra.path))
    try files.removeItem(at: extra)
    studio.saveProjectCopy(sample, to: package)
    await studio.work?.value
    if let error = studio.error { throw MediaError(error) }

    let count = studio.projects.count
    let damaged = folder.appendingPathComponent("Damaged.screen2gif", isDirectory: true)
    try files.copyItem(at: package, to: damaged)
    let badMovie = damaged.appendingPathComponent("Source.mov")
    var bytes = try Data(contentsOf: badMovie)
    bytes[bytes.count / 2] ^= 1
    try bytes.write(to: badMovie)
    studio.importFiles([images[0], package, damaged, images[1]])
    await studio.work?.value
    guard let report = studio.importReport, report.projects.count == 2, let restored = studio.current else {
        throw MediaError(studio.importReport?.failures.first?.reason ?? "Missing project import report.")
    }
    precondition(report.failures.map(\.files) == [[damaged]] && studio.projects.count == count + 2)
    precondition(report.projects.first?.title == "Image sequence" && restored.title == sample.title)
    precondition(restored.id != sample.id && restored.timeline == sample.timeline && restored.settings == sample.settings)
    precondition(restored.lastExport == nil && restored.exportInfo == nil && !restored.isPinned)
    try files.removeItem(at: package)
    try files.removeItem(at: damaged)
    let reloaded = try Project.loadAll()
    precondition(reloaded.contains(restored) && files.fileExists(atPath: restored.thumbnail.path))
    func render(_ project: Project) async throws -> Data {
        let gif = try await Export.prepare(source: project.movie, size: project.size, timeline: project.timeline,
                                           settings: project.settings, engine: .builtIn)
        defer { gif.discard() }
        return try Data(contentsOf: gif.url)
    }
    let before = try await render(sample)
    let after = try await render(restored)
    precondition(before == after)
    print("Portable project save, cancel, replace, mixed import, damage detection and exact render passed")
}
#endif
