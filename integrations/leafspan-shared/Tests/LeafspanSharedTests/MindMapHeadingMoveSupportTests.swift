import XCTest
@testable import LeafspanShared

final class MindMapHeadingMoveSupportTests: XCTestCase {
    private func parseHeadingLevel(_ line: String) -> Int? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let after = line.dropFirst(hashes)
        return after.first == " " ? hashes : nil
    }

    private func replaceHeadingLevel(_ line: String, _ newLevel: Int) -> String? {
        guard (1...6).contains(newLevel), let old = parseHeadingLevel(line) else { return nil }
        return String(repeating: "#", count: newLevel) + line.dropFirst(old)
    }

    private func makeNode(id: Int, depth: Int, text: String = "N") -> LeafspanMindMapNode {
        LeafspanMindMapNode(id: id, depth: depth, title: text)
    }

    func testInsertionPlanChildBeforeAndAfter() {
        let lines = [
            "# Root",
            "## Parent",
            "### DeepChild",
            "## NextSibling",
            "body line"
        ]
        let parsed = [
            makeNode(id: 0, depth: 0, text: "Root"),
            makeNode(id: 1, depth: 1, text: "Parent"),
            makeNode(id: 2, depth: 2, text: "DeepChild"),
            makeNode(id: 3, depth: 1, text: "NextSibling")
        ]

        let childPlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 1,
            targetPosition: 1,
            targetLevel: 2,
            targetEnd: 3,
            placement: .child,
            parsed: parsed,
            lines: lines,
            headingLevel: parseHeadingLevel
        )
        XCTAssertEqual(childPlan?.insertionLine, 2)
        XCTAssertEqual(childPlan?.desiredLevel, 3)

        let beforePlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 1,
            targetPosition: 1,
            targetLevel: 2,
            targetEnd: 3,
            placement: .before,
            parsed: parsed,
            lines: lines,
            headingLevel: parseHeadingLevel
        )
        XCTAssertEqual(beforePlan?.insertionLine, 1)
        XCTAssertEqual(beforePlan?.desiredLevel, 2)

        let afterPlan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 1,
            targetPosition: 1,
            targetLevel: 2,
            targetEnd: 3,
            placement: .after,
            parsed: parsed,
            lines: lines,
            headingLevel: parseHeadingLevel
        )
        XCTAssertEqual(afterPlan?.insertionLine, 3)
        XCTAssertEqual(afterPlan?.desiredLevel, 2)
    }

    func testInsertionPlanChildGuardsLevelAndBoundsWithoutCrashing() {
        let lines = ["# Root", "## Child"]
        let parsed = [
            makeNode(id: 0, depth: 0, text: "Root"),
            makeNode(id: 1, depth: 1, text: "Child"),
            makeNode(id: 99, depth: 2, text: "OutOfRangeLine")
        ]

        for invalidLevel in [0, -1, 6, Int.max] {
            XCTAssertNil(
                LeafspanMindMapHeadingMoveSupport.insertionPlan(
                    targetID: 0,
                    targetPosition: 0,
                    targetLevel: invalidLevel,
                    targetEnd: 2,
                    placement: .child,
                    parsed: parsed,
                    lines: lines,
                    headingLevel: parseHeadingLevel
                ),
                "Expected nil for targetLevel=\(invalidLevel)"
            )
        }

        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: 0,
                targetPosition: -1,
                targetLevel: 1,
                targetEnd: 2,
                placement: .child,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: 0,
                targetPosition: 10,
                targetLevel: 1,
                targetEnd: 2,
                placement: .child,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )

        // Candidate with id 99 beyond lines.count must be safely skipped and fall back to targetEnd.
        let plan = LeafspanMindMapHeadingMoveSupport.insertionPlan(
            targetID: 1,
            targetPosition: 1,
            targetLevel: 2,
            targetEnd: 2,
            placement: .child,
            parsed: parsed,
            lines: lines,
            headingLevel: parseHeadingLevel
        )
        XCTAssertEqual(plan?.insertionLine, 2)
        XCTAssertEqual(plan?.desiredLevel, 3)
    }

    func testRelevelSubtreeUpdatesHeadingsPreservesBodyAndGuardsOverflow() {
        let subtree = [
            "## Section",
            "plain text",
            "### Detail"
        ]
        let parsed = [
            makeNode(id: 0, depth: 0, text: "Outside"),
            makeNode(id: 5, depth: 1, text: "Section"),
            makeNode(id: 7, depth: 2, text: "Detail"),
            makeNode(id: 12, depth: 1, text: "After")
        ]

        let demoted = LeafspanMindMapHeadingMoveSupport.relevelSubtree(
            subtree,
            parsed: parsed,
            sourceRange: 5..<8,
            delta: 1,
            headingLevel: parseHeadingLevel,
            replacingHeadingLevel: replaceHeadingLevel
        )
        XCTAssertEqual(demoted, [
            "### Section",
            "plain text",
            "#### Detail"
        ])

        // Exceeding heading level 6 returns nil.
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.relevelSubtree(
                subtree,
                parsed: parsed,
                sourceRange: 5..<8,
                delta: 4,
                headingLevel: parseHeadingLevel,
                replacingHeadingLevel: replaceHeadingLevel
            )
        )

        // Overflowing Int delta returns nil instead of trapping.
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.relevelSubtree(
                subtree,
                parsed: parsed,
                sourceRange: 5..<8,
                delta: Int.max,
                headingLevel: parseHeadingLevel,
                replacingHeadingLevel: replaceHeadingLevel
            )
        )
    }

    func testInsertionPlanBeforeAndAfterGuardNegativeLinesAndInvalidLevels() {
        let lines = ["# Root", "## Child"]
        let parsed = [
            makeNode(id: 0, depth: 0, text: "Root"),
            makeNode(id: 1, depth: 1, text: "Child")
        ]

        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: -1,
                targetPosition: 0,
                targetLevel: 1,
                targetEnd: 2,
                placement: .before,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: 0,
                targetPosition: 0,
                targetLevel: 0,
                targetEnd: 2,
                placement: .before,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: 0,
                targetPosition: 0,
                targetLevel: 1,
                targetEnd: -1,
                placement: .after,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.insertionPlan(
                targetID: 0,
                targetPosition: 0,
                targetLevel: 7,
                targetEnd: 2,
                placement: .after,
                parsed: parsed,
                lines: lines,
                headingLevel: parseHeadingLevel
            )
        )
    }

    func testRelevelSubtreeGuardsOffsetOverflowAndNegativeSourceRange() {
        let subtree = ["## Section"]
        let parsed = [makeNode(id: 0, depth: 0, text: "OverflowCandidate")]

        let unchanged = LeafspanMindMapHeadingMoveSupport.relevelSubtree(
            subtree,
            parsed: parsed,
            sourceRange: Int.min..<1,
            delta: 1,
            headingLevel: parseHeadingLevel,
            replacingHeadingLevel: replaceHeadingLevel
        )
        XCTAssertEqual(unchanged, subtree)
    }

    func testRelevelSubtreeRejectsOutOfRangeLevelEvenIfReplacerPermitsIt() {
        let subtree = ["## Section"]
        let parsed = [makeNode(id: 0, depth: 0, text: "Section")]

        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.relevelSubtree(
                subtree,
                parsed: parsed,
                sourceRange: 0..<1,
                delta: 5,
                headingLevel: parseHeadingLevel,
                replacingHeadingLevel: { line, level in "\(level):\(line)" }
            )
        )
        XCTAssertNil(
            LeafspanMindMapHeadingMoveSupport.relevelSubtree(
                subtree,
                parsed: parsed,
                sourceRange: 0..<1,
                delta: -2,
                headingLevel: parseHeadingLevel,
                replacingHeadingLevel: { line, level in "\(level):\(line)" }
            )
        )
    }
}
