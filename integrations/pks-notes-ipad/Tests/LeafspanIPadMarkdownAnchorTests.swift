import Foundation
import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadMarkdownAnchorTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeTempWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanIPadAnchor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func waitForDocument(
        at url: URL,
        in workspace: IPadWorkspaceCoordinator
    ) async {
        for _ in 0..<80 where workspace.document(at: url) == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testLinkOpenDispositionDiscardsUnresolvedInternalLinksAndAllowsExternalWeb() throws {
        let httpsURL = try XCTUnwrap(URL(string: "https://moretea-lab.tech/docs"))
        let mailtoURL = try XCTUnwrap(URL(string: "mailto:hi@moretea-lab.tech"))
        let brokenWiki = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "Missing Note"))
        let brokenRel = try XCTUnwrap(URL(string: "missing-note.md"))
        let deadAnchor = try XCTUnwrap(URL(string: "#missing-heading"))

        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: httpsURL, onOpenLink: nil, openInternal: { _ in false }),
            .systemAction
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: mailtoURL, onOpenLink: nil, openInternal: { _ in false }),
            .systemAction
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: brokenWiki, onOpenLink: nil, openInternal: { _ in false }),
            .discarded
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: brokenRel, onOpenLink: nil, openInternal: { _ in false }),
            .discarded
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: deadAnchor, onOpenLink: nil, openInternal: { _ in false }),
            .discarded
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: brokenWiki, onOpenLink: nil, openInternal: { _ in true }),
            .handled
        )
        XCTAssertEqual(
            IPadMarkdownLinkResolver.linkOpenDisposition(for: httpsURL, onOpenLink: { _ in true }, openInternal: { _ in false }),
            .handled
        )
    }

    func testOpenOrScrollToAnchorHandlesSelfTargetingLinksAndCrossDocumentAnchors() async throws {
        let root = try makeTempWorkspace()
        let noteA = root.appendingPathComponent("NoteA.md")
        let noteB = root.appendingPathComponent("NoteB.md")
        let noteADraft = "# Note A\n\n## Section 2\n\nBody\n"
        let noteBDraft = "# Note B\n\n## 深入章节\n\n## Deep Section\n"
        try noteADraft.write(to: noteA, atomically: true, encoding: .utf8)
        try noteBDraft.write(to: noteB, atomically: true, encoding: .utf8)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        await waitForDocument(at: noteA, in: workspace)
        await waitForDocument(at: noteB, in: workspace)

        let docA = try XCTUnwrap(workspace.document(at: noteA))
        let docB = try XCTUnwrap(workspace.document(at: noteB))
        workspace.selectedDocument = docA

        let foundation = IPadWorkspaceFoundationState()
        let headingsA = LeafspanMarkdownParser.headings(in: noteADraft)
        let headingsB = LeafspanMarkdownParser.headings(in: noteBDraft)

        // 1. Self-targeting WikiLink and relative link scroll directly without enqueuing pending anchor.
        var scrolledIDs: [Int] = []
        let selfWiki = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "NoteA#Section 2"))
        XCTAssertTrue(
            IPadMarkdownLinkResolver.openOrScrollToAnchor(
                link: selfWiki,
                sourceURL: noteA,
                draft: noteADraft,
                cachedHeadings: headingsA,
                workspace: workspace,
                foundation: foundation,
                scrollToHeading: { scrolledIDs.append($0) }
            )
        )
        XCTAssertEqual(scrolledIDs, [headingsA[1].id])
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: docA))

        let selfRel = try XCTUnwrap(URL(string: "NoteA.md#Section%202"))
        XCTAssertTrue(
            IPadMarkdownLinkResolver.openOrScrollToAnchor(
                link: selfRel,
                sourceURL: noteA,
                draft: noteADraft,
                cachedHeadings: headingsA,
                workspace: workspace,
                foundation: foundation,
                scrollToHeading: { scrolledIDs.append($0) }
            )
        )
        XCTAssertEqual(scrolledIDs, [headingsA[1].id, headingsA[1].id])
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: docA))

        // Self-targeting link with missing heading returns false cleanly.
        let selfMissing = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "NoteA#Missing"))
        XCTAssertFalse(
            IPadMarkdownLinkResolver.openOrScrollToAnchor(
                link: selfMissing,
                sourceURL: noteA,
                draft: noteADraft,
                cachedHeadings: headingsA,
                workspace: workspace,
                foundation: foundation,
                scrollToHeading: { scrolledIDs.append($0) }
            )
        )
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: docA))

        // 2. Cross-document WikiLink with CJK anchor selects Note B and enqueues anchor.
        let crossWiki = try XCTUnwrap(LeafspanWikiLinkCodec.wikiLinkURL(for: "NoteB#深入章节"))
        XCTAssertTrue(
            IPadMarkdownLinkResolver.openOrScrollToAnchor(
                link: crossWiki,
                sourceURL: noteA,
                draft: noteADraft,
                cachedHeadings: headingsA,
                workspace: workspace,
                foundation: foundation,
                scrollToHeading: { _ in XCTFail("Should enqueue for NoteB, not scroll NoteA") }
            )
        )
        XCTAssertEqual(workspace.selectedDocument?.id, docB.id)
        let pendingCJK = try XCTUnwrap(foundation.pendingMarkdownAnchor(for: docB))
        XCTAssertEqual(pendingCJK.fragment, "深入章节")

        // Defer while NoteB is not loaded yet or load failed.
        var appliedMode: IPadMarkdownMode = .mindMap
        var noteBScrolled: [Int] = []
        IPadMarkdownLinkResolver.applyPendingAnchor(
            pendingCJK,
            loadedURL: nil,
            documentURL: noteB,
            loadFailed: false,
            draft: noteBDraft,
            cachedHeadings: headingsB,
            mode: appliedMode,
            isLivePreviewEngine: true,
            setMode: { appliedMode = $0 },
            scrollToHeading: { noteBScrolled.append($0) },
            consumeToken: { foundation.consumeMarkdownAnchor(token: $0, for: docB) }
        )
        XCTAssertNotNil(foundation.pendingMarkdownAnchor(for: docB))
        XCTAssertTrue(noteBScrolled.isEmpty)

        // Apply once NoteB loads: switches out of mindMap, scrolls to heading, and consumes token.
        IPadMarkdownLinkResolver.applyPendingAnchor(
            pendingCJK,
            loadedURL: noteB,
            documentURL: noteB,
            loadFailed: false,
            draft: noteBDraft,
            cachedHeadings: headingsB,
            mode: appliedMode,
            isLivePreviewEngine: true,
            setMode: { appliedMode = $0 },
            scrollToHeading: { noteBScrolled.append($0) },
            consumeToken: { foundation.consumeMarkdownAnchor(token: $0, for: docB) }
        )
        XCTAssertEqual(appliedMode, .edit)
        XCTAssertEqual(noteBScrolled, [headingsB[1].id])
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: docB))

        // 3. Cross-document relative link with encoded spaces resolves and consumes even if heading is absent.
        let crossMissing = try XCTUnwrap(URL(string: "NoteB.md#Nonexistent%20Heading"))
        XCTAssertTrue(
            IPadMarkdownLinkResolver.open(
                link: crossMissing,
                sourceURL: noteA,
                workspace: workspace,
                foundation: foundation
            )
        )
        let pendingMissing = try XCTUnwrap(foundation.pendingMarkdownAnchor(for: docB))
        IPadMarkdownLinkResolver.applyPendingAnchor(
            pendingMissing,
            loadedURL: noteB,
            documentURL: noteB,
            loadFailed: false,
            draft: noteBDraft,
            cachedHeadings: headingsB,
            mode: .read,
            isLivePreviewEngine: false,
            setMode: { _ in },
            scrollToHeading: { _ in XCTFail("Missing heading should not scroll") },
            consumeToken: { foundation.consumeMarkdownAnchor(token: $0, for: docB) }
        )
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: docB))
    }

    func testPendingMarkdownAnchorMigratesOnRenameAndClearsOnDeleteOrReset() async throws {
        let root = try makeTempWorkspace()
        let noteURL = root.appendingPathComponent("Draft.md")
        let renamedURL = root.appendingPathComponent("Renamed.md")
        try "# Draft\n\n## Intro\n".write(to: noteURL, atomically: true, encoding: .utf8)

        let workspace = IPadWorkspaceCoordinator()
        workspace.openWorkspaceForUITest(root)
        await waitForDocument(at: noteURL, in: workspace)

        let doc = try XCTUnwrap(workspace.document(at: noteURL))
        let foundation = IPadWorkspaceFoundationState()
        foundation.bindWorkspace(root: root, documents: [doc], isFullScanComplete: true)
        foundation.enqueueMarkdownAnchor(fragment: "Intro", for: doc)

        foundation.migrateDocumentLocation(from: noteURL, to: renamedURL)
        let movedDoc = LeafspanDocument(url: renamedURL, kind: .markdown)
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: doc))
        XCTAssertEqual(foundation.pendingMarkdownAnchor(for: movedDoc)?.fragment, "Intro")

        foundation.migrateDocumentLocation(from: renamedURL, to: nil)
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: movedDoc))

        foundation.enqueueMarkdownAnchor(fragment: "Intro", for: movedDoc)
        foundation.bindWorkspace(root: nil, documents: [])
        XCTAssertNil(foundation.pendingMarkdownAnchor(for: movedDoc))
    }
}
