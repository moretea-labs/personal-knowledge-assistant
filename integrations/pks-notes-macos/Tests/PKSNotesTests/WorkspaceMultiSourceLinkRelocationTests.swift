import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceMultiSourceLinkRelocationTests: XCTestCase {
    func testMovingTargetRepairsEveryExactIncomingLinkAndPreservesSameNameDecoy() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Multi-Source-Relocation-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let docs = root.appendingPathComponent("Docs", isDirectory: true)
        let archive = root.appendingPathComponent("Archive", isDirectory: true)
        let references = root.appendingPathComponent("References", isDirectory: true)
        let mapFolder = root.appendingPathComponent("Map", isDirectory: true)
        let decoyFolder = root.appendingPathComponent("Decoy", isDirectory: true)
        for folder in [docs, archive, references, mapFolder, decoyFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: base) }

        let target = docs.appendingPathComponent("Target.md")
        let movedTarget = archive.appendingPathComponent("Target.md")
        let decoy = decoyFolder.appendingPathComponent("Target.md")
        let firstReference = references.appendingPathComponent("First.md")
        let secondReference = references.appendingPathComponent("Second.md")
        let mapNote = mapFolder.appendingPathComponent("Study.md")
        let decoyReference = references.appendingPathComponent("Decoy.md")
        let unrelatedReference = references.appendingPathComponent("External.md")

        let targetSource = "# Target\n[Self](Target.md#Intro)\n"
        let firstSource = "[Primary](../Docs/Target.md#Intro)\n"
        let secondSource = "[Secondary](/Docs/Target.md#Details)\n"
        let mapSource = "# Plan\n- Reading\n  [Textbook](../Docs/Target.md#page=4)\n- Keep\n"
        let decoySource = "# Different target\n"
        let decoyLinkSource = "[Decoy](../Decoy/Target.md#Only)\n"
        let externalSource = "[External](https://example.org/reference)\n"
        try targetSource.write(to: target, atomically: true, encoding: .utf8)
        try decoySource.write(to: decoy, atomically: true, encoding: .utf8)
        try firstSource.write(to: firstReference, atomically: true, encoding: .utf8)
        try secondSource.write(to: secondReference, atomically: true, encoding: .utf8)
        try mapSource.write(to: mapNote, atomically: true, encoding: .utf8)
        try decoyLinkSource.write(to: decoyReference, atomically: true, encoding: .utf8)
        try externalSource.write(to: unrelatedReference, atomically: true, encoding: .utf8)

        let defaults = UserDefaults.standard
        let keys = ["PKSNotesWorkspace", "PKSNotesWorkspaceBookmark", "PKSNotesLastOpenedMarkdown"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.moveItem(target, to: archive)
        XCTAssertEqual(result, movedTarget)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedTarget.path))

        let canonical = try XCTUnwrap(
            WorkspaceFiles.canonicalLinkTarget(for: movedTarget, in: root)
        )
        XCTAssertEqual(
            try String(contentsOf: movedTarget, encoding: .utf8),
            "# Target\n[Self](\(canonical)#Intro)\n"
        )
        XCTAssertEqual(
            try String(contentsOf: firstReference, encoding: .utf8),
            "[Primary](\(canonical)#Intro)\n"
        )
        XCTAssertEqual(
            try String(contentsOf: secondReference, encoding: .utf8),
            "[Secondary](\(canonical)#Details)\n"
        )

        let updatedMap = try String(contentsOf: mapNote, encoding: .utf8)
        XCTAssertEqual(
            updatedMap,
            "# Plan\n- Reading\n  [Textbook](\(canonical)#page=4)\n- Keep\n"
        )
        let mapNodes = MindMapOutline.nodes(in: updatedMap)
        let reading = try XCTUnwrap(mapNodes.first { $0.title == "Reading" })
        let readingPresentation = try XCTUnwrap(
            MindMapOutline.presentations(in: updatedMap, nodes: mapNodes)[reading.id]
        )
        XCTAssertEqual(readingPresentation.links.map(\.target), ["\(canonical)#page=4"])

        XCTAssertEqual(try String(contentsOf: decoy, encoding: .utf8), decoySource)
        XCTAssertEqual(try String(contentsOf: decoyReference, encoding: .utf8), decoyLinkSource)
        XCTAssertEqual(try String(contentsOf: unrelatedReference, encoding: .utf8), externalSource)
    }
}
