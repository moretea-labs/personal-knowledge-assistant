import Foundation
import XCTest
@testable import PKSNotes

@MainActor
final class WorkspaceExternalConflictRecoveryTests: XCTestCase {
    private func awaitCondition(
        timeout: Duration = .seconds(4),
        message: String = "The external file conflict was not observed.",
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), message)
    }

    func testExternalRevisionBlocksSaveAndBothVersionsRemainRecoverable() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-External-Conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        let original = "# Original source\n"
        let localDraft = "# Unsaved Leafspan draft\n"
        let externalRevision = "# External editor revision\n"
        try original.write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        try await awaitCondition(message: "The original note did not finish opening.") {
            model.selected == note && !model.loadingNote && model.draft == original
        }

        model.draft = localDraft
        XCTAssertTrue(model.isDirty)
        try externalRevision.write(to: note, atomically: true, encoding: .utf8)
        model.noteExternalPaths([note.path], in: root)

        try await awaitCondition {
            model.message != nil
        }
        XCTAssertEqual(model.draft, localDraft)
        XCTAssertEqual(model.baseline, original)
        XCTAssertTrue(model.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), externalRevision)

        model.save()
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), externalRevision,
                       "Saving a stale local draft must never overwrite the external revision.")
        XCTAssertEqual(model.draft, localDraft)
        XCTAssertEqual(model.baseline, original)
        XCTAssertTrue(model.isDirty)
        XCTAssertNotNil(model.message)

        let firstRecovery = try XCTUnwrap(model.saveDraftCopy())
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), externalRevision)
        XCTAssertEqual(try String(contentsOf: firstRecovery, encoding: .utf8), localDraft)
        XCTAssertTrue(WorkspaceFiles.contains(firstRecovery, in: root))
        XCTAssertEqual(model.selected, note)
        XCTAssertTrue(model.isDirty)

        let secondRecovery = try XCTUnwrap(model.saveDraftCopy())
        XCTAssertNotEqual(secondRecovery, firstRecovery)
        XCTAssertEqual(try String(contentsOf: firstRecovery, encoding: .utf8), localDraft)
        XCTAssertEqual(try String(contentsOf: secondRecovery, encoding: .utf8), localDraft)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), externalRevision)
        XCTAssertEqual(model.draft, localDraft)
        XCTAssertTrue(model.isDirty)
    }
}
