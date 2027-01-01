import Foundation
import XCTest
@testable import PKSNotes

final class MindMapHandwrittenAndBrokenLinkTests: XCTestCase {
    func testScannerExtractsHandwrittenMarkdownAndWikiEmbedsButSkipsRegularImages() {
        let title = "Study ![Diagram](Lecture.leafnote#page=2) and ![[Sketch.leafnote#page=4|Sketch P4]] and ![Photo](photo.png)"
        let links = MindMapLinkScanner.links(in: title)

        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links[0], MindMapLink(label: "Sketch P4", target: "Sketch.leafnote#page=4"))
        XCTAssertEqual(links[0].kind, .handwritten)
        XCTAssertEqual(links[0].symbolName, "pencil.and.outline")
        XCTAssertTrue(links[0].isHandwrittenNotebook)

        XCTAssertEqual(links[1], MindMapLink(label: "Diagram", target: "Lecture.leafnote#page=2"))
        XCTAssertEqual(links[1].kind, .handwritten)
        XCTAssertEqual(links[1].symbolName, "pencil.and.outline")
        XCTAssertTrue(links[1].isHandwrittenNotebook)
    }

    func testLinkKindClassificationAcrossTargets() {
        XCTAssertEqual(MindMapLink(label: "NB", target: "Math/Notes.leafnote#page=3").kind, .handwritten)
        XCTAssertEqual(MindMapLink(label: "NB", target: "Math/Notes.leafnote#page=3").symbolName, "pencil.and.outline")

        XCTAssertEqual(MindMapLink(label: "Paper", target: "Papers/Spec.pdf#page=12").kind, .pdf)
        XCTAssertEqual(MindMapLink(label: "Paper", target: "Papers/Spec.pdf#page=12").symbolName, "doc.richtext")

        XCTAssertEqual(MindMapLink(label: "Web", target: "https://example.com/docs").kind, .web)
        XCTAssertEqual(MindMapLink(label: "Web", target: "https://example.com/docs").symbolName, "globe")

        XCTAssertEqual(MindMapLink(label: "Note", target: "Architecture.md#overview").kind, .note)
        XCTAssertEqual(MindMapLink(label: "Note", target: "Architecture.md#overview").symbolName, "link")
    }

    func testFileIndexSnapshotResolvesSubfolderHandwrittenNotebookAndRejectsAmbiguousOrMissing() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-mindmap-links-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let notesDir = root.appendingPathComponent("Notes", isDirectory: true)
        let notebooksDir = root.appendingPathComponent("Notebooks", isDirectory: true)
        let archiveDir = root.appendingPathComponent("Archive", isDirectory: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: notebooksDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)

        let sourceNote = notesDir.appendingPathComponent("Roadmap.md")
        try "# Roadmap".write(to: sourceNote, atomically: true, encoding: .utf8)

        let uniqueNotebook = notebooksDir.appendingPathComponent("Lecture.leafnote", isDirectory: true)
        try fm.createDirectory(at: uniqueNotebook, withIntermediateDirectories: true)

        let dupA = notebooksDir.appendingPathComponent("Scratch.leafnote", isDirectory: true)
        let dupB = archiveDir.appendingPathComponent("Scratch.leafnote", isDirectory: true)
        try fm.createDirectory(at: dupA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dupB, withIntermediateDirectories: true)

        let entries: [NoteTreePresentation.QuickOpenEntry] = [
            .init(item: NoteItem(url: sourceNote, children: nil), insertionOrder: 0),
            .init(item: NoteItem(url: uniqueNotebook, children: nil), insertionOrder: 1),
            .init(item: NoteItem(url: dupA, children: nil), insertionOrder: 2),
            .init(item: NoteItem(url: dupB, children: nil), insertionOrder: 3),
        ]
        let snapshot = WorkspaceFileIndexSnapshot(
            root: root,
            quickOpenEntries: entries,
            markdownFiles: [sourceNote]
        )

        // Unique bare .leafnote with or without #page fragment resolves across subfolders.
        XCTAssertEqual(
            snapshot.resolve("Lecture.leafnote", from: sourceNote)?.standardizedFileURL,
            uniqueNotebook.standardizedFileURL
        )
        XCTAssertEqual(
            snapshot.resolve("Lecture.leafnote#page=3", from: sourceNote)?.standardizedFileURL,
            uniqueNotebook.standardizedFileURL
        )
        // Extensionless stem also resolves when unique .leafnote exists and no .md conflicts.
        XCTAssertEqual(
            snapshot.resolve("Lecture", from: sourceNote)?.standardizedFileURL,
            uniqueNotebook.standardizedFileURL
        )
        // Ambiguous duplicate basenames refuse silent guessing so broken-link repair can disambiguate.
        XCTAssertNil(snapshot.resolve("Scratch.leafnote", from: sourceNote))
        // Missing targets return nil.
        XCTAssertNil(snapshot.resolve("Deleted.leafnote", from: sourceNote))
    }

    @MainActor
    func testRelationshipCoordinatorReportsLinkHealthStates() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("leafspan-link-health-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let noteURL = root.appendingPathComponent("MindMap.md")
        let notebookURL = root.appendingPathComponent("Sub/Canvas.leafnote", isDirectory: true)
        try fm.createDirectory(at: notebookURL, withIntermediateDirectories: true)
        try "# Map".write(to: noteURL, atomically: true, encoding: .utf8)

        let snapshot = WorkspaceFileIndexSnapshot(
            root: root,
            quickOpenEntries: [
                .init(item: NoteItem(url: noteURL, children: nil), insertionOrder: 0),
                .init(item: NoteItem(url: notebookURL, children: nil), insertionOrder: 1),
            ],
            markdownFiles: [noteURL]
        )

        let coordinator = WorkspaceRelationshipCoordinator(presentation: WorkspaceRelationshipPresentationState())
        var indexReady = false

        let host = WorkspaceRelationshipCoordinator.Host(
            root: { root },
            selected: { noteURL },
            previewPDF: { nil },
            previewLeafnote: { nil },
            previewImage: { nil },
            draft: { "# Map" },
            globalFileIndexReady: { indexReady },
            globalFileIndexSnapshot: { indexReady ? snapshot : nil },
            globalFileIndexRevision: { 1 },
            ensureGlobalFileIndex: { true },
            libraryProvider: { nil },
            message: { nil },
            setMessage: { _ in },
            openSourceLink: { _ in },
            requestMarkdownAnchor: { _, _ in },
            requestMarkdownAnchorIfNavigationStarted: { _, _ in },
            openFile: { _, _, _, _ in }
        )

        XCTAssertEqual(coordinator.knowledgeLinkHealth("https://leafspan.app", host: host), .external)
        XCTAssertEqual(coordinator.knowledgeLinkHealth("#section-1", host: host), .valid)
        // Before index is ready, unresolved subfolder/missing links report .pending (no false broken badge).
        XCTAssertEqual(coordinator.knowledgeLinkHealth("Canvas.leafnote", host: host), .pending)
        XCTAssertEqual(coordinator.knowledgeLinkHealth("Missing.md", host: host), .pending)

        // Once index is ready, subfolder .leafnote is .valid and missing target is .broken.
        indexReady = true
        XCTAssertEqual(coordinator.knowledgeLinkHealth("Canvas.leafnote#page=2", host: host), .valid)
        XCTAssertEqual(coordinator.knowledgeLinkHealth("Missing.md", host: host), .broken)
        XCTAssertEqual(coordinator.knowledgeLinkHealth("Gone.leafnote", host: host), .broken)
    }
}
