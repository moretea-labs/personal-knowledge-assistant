import AppKit
import LeafspanShared
import XCTest
@testable import PKSNotes

final class WikiLinkPopoverTests: XCTestCase {
    func testCollectorSurfacesUnexpandedSubfolderNotesAndSupportedAssetTypes() {
        let root = URL(fileURLWithPath: "/tmp/LeafspanVault", isDirectory: true)
        let unexpandedFolder = NoteItem(
            url: root.appendingPathComponent("Projects", isDirectory: true),
            children: [],
            hasChildren: true
        )
        let topNote = NoteItem(
            url: root.appendingPathComponent("Home.md"),
            children: nil
        )
        let deepNote = NoteItem(
            url: root.appendingPathComponent("Projects/Architecture.md"),
            children: nil
        )
        let deepPDF = NoteItem(
            url: root.appendingPathComponent("Projects/Paper.pdf"),
            children: nil
        )
        let deepLeafnote = NoteItem(
            url: root.appendingPathComponent("Projects/Sketch.leafnote"),
            children: nil
        )
        let deepMindMap = NoteItem(
            url: root.appendingPathComponent("Projects/Roadmap.xmind"),
            children: nil
        )
        let deepImage = NoteItem(
            url: root.appendingPathComponent("Projects/Diagram.png"),
            children: nil
        )
        let unsupported = NoteItem(
            url: root.appendingPathComponent("Projects/Archive.zip"),
            children: nil
        )
        let conflictCopy = NoteItem(
            url: root.appendingPathComponent("Projects/Architecture (Conflict 2026-12-30).md"),
            children: nil
        )

        let candidates = WikiLinkCandidateCollector.collect(
            treeItems: [unexpandedFolder, topNote],
            globalItems: [topNote, deepNote, deepPDF, deepLeafnote, deepMindMap, deepImage, unsupported, conflictCopy],
            root: root
        )

        XCTAssertEqual(
            Set(candidates.map(\.linkTarget)),
            [
                "Home",
                "Projects/Architecture",
                "Projects/Paper.pdf",
                "Projects/Sketch.leafnote",
                "Projects/Roadmap.xmind",
                "Projects/Diagram.png"
            ]
        )
        XCTAssertEqual(candidates.count, 6, "Should deduplicate Home.md and exclude folders, zip, and conflict copies")

        let ranked = LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: "arch",
            excludingRelativePath: "Home.md",
            limit: 8
        )
        XCTAssertEqual(ranked.first?.title, "Architecture")
        XCTAssertEqual(ranked.first?.insertionMarkdown, "[[Projects/Architecture]]")
    }

    func testCollectorMergesNewlyCreatedTreeNoteNotYetInGlobalIndex() {
        let root = URL(fileURLWithPath: "/tmp/LeafspanVault", isDirectory: true)
        let existing = NoteItem(url: root.appendingPathComponent("Existing.md"), children: nil)
        let freshlyCreated = NoteItem(url: root.appendingPathComponent("Inbox/FreshNote.md"), children: nil)
        let folder = NoteItem(
            url: root.appendingPathComponent("Inbox", isDirectory: true),
            children: [freshlyCreated]
        )

        let candidates = WikiLinkCandidateCollector.collect(
            treeItems: [folder, existing],
            globalItems: [existing],
            root: root
        )

        XCTAssertEqual(Set(candidates.map(\.linkTarget)), ["Existing", "Inbox/FreshNote"])
        XCTAssertEqual(candidates.count, 2)
    }

    @MainActor
    func testPopoverModelSelectionWrapsCleanlyAcrossCandidates() {
        let model = WikiLinkPopoverModel()
        let first = LeafspanWikiLinkCandidate(title: "Alpha", relativePath: "Alpha.md", linkTarget: "Alpha")
        let second = LeafspanWikiLinkCandidate(title: "Beta", relativePath: "Beta.md", linkTarget: "Beta")
        model.candidates = [first, second]
        model.selectedIndex = 0

        model.moveSelection(delta: -1)
        XCTAssertEqual(model.currentSelection, second)

        model.moveSelection(delta: 1)
        XCTAssertEqual(model.currentSelection, first)
    }
}
