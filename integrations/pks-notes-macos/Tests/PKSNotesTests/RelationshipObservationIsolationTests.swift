import Combine
import XCTest
@testable import PKSNotes

final class RelationshipObservationIsolationTests: XCTestCase {
    @MainActor
    func testRelationshipPresentationChangesStayOffRootPublisher() {
        let model = NotesModel()
        var rootChanges = 0
        var relationshipChanges = 0
        let rootCancellable = model.objectWillChange.sink { rootChanges += 1 }
        let relationshipCancellable = model.relationshipState.objectWillChange.sink {
            relationshipChanges += 1
        }
        defer {
            rootCancellable.cancel()
            relationshipCancellable.cancel()
        }

        model.relationshipState.loadingBacklinks = true
        model.relationshipState.backlinkSkippedCloudFiles = 3
        model.relationshipState.loadingRelated = true
        model.relationshipState.relatedError = "Related search unavailable."

        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(relationshipChanges, 4)
        XCTAssertTrue(model.loadingBacklinks)
        XCTAssertEqual(model.backlinkSkippedCloudFiles, 3)
        XCTAssertTrue(model.loadingRelated)
        XCTAssertEqual(model.relatedError, "Related search unavailable.")

        rootChanges = 0
        relationshipChanges = 0
        model.relationshipState.loadingBacklinks = false
        model.relationshipState.loadingRelated = false
        model.relationshipState.relatedError = nil

        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(relationshipChanges, 3)
        XCTAssertFalse(model.loadingBacklinks)
        XCTAssertFalse(model.loadingRelated)
        XCTAssertNil(model.relatedError)
    }
}
