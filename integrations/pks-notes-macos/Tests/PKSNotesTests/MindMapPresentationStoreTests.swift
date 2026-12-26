import CoreGraphics
import XCTest
@testable import PKSNotes

@MainActor
final class MindMapPresentationStoreTests: XCTestCase {
    func testSaveIgnoresNonFiniteAndNonPositiveViewportState() {
        let store = MindMapPresentationStore()
        let identity = "/tmp/leafspan-test/note.md"

        // Invalid saves on an empty entry must not create a snapshot.
        for badZoom in [CGFloat.nan, .infinity, -.infinity, 0, -1.5] {
            store.save(
                identity: identity,
                revision: 1,
                zoom: badZoom,
                viewportOffset: CGSize(width: 10, height: 20),
                collapsedNodeIDs: [1]
            )
            XCTAssertNil(store.snapshot(for: identity), "Expected bad zoom \(badZoom) to be rejected")
        }

        let badOffsets: [CGSize] = [
            CGSize(width: CGFloat.nan, height: 0),
            CGSize(width: 0, height: CGFloat.nan),
            CGSize(width: CGFloat.infinity, height: 0),
            CGSize(width: 0, height: -CGFloat.infinity),
        ]
        for badOffset in badOffsets {
            store.save(
                identity: identity,
                revision: 1,
                zoom: 1.0,
                viewportOffset: badOffset,
                collapsedNodeIDs: [1]
            )
            XCTAssertNil(store.snapshot(for: identity), "Expected bad offset \(badOffset) to be rejected")
        }

        // Valid save succeeds and subsequent invalid saves preserve it.
        store.save(
            identity: identity,
            revision: 2,
            zoom: 1.25,
            viewportOffset: CGSize(width: -40, height: 80),
            collapsedNodeIDs: [3, 5]
        )
        let expected = MindMapPresentationStore.Snapshot(
            revision: 2,
            zoom: 1.25,
            viewportOffset: CGSize(width: -40, height: 80),
            collapsedNodeIDs: [3, 5]
        )
        XCTAssertEqual(store.snapshot(for: identity), expected)

        store.save(
            identity: identity,
            revision: 3,
            zoom: 0,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        store.save(
            identity: identity,
            revision: 3,
            zoom: 1.0,
            viewportOffset: CGSize(width: CGFloat.infinity, height: 0),
            collapsedNodeIDs: []
        )
        XCTAssertEqual(store.snapshot(for: identity), expected)
    }

    func testSaveNormalizesPathAndEvictsLeastRecentlyUsed() {
        let store = MindMapPresentationStore()
        store.save(
            identity: "/tmp/leafspan-test/a/../note-0.md",
            revision: 1,
            zoom: 1.0,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        XCTAssertNotNil(store.snapshot(for: "/tmp/leafspan-test/note-0.md"))

        for index in 1...48 {
            store.save(
                identity: "/tmp/leafspan-test/note-\(index).md",
                revision: UInt64(index),
                zoom: 1.0,
                viewportOffset: .zero,
                collapsedNodeIDs: []
            )
        }

        // Capacity is 48, so the oldest entry (note-0.md) must have been evicted.
        XCTAssertNil(store.snapshot(for: "/tmp/leafspan-test/note-0.md"))
        XCTAssertNotNil(store.snapshot(for: "/tmp/leafspan-test/note-48.md"))
    }

    func testSnapshotRefreshesRecencyBeforeEviction() {
        let store = MindMapPresentationStore()
        for index in 0..<48 {
            store.save(
                identity: "/tmp/leafspan-test/lru-\(index).md",
                revision: UInt64(index),
                zoom: 1.0,
                viewportOffset: .zero,
                collapsedNodeIDs: []
            )
        }

        // Touch the oldest entry so it becomes most recently used.
        XCTAssertNotNil(store.snapshot(for: "/tmp/leafspan-test/lru-0.md"))

        store.save(
            identity: "/tmp/leafspan-test/lru-48.md",
            revision: 48,
            zoom: 1.0,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )

        XCTAssertNotNil(store.snapshot(for: "/tmp/leafspan-test/lru-0.md"))
        XCTAssertNil(store.snapshot(for: "/tmp/leafspan-test/lru-1.md"))
        XCTAssertNotNil(store.snapshot(for: "/tmp/leafspan-test/lru-48.md"))
    }

    func testRemovePathClearsExactAndNestedEntriesWithoutTouchingSiblingsOrDrafts() {
        let store = MindMapPresentationStore()
        let folder = URL(fileURLWithPath: "/tmp/leafspan-test/folder")
        let exact = "/tmp/leafspan-test/folder"
        let nested = "/tmp/leafspan-test/folder/sub/note.md"
        let siblingPrefix = "/tmp/leafspan-test/folder-copy/note.md"
        let draft = "draft:unsaved-map"

        for identity in [exact, nested, siblingPrefix, draft] {
            store.save(
                identity: identity,
                revision: 1,
                zoom: 1.5,
                viewportOffset: CGSize(width: 12, height: -8),
                collapsedNodeIDs: [2]
            )
        }

        store.removePath(folder)

        XCTAssertNil(store.snapshot(for: exact))
        XCTAssertNil(store.snapshot(for: nested))
        XCTAssertNotNil(store.snapshot(for: siblingPrefix))
        XCTAssertNotNil(store.snapshot(for: draft))
    }

    func testReplacePathRebasesEntriesAndDeduplicatesRecency() {
        let store = MindMapPresentationStore()
        let oldFolder = URL(fileURLWithPath: "/tmp/leafspan-test/old")
        let newFolder = URL(fileURLWithPath: "/tmp/leafspan-test/new")
        let movedNote = "/tmp/leafspan-test/old/a.md"
        let collidingDest = "/tmp/leafspan-test/new/a.md"
        let staleDest = "/tmp/leafspan-test/new/stale.md"
        let sibling = "/tmp/leafspan-test/old-sibling/b.md"
        let draft = "draft:map-1"

        store.save(
            identity: movedNote,
            revision: 10,
            zoom: 1.75,
            viewportOffset: CGSize(width: 30, height: 40),
            collapsedNodeIDs: [7]
        )
        store.save(
            identity: collidingDest,
            revision: 1,
            zoom: 0.75,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        store.save(
            identity: staleDest,
            revision: 2,
            zoom: 0.5,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        store.save(
            identity: sibling,
            revision: 3,
            zoom: 1.0,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        store.save(
            identity: draft,
            revision: 4,
            zoom: 1.2,
            viewportOffset: .zero,
            collapsedNodeIDs: [1]
        )

        store.replacePath(oldFolder, with: newFolder)

        XCTAssertNil(store.snapshot(for: movedNote))
        XCTAssertNil(store.snapshot(for: staleDest))
        XCTAssertEqual(
            store.snapshot(for: collidingDest),
            MindMapPresentationStore.Snapshot(
                revision: 10,
                zoom: 1.75,
                viewportOffset: CGSize(width: 30, height: 40),
                collapsedNodeIDs: [7]
            )
        )
        XCTAssertNotNil(store.snapshot(for: sibling))
        XCTAssertNotNil(store.snapshot(for: draft))

        // Fill remaining capacity to confirm deduplicated recency did not leave ghost keys.
        for index in 0..<45 {
            store.save(
                identity: "/tmp/leafspan-test/filler-\(index).md",
                revision: UInt64(index),
                zoom: 1.0,
                viewportOffset: .zero,
                collapsedNodeIDs: []
            )
        }
        // Exactly 3 entries survived replacePath (new/a.md, old-sibling/b.md, draft:map-1) + 45 fillers = 48.
        XCTAssertNotNil(store.snapshot(for: collidingDest))
        XCTAssertNotNil(store.snapshot(for: sibling))
        XCTAssertNotNil(store.snapshot(for: draft))
    }

    func testEmptyAndDraftIdentitiesAreHandledSafely() {
        let store = MindMapPresentationStore()
        store.save(
            identity: "   \n\t ",
            revision: 1,
            zoom: 1.0,
            viewportOffset: .zero,
            collapsedNodeIDs: []
        )
        XCTAssertNil(store.snapshot(for: ""))
        XCTAssertNil(store.snapshot(for: "   "))

        store.save(
            identity: "  draft:abc/../raw  ",
            revision: 5,
            zoom: 2.0,
            viewportOffset: CGSize(width: -15, height: 25),
            collapsedNodeIDs: [4, 9]
        )
        XCTAssertEqual(
            store.snapshot(for: "draft:abc/../raw")?.revision,
            5
        )
    }
}
