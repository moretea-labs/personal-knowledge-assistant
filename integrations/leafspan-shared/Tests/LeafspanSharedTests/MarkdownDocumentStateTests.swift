import Foundation
import XCTest
@testable import LeafspanShared

final class MarkdownDocumentStateTests: XCTestCase {
    private var tempRoot: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tempRoot = fm.temporaryDirectory.appendingPathComponent("LeafspanMarkdownDocStateTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, fm.fileExists(atPath: tempRoot.path) {
            try? fm.removeItem(at: tempRoot)
        }
    }

    func testInitialStateDefaultsAndDisplayTitle() {
        let untitled = LeafspanMarkdownDocumentState()
        XCTAssertNil(untitled.fileURL)
        XCTAssertNil(untitled.anonymousDraftID)
        XCTAssertEqual(untitled.draft, "")
        XCTAssertEqual(untitled.baseline, "")
        XCTAssertEqual(untitled.revision, 0)
        XCTAssertEqual(untitled.textEncoding, .utf8)
        XCTAssertEqual(untitled.lineEnding, .lf)
        XCTAssertEqual(untitled.displayTitle, "Untitled")
        XCTAssertFalse(untitled.isDirty)

        // Mismatched draft vs baseline without fileURL or anonymousDraftID stays clean.
        let unattached = LeafspanMarkdownDocumentState(draft: "edited", baseline: "base")
        XCTAssertFalse(unattached.isDirty)

        // Attached anonymous draft with mismatch is dirty.
        let draftID = UUID()
        let anon = LeafspanMarkdownDocumentState(anonymousDraftID: draftID, draft: "edited", baseline: "base")
        XCTAssertTrue(anon.isDirty)
        XCTAssertEqual(anon.displayTitle, "Untitled")

        let url = tempRoot.appendingPathComponent("Roadmap Note.md")
        let backed = LeafspanMarkdownDocumentState(fileURL: url, draft: "same")
        XCTAssertEqual(backed.displayTitle, "Roadmap Note")
        XCTAssertEqual(backed.baseline, "same")
        XCTAssertFalse(backed.isDirty)
    }

    func testUpdateDraftIncrementsRevisionOnlyOnChange() {
        let url = tempRoot.appendingPathComponent("doc.md")
        var state = LeafspanMarkdownDocumentState(fileURL: url, draft: "v1")
        XCTAssertEqual(state.revision, 0)
        XCTAssertFalse(state.isDirty)

        state.updateDraft("v1")
        XCTAssertEqual(state.revision, 0)
        XCTAssertFalse(state.isDirty)

        state.updateDraft("v2")
        XCTAssertEqual(state.revision, 1)
        XCTAssertTrue(state.isDirty)

        state.updateDraft("v1")
        XCTAssertEqual(state.revision, 2)
        XCTAssertFalse(state.isDirty)
    }

    func testRebindFileURLPreservesContentBaselineRevisionAndDirtyState() {
        let originalURL = tempRoot.appendingPathComponent("old.md")
        let movedURL = tempRoot.appendingPathComponent("renamed.md")
        var state = LeafspanMarkdownDocumentState(fileURL: originalURL, draft: "initial")
        state.updateDraft("modified")

        state.rebindFileURL(movedURL)
        XCTAssertEqual(state.fileURL, movedURL)
        XCTAssertEqual(state.displayTitle, "renamed")
        XCTAssertEqual(state.draft, "modified")
        XCTAssertEqual(state.baseline, "initial")
        XCTAssertEqual(state.revision, 1)
        XCTAssertTrue(state.isDirty)

        state.rebindFileURL(nil)
        XCTAssertNil(state.fileURL)
        XCTAssertEqual(state.displayTitle, "Untitled")
        XCTAssertFalse(state.isDirty)
    }

    func testAdvanceDiskModifiedAtIgnoresNilAndUpdatesWithoutClearingDirty() {
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newerDate = initialDate.addingTimeInterval(42)
        let url = tempRoot.appendingPathComponent("advance.md")
        var state = LeafspanMarkdownDocumentState(
            fileURL: url,
            draft: "base",
            diskModifiedAt: initialDate
        )
        state.updateDraft("dirty text")

        state.advanceDiskModifiedAt(nil)
        XCTAssertEqual(state.diskModifiedAt, initialDate)
        XCTAssertTrue(state.isDirty)

        state.advanceDiskModifiedAt(newerDate)
        XCTAssertEqual(state.diskModifiedAt, newerDate)
        XCTAssertEqual(state.baseline, "base")
        XCTAssertTrue(state.isDirty)
    }

    func testMarkSavedUpdatesFileURLClearsAnonymousDraftAndConflictAndSyncsBaseline() {
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let savedDate = initialDate.addingTimeInterval(15)
        let targetURL = tempRoot.appendingPathComponent("saved.md")
        let conflictURL = tempRoot.appendingPathComponent("saved (Conflict).md")
        var state = LeafspanMarkdownDocumentState(
            anonymousDraftID: UUID(),
            draft: "new content",
            baseline: "old content",
            diskModifiedAt: initialDate,
            lastConflictCopyURL: conflictURL
        )
        XCTAssertTrue(state.isDirty)

        state.markSaved(to: targetURL, diskModifiedAt: savedDate)
        XCTAssertEqual(state.fileURL, targetURL)
        XCTAssertNil(state.anonymousDraftID)
        XCTAssertEqual(state.diskModifiedAt, savedDate)
        XCTAssertNil(state.lastConflictCopyURL)
        XCTAssertEqual(state.baseline, "new content")
        XCTAssertFalse(state.isDirty)

        // Calling markSaved() with nil arguments preserves fileURL and diskModifiedAt.
        state.updateDraft("follow-up")
        state.markSaved()
        XCTAssertEqual(state.fileURL, targetURL)
        XCTAssertEqual(state.diskModifiedAt, savedDate)
        XCTAssertEqual(state.baseline, "follow-up")
        XCTAssertFalse(state.isDirty)
    }

    func testMarkConflictSavedRecordsConflictURLAndSyncsBaseline() {
        let url = tempRoot.appendingPathComponent("note.md")
        let conflictURL = tempRoot.appendingPathComponent("note (Conflict).md")
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let diskDate = initialDate.addingTimeInterval(30)
        var state = LeafspanMarkdownDocumentState(fileURL: url, draft: "base", diskModifiedAt: initialDate)
        state.updateDraft("local edit")

        state.markConflictSaved(conflictURL: conflictURL, diskModifiedAt: diskDate)
        XCTAssertEqual(state.lastConflictCopyURL, conflictURL)
        XCTAssertEqual(state.diskModifiedAt, diskDate)
        XCTAssertEqual(state.baseline, "local edit")
        XCTAssertFalse(state.isDirty)

        // Nil diskModifiedAt replaces the stored timestamp directly.
        state.markConflictSaved(conflictURL: conflictURL, diskModifiedAt: nil)
        XCTAssertNil(state.diskModifiedAt)
    }

    func testResetReplacesAllFieldsClearsConflictAndIncrementsRevision() {
        let oldURL = tempRoot.appendingPathComponent("old.md")
        let newURL = tempRoot.appendingPathComponent("new.md")
        let conflictURL = tempRoot.appendingPathComponent("old (Conflict).md")
        let newDate = Date(timeIntervalSince1970: 1_700_000_500)
        var state = LeafspanMarkdownDocumentState(
            fileURL: oldURL,
            draft: "old draft",
            baseline: "old base",
            revision: 7,
            lastConflictCopyURL: conflictURL,
            textEncoding: .utf8,
            lineEnding: .lf
        )

        state.reset(
            to: newURL,
            content: "fresh",
            anonymousDraftID: nil,
            diskModifiedAt: newDate,
            textEncoding: .utf16LittleEndian,
            lineEnding: .crlf
        )

        XCTAssertEqual(state.fileURL, newURL)
        XCTAssertNil(state.anonymousDraftID)
        XCTAssertEqual(state.draft, "fresh")
        XCTAssertEqual(state.baseline, "fresh")
        XCTAssertEqual(state.diskModifiedAt, newDate)
        XCTAssertNil(state.lastConflictCopyURL)
        XCTAssertEqual(state.textEncoding, .utf16LittleEndian)
        XCTAssertEqual(state.lineEnding, .crlf)
        XCTAssertEqual(state.revision, 8)
        XCTAssertFalse(state.isDirty)
    }

    func testFileIOSaveWithoutTargetURLThrowsFileNoSuchFile() {
        let state = LeafspanMarkdownDocumentState(anonymousDraftID: UUID(), draft: "orphan")
        XCTAssertThrowsError(try LeafspanMarkdownFileIO.save(state)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile)
        }
    }

    func testFileIOSaveAnonymousDraftToNewURLClearsAnonymousID() throws {
        let targetURL = tempRoot.appendingPathComponent("promoted.md")
        let state = LeafspanMarkdownDocumentState(anonymousDraftID: UUID(), draft: "# Promoted\nBody")

        let saved = try LeafspanMarkdownFileIO.save(state, to: targetURL)
        XCTAssertEqual(saved.fileURL, targetURL)
        XCTAssertNil(saved.anonymousDraftID)
        XCTAssertNotNil(saved.diskModifiedAt)
        XCTAssertNil(saved.lastConflictCopyURL)
        XCTAssertFalse(saved.isDirty)
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "# Promoted\nBody")
    }

    func testFileIOSaveDetectsExternalModificationAndWritesConflictCopy() throws {
        let targetURL = tempRoot.appendingPathComponent("shared.md")
        try "initial".write(to: targetURL, atomically: true, encoding: .utf8)

        var state = try LeafspanMarkdownFileIO.load(from: targetURL)
        let originalMod = try XCTUnwrap(state.diskModifiedAt)

        try "remote change".write(to: targetURL, atomically: true, encoding: .utf8)
        let driftedMod = originalMod.addingTimeInterval(12)
        try fm.setAttributes([.modificationDate: driftedMod], ofItemAtPath: targetURL.path)

        state.updateDraft("local change")
        let saved = try LeafspanMarkdownFileIO.save(state)

        let conflictURL = try XCTUnwrap(saved.lastConflictCopyURL)
        XCTAssertEqual(try String(contentsOf: targetURL, encoding: .utf8), "remote change")
        XCTAssertEqual(try String(contentsOf: conflictURL, encoding: .utf8), "local change")
        XCTAssertFalse(saved.isDirty)
        XCTAssertNotNil(saved.diskModifiedAt)
    }

    func testFileIOLoadThrowsInapplicableStringEncodingForBinaryPayload() throws {
        let binaryURL = tempRoot.appendingPathComponent("binary.md")
        try Data([0x23, 0x20, 0x00, 0x41, 0x42]).write(to: binaryURL, options: .atomic)

        XCTAssertThrowsError(try LeafspanMarkdownFileIO.load(from: binaryURL)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadInapplicableStringEncoding)
        }
    }
}
