import Foundation
import XCTest
@testable import LeafspanShared

final class DocumentLinkRepairTests: XCTestCase {
    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanLinkRepairTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ content: String, to relativePath: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testOverlayingMarkdownDraftReflectsUnsavedLinksImmediately() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        let centerURL = try write("# Center\n\nPlain text.\n", to: "Center.md", in: root)
        _ = try write("# Target\n", to: "Target.md", in: root)
        _ = try write("# Work\n", to: "Work/Meeting.md", in: root)
        _ = try write("# Personal\n", to: "Personal/Meeting.md", in: root)

        let diskIndex = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        let beforeGraph = LeafspanDocumentLinkGraphBuilder.build(from: diskIndex, centeredAt: "Center.md")
        XCTAssertTrue(beforeGraph.edges.isEmpty)
        XCTAssertTrue(beforeGraph.brokenLinks.isEmpty)
        XCTAssertTrue(beforeGraph.ambiguousLinks.isEmpty)

        let unsavedDraft = """
        # Center

        See [[Target]], [[Missing Note]], and [[Meeting]].
        """
        let overlaid = LeafspanDocumentLinkGraphBuilder.overlayingMarkdownDraft(
            into: diskIndex,
            workspaceRoot: root,
            fileURL: centerURL,
            markdown: unsavedDraft
        )
        let afterGraph = LeafspanDocumentLinkGraphBuilder.build(from: overlaid, centeredAt: "Center.md")
        XCTAssertEqual(afterGraph.edges.count, 1)
        XCTAssertEqual(afterGraph.brokenLinks.map(\.link.rawTarget), ["Missing Note"])
        XCTAssertEqual(afterGraph.ambiguousLinks.map(\.link.rawTarget), ["Meeting"])
        XCTAssertEqual(afterGraph.ambiguousLinks.first?.ambiguousCandidates.sorted(), ["Personal/Meeting.md", "Work/Meeting.md"])
    }

    func testVaultLinkHealthComputesBrokenAmbiguousOrphansAndRespectsProtectedPaths() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try write("# Hub\n\nLinks [[Target]], [[Missing]], and [[Shared]].\n", to: "Hub.md", in: root)
        _ = try write("# Target\n", to: "Target.md", in: root)
        _ = try write("# Work Shared\n", to: "Work/Shared.md", in: root)
        _ = try write("# Secret Shared\n", to: "Private/Shared.md", in: root)
        _ = try write("# Lonely\n\nNo links.\n", to: "Lonely.md", in: root)
        _ = try write("# Secret Orphan\n", to: "Private/Secret.md", in: root)
        _ = try write("PDF bytes", to: "Paper.pdf", in: root)

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        let report = LeafspanDocumentLinkGraphBuilder.vaultLinkHealth(
            from: index,
            protectedRelativePaths: ["Private/Shared.md", "Private/Secret.md"]
        )

        XCTAssertEqual(report.brokenLinks.map(\.link.rawTarget), ["Missing"])
        XCTAssertEqual(report.ambiguousLinks.count, 1)
        XCTAssertEqual(report.ambiguousLinks.first?.ambiguousCandidates, ["Work/Shared.md"])
        let orphanPaths = report.orphanDocuments.map(\.relativePath)
        XCTAssertTrue(orphanPaths.contains("Lonely.md"))
        XCTAssertFalse(orphanPaths.contains("Private/Secret.md"))
        XCTAssertFalse(orphanPaths.contains("Hub.md"))
        XCTAssertFalse(orphanPaths.contains("Target.md"))
        XCTAssertFalse(orphanPaths.contains("Paper.pdf"))
    }

    func testRetargetLinkPreservesHeadingAliasEmbedAndSkipsFrontmatterAndCode() {
        let source = """
        ---
        title: [[Old Note]]
        ---
        # Body

        Direct [[Old Note]] and heading [[Old Note#Summary]] and alias [[Old Note|Display]] and both [[Old Note#Summary|My Label]].
        Embed ![[Old Note]].
        Markdown [Read](Old%20Note.md#sec "Title") and [Angle](<Old Note.md>).
        Inline code `[[Old Note]]` should stay untouched.

        ```markdown
        [[Old Note]]
        [Code](Old%20Note.md)
        ```
        """

        let result = LeafspanDocumentLinkRepair.retargetLink(
            in: source,
            matchingRawTarget: "Old Note",
            toRelativePath: "Archive/New Note.md",
            sourceRelativePath: "Projects/Index.md",
            preferFolderQualified: true
        )

        XCTAssertNotNil(result)
        XCTAssertEqual(result?.replacementCount, 7)
        let updated = result?.markdown ?? ""
        XCTAssertTrue(updated.contains("title: [[Old Note]]"))
        XCTAssertTrue(updated.contains("Direct [[Archive/New Note]]"))
        XCTAssertTrue(updated.contains("heading [[Archive/New Note#Summary]]"))
        XCTAssertTrue(updated.contains("alias [[Archive/New Note|Display]]"))
        XCTAssertTrue(updated.contains("both [[Archive/New Note#Summary|My Label]]"))
        XCTAssertTrue(updated.contains("Embed ![[Archive/New Note]]."))
        XCTAssertTrue(updated.contains("Markdown [Read](../Archive/New%20Note.md#sec \"Title\")"))
        XCTAssertTrue(updated.contains("[Angle](<../Archive/New Note.md>)"))
        XCTAssertTrue(updated.contains("Inline code `[[Old Note]]` should stay untouched."))
        XCTAssertTrue(updated.contains("```markdown\n[[Old Note]]\n[Code](Old%20Note.md)\n```"))
    }

    func testPreferredWikiLinkTargetUsesBasenameWhenUniqueAndFolderWhenAmbiguous() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try write("# Unique\n", to: "Folder/UniqueNote.md", in: root)
        _ = try write("# A\n", to: "Work/Meeting.md", in: root)
        _ = try write("# B\n", to: "Personal/Meeting.md", in: root)

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        XCTAssertEqual(
            LeafspanDocumentLinkRepair.preferredWikiLinkTarget(toRelativePath: "Folder/UniqueNote.md", in: index),
            "UniqueNote"
        )
        XCTAssertEqual(
            LeafspanDocumentLinkRepair.preferredWikiLinkTarget(toRelativePath: "Work/Meeting.md", in: index),
            "Work/Meeting"
        )
        XCTAssertEqual(
            LeafspanDocumentLinkRepair.preferredWikiLinkTarget(toRelativePath: "Folder/UniqueNote.md", in: index, preferFolderQualified: true),
            "Folder/UniqueNote"
        )
    }

    func testRewriteLinkInFileRewritesDiskNoteAndRejectsOutsideWorkspace() throws {
        let root = try makeTempWorkspace()
        let outside = try makeTempWorkspace()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let noteURL = try write("# 索引\n\n查看 [[旧笔记#结论|摘要]]。\n", to: "索引.md", in: root)
        _ = try write("# 会议纪要\n", to: "笔记/会议纪要.md", in: root)
        let outsideNote = try write("# Outside\n\n[[旧笔记]]\n", to: "Outside.md", in: outside)

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)
        let rewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: noteURL,
            workspaceRoot: root,
            matchingRawTarget: "旧笔记",
            toRelativePath: "笔记/会议纪要.md",
            index: index
        )
        XCTAssertEqual(rewritten?.replacementCount, 1)
        let diskText = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(diskText.contains("[[会议纪要#结论|摘要]]"))

        XCTAssertThrowsError(
            try LeafspanDocumentLinkRepair.rewriteLinkInFile(
                at: outsideNote,
                workspaceRoot: root,
                matchingRawTarget: "旧笔记",
                toRelativePath: "笔记/会议纪要.md",
                index: index
            )
        )
    }

    func testRewriteLinkInFilePreservesUTF8BOMCRLFAndUTF16Encoding() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try write("# Target\n", to: "Folder/Target.md", in: root)
        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)

        let bomCRLFURL = root.appendingPathComponent("BOM_CRLF.md")
        let bomCRLFData = LeafspanTextEncodingPolicy.encode(
            "# Header\n\nSee [[Missing]].\n",
            preservingLineEnding: .crlf,
            encoding: .utf8BOM
        )
        try bomCRLFData.write(to: bomCRLFURL)

        let bomRewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: bomCRLFURL,
            workspaceRoot: root,
            matchingRawTarget: "Missing",
            toRelativePath: "Folder/Target.md",
            index: index
        )
        XCTAssertEqual(bomRewritten?.replacementCount, 1)
        let updatedBOMData = try Data(contentsOf: bomCRLFURL)
        XCTAssertTrue(updatedBOMData.starts(with: [0xEF, 0xBB, 0xBF]))
        let decodedBOM = try LeafspanTextEncodingPolicy.decode(updatedBOMData).get()
        XCTAssertEqual(decodedBOM.encoding, .utf8BOM)
        XCTAssertEqual(decodedBOM.originalLineEnding, .crlf)
        XCTAssertTrue(decodedBOM.textNormalizedLF.contains("See [[Target]]."))

        let utf16URL = root.appendingPathComponent("UTF16.md")
        let utf16Data = LeafspanTextEncodingPolicy.encode(
            "# UTF16\n\nSee [[Missing]].\n",
            preservingLineEnding: .lf,
            encoding: .utf16LittleEndian
        )
        try utf16Data.write(to: utf16URL)

        let utf16Rewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: utf16URL,
            workspaceRoot: root,
            matchingRawTarget: "Missing",
            toRelativePath: "Folder/Target.md",
            index: index
        )
        XCTAssertEqual(utf16Rewritten?.replacementCount, 1)
        let updatedUTF16Data = try Data(contentsOf: utf16URL)
        XCTAssertTrue(updatedUTF16Data.starts(with: [0xFF, 0xFE]))
        let decodedUTF16 = try LeafspanTextEncodingPolicy.decode(updatedUTF16Data).get()
        XCTAssertEqual(decodedUTF16.encoding, .utf16LittleEndian)
        XCTAssertTrue(decodedUTF16.textNormalizedLF.contains("See [[Target]]."))

        let noOpResult = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: bomCRLFURL,
            workspaceRoot: root,
            matchingRawTarget: "DoesNotExist",
            toRelativePath: "Folder/Target.md",
            index: index
        )
        XCTAssertNil(noOpResult)
        XCTAssertEqual(try Data(contentsOf: bomCRLFURL), updatedBOMData)
    }

    func testRelinkCandidateSearchRanksTitleAndPathAndReconcilesResolvedTarget() throws {
        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try write("# Hub\n\n[[MissingOne]] [[MissingTwo]]\n", to: "Hub.md", in: root)
        _ = try write("# Unrelated Body\n\nMentions Architecture in body text.\n", to: "Notes/BodyMention.md", in: root)
        _ = try write("# Architecture\n\nCore doc.\n", to: "Guides/Architecture.md", in: root)
        _ = try write("# Secret\n", to: "Private/Architecture.md", in: root)

        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)

        let ranked = LeafspanDocumentLinkRepair.relinkCandidates(
            in: index,
            query: "Architecture",
            limit: 10,
            excludingRelativePaths: ["Private/Architecture.md"]
        )
        XCTAssertEqual(ranked.first?.relativePath, "Guides/Architecture.md")
        XCTAssertFalse(ranked.contains(where: { $0.relativePath == "Private/Architecture.md" }))

        let sortedAll = LeafspanDocumentLinkRepair.relinkCandidates(
            in: index,
            query: "   ",
            limit: 2,
            excludingRelativePaths: ["Private/Architecture.md"]
        )
        XCTAssertEqual(sortedAll.count, 2)
        XCTAssertEqual(sortedAll.map(\.relativePath), ["Guides/Architecture.md", "Hub.md"])

        let reportBefore = LeafspanDocumentLinkGraphBuilder.vaultLinkHealth(from: index)
        let missingOne = try XCTUnwrap(reportBefore.brokenLinks.first(where: { $0.link.rawTarget == "MissingOne" }))
        XCTAssertEqual(LeafspanDocumentLinkRepair.suggestedRelinkQuery(for: missingOne.link), "MissingOne")
        XCTAssertEqual(
            LeafspanDocumentLinkRepair.reconciledRelinkTarget(missingOne, in: reportBefore.brokenLinks),
            missingOne
        )

        let remainingOnly = reportBefore.brokenLinks.filter { $0.link.rawTarget == "MissingTwo" }
        XCTAssertNil(
            LeafspanDocumentLinkRepair.reconciledRelinkTarget(missingOne, in: remainingOnly),
            "Relink picker must dismiss when the targeted broken link is resolved"
        )
    }

    func testRetargetLinkPreservesParentAndRootRelativePrefixesWithoutClobberingSiblingLinks() {
        let parentSource = """
        [Broken](../Missing.md)
        [Sibling](./Missing.md)
        [Bare](Missing.md)
        [[Missing]]
        """
        let parentRewritten = LeafspanDocumentLinkRepair.retargetLink(
            in: parentSource,
            matchingRawTarget: "../Missing.md",
            toRelativePath: "Archive/Replacement.md",
            sourceRelativePath: "FolderA/Hub.md",
            preferFolderQualified: true
        )
        XCTAssertEqual(parentRewritten?.replacementCount, 1)
        let parentUpdated = parentRewritten?.markdown ?? ""
        XCTAssertTrue(parentUpdated.contains("[Broken](../Archive/Replacement.md)"))
        XCTAssertTrue(parentUpdated.contains("[Sibling](./Missing.md)"))
        XCTAssertTrue(parentUpdated.contains("[Bare](Missing.md)"))
        XCTAssertTrue(parentUpdated.contains("[[Missing]]"))

        let rootSource = """
        [Root](/Sub/Target.md)
        [Local](Sub/Target.md)
        [Dot](./Sub/Target.md)
        """
        let rootRewritten = LeafspanDocumentLinkRepair.retargetLink(
            in: rootSource,
            matchingRawTarget: "/Sub/Target.md",
            toRelativePath: "Archive/Target.md",
            sourceRelativePath: "FolderA/Hub.md",
            preferFolderQualified: true
        )
        XCTAssertEqual(rootRewritten?.replacementCount, 1)
        let rootUpdated = rootRewritten?.markdown ?? ""
        XCTAssertTrue(rootUpdated.contains("[Root](../Archive/Target.md)"))
        XCTAssertTrue(rootUpdated.contains("[Local](Sub/Target.md)"))
        XCTAssertTrue(rootUpdated.contains("[Dot](./Sub/Target.md)"))

        let sameDirRewritten = LeafspanDocumentLinkRepair.retargetLink(
            in: parentSource,
            matchingRawTarget: "./Missing.md",
            toRelativePath: "FolderA/Found.md",
            sourceRelativePath: "FolderA/Hub.md",
            preferFolderQualified: true
        )
        XCTAssertEqual(sameDirRewritten?.replacementCount, 3)
        let sameDirUpdated = sameDirRewritten?.markdown ?? ""
        XCTAssertTrue(sameDirUpdated.contains("[Broken](../Missing.md)"))
        XCTAssertTrue(sameDirUpdated.contains("[Sibling](Found.md)"))
        XCTAssertTrue(sameDirUpdated.contains("[Bare](Found.md)"))
        XCTAssertTrue(sameDirUpdated.contains("[[FolderA/Found]]"))
    }

    func testSupportsInPlaceLinkRewriteGatesNonMarkdownSources() throws {
        XCTAssertTrue(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "Notes/Alpha.md"))
        XCTAssertTrue(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "Notes/Alpha.MD"))
        XCTAssertTrue(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "Notes/Alpha.markdown"))
        XCTAssertFalse(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "Sketches/Board.leafnote"))
        XCTAssertFalse(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "Papers/Spec.pdf"))
        XCTAssertFalse(LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: "NoExtension"))

        let root = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let leafnoteURL = try write("[[Missing]]\n", to: "Board.leafnote", in: root)
        _ = try write("# Target\n", to: "Target.md", in: root)
        let index = LeafspanWorkspaceIndex.rebuild(workspaceRoot: root)

        let rewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
            at: leafnoteURL,
            workspaceRoot: root,
            matchingRawTarget: "Missing",
            toRelativePath: "Target.md",
            index: index
        )
        XCTAssertNil(rewritten)
        XCTAssertEqual(try String(contentsOf: leafnoteURL, encoding: .utf8), "[[Missing]]\n")
    }
}
