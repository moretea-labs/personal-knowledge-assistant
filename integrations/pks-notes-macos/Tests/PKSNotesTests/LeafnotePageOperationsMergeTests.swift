import Foundation
import LeafspanShared
import XCTest
@testable import PKSNotes

/// Regression tests for applying a page add/duplicate/delete to the *latest* descriptor
/// after the store await, instead of writing back the copy taken before it.
final class LeafnotePageOperationsMergeTests: XCTestCase {
    private let pageSize = LeafspanInkCanvasSize(width: 840, height: 1188)

    private func makeDescriptor(_ rawPageIDs: [String]) -> LeafspanInkDocumentDescriptor {
        let pageIDs = rawPageIDs.map { LeafspanInkPageID(rawValue: $0) }
        return LeafspanInkDocumentDescriptor(
            pages: pageIDs.map { LeafspanInkPageDescriptor(id: $0, coordinateSpace: .init(canvasSize: pageSize)) },
            layers: pageIDs.map {
                LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-\($0.rawValue)"), pageID: $0)
            }
        )
    }

    func testMergeDuplicatedPageKeepsShapeEditsMadeDuringAwait() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let p2 = LeafspanInkPageID(rawValue: "page-2")
        var base = makeDescriptor([p1.rawValue, p2.rawValue])
        let node = LeafspanDiagramMutator.addNode(to: &base, pageID: p1, shape: .rounded, title: "Start", x: 120, y: 120)

        // The page operation mutates a copy taken before its await.
        var updated = base
        guard let dup = LeafspanDiagramMutator.duplicatePage(at: 0, in: &updated) else {
            return XCTFail("Expected duplicatePage to succeed")
        }
        let newPageID = updated.pages[dup.insertIndex].id

        // Meanwhile the user moved the shape and added another one.
        var latest = base
        guard let movedIndex = latest.nodes.firstIndex(where: { $0.id == node.id }) else {
            return XCTFail("Expected node in latest descriptor")
        }
        latest.nodes[movedIndex].x = 480
        let added = LeafspanDiagramMutator.addNode(to: &latest, pageID: p2, shape: .rectangle, title: "Later", x: 200, y: 200)

        let index = LeafnotePageOperations.mergeInsertedPage(newPageID, from: updated, into: &latest, after: p1)

        XCTAssertEqual(index, 1)
        XCTAssertEqual(latest.pages.map { $0.id }, [p1, newPageID, p2])
        XCTAssertEqual(latest.layers.filter { $0.pageID == newPageID }.count, 1)
        XCTAssertEqual(latest.nodes.first(where: { $0.id == node.id })?.x, 480)
        XCTAssertTrue(latest.nodes.contains(where: { $0.id == added.id }))
        XCTAssertEqual(
            latest.nodes.filter { $0.pageID == newPageID }.count,
            updated.nodes.filter { $0.pageID == newPageID }.count
        )
    }

    func testMergeAddedPageAppendsOnceAndCarriesRecognizedText() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let base = makeDescriptor([p1.rawValue])
        let newPageID = LeafspanInkPageID(rawValue: "page-2-abc123")
        var updated = base
        updated.pages.append(LeafspanInkPageDescriptor(id: newPageID, coordinateSpace: .init(canvasSize: pageSize)))
        updated.layers.append(
            LeafspanInkLayerDescriptor(id: LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)"), pageID: newPageID)
        )
        updated.recognizedTextByPage[newPageID.rawValue] = "notes"
        updated.ocrSourceHashesByPage[newPageID.rawValue] = "deadbeef12345678"

        var latest = base
        let node = LeafspanDiagramMutator.addNode(to: &latest, pageID: p1, shape: .rectangle, title: "Edited", x: 300, y: 300)

        XCTAssertEqual(LeafnotePageOperations.mergeInsertedPage(newPageID, from: updated, into: &latest, after: nil), 1)
        XCTAssertEqual(latest.pages.map { $0.id }, [p1, newPageID])
        XCTAssertEqual(latest.layers.count, 2)
        XCTAssertEqual(latest.recognizedTextByPage[newPageID.rawValue], "notes")
        XCTAssertEqual(latest.ocrSourceHashesByPage[newPageID.rawValue], "deadbeef12345678")
        XCTAssertTrue(latest.nodes.contains(where: { $0.id == node.id }))

        // Merging again must not duplicate the page or its layer.
        XCTAssertEqual(LeafnotePageOperations.mergeInsertedPage(newPageID, from: updated, into: &latest, after: nil), 1)
        XCTAssertEqual(latest.pages.count, 2)
        XCTAssertEqual(latest.layers.count, 2)

        // A page the operation never created is not invented.
        XCTAssertNil(
            LeafnotePageOperations.mergeInsertedPage(
                LeafspanInkPageID(rawValue: "missing"),
                from: updated,
                into: &latest,
                after: nil
            )
        )
        XCTAssertEqual(latest.pages.count, 2)
    }

    func testMergeDeletedPageKeepsOtherEditsAndPicksNeighbour() {
        let p1 = LeafspanInkPageID(rawValue: "page-1")
        let p2 = LeafspanInkPageID(rawValue: "page-2")
        let p3 = LeafspanInkPageID(rawValue: "page-3")
        var latest = makeDescriptor([p1.rawValue, p2.rawValue, p3.rawValue])
        let kept = LeafspanDiagramMutator.addNode(to: &latest, pageID: p1, shape: .rectangle, title: "Keep", x: 200, y: 200)
        let removed = LeafspanDiagramMutator.addNode(to: &latest, pageID: p2, shape: .rectangle, title: "Gone", x: 200, y: 200)

        XCTAssertEqual(LeafnotePageOperations.mergeDeletedPage(p2, into: &latest), 1)
        XCTAssertEqual(latest.pages.map { $0.id }, [p1, p3])
        XCTAssertFalse(latest.layers.contains(where: { $0.pageID == p2 }))
        XCTAssertTrue(latest.nodes.contains(where: { $0.id == kept.id }))
        XCTAssertFalse(latest.nodes.contains(where: { $0.id == removed.id }))

        // Deleting the last page shows the new last page.
        XCTAssertEqual(LeafnotePageOperations.mergeDeletedPage(p3, into: &latest), 0)
        XCTAssertEqual(latest.pages.map { $0.id }, [p1])

        // A page that is already gone leaves the descriptor alone.
        XCTAssertNil(LeafnotePageOperations.mergeDeletedPage(p2, into: &latest))
        XCTAssertEqual(latest.pages.count, 1)
    }
}
