import LeafspanShared
import XCTest
@testable import PKSNotes

final class ExplicitSaveAsyncTests: XCTestCase {
    @MainActor
    func testExplicitAsyncSavePersistsDraftAndClearsDirtyState() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        model.draft = "saved off main"
        let saved = await model.saveAsync()

        XCTAssertTrue(saved)
        XCTAssertFalse(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "saved off main")
    }

    @MainActor
    func testExplicitAsyncSavePreservesDraftOnExternalConflict() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Async-Conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Conflict.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        model.draft = "local draft"
        try "external edit".write(to: note, atomically: true, encoding: .utf8)

        let saved = await model.saveAsync()

        XCTAssertFalse(saved)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertNotNil(model.message)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "external edit")
        XCTAssertEqual(model.draft, "local draft")
    }

    @MainActor
    func testExplicitAsyncSaveAndSyncSavePreserveCRLFAndCRLineEndings() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-CRLF-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let crlfNote = root.appendingPathComponent("Windows.md")
        try "line 1\r\nline 2\r\n".write(to: crlfNote, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(crlfNote)
        await waitForNote(model, crlfNote)

        XCTAssertEqual(model.draft, "line 1\nline 2\n")
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        model.draft = "line 1\nline 2\nline 3\n"
        let saved = await model.saveAsync()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: crlfNote, encoding: .utf8), "line 1\r\nline 2\r\nline 3\r\n")

        let crNote = root.appendingPathComponent("ClassicMac.md")
        try "alpha\rbeta\r".write(to: crNote, atomically: true, encoding: .utf8)
        model.openNote(crNote)
        await waitForNote(model, crNote)
        XCTAssertEqual(model.savedLineEnding, .cr)

        model.openNote(crlfNote)
        await waitForNote(model, crlfNote)
        XCTAssertEqual(model.savedLineEnding, .crlf)
        model.draft = "line 1\nline 2\nline 3\nline 4\n"
        model.save()
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(try String(contentsOf: crlfNote, encoding: .utf8), "line 1\r\nline 2\r\nline 3\r\nline 4\r\n")

        model.openNote(crNote)
        await waitForNote(model, crNote)
        model.draft = "alpha\rbeta\rgamma\r".replacingOccurrences(of: "\r", with: "\n")
        let savedCR = await model.saveAsync()
        XCTAssertTrue(savedCR)
        XCTAssertEqual(try String(contentsOf: crNote, encoding: .utf8), "alpha\rbeta\rgamma\r")
    }

    @MainActor
    func testExplicitAsyncSaveBlocksOnUnresolvedCloudConflictAndPreservesDraft() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Cloud-Conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("CloudNote.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel(cloudConflictChecker: { url in
            url.standardizedFileURL == note.standardizedFileURL
        })
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        model.draft = "unsaved local edit"
        let saved = await model.saveAsync()

        XCTAssertFalse(saved)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertEqual(
            model.message,
            AppLanguage.current.text("The file has unresolved iCloud / File Provider conflicts. Resolve or save a copy before overwriting.")
        )
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "baseline")
        XCTAssertEqual(model.draft, "unsaved local edit")

        let recovered = try XCTUnwrap(model.saveDraftCopy())
        XCTAssertEqual(try String(contentsOf: recovered, encoding: .utf8), "unsaved local edit")
    }

    @MainActor
    func testExplicitAsyncSaveFailurePreservesDraftAndRecoversViaSaveDraftCopy() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Save-Failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }

        let subdir = root.appendingPathComponent("Locked", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: subdir.path)
        }
        let note = subdir.appendingPathComponent("ReadOnly.md")
        try "baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        // Make both the file and its parent directory read-only so atomic replacement fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: note.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: subdir.path)

        model.draft = "unsaved draft on read-only target"
        let saved = await model.saveAsync()

        XCTAssertFalse(saved)
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.autoSavePending)
        XCTAssertTrue(model.message?.hasPrefix(AppLanguage.current.text("Save failed")) == true)
        XCTAssertEqual(model.draft, "unsaved draft on read-only target")
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "baseline")

        let recovered = try XCTUnwrap(model.saveDraftCopy())
        XCTAssertEqual(recovered.deletingLastPathComponent().standardizedFileURL, root.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: recovered, encoding: .utf8), "unsaved draft on read-only target")
    }

    @MainActor
    func testExternalCleanNoteRefreshFailureSurfacesErrorAndPreservesDraft() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-External-ReadFail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("ExternalFail.md")
        try "clean baseline".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        await waitForNote(model, note)

        // Overwrite with invalid UTF-8/UTF-16 bytes so readDecodedForOpening fails.
        try Data([0x80, 0xFF, 0xFE, 0xFD]).write(to: note, options: .atomic)
        model.noteExternalPaths([note.path], in: root)

        let expectedPrefix = AppLanguage.current.text("Cannot open the note")
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(4))
        while !(model.message?.hasPrefix(expectedPrefix) == true) && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertTrue(model.message?.hasPrefix(expectedPrefix) == true)
        XCTAssertEqual(model.draft, "clean baseline")
        XCTAssertEqual(model.baseline, "clean baseline")
        XCTAssertFalse(model.isDirty)
    }

    @MainActor
    func testOpenReopenRefreshAndSavePreserveUTF16AndUTF8BOMEncodingsAndLineEndings() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Encoding-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let utf16LENote = root.appendingPathComponent("UTF16LE.md")
        let utf16BENote = root.appendingPathComponent("UTF16BE.md")
        let utf8BOMNote = root.appendingPathComponent("UTF8BOM.md")

        try LeafspanTextEncodingPolicy.encode(
            "# Title\nBody",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        ).write(to: utf16LENote, options: .atomic)
        try LeafspanTextEncodingPolicy.encode(
            "# BE\nLine",
            preservingLineEnding: .lf,
            encoding: .utf16BigEndian
        ).write(to: utf16BENote, options: .atomic)
        try LeafspanTextEncodingPolicy.encode(
            "# BOM\nAlpha",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        ).write(to: utf8BOMNote, options: .atomic)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))

        // 1. Open UTF-16LE + CRLF without BOM/CRLF leaking into editor text
        model.openNote(utf16LENote)
        await waitForNote(model, utf16LENote)
        XCTAssertEqual(model.draft, "# Title\nBody")
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.savedTextEncoding, .utf16LittleEndian)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        // 2. Switch to UTF-8 BOM and back to UTF-16LE via noteCache; verify encoding survives cache hit
        model.openNote(utf8BOMNote)
        await waitForNote(model, utf8BOMNote)
        XCTAssertEqual(model.draft, "# BOM\nAlpha")
        XCTAssertEqual(model.savedTextEncoding, .utf8BOM)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        model.openNote(utf16LENote)
        await waitForNote(model, utf16LENote)
        XCTAssertEqual(model.savedTextEncoding, .utf16LittleEndian)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        // 3. Edit and saveAsync; verify UTF-16LE BOM + CRLF preserved on disk
        model.draft = "# Title\nBody\nEdited"
        let savedLE = await model.saveAsync()
        XCTAssertTrue(savedLE)
        let savedLEData = try Data(contentsOf: utf16LENote)
        XCTAssertTrue(savedLEData.starts(with: [0xFF, 0xFE]))
        XCTAssertEqual(
            try LeafspanTextEncodingPolicy.decode(savedLEData).get(),
            LeafspanDecodedText(
                textNormalizedLF: "# Title\nBody\nEdited",
                encoding: .utf16LittleEndian,
                originalLineEnding: .crlf
            )
        )

        // 4. Verify stamp-drift check without logical content change does not false-conflict on UTF-16LE
        let fakeOldStamp = WorkspaceFileStamp(
            device: 0,
            inode: 0,
            size: 1,
            modificationSeconds: 0,
            modificationNanoseconds: 0,
            changeSeconds: 0,
            changeNanoseconds: 0
        )
        let driftOutcome = WorkspaceDocumentPersistenceCoordinator.performCanonicalMarkdownWrite(
            note: utf16LENote,
            root: root,
            snapshot: "# Title\nBody\nEdited\nAgain",
            expectedBaseline: "# Title\nBody\nEdited",
            expectedStamp: fakeOldStamp,
            textEncoding: .utf16LittleEndian,
            lineEnding: .crlf,
            cloudConflictChecker: { _ in false }
        )
        guard case .saved = driftOutcome else {
            return XCTFail("Expected stamp drift with matching decoded UTF-16LE content to save, got \(driftOutcome)")
        }

        // 5. Open UTF-16BE, test sync save + external clean refresh
        model.openNote(utf16BENote)
        await waitForNote(model, utf16BENote)
        XCTAssertEqual(model.draft, "# BE\nLine")
        XCTAssertEqual(model.savedTextEncoding, .utf16BigEndian)

        model.draft = "# BE\nLine 2"
        model.save()
        XCTAssertFalse(model.isDirty)
        let savedBEData = try Data(contentsOf: utf16BENote)
        XCTAssertTrue(savedBEData.starts(with: [0xFE, 0xFF]))
        XCTAssertEqual(try LeafspanTextEncodingPolicy.decode(savedBEData).get().textNormalizedLF, "# BE\nLine 2")

        // External clean update on UTF-8 BOM note refreshes cleanly without BOM leakage
        model.openNote(utf8BOMNote)
        await waitForNote(model, utf8BOMNote)
        try LeafspanTextEncodingPolicy.encode(
            "# BOM\nExternal",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        ).write(to: utf8BOMNote, options: .atomic)
        model.noteExternalPaths([utf8BOMNote.path], in: root)
        let deadline = ContinuousClock().now.advanced(by: .seconds(4))
        while model.draft != "# BOM\nExternal" && ContinuousClock().now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(model.draft, "# BOM\nExternal")
        XCTAssertEqual(model.savedTextEncoding, .utf8BOM)
        XCTAssertEqual(model.savedLineEnding, .crlf)

        model.draft = "# BOM\nExternal\nSaved"
        let savedBOM = await model.saveAsync()
        XCTAssertTrue(savedBOM)
        let savedBOMData = try Data(contentsOf: utf8BOMNote)
        XCTAssertTrue(savedBOMData.starts(with: [0xEF, 0xBB, 0xBF]))
        XCTAssertEqual(
            try LeafspanTextEncodingPolicy.decode(savedBOMData).get(),
            LeafspanDecodedText(
                textNormalizedLF: "# BOM\nExternal\nSaved",
                encoding: .utf8BOM,
                originalLineEnding: .crlf
            )
        )
    }

    func testCanonicalMarkdownWriteRejectsEvictedICloudPlaceholder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Evicted-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let note = root.appendingPathComponent("Evicted.md")
        try "# Original".write(to: note, atomically: true, encoding: .utf8)
        let originalStamp = try XCTUnwrap(WorkspaceFiles.fileStamp(note))
        let placeholder = root.appendingPathComponent(".Evicted.md.icloud")
        try Data("placeholder".utf8).write(to: placeholder)
        // Simulate iCloud evicting the local file while leaving its hidden .icloud placeholder.
        try FileManager.default.removeItem(at: note)

        let outcome = WorkspaceDocumentPersistenceCoordinator.performCanonicalMarkdownWrite(
            note: note,
            root: root,
            snapshot: "# Overwritten",
            expectedBaseline: "# Original",
            expectedStamp: originalStamp,
            textEncoding: .utf8,
            lineEnding: .lf,
            cloudConflictChecker: { _ in false }
        )
        guard case .cloudConflict = outcome else {
            return XCTFail("Expected evicted iCloud placeholder to return .cloudConflict, got \(outcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: placeholder.path))
    }

    @MainActor
    private func waitForNote(_ model: NotesModel, _ url: URL) async {
        for _ in 0..<150 {
            if model.selected == url && !model.loadingNote { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for Markdown to open: \(url.path)")
    }
}
