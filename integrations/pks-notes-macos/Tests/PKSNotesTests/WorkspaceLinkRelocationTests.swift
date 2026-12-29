import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

final class WorkspaceLinkRelocationTests: XCTestCase {
    func testMovePreservesInternalRelativeLinksAndLeavesExternalSyntaxUntouched() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let originalFolder = root.appendingPathComponent("Before")
        let destinationFolder = root.appendingPathComponent("After")
        try fm.createDirectory(at: originalFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let original = originalFolder.appendingPathComponent("Guide.md")
        let destination = destinationFolder.appendingPathComponent("Guide.md")
        let sibling = originalFolder.appendingPathComponent("Sibling.md")
        let pdf = root.appendingPathComponent("Paper.pdf")
        let insideDestination = destinationFolder.appendingPathComponent("Already.md")
        try "# Sibling".write(to: sibling, atomically: true, encoding: .utf8)
        try "# Destination".write(to: insideDestination, atomically: true, encoding: .utf8)
        try Data([37, 80, 68, 70]).write(to: pdf)
        let originalBody = """
        # Guide
        [Sibling](Sibling.md#A) and [[../Paper.pdf#page=2|PDF]]
        [Root](/Before/Sibling.md) and [Self](Guide.md#Intro)
        [External](https://example.org/x) ![Cover](cover.png)
        ~~~markdown
        [Example](Sibling.md)
        ~~~
        """
        try originalBody.write(to: original, atomically: true, encoding: .utf8)

        let preparedResult = try await WorkspaceLinkRelocation.prepare(
            from: original, to: destination, root: root
        )
        let prepared = try XCTUnwrap(preparedResult)
        XCTAssertTrue(prepared.updated.contains("[Sibling](/Before/Sibling#A)"))
        XCTAssertTrue(prepared.updated.contains("[[/Paper.pdf#page=2|PDF]]"))
        XCTAssertTrue(prepared.updated.contains("[Self](/After/Guide#Intro)"))
        XCTAssertTrue(prepared.updated.contains("[Root](/Before/Sibling.md)"))
        XCTAssertTrue(prepared.updated.contains("[External](https://example.org/x)"))
        XCTAssertTrue(prepared.updated.contains("![Cover](cover.png)"))
        XCTAssertTrue(prepared.updated.contains("[Example](Sibling.md)"))

        try fm.moveItem(at: original, to: destination)
        XCTAssertTrue(WorkspaceLinkRelocation.apply(prepared, to: destination))
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), prepared.updated)
        XCTAssertEqual(try String(contentsOf: sibling, encoding: .utf8), "# Sibling")
    }

    func testSameFolderRenameOnlyRewritesSelfReferences() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Old.md")
        let renamed = root.appendingPathComponent("New.md")
        let other = root.appendingPathComponent("Other.md")
        try "# Other".write(to: other, atomically: true, encoding: .utf8)
        try "[Self](Old.md#One) and [Other](Other.md)".write(to: source, atomically: true, encoding: .utf8)

        let preparedResult = try await WorkspaceLinkRelocation.prepare(from: source, to: renamed, root: root)
        let prepared = try XCTUnwrap(preparedResult)
        XCTAssertEqual(prepared.updated, "[Self](/New#One) and [Other](Other.md)")
        try fm.moveItem(at: source, to: renamed)
        XCTAssertTrue(WorkspaceLinkRelocation.apply(prepared, to: renamed))
    }

    func testChangedFileRefusesOverwriteAfterMove() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dstFolder = root.appendingPathComponent("Dest")
        try fm.createDirectory(at: dstFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Old.md")
        let target = root.appendingPathComponent("Other.md")
        let moved = dstFolder.appendingPathComponent("Old.md")
        try "# Other".write(to: target, atomically: true, encoding: .utf8)
        try "[Other](Other.md)".write(to: source, atomically: true, encoding: .utf8)
        let preparedResult = try await WorkspaceLinkRelocation.prepare(from: source, to: moved, root: root)
        let prepared = try XCTUnwrap(preparedResult)
        try fm.moveItem(at: source, to: moved)
        try "Modified concurrently".write(to: moved, atomically: true, encoding: .utf8)
        XCTAssertFalse(WorkspaceLinkRelocation.apply(prepared, to: moved))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "Modified concurrently")
    }

    @MainActor
    func testUnreadableMarkdownRefusesMoveInsteadOfSkippingLinkRepair() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Docs", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let original = root.appendingPathComponent("Broken.md")
        let moved = folder.appendingPathComponent("Broken.md")
        try Data([0xFF, 0xFE, 0xFD]).write(to: original)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.moveItem(original, to: folder)

        XCTAssertNil(result)
        XCTAssertTrue(fm.fileExists(atPath: original.path))
        XCTAssertFalse(fm.fileExists(atPath: moved.path))
        XCTAssertTrue(model.message?.contains(AppLanguage.current.text("Could not prepare path change")) == true)
    }

    @MainActor
    func testModelMovePreservesSourceLinksWithoutChangingOtherNotes() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Docs")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("Reading.md")
        let moved = folder.appendingPathComponent("Reading.md")
        let target = root.appendingPathComponent("Reference.md")
        try "# Reference".write(to: target, atomically: true, encoding: .utf8)
        try "[Reference](Reference.md)".write(to: original, atomically: true, encoding: .utf8)
        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let movedResult = await model.moveItem(original, to: folder)
        XCTAssertEqual(movedResult, moved)
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "[Reference](/Reference)")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "# Reference")
    }
    @MainActor
    func testRenameRepairsIncomingBasenameLinkUsingFreshVaultCandidates() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = root.appendingPathComponent("Target.md")
        let renamed = root.appendingPathComponent("Renamed.md")
        let ref = root.appendingPathComponent("Reference.md")
        try "# Target".write(to: target, atomically: true, encoding: .utf8)
        try "See [[Target]]".write(to: ref, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.renameItem(target, to: "Renamed")

        XCTAssertEqual(result, renamed)
        XCTAssertEqual(try String(contentsOf: ref, encoding: .utf8), "See [[/Renamed|Target]]")
    }

    @MainActor
    func testRenameReportsAmbiguousIncomingBasenameWithoutGuessingTarget() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let firstFolder = root.appendingPathComponent("First", isDirectory: true)
        let secondFolder = root.appendingPathComponent("Second", isDirectory: true)
        try fm.createDirectory(at: firstFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let moving = firstFolder.appendingPathComponent("Target.md")
        let other = secondFolder.appendingPathComponent("Target.md")
        let reference = root.appendingPathComponent("Reference.md")
        try "# First target".write(to: moving, atomically: true, encoding: .utf8)
        try "# Second target".write(to: other, atomically: true, encoding: .utf8)
        try "See [[Target]]".write(to: reference, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let renamed = firstFolder.appendingPathComponent("Renamed.md")
        let result = await model.renameItem(moving, to: "Renamed")

        XCTAssertEqual(result, renamed)
        XCTAssertFalse(fm.fileExists(atPath: moving.path))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "# Second target")
        XCTAssertEqual(try String(contentsOf: reference, encoding: .utf8), "See [[Target]]")
        XCTAssertEqual(
            model.message,
            "\(AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")) (Reference.md)"
        )
    }

    @MainActor
    func testMovingPDFRewritesIncomingLinkAndPreservesExactSourceAnchor() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let archive = root.appendingPathComponent("Archive", isDirectory: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let pdf = root.appendingPathComponent("Book.pdf")
        let movedPDF = archive.appendingPathComponent("Book.pdf")
        let note = root.appendingPathComponent("Reading.md")
        let fragment = "#page=5&rects=0.1,0.2,0.3,0.4&fp=deadbeefdeadbeef"
        try Data("%PDF-1.4\n%%EOF".utf8).write(to: pdf)
        try "[Book](Book.pdf\(fragment))".write(to: note, atomically: true, encoding: .utf8)

        PDFReadingPositionStore.save(pageIndex: 4, for: pdf)
        defer {
            var positions = UserDefaults.standard.dictionary(
                forKey: PDFReadingPositionStore.defaultsKey
            ) ?? [:]
            positions.removeValue(forKey: pdf.standardizedFileURL.path)
            positions.removeValue(forKey: movedPDF.standardizedFileURL.path)
            UserDefaults.standard.set(positions, forKey: PDFReadingPositionStore.defaultsKey)
        }
        let priorWorkspace = UserDefaults.standard.object(forKey: "PKSNotesWorkspace")
        defer {
            if let priorWorkspace { UserDefaults.standard.set(priorWorkspace, forKey: "PKSNotesWorkspace") }
            else { UserDefaults.standard.removeObject(forKey: "PKSNotesWorkspace") }
        }
        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.moveItem(pdf, to: archive)

        XCTAssertEqual(result, movedPDF)
        XCTAssertEqual(PDFReadingPositionStore.pageIndex(for: movedPDF, pageCount: 10), 4)
        XCTAssertNil(PDFReadingPositionStore.pageIndex(for: pdf, pageCount: 10))
        let expectedTarget = try XCTUnwrap(
            WorkspaceFiles.canonicalLinkTarget(for: movedPDF, in: root)
        )
        XCTAssertEqual(
            try String(contentsOf: note, encoding: .utf8),
            "[Book](\(expectedTarget)\(fragment))"
        )
        XCTAssertEqual(
            model.message,
            AppLanguage.current.text("Path changed and related links were updated.")
        )
    }

    @MainActor
    func testRenamingFolderPreservesNestedPDFReadingPosition() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let oldFolder = root.appendingPathComponent("Reading", isDirectory: true)
        let newFolder = root.appendingPathComponent("Research")
        try fm.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let oldPDF = oldFolder.appendingPathComponent("Book.pdf")
        let newPDF = newFolder.appendingPathComponent("Book.pdf")
        try Data("%PDF-1.4\n%%EOF".utf8).write(to: oldPDF)
        PDFReadingPositionStore.save(pageIndex: 6, for: oldPDF)
        defer {
            var positions = UserDefaults.standard.dictionary(
                forKey: PDFReadingPositionStore.defaultsKey
            ) ?? [:]
            positions.removeValue(forKey: oldPDF.standardizedFileURL.path)
            positions.removeValue(forKey: newPDF.standardizedFileURL.path)
            UserDefaults.standard.set(positions, forKey: PDFReadingPositionStore.defaultsKey)
        }

        let priorWorkspace = UserDefaults.standard.object(forKey: "PKSNotesWorkspace")
        defer {
            if let priorWorkspace { UserDefaults.standard.set(priorWorkspace, forKey: "PKSNotesWorkspace") }
            else { UserDefaults.standard.removeObject(forKey: "PKSNotesWorkspace") }
        }
        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let renamed = await model.renameItem(oldFolder, to: "Research")
        XCTAssertEqual(renamed, newFolder)
        XCTAssertEqual(PDFReadingPositionStore.pageIndex(for: newPDF, pageCount: 12), 6)
        XCTAssertNil(PDFReadingPositionStore.pageIndex(for: oldPDF, pageCount: 12))
    }

    @MainActor
    func testMoveAttachmentRepairsMarkdownImageReferenceWithoutCreatingKnowledgeLink() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        let archive = root.appendingPathComponent("archive", isDirectory: true)
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        let image = assets.appendingPathComponent("cover.png")
        let movedImage = archive.appendingPathComponent("cover.png")
        try "![Cover](assets/cover.png)".write(to: note, atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: image)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.moveItem(image, to: archive)

        XCTAssertEqual(result, movedImage)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "![Cover](/archive/cover.png)")
        XCTAssertTrue(MindMapOutline.knowledgeLinks(in: try String(contentsOf: note, encoding: .utf8)).isEmpty)
    }

    @MainActor
    func testCopyMarkdownAcrossFoldersPreservesRelativeTargetSemantics() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sourceFolder = root.appendingPathComponent("Source", isDirectory: true)
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        try fm.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: copies, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = sourceFolder.appendingPathComponent("Note.md")
        let target = sourceFolder.appendingPathComponent("Reference.md")
        try "# Reference".write(to: target, atomically: true, encoding: .utf8)
        try "[Reference](Reference.md)".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.copyItem(note, to: copies)
        let copied = copies.appendingPathComponent("Note.md")

        XCTAssertEqual(result, copied)
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "[Reference](/Source/Reference)")
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "[Reference](Reference.md)")
    }

    @MainActor
    func testCopyFolderPreservesInternalTopologyAndRebasesExternalRelativeLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bundle = root.appendingPathComponent("Bundle", isDirectory: true)
        let assets = bundle.appendingPathComponent("assets", isDirectory: true)
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        try fm.createDirectory(at: copies, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = bundle.appendingPathComponent("Note.md")
        let inside = bundle.appendingPathComponent("Inside.md")
        let external = root.appendingPathComponent("External.md")
        let externalImage = root.appendingPathComponent("cover.png")
        let internalImage = assets.appendingPathComponent("inside.png")
        try "# Inside".write(to: inside, atomically: true, encoding: .utf8)
        try "# External".write(to: external, atomically: true, encoding: .utf8)
        try Data([1]).write(to: externalImage)
        try Data([2]).write(to: internalImage)
        try """
        [Inside](Inside.md)
        [Root inside](/Bundle/Inside.md)
        [External](../External.md)
        ![Internal image](assets/inside.png)
        ![External image](../cover.png)
        """.write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.copyItem(bundle, to: copies)
        let copiedBundle = copies.appendingPathComponent("Bundle", isDirectory: true)
        let copiedNote = copiedBundle.appendingPathComponent("Note.md")
        let copiedBody = try String(contentsOf: copiedNote, encoding: .utf8)

        XCTAssertEqual(result?.standardizedFileURL.path, copiedBundle.standardizedFileURL.path)
        XCTAssertTrue(copiedBody.contains("[Inside](Inside.md)"))
        XCTAssertTrue(copiedBody.contains("[Root inside](/Copies/Bundle/Inside)"))
        XCTAssertTrue(copiedBody.contains("[External](/External)"))
        XCTAssertTrue(copiedBody.contains("![Internal image](assets/inside.png)"))
        XCTAssertTrue(copiedBody.contains("![External image](/cover.png)"))
        XCTAssertEqual(
            try String(contentsOf: note, encoding: .utf8),
            """
            [Inside](Inside.md)
            [Root inside](/Bundle/Inside.md)
            [External](../External.md)
            ![Internal image](assets/inside.png)
            ![External image](../cover.png)
            """
        )
    }

    @MainActor
    func testCopyCurrentDirtyMarkdownSavesCanonicalDraftBeforeCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        try fm.createDirectory(at: copies, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = root.appendingPathComponent("Note.md")
        try "# Old".write(to: note, atomically: true, encoding: .utf8)

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        model.openNote(note)
        for _ in 0..<80 where model.selected?.standardizedFileURL != note.standardizedFileURL {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(model.selected?.standardizedFileURL, note.standardizedFileURL)
        model.draft = "# New unsaved draft"

        let copied = await model.copyItem(note, to: copies)
        XCTAssertEqual(copied, copies.appendingPathComponent("Note.md"))
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# New unsaved draft")
        XCTAssertEqual(try String(contentsOf: copied!, encoding: .utf8), "# New unsaved draft")
    }

    func testMovePreservesUTF16AndUTF8BOMEncodingsAndCRLFLineEndings() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let before = root.appendingPathComponent("Before", isDirectory: true)
        let after = root.appendingPathComponent("After", isDirectory: true)
        try fm.createDirectory(at: before, withIntermediateDirectories: true)
        try fm.createDirectory(at: after, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let sibling = before.appendingPathComponent("Sibling.md")
        try "# Sibling".write(to: sibling, atomically: true, encoding: .utf8)

        let cases: [(name: String, encoding: LeafspanTextEncodingKind, ending: LeafspanLineEnding)] = [
            ("LE.md", .utf16LittleEndian, .crlf),
            ("BE.md", .utf16BigEndian, .crlf),
            ("BOM.md", .utf8BOM, .crlf),
        ]

        for item in cases {
            let source = before.appendingPathComponent(item.name)
            let destination = after.appendingPathComponent(item.name)
            let initialLF = "# Title\n[Sibling](Sibling.md#Top)\n[Self](\(item.name)#Intro)"
            let initialData = LeafspanTextEncodingPolicy.encode(
                initialLF,
                preservingLineEnding: item.ending,
                encoding: item.encoding
            )
            try initialData.write(to: source)

            let preparedResult = try await WorkspaceLinkRelocation.prepare(from: source, to: destination, root: root)
            let prepared = try XCTUnwrap(preparedResult)
            XCTAssertEqual(prepared.encoding, item.encoding)
            XCTAssertEqual(prepared.lineEnding, item.ending)
            XCTAssertTrue(prepared.updated.contains("[Sibling](/Before/Sibling#Top)"))
            XCTAssertTrue(prepared.updated.contains("[Self](/After/\(destination.deletingPathExtension().lastPathComponent)#Intro)"))

            try fm.moveItem(at: source, to: destination)
            XCTAssertTrue(WorkspaceLinkRelocation.apply(prepared, to: destination))

            let diskData = try Data(contentsOf: destination)
            let decoded = try LeafspanTextEncodingPolicy.decode(diskData).get()
            XCTAssertEqual(decoded.encoding, item.encoding)
            XCTAssertEqual(decoded.originalLineEnding, item.ending)
            XCTAssertEqual(decoded.textNormalizedLF, prepared.updated)
        }
    }

    @MainActor
    func testRenameTargetRepairsIncomingLinksInUTF16AndBOMNotesWithCRLF() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let target = root.appendingPathComponent("Target.md")
        let renamed = root.appendingPathComponent("Renamed.md")
        try "# Target".write(to: target, atomically: true, encoding: .utf8)

        let refCases: [(url: URL, encoding: LeafspanTextEncodingKind, ending: LeafspanLineEnding)] = [
            (root.appendingPathComponent("RefLE.md"), .utf16LittleEndian, .crlf),
            (root.appendingPathComponent("RefBE.md"), .utf16BigEndian, .crlf),
            (root.appendingPathComponent("RefBOM.md"), .utf8BOM, .crlf),
        ]
        for ref in refCases {
            let data = LeafspanTextEncodingPolicy.encode(
                "# Ref\nSee [[Target]]\nAlso [Go](Target.md#Sec)",
                preservingLineEnding: ref.ending,
                encoding: ref.encoding
            )
            try data.write(to: ref.url)
        }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let result = await model.renameItem(target, to: "Renamed")
        XCTAssertEqual(result, renamed)

        for ref in refCases {
            let diskData = try Data(contentsOf: ref.url)
            let decoded = try LeafspanTextEncodingPolicy.decode(diskData).get()
            XCTAssertEqual(decoded.encoding, ref.encoding)
            XCTAssertEqual(decoded.originalLineEnding, ref.ending)
            XCTAssertEqual(decoded.textNormalizedLF, "# Ref\nSee [[/Renamed|Target]]\nAlso [Go](/Renamed#Sec)")
        }
    }

    func testCopyFolderPreservesUTF16AndBOMEncodingsAndCRLF() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bundle = root.appendingPathComponent("Bundle", isDirectory: true)
        let copies = root.appendingPathComponent("Copies", isDirectory: true)
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        try fm.createDirectory(at: copies, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let external = root.appendingPathComponent("External.md")
        try "# External".write(to: external, atomically: true, encoding: .utf8)

        let note = bundle.appendingPathComponent("Guide.md")
        let initialData = LeafspanTextEncodingPolicy.encode(
            "# Guide\n[Ext](../External.md)\n[Root](/Bundle/Guide.md)",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try initialData.write(to: note)

        let copiedBundle = copies.appendingPathComponent("Bundle", isDirectory: true)
        let plan = try await WorkspaceLinkRelocation.prepareCopiedSources(
            from: bundle,
            to: copiedBundle,
            root: root,
            markdownFiles: [note, external],
            candidateBasenames: ["Guide": [note], "External": [external]]
        )
        XCTAssertEqual(plan.edits.count, 1)

        try fm.copyItem(at: bundle, to: copiedBundle)
        XCTAssertTrue(WorkspaceLinkRelocation.apply(plan))

        let copiedNote = copiedBundle.appendingPathComponent("Guide.md")
        let decoded = try LeafspanTextEncodingPolicy.decode(try Data(contentsOf: copiedNote)).get()
        XCTAssertEqual(decoded.encoding, .utf16LittleEndian)
        XCTAssertEqual(decoded.originalLineEnding, .crlf)
        XCTAssertEqual(decoded.textNormalizedLF, "# Guide\n[Ext](/External)\n[Root](/Copies/Bundle/Guide)")
    }

    func testApplyFailsClosedWhenDiskEncodingOrLineEndingChanges() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dst = root.appendingPathComponent("Dest", isDirectory: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("Note.md")
        let other = root.appendingPathComponent("Other.md")
        let moved = dst.appendingPathComponent("Note.md")
        try "# Other".write(to: other, atomically: true, encoding: .utf8)
        let initialData = LeafspanTextEncodingPolicy.encode(
            "# Note\n[Other](Other.md)",
            preservingLineEnding: .crlf,
            encoding: .utf16LittleEndian
        )
        try initialData.write(to: source)

        let preparedResult = try await WorkspaceLinkRelocation.prepare(from: source, to: moved, root: root)
        let prepared = try XCTUnwrap(preparedResult)
        try fm.moveItem(at: source, to: moved)

        let externallyReencoded = LeafspanTextEncodingPolicy.encode(
            "# Note\n[Other](Other.md)",
            preservingLineEnding: .lf,
            encoding: .utf8
        )
        try externallyReencoded.write(to: moved)

        XCTAssertFalse(WorkspaceLinkRelocation.apply(prepared, to: moved))
        XCTAssertEqual(try Data(contentsOf: moved), externallyReencoded)
    }

    @MainActor
    func testRenamingMarkdownWithoutLinkChangesDoesNotReportUpdatedLinks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let note = root.appendingPathComponent("Plain.md")
        try "# Plain Note\nJust text with no links.".write(to: note, atomically: true, encoding: .utf8)

        let prepared = try await WorkspaceLinkRelocation.prepare(
            from: note,
            to: root.appendingPathComponent("Renamed.md"),
            root: root
        )
        XCTAssertEqual(prepared?.hasChanges, false)

        let priorWorkspace = UserDefaults.standard.object(forKey: "PKSNotesWorkspace")
        defer {
            if let priorWorkspace { UserDefaults.standard.set(priorWorkspace, forKey: "PKSNotesWorkspace") }
            else { UserDefaults.standard.removeObject(forKey: "PKSNotesWorkspace") }
        }
        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(root))
        let renamed = await model.renameItem(note, to: "Renamed")

        XCTAssertEqual(renamed?.lastPathComponent, "Renamed.md")
        XCTAssertNil(model.message)
    }

    func testLinkRelocationSkipsSymlinkedRelatedSourceAndRefusesSymlinkApply() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("Vault", isDirectory: true)
        let outside = base.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let target = root.appendingPathComponent("Old.md")
        let renamed = root.appendingPathComponent("New.md")
        try "# Target".write(to: target, atomically: true, encoding: .utf8)

        let outsideNote = outside.appendingPathComponent("External.md")
        let outsideContent = "See [[Old]]"
        try outsideContent.write(to: outsideNote, atomically: true, encoding: .utf8)
        let symlinkSource = root.appendingPathComponent("LinkedSource.md")
        try fm.createSymbolicLink(at: symlinkSource, withDestinationURL: outsideNote)

        let plan = try await WorkspaceLinkRelocation.prepareRelatedSources(
            from: target,
            to: renamed,
            movingIsDirectory: false,
            root: root,
            markdownFiles: [target, symlinkSource],
            candidateBasenames: ["Old": [target], "LinkedSource": [symlinkSource]]
        )
        XCTAssertTrue(plan.edits.isEmpty)
        XCTAssertEqual(plan.skippedUnavailableFiles, 1)
        XCTAssertEqual(plan.skippedUnavailableFileNames, ["LinkedSource.md"])
        XCTAssertEqual(try String(contentsOf: outsideNote, encoding: .utf8), outsideContent)

        let preparedResult = try await WorkspaceLinkRelocation.prepare(from: target, to: renamed, root: root)
        let prepared = try XCTUnwrap(preparedResult)
        try fm.moveItem(at: target, to: renamed)
        try fm.removeItem(at: renamed)
        try fm.createSymbolicLink(at: renamed, withDestinationURL: outsideNote)
        XCTAssertFalse(WorkspaceLinkRelocation.sourceIsCurrent(prepared, at: renamed))
        XCTAssertFalse(WorkspaceLinkRelocation.apply(prepared, to: renamed))
        XCTAssertEqual(try String(contentsOf: outsideNote, encoding: .utf8), outsideContent)
    }

    @MainActor
    func testRelocationStatusMessageIncludesConcreteSkippedFailedAndHistoryDetails() {
        XCTAssertEqual(
            DualPaneRelocationCoordinator.formatFileList(["A.md", "B.md", "A.md", "C.md", "D.md"]),
            "A.md, B.md, C.md (+1)"
        )

        let skippedPlan = WorkspaceLinkRelocation.RelatedPlan(
            edits: [],
            skippedCloudFiles: 2,
            skippedUnavailableFiles: 1,
            skippedAmbiguousLinks: 0,
            skippedCloudFileNames: ["CloudA.md", "CloudB.md"],
            skippedUnavailableFileNames: ["Missing.md"]
        )
        let skippedMessage = DualPaneRelocationCoordinator.relocationStatusMessage(
            ownRepaired: nil,
            relatedRepaired: true,
            plans: .init(own: nil, related: skippedPlan)
        )
        XCTAssertEqual(
            skippedMessage,
            "\(AppLanguage.current.text("Path changed. Some cloud-only or unavailable notes were not checked for links.")) (3: CloudA.md, CloudB.md, Missing.md)"
        )

        let rollbackOutcome = WorkspaceLinkRelocation.ApplyOutcome(
            succeeded: false,
            failedFileNames: ["Broken.md"],
            rollbackFailedFileNames: ["HalfWritten.md"]
        )
        let rollbackMessage = DualPaneRelocationCoordinator.relocationStatusMessage(
            ownRepaired: true,
            relatedRepaired: false,
            plans: .init(own: nil, related: .init(edits: [], skippedCloudFiles: 0, skippedUnavailableFiles: 0, skippedAmbiguousLinks: 0)),
            relatedOutcome: rollbackOutcome,
            historyRelocationFailed: true
        )
        XCTAssertEqual(
            rollbackMessage,
            "\(AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")) (HalfWritten.md) \(AppLanguage.current.text("Version history could not be moved with this item."))"
        )
    }

}
