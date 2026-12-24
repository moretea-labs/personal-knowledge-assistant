import XCTest

@testable import PKSNotes

final class MindMapTaskNodeBoundaryTests: XCTestCase {
    func testReplacingTitleRejectsASCIIAndUnicodeNewlines() {
        XCTAssertNil(MindMapTaskNode.replacingTitle("Line 1\nLine 2", in: "[ ] Original"))
        XCTAssertNil(MindMapTaskNode.replacingTitle("Line 1\rLine 2", in: "[ ] Original"))
        XCTAssertNil(MindMapTaskNode.replacingTitle("Line 1\u{2028}Line 2", in: "[ ] Original"))
        XCTAssertNil(MindMapTaskNode.replacingTitle("Line 1\u{2029}Line 2", in: "[ ] Original"))
        XCTAssertNil(MindMapTaskNode.replacingTitle("Line 1\u{0085}Line 2", in: "[ ] Original"))
        XCTAssertNil(MindMapTaskNode.replacingTitle("   \t  ", in: "[ ] Original"))
    }

    func testReplacingTitlePreservesCheckboxMarkerAndNormalizesPlainTitle() {
        XCTAssertEqual(
            MindMapTaskNode.replacingTitle("  Updated task  ", in: "[X] Old task"),
            "[X] Updated task"
        )
        XCTAssertEqual(
            MindMapTaskNode.replacingTitle("  Plain note  ", in: "Old plain note"),
            "Plain note"
        )
    }

    func testToggleRejectsNegativeAndMissingNodeIDs() {
        let source = "- [ ] First\n- [x] Second"
        XCTAssertNil(MindMapTaskNode.toggle(in: source, nodeID: -1))
        XCTAssertNil(MindMapTaskNode.toggle(in: source, nodeID: 99))
    }

    func testParseHandlesEmptyAndNonTaskMarkers() {
        XCTAssertEqual(MindMapTaskNode.parse("[ ]"), .init(title: "", checked: false))
        XCTAssertEqual(MindMapTaskNode.parse("[x]"), .init(title: "", checked: true))
        XCTAssertEqual(MindMapTaskNode.parse("[X]\tDone"), .init(title: "Done", checked: true))
        XCTAssertNil(MindMapTaskNode.parse("[ ]NoSpace"))
        XCTAssertNil(MindMapTaskNode.parse("[-] Other"))
        XCTAssertNil(MindMapTaskNode.parse(""))
    }
}
