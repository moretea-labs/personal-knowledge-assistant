import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadPDFStudyNoteTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-pdf-studynote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    func testExplicitNewStudyNoteOpensAndCreatesMarkdownEvenWhenAdjacentOrHandwrittenNoteExists() throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Lecture.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let adjacentSameStem = dir.appendingPathComponent("Lecture.md")
        try "# Existing Stem Note\n".write(to: adjacentSameStem, atomically: true, encoding: .utf8)

        let handwrittenURL = dir.appendingPathComponent("Lecture - Notes.leafnote")
        try FileManager.default.createDirectory(at: handwrittenURL, withIntermediateDirectories: true)

        // 1. Even when studyNoteURL is already set to an adjacent .md or .leafnote,
        // explicit "New Study Note" must create & open "Lecture - Notes.md" (never no-op).
        let expectedNoteURL = dir.appendingPathComponent("Lecture - Notes.md")
        let firstOutcome = try IPadPDFDocumentHelpers.resolveExplicitMarkdownStudyNote(
            for: pdfURL,
            alreadyRegistered: { _ in false }
        )
        XCTAssertEqual(
            firstOutcome,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: true)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedNoteURL.path))
        let createdContent = try String(contentsOf: expectedNoteURL, encoding: .utf8)
        XCTAssertTrue(createdContent.hasPrefix("# Lecture"))

        // 2. If "Lecture - Notes.md" already has user edits and is registered in workspace,
        // triggering "New Study Note" again must still return .openAndSelect (opening split)
        // without overwriting its existing contents or redundantly registering it.
        let customBody = "# Lecture\n\nExisting user study notes.\n"
        try customBody.write(to: expectedNoteURL, atomically: true, encoding: .utf8)

        let reopenOutcome = try IPadPDFDocumentHelpers.resolveExplicitMarkdownStudyNote(
            for: pdfURL,
            alreadyRegistered: { $0.standardizedFileURL == expectedNoteURL.standardizedFileURL }
        )
        XCTAssertEqual(
            reopenOutcome,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: false)
        )
        XCTAssertEqual(try String(contentsOf: expectedNoteURL, encoding: .utf8), customBody)

        // 3. Meanwhile, ensureStudyNote (used by Box Excerpt / Quote) still keeps an
        // existing bound study note (such as a .leafnote) when present on disk.
        let ensureHandwritten = try IPadPDFDocumentHelpers.resolveEnsureStudyNote(
            for: pdfURL,
            currentStudyNoteURL: handwrittenURL,
            alreadyRegistered: { _ in true }
        )
        XCTAssertEqual(ensureHandwritten, .keepExisting(url: handwrittenURL))

        // 4. And if the previously bound note disappeared on disk, ensureStudyNote falls
        // back to creating/opening the Markdown study note.
        let missingURL = dir.appendingPathComponent("Deleted.md")
        let ensureMissing = try IPadPDFDocumentHelpers.resolveEnsureStudyNote(
            for: pdfURL,
            currentStudyNoteURL: missingURL,
            alreadyRegistered: { $0.standardizedFileURL == expectedNoteURL.standardizedFileURL }
        )
        XCTAssertEqual(
            ensureMissing,
            .openAndSelect(url: expectedNoteURL, kind: .markdown, shouldRegisterDocument: false)
        )
    }

    func testCreateStudyNoteRejectsSymbolicLinkTarget() throws {
        let dir = try makeTempDir()
        let pdfURL = dir.appendingPathComponent("Paper.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: pdfURL)

        let outsideTarget = dir.appendingPathComponent("Outside.md")
        try "secret".write(to: outsideTarget, atomically: true, encoding: .utf8)

        let symlinkNote = dir.appendingPathComponent("Paper - Notes.md")
        try FileManager.default.createSymbolicLink(at: symlinkNote, withDestinationURL: outsideTarget)

        XCTAssertThrowsError(try IPadPDFDocumentHelpers.createStudyNote(for: pdfURL))
        XCTAssertEqual(try String(contentsOf: outsideTarget, encoding: .utf8), "secret")
    }
}
