import Foundation
import XCTest
@testable import LeafspanShared

final class AttachmentImporterBoundaryTests: XCTestCase {
    private var tempRoot: URL!
    private var workspaceRoot: URL!
    private var noteURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("leafspan-importer-boundary-\(UUID().uuidString)", isDirectory: true)
        tempRoot = base
        workspaceRoot = base.appendingPathComponent("Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
        noteURL = workspaceRoot.appendingPathComponent("Note.md")
        try Data("# Note\n".utf8).write(to: noteURL, options: .atomic)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testRejectsEmptyDataAndDisallowedExtensions() {
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            Data(),
            for: noteURL,
            in: workspaceRoot,
            stem: "empty",
            fileExtension: "png"
        ))

        let payload = Data([0x89, 0x50, 0x4E, 0x47])
        for ext in ["svg", "exe", "html", ""] {
            XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
                payload,
                for: noteURL,
                in: workspaceRoot,
                stem: "asset",
                fileExtension: ext
            ))
        }
    }

    func testRejectsInvalidStems() {
        let payload = Data([0x01, 0x02, 0x03])
        let invalidStems = [
            "",
            " ",
            "my image",
            "../escape",
            "sub/file",
            "file.name",
            "图",
            "a+b",
            "lead "
        ]
        for stem in invalidStems {
            XCTAssertNil(
                LeafspanAttachmentImporter.storeAttachment(
                    payload,
                    for: noteURL,
                    in: workspaceRoot,
                    stem: stem,
                    fileExtension: "png"
                ),
                "Expected invalid stem '\(stem)' to be rejected"
            )
        }
    }

    func testAcceptsCaseInsensitiveExtensionAndMarkdownNoteVariant() throws {
        let markdownNote = workspaceRoot.appendingPathComponent("Study.MARKDOWN")
        try Data("# Study\n".utf8).write(to: markdownNote, options: .atomic)

        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let result = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            png,
            for: markdownNote,
            in: workspaceRoot,
            stem: "Diagram_01-a",
            fileExtension: "PNG"
        ))
        XCTAssertFalse(result.deduplicated)
        XCTAssertEqual(result.relativePath, "attachments/Diagram_01-a.png")
        XCTAssertEqual(try Data(contentsOf: result.fileURL), png)
    }

    func testRejectsNonMarkdownNoteAndOutsideWorkspaceNote() throws {
        let txtNote = workspaceRoot.appendingPathComponent("Plain.txt")
        try Data("plain".utf8).write(to: txtNote, options: .atomic)

        let outsideNote = tempRoot.appendingPathComponent("Outside.md")
        try Data("# Outside".utf8).write(to: outsideNote, options: .atomic)

        let payload = Data([0x25, 0x50, 0x44, 0x46])
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: txtNote,
            in: workspaceRoot,
            stem: "doc",
            fileExtension: "pdf"
        ))
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: outsideNote,
            in: workspaceRoot,
            stem: "doc",
            fileExtension: "pdf"
        ))
    }

    func testRejectsSymlinkedNotePointingInsideOrOutsideWorkspace() throws {
        let outsideNote = tempRoot.appendingPathComponent("Target.md")
        try Data("# Target".utf8).write(to: outsideNote, options: .atomic)

        let linkOutside = workspaceRoot.appendingPathComponent("LinkOutside.md")
        try FileManager.default.createSymbolicLink(at: linkOutside, withDestinationURL: outsideNote)

        let linkInside = workspaceRoot.appendingPathComponent("LinkInside.md")
        try FileManager.default.createSymbolicLink(at: linkInside, withDestinationURL: noteURL)

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x11])
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: linkOutside,
            in: workspaceRoot,
            stem: "sym",
            fileExtension: "png"
        ))
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: linkInside,
            in: workspaceRoot,
            stem: "sym",
            fileExtension: "png"
        ))
    }

    func testCustomAllowedExtensionsRestrictsTypes() throws {
        let data = Data([0xFF, 0xD8, 0xFF, 0xE0])
        XCTAssertNil(LeafspanAttachmentImporter.storeAttachment(
            data,
            for: noteURL,
            in: workspaceRoot,
            stem: "photo",
            fileExtension: "png",
            allowedExtensions: ["jpg"]
        ))

        let saved = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            data,
            for: noteURL,
            in: workspaceRoot,
            stem: "photo",
            fileExtension: "JPG",
            allowedExtensions: ["jpg"]
        ))
        XCTAssertEqual(saved.relativePath, "attachments/photo.jpg")
    }

    func testDeduplicationDisabledWritesNumberedSibling() throws {
        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0xAA, 0xBB])
        let first = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: noteURL,
            in: workspaceRoot,
            stem: "shot",
            fileExtension: "png",
            deduplicateSameScopeContent: false
        ))
        let second = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: noteURL,
            in: workspaceRoot,
            stem: "shot",
            fileExtension: "png",
            deduplicateSameScopeContent: false
        ))
        XCTAssertFalse(first.deduplicated)
        XCTAssertFalse(second.deduplicated)
        XCTAssertEqual(first.relativePath, "attachments/shot.png")
        XCTAssertEqual(second.relativePath, "attachments/shot-2.png")
    }

    func testDoesNotDeduplicateAcrossDifferentExtensionsOrDifferentContentSameSize() throws {
        let sameBytes = Data([0x01, 0x02, 0x03, 0x04])
        let otherSameSize = Data([0x01, 0x02, 0x03, 0x05])

        let firstPNG = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            sameBytes,
            for: noteURL,
            in: workspaceRoot,
            stem: "item",
            fileExtension: "png"
        ))
        let sameBytesPDF = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            sameBytes,
            for: noteURL,
            in: workspaceRoot,
            stem: "item",
            fileExtension: "pdf"
        ))
        let differentPNG = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            otherSameSize,
            for: noteURL,
            in: workspaceRoot,
            stem: "item",
            fileExtension: "png"
        ))

        XCTAssertFalse(firstPNG.deduplicated)
        XCTAssertFalse(sameBytesPDF.deduplicated)
        XCTAssertEqual(sameBytesPDF.relativePath, "attachments/item.pdf")
        XCTAssertFalse(differentPNG.deduplicated)
        XCTAssertEqual(differentPNG.relativePath, "attachments/item-2.png")
    }

    func testCollisionNumberingSkipsExistingFiles() throws {
        let attachmentsDir = workspaceRoot.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        try Data([0x10]).write(to: attachmentsDir.appendingPathComponent("clip.png"), options: .atomic)
        try Data([0x20]).write(to: attachmentsDir.appendingPathComponent("clip-2.png"), options: .atomic)

        let stored = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            Data([0x30]),
            for: noteURL,
            in: workspaceRoot,
            stem: "clip",
            fileExtension: "png"
        ))
        XCTAssertFalse(stored.deduplicated)
        XCTAssertEqual(stored.relativePath, "attachments/clip-3.png")
    }

    func testDeduplicationIgnoresSymlinksAndHiddenFilesInAttachmentsFolder() throws {
        let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x42])
        let externalFile = tempRoot.appendingPathComponent("external.png")
        try payload.write(to: externalFile, options: .atomic)

        let attachmentsDir = workspaceRoot.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        try payload.write(to: attachmentsDir.appendingPathComponent(".hidden.png"), options: .atomic)
        try FileManager.default.createSymbolicLink(
            at: attachmentsDir.appendingPathComponent("linked.png"),
            withDestinationURL: externalFile
        )

        let stored = try XCTUnwrap(LeafspanAttachmentImporter.storeAttachment(
            payload,
            for: noteURL,
            in: workspaceRoot,
            stem: "fresh",
            fileExtension: "png",
            deduplicateSameScopeContent: true
        ))
        XCTAssertFalse(stored.deduplicated)
        XCTAssertEqual(stored.relativePath, "attachments/fresh.png")
    }
}
