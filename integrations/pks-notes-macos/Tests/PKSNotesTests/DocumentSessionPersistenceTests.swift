import XCTest
import LeafspanShared
@testable import PKSNotes

final class DocumentSessionPersistenceTests: XCTestCase {
    @MainActor
    func testFlushPersistsLatestDraftAndMarksSessionSaved() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Save-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Secondary.md")
        try "# Old".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Old")
        session.updateDraft("# Latest")

        XCTAssertTrue(session.isDirty)
        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Latest")
    }

    @MainActor
    func testFlushDoesNotRecreateRemovedSecondaryNote() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Removed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Removed.md")
        try "# Old".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Old")
        session.updateDraft("# Unsaved")
        try FileManager.default.removeItem(at: note)

        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .unavailable)
        XCTAssertTrue(session.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path))
    }

    @MainActor
    func testFlushPreservesCRLFLineEndings() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-CRLF-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("SecondaryCRLF.md")
        try "# Old\r\nBody\r\n".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(
            fileURL: note,
            draft: "# Old\nBody\n",
            lineEnding: .crlf
        )
        session.updateDraft("# Latest\nBody\nLine 2\n")

        XCTAssertTrue(session.isDirty)
        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Latest\r\nBody\r\nLine 2\r\n")
    }

    @MainActor
    func testFlushLoopsToPersistNewerEditArrivingDuringWrite() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Race-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let note = base.appendingPathComponent("Race.md")
        try "# Initial".write(to: note, atomically: true, encoding: .utf8)
        let session = DocumentSession(fileURL: note, draft: "# Initial")
        session.updateDraft("# First Edit")

        let flushTask = Task { @MainActor in
            await DocumentSessionPersistence.flush(session)
        }
        // Mutate the session immediately before the detached write settles.
        session.updateDraft("# Second Edit")
        let result = await flushTask.value

        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Second Edit")
    }

    @MainActor
    func testFlushFollowsReboundPathWithoutMarkingOldPathSaved() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Rebind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let oldURL = base.appendingPathComponent("Old.md")
        let newURL = base.appendingPathComponent("New.md")
        try "# Baseline".write(to: oldURL, atomically: true, encoding: .utf8)
        try "# Baseline".write(to: newURL, atomically: true, encoding: .utf8)

        let session = DocumentSession(fileURL: oldURL, draft: "# Baseline")
        session.updateDraft("# Updated")

        let flushTask = Task { @MainActor in
            await DocumentSessionPersistence.flush(session)
        }
        session.replacePath(oldURL, with: newURL)
        let result = await flushTask.value

        XCTAssertEqual(result, .saved)
        XCTAssertFalse(session.isDirty)
        XCTAssertEqual(session.fileURL?.standardizedFileURL, newURL.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: newURL, encoding: .utf8), "# Updated")
    }

    @MainActor
    func testOpenSessionAndFlushPreserveUTF16AndUTF8BOMWithCRLF() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Encodings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let encodings: [(name: String, kind: LeafspanTextEncodingKind, ending: LeafspanLineEnding)] = [
            ("UTF8BOM.md", .utf8BOM, .crlf),
            ("UTF16LE.md", .utf16LittleEndian, .crlf),
            ("UTF16BE.md", .utf16BigEndian, .cr)
        ]

        for entry in encodings {
            let fileURL = base.appendingPathComponent(entry.name)
            let initial = "# Title\nBody line\n"
            let initialData = LeafspanTextEncodingPolicy.encode(
                initial,
                preservingLineEnding: entry.ending,
                encoding: entry.kind
            )
            try initialData.write(to: fileURL)

            let opened = await DocumentSessionPersistence.openSession(at: fileURL, readingMode: .edit)
            let session = try opened.get()
            XCTAssertEqual(session.textEncoding, entry.kind, "Expected \(entry.kind) for \(entry.name)")
            XCTAssertEqual(session.lineEnding, entry.ending, "Expected \(entry.ending) for \(entry.name)")
            XCTAssertEqual(session.draft, initial, "Expected BOM stripped and line endings normalized to LF for \(entry.name)")
            XCTAssertFalse(session.isDirty)

            let updated = "# Title\nEdited 中文 line\n"
            session.updateDraft(updated)
            let flushResult = await DocumentSessionPersistence.flush(session)
            XCTAssertEqual(flushResult, .saved)
            XCTAssertFalse(session.isDirty)

            let diskData = try Data(contentsOf: fileURL)
            let expectedData = LeafspanTextEncodingPolicy.encode(
                updated,
                preservingLineEnding: entry.ending,
                encoding: entry.kind
            )
            XCTAssertEqual(diskData, expectedData, "Expected lossless round-trip bytes for \(entry.name)")
        }
    }

    @MainActor
    func testOpenSessionRejectsBinaryDataAndResetPreservesEncoding() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("Leafspan-Session-Edge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let binaryURL = base.appendingPathComponent("Binary.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x0D, 0x0A]).write(to: binaryURL)
        let failed = await DocumentSessionPersistence.openSession(at: binaryURL, readingMode: .read)
        if case .success = failed {
            XCTFail("Expected binary file to fail decoding")
        }

        let targetURL = base.appendingPathComponent("ResetEncoding.md")
        let initialData = LeafspanTextEncodingPolicy.encode(
            "# Initial\n",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try initialData.write(to: targetURL)

        let session = DocumentSession(fileURL: nil, draft: "")
        session.reset(
            to: targetURL,
            content: "# Initial\n",
            textEncoding: .utf16LittleEndian,
            lineEnding: .crlf
        )
        session.updateDraft("# Initial\nReset edit\n")

        let result = await DocumentSessionPersistence.flush(session)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(
            try Data(contentsOf: targetURL),
            LeafspanTextEncodingPolicy.encode(
                "# Initial\nReset edit\n",
                preservingLineEnding: .crlf,
                encoding: .utf16LittleEndian
            )
        )
    }
}
