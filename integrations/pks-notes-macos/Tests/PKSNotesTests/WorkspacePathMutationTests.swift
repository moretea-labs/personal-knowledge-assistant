import Foundation
import XCTest
@testable import PKSNotes

final class WorkspacePathMutationTests: XCTestCase {
    func testFolderMutationRebasesDescendantsAndLeavesUnrelatedPathsUntouched() {
        let old = URL(fileURLWithPath: "/tmp/Leafspan/Old", isDirectory: true)
        let new = URL(fileURLWithPath: "/tmp/Leafspan/New", isDirectory: true)
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)

        XCTAssertEqual(
            mutation.rebased(URL(fileURLWithPath: "/tmp/Leafspan/Old/Nested/Note.md"))?.path,
            "/tmp/Leafspan/New/Nested/Note.md"
        )
        XCTAssertEqual(mutation.rebased(old)?.path, new.path)
        XCTAssertNil(mutation.rebased(URL(fileURLWithPath: "/tmp/Leafspan/Other/Note.md")))
        XCTAssertEqual(mutation.rebasedIdentity("draft:123"), "draft:123")
    }

    @MainActor
    func testRemovalDropsDescendantHistoryAndPresentationState() {
        let folder = URL(fileURLWithPath: "/tmp/Leafspan/Deleted", isDirectory: true)
        let note = folder.appendingPathComponent("Nested/Note.md")
        let survivor = URL(fileURLWithPath: "/tmp/Leafspan/Keep.md")
        let removal = WorkspacePathRemoval(url: folder)

        XCTAssertTrue(removal.contains(note))
        XCTAssertFalse(removal.contains(survivor))

        let history = DocumentNavigationHistory()
        history.record(.init(url: note, page: nil, anchor: nil))
        history.record(.init(url: survivor, page: nil, anchor: nil))
        history.readingSections[note.path] = 5
        history.readingSections[survivor.path] = 2
        history.removePath(folder)

        XCTAssertEqual(history.visits.map(\.url), [survivor])
        XCTAssertNil(history.readingSections[note.path])
        XCTAssertEqual(history.readingSections[survivor.path], 2)

        let presentation = MindMapPresentationStore()
        presentation.save(
            identity: note.path,
            revision: 1,
            zoom: 1.2,
            viewportOffset: .zero,
            collapsedNodeIDs: [1]
        )
        presentation.removePath(folder)
        XCTAssertNil(presentation.snapshot(for: note.path))
    }

    @MainActor
    func testSessionHistoryAndMindMapPresentationFollowPathMutation() {
        let oldFolder = URL(fileURLWithPath: "/tmp/Leafspan/Old", isDirectory: true)
        let newFolder = URL(fileURLWithPath: "/tmp/Leafspan/New", isDirectory: true)
        let oldNote = oldFolder.appendingPathComponent("Nested/Note.md")
        let newNote = newFolder.appendingPathComponent("Nested/Note.md")

        let history = DocumentNavigationHistory()
        history.record(.init(url: oldNote, page: nil, anchor: nil))
        history.readingSections[oldNote.path] = 7
        history.replacePath(oldFolder, with: newFolder)
        XCTAssertEqual(history.visits.first?.url, newNote)
        XCTAssertNil(history.readingSections[oldNote.path])
        XCTAssertEqual(history.readingSections[newNote.path], 7)

        let secondary = DocumentSession(fileURL: oldNote, draft: "# Note")
        secondary.replacePath(oldFolder, with: newFolder)
        XCTAssertEqual(secondary.fileURL, newNote)

        let presentation = MindMapPresentationStore()
        presentation.save(
            identity: oldNote.path,
            revision: 12,
            zoom: 1.35,
            viewportOffset: CGSize(width: 42, height: -18),
            collapsedNodeIDs: [3, 9]
        )
        presentation.replacePath(oldFolder, with: newFolder)
        XCTAssertNil(presentation.snapshot(for: oldNote.path))
        XCTAssertEqual(presentation.snapshot(for: newNote.path)?.zoom, 1.35)
        XCTAssertEqual(presentation.snapshot(for: newNote.path)?.collapsedNodeIDs, [3, 9])
    }
}
