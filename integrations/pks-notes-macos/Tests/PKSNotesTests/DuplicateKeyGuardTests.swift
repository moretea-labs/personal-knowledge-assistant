import XCTest
@testable import PKSNotes

final class DuplicateKeyGuardTests: XCTestCase {
    func testMindMapSpatialLayoutInitToleratesDuplicatePlacementIDs() {
        let first = MindMapPlacement(
            node: MindMapNode(id: 1, depth: 0, title: "First"),
            parentID: nil,
            center: CGPoint(x: 100, y: 100),
            size: CGSize(width: 120, height: 40)
        )
        let duplicate = MindMapPlacement(
            node: MindMapNode(id: 1, depth: 0, title: "Duplicate"),
            parentID: nil,
            center: CGPoint(x: 240, y: 160),
            size: CGSize(width: 120, height: 40)
        )

        let layout = MindMapLayoutSnapshot(
            placements: [first, duplicate],
            size: CGSize(width: 600, height: 400)
        )

        XCTAssertEqual(layout.placementsByID[1]?.node.title, "First")
        XCTAssertEqual(layout.placementOrderByID[1], 0)
    }

    func testMindMapSpatialLayoutToleratesDuplicateNodeIDs() {
        let nodes = [
            MindMapNode(id: 1, depth: 0, title: "Root"),
            MindMapNode(id: 10, depth: 1, title: "First Child"),
            MindMapNode(id: 10, depth: 1, title: "Duplicate Child"),
            MindMapNode(id: 11, depth: 1, title: "Sibling")
        ]

        let layout = MindMapSpatialLayout.layout(nodes)

        XCTAssertEqual(layout.placementsByID[1]?.node.title, "Root")
        XCTAssertEqual(layout.placementsByID[10]?.node.title, "First Child")
        XCTAssertNotNil(layout.placementsByID[11])
    }

    func testPreservingLoadedChildrenToleratesDuplicatePreviousPaths() {
        let folderURL = URL(fileURLWithPath: "/tmp/leafspan-dup-guard/Folder", isDirectory: true)
        let childURL = folderURL.appendingPathComponent("Note.md")
        let firstLoaded = NoteItem(
            url: folderURL,
            children: [NoteItem(url: childURL, children: nil, hasChildren: false)],
            hasChildren: true
        )
        let duplicateEmpty = NoteItem(
            url: folderURL,
            children: nil,
            hasChildren: false
        )
        let fresh = [NoteItem(url: folderURL, children: [], hasChildren: true)]

        let reconciled = WorkspaceFiles.preservingLoadedChildren(
            fresh,
            from: [firstLoaded, duplicateEmpty]
        )

        XCTAssertEqual(reconciled.count, 1)
        XCTAssertEqual(reconciled.first?.children?.map(\.url), [childURL])
    }
}
