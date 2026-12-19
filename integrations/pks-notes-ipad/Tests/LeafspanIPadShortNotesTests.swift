import Foundation
import LeafspanShared
import XCTest
@testable import Leafspan

@MainActor
final class LeafspanIPadShortNotesTests: XCTestCase {
    private var tempWorkspace: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempWorkspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeafspanShortNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempWorkspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempWorkspace {
            try? FileManager.default.removeItem(at: tempWorkspace)
        }
        try await super.tearDown()
    }

    private func waitUntilScanned(_ coordinator: IPadWorkspaceCoordinator, expectedShortNotes: Int = 0) async {
        for _ in 0..<60 {
            if !coordinator.isLoadingWorkspace && !coordinator.documents.isEmpty && coordinator.shortNotes.count >= expectedShortNotes {
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testQuickCaptureCreatesAtomicShortNoteAndPinPromoteLifecycle() async throws {
        let seed = tempWorkspace.appendingPathComponent("Seed.md")
        try "# Seed".write(to: seed, atomically: true, encoding: .utf8)

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator)

        let doc = coordinator.quickCapture(
            text: "Voice captured idea about iOS widgets",
            title: "",
            tags: ["idea", "widget"],
            openAfterSave: false,
            source: "voice"
        )
        XCTAssertNotNil(doc)
        XCTAssertTrue(doc?.url.path.contains("/Short Notes/") == true)
        await waitUntilScanned(coordinator, expectedShortNotes: 1)
        XCTAssertEqual(coordinator.shortNotes.count, 1)
        XCTAssertEqual(coordinator.shortNotes.first?.source, "voice")

        if let noteURL = doc?.url {
            let pinned = try IPadShortNoteService.togglePin(at: noteURL)
            XCTAssertTrue(pinned)
            await coordinator.refreshShortNotes()?.value
            XCTAssertEqual(coordinator.shortNotes.first?.isPinned, true)

            let promotedURL = try IPadShortNoteService.promoteToLongNote(at: noteURL, workspaceRoot: tempWorkspace)
            XCTAssertFalse(promotedURL.path.contains("/Short Notes/"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: promotedURL.path))
        }
    }

    func testLegacyQuickCaptureMigrationAndNamedQuickCapture() async throws {
        let legacyURL = tempWorkspace.appendingPathComponent("Quick Capture.md")
        let legacyMarkdown = """
        # Quick Capture

        - **2026-12-14 09:00** First legacy note #inbox
        - **2026-12-14 10:30** Second legacy note #reading
        """
        try legacyMarkdown.write(to: legacyURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(IPadShortNoteService.hasLegacyQuickCapture(in: tempWorkspace))
        let migratedCount = try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: tempWorkspace)
        XCTAssertEqual(migratedCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))

        let coordinator = IPadWorkspaceCoordinator()
        coordinator.openWorkspaceForUITest(tempWorkspace)
        await waitUntilScanned(coordinator, expectedShortNotes: 2)
        XCTAssertEqual(coordinator.shortNotes.count, 2)

        let namedDoc = coordinator.quickCapture(
            text: "Full article draft",
            title: "Named Note",
            tags: ["writing"],
            openAfterSave: true
        )
        XCTAssertNotNil(namedDoc)
        XCTAssertTrue(namedDoc?.url.path.contains("/Short Notes/") == true)
        XCTAssertEqual(coordinator.selectedDocument?.url, namedDoc?.url)
        if let namedURL = namedDoc?.url {
            let content = try String(contentsOf: namedURL, encoding: .utf8)
            XCTAssertTrue(content.contains("type: short-note"))
            XCTAssertTrue(content.contains("# Named Note"))
        }
    }

    func testLiveDocumentSegmentSplittingPreservesTextAndRichBlocks() {
        let markdown = """
        # Architecture

        Intro paragraph.

        ```mermaid
        flowchart LR
            A --> B
        ```

        Middle note.

        $$
        E = mc^2
        $$

        | Key | Value |
        | --- | --- |
        | A   | 1     |
        """
        let richBlocks = LeafspanLiveMarkdownEngine.parse(markdown).richBlocks
        XCTAssertEqual(richBlocks.count, 3)

        let segments = LeafspanLiveDocumentSegment.split(text: markdown, richBlocks: richBlocks)
        let richCount = segments.filter {
            if case .rich = $0 { return true }
            return false
        }.count
        XCTAssertEqual(richCount, 3)

        // Reconstructing all segments verbatim must equal the original markdown string
        let ns = markdown as NSString
        let rebuilt = segments.map { segment -> String in
            switch segment {
            case .text(_, _, let content):
                return content
            case .rich(let block):
                return ns.substring(with: block.range)
            }
        }.joined()
        XCTAssertEqual(rebuilt, markdown)
    }

    func testSegmentedDocumentIDsRemainStableAcrossTypingEdits() {
        let initial = "Intro\n\n$$\nE = mc^2\n$$\n\nOutro"
        let edited = "Intro line edited!\n\n$$\nE = mc^2\n$$\n\nOutro tail added!"

        let initialSegments = LeafspanLiveDocumentSegment.split(
            text: initial,
            richBlocks: LeafspanLiveMarkdownEngine.parse(initial).richBlocks
        )
        let editedSegments = LeafspanLiveDocumentSegment.split(
            text: edited,
            richBlocks: LeafspanLiveMarkdownEngine.parse(edited).richBlocks
        )

        XCTAssertEqual(initialSegments.count, editedSegments.count)
        let initialStableIDs = initialSegments.enumerated().map { LeafspanLiveDocumentSegment.stableID(for: $1, ordinal: $0) }
        let editedStableIDs = editedSegments.enumerated().map { LeafspanLiveDocumentSegment.stableID(for: $1, ordinal: $0) }
        XCTAssertEqual(initialStableIDs, editedStableIDs)
    }
}
