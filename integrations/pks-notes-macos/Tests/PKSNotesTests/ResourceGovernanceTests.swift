import XCTest
@testable import PKSNotes
@testable import LeafspanShared

final class ResourceGovernanceTests: XCTestCase {
    func testSharedSemanticSnapshotStoreReusesAcrossIdentitiesAndWindows() async {
        let markdown = "# Title\n\n- Item 1\n- Item 2\n\n```swift\nlet x = 1\n```\n"
        let snap1 = await SharedMarkdownSemanticSnapshotStore.shared.snapshot(
            identity: "/tmp/shared-note.md",
            revision: 1,
            source: markdown
        )
        XCTAssertNotNil(snap1)
        XCTAssertEqual(snap1?.headings.count, 1)

        // Second window opening same file starts at revision 0 but has identical content.
        let cached = SharedMarkdownSemanticSnapshotStore.shared.cached(
            identity: "/tmp/shared-note.md",
            revision: 0,
            source: markdown
        )
        XCTAssertNotNil(cached)
        XCTAssertEqual(cached?.key.revision, 0)
        XCTAssertEqual(cached?.headings.count, snap1?.headings.count)
        XCTAssertGreaterThanOrEqual(SharedMarkdownSemanticSnapshotStore.shared.metrics().hits, 1)
    }
}
