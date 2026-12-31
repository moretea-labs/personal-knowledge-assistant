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
        XCTAssertEqual(model.currentSelection, .note(second))

        model.moveSelection(delta: 1)
        XCTAssertEqual(model.currentSelection, .note(first))
    }

    func testBuildsSameDocumentHeadingItemsAndPreservesExistingAlias() {
        let text = "# Intro\n\n## Architecture Overview\n\nSee [[#arch|Jump]]"
        let ns = text as NSString
        let caret = ns.range(of: "[[#arch").location + ("[[#arch" as NSString).length
        guard let query = LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: caret) else {
            return XCTFail("Expected active heading query")
        }

        let items = WikiLinkPopoverSupport.buildItems(
            query: query,
            candidates: [],
            excludingRelativePath: nil,
            currentDraft: text,
            resolveTargetHeadings: { _ in nil },
            allowCreateAndLink: true
        )
        XCTAssertEqual(items, [.heading(title: "Architecture Overview", targetLink: nil)])

        let edit = WikiLinkPopoverSupport.replacementString(
            for: items[0],
            query: query,
            in: text
        )
        XCTAssertEqual(edit?.replacement, "[[#Architecture Overview|Jump]]")
    }

    func testResolvesCrossNoteHeadingsSafelyAndAppliesCanonicalTarget() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("WikiLinkPopoverTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("Projects", isDirectory: true), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let targetURL = root.appendingPathComponent("Projects/Architecture.md")
        try "# Architecture\n\n## Data Sync\n\n## Security Model\n".write(to: targetURL, atomically: true, encoding: .utf8)

        let symlinkURL = root.appendingPathComponent("Projects/Linked.md")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        let evictedURL = root.appendingPathComponent("Projects/CloudOnly.md")
        let placeholderURL = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: evictedURL)
        try Data().write(to: placeholderURL)

        let items = [
            NoteItem(url: targetURL, children: nil),
            NoteItem(url: symlinkURL, children: nil),
            NoteItem(url: evictedURL, children: nil)
        ]

        let candidates = WikiLinkCandidateCollector.collect(treeItems: items, globalItems: [], root: root)
        XCTAssertEqual(candidates.first(where: { $0.title == "CloudOnly" })?.isCloudPlaceholder, true)

        let text = "Read [[Architecture#sec"
        guard let query = LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: (text as NSString).length) else {
            return XCTFail("Expected cross-note heading query")
        }

        let built = WikiLinkPopoverSupport.buildItems(
            query: query,
            candidates: candidates,
            excludingRelativePath: nil,
            currentDraft: text,
            resolveTargetHeadings: { noteQuery in
                WikiLinkCandidateCollector.resolveHeadings(
                    forNoteQuery: noteQuery,
                    treeItems: items,
                    globalItems: [],
                    root: root
                )
            },
            allowCreateAndLink: true
        )
        XCTAssertEqual(built, [.heading(title: "Security Model", targetLink: "Projects/Architecture")])

        let edit = WikiLinkPopoverSupport.replacementString(for: built[0], query: query, in: text)
        XCTAssertEqual(edit?.replacement, "[[Projects/Architecture#Security Model]]")

        let symlinkHeadings = WikiLinkCandidateCollector.resolveHeadings(
            forNoteQuery: "Linked",
            treeItems: items,
            globalItems: [],
            root: root
        )
        XCTAssertEqual(symlinkHeadings?.headings, [])

        let evictedHeadings = WikiLinkCandidateCollector.resolveHeadings(
            forNoteQuery: "CloudOnly",
            treeItems: items,
            globalItems: [],
            root: root
        )
        XCTAssertEqual(evictedHeadings?.headings, [])

        let unsavedOpenHeadings = WikiLinkCandidateCollector.resolveHeadings(
            forNoteQuery: "Architecture",
            treeItems: items,
            globalItems: [],
            root: root,
            activeNoteURL: targetURL,
            activeDraft: "# Architecture\n\n## Unsaved Section\n"
        )
        XCTAssertEqual(unsavedOpenHeadings?.headings, ["Architecture", "Unsaved Section"])
    }

    func testBuildsCreateAndLinkItemAndSkipsInsertWhenCreationFails() {
        let existing = LeafspanWikiLinkCandidate(title: "Design Notes", relativePath: "Design Notes.md", linkTarget: "Design Notes")
        let text = "Compare [[Fresh Concept"
        guard let query = LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: (text as NSString).length) else {
            return XCTFail("Expected wikilink query")
        }

        let items = WikiLinkPopoverSupport.buildItems(
            query: query,
            candidates: [existing],
            excludingRelativePath: nil,
            currentDraft: text,
            resolveTargetHeadings: { _ in nil },
            allowCreateAndLink: true
        )
        XCTAssertEqual(items, [.createNote(title: "Fresh Concept")])

        let aborted = WikiLinkPopoverSupport.replacementString(
            for: items[0],
            query: query,
            in: text,
            createNoteTarget: { _ in nil }
        )
        XCTAssertNil(aborted)

        let created = WikiLinkPopoverSupport.replacementString(
            for: items[0],
            query: query,
            in: text,
            createNoteTarget: { "Inbox/\($0)" }
        )
        XCTAssertEqual(created?.replacement, "[[Inbox/Fresh Concept]]")
    }
}
