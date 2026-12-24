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
}
