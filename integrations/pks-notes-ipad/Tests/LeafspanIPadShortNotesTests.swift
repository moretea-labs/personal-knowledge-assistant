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
}
