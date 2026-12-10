import Foundation
import XCTest
@testable import LeafspanShared

final class PerfSignpostTests: XCTestCase {
    func testMeasureSyncAndAsyncReportNonNegativeDurationAndFormattedLine() async {
        let (sum, syncMs) = LeafspanPerfSignpost.measure(.diagramLayout) {
            (0..<1_000).reduce(0, +)
        }
        XCTAssertEqual(sum, 499_500)
        XCTAssertGreaterThanOrEqual(syncMs, 0.0)

        let (flag, asyncMs) = await LeafspanPerfSignpost.measureAsync(.workspaceScan) {
            true
        }
        XCTAssertTrue(flag)
        XCTAssertGreaterThanOrEqual(asyncMs, 0.0)

        let line = LeafspanPerfSignpost.formatMetricLine(
            metric: "shared_smoke_metric",
            milliseconds: 12.345,
            budgetMilliseconds: 50.0
        )
        XCTAssertEqual(line, "[LeafspanPerf] metric=shared_smoke_metric ms=12.345 budget_ms=50.000")
    }
}
