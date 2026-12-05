import Combine
import XCTest
@testable import PKSNotes

final class SearchObservationIsolationTests: XCTestCase {
    @MainActor
    func testQueryPublishesOneRootChangeWhileDerivedSearchStateStaysLocal() {
        let model = NotesModel()
        var rootChanges = 0
        var searchChanges = 0
        let rootCancellable = model.objectWillChange.sink { rootChanges += 1 }
        let searchCancellable = model.searchState.objectWillChange.sink { searchChanges += 1 }
        defer {
            rootCancellable.cancel()
            searchCancellable.cancel()
        }

        model.query = "kidney"

        XCTAssertEqual(rootChanges, 1)
        XCTAssertGreaterThanOrEqual(searchChanges, 1)
        XCTAssertTrue(model.hits.isEmpty)
        XCTAssertFalse(model.searching)
        XCTAssertFalse(model.searchFailed)
        XCTAssertEqual(model.searchStatus, "")

        rootChanges = 0
        searchChanges = 0
        model.searchState.searching = true
        model.searchState.searchStatus = "Searching…"

        XCTAssertEqual(rootChanges, 0)
        XCTAssertEqual(searchChanges, 2)
        XCTAssertTrue(model.searching)
        XCTAssertEqual(model.searchStatus, "Searching…")
    }
}
