import XCTest
@testable import LeafspanShared

/// Regression tests for structural edits that must never silently reparent
/// existing nodes (adoption), cross a list's own block, or corrupt CRLF text.
final class MindMapEditingHierarchyTests: XCTestCase {
    /// Maps every node title to its parent's title ("" for top-level nodes).
    /// Fixtures use unique titles so the mapping is unambiguous.
    private func parentTitles(_ source: String) -> [String: String] {
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let parents = LeafspanMindMapProjection.parentByID(in: nodes)
        let titles = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.title) })
        var result: [String: String] = [:]
        for node in nodes {
            result[node.title] = parents[node.id].flatMap { titles[$0] } ?? ""
        }
        return result
    }

    private func nodeID(_ title: String, in source: String) throws -> Int {
        try XCTUnwrap(
            LeafspanMindMapProjection.nodes(in: source).first { $0.title == title }?.id,
            "Missing node \(title)"
        )
    }

    // MARK: - addChild must not adopt existing children

    func testAddChildDoesNotAdoptTabIndentedChildrenAndRollsBack() throws {
        let source = "# Root\n- a\n\t- b\n\t- c\n"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 1)
        )

        XCTAssertEqual(outcome.source, "# Root\n- a\n\t- New idea\n\t- b\n\t- c\n")
        XCTAssertEqual(outcome.nodeID, 2)
        XCTAssertEqual(
            parentTitles(outcome.source),
            ["Root": "", "a": "Root", "New idea": "a", "b": "a", "c": "a"]
        )
        // Escape rollback deletes the placeholder leaf and restores the source.
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: outcome.source, nodeID: outcome.nodeID),
            source
        )
    }

    func testAddChildDoesNotAdoptFourSpaceIndentedChildren() throws {
        let source = "# Root\n- a\n    - b\n"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 1)
        )

        XCTAssertEqual(outcome.source, "# Root\n- a\n    - New idea\n    - b\n")
        XCTAssertEqual(parentTitles(outcome.source)["b"], "a")
        XCTAssertEqual(parentTitles(outcome.source)["New idea"], "a")
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: outcome.source, nodeID: outcome.nodeID),
            source
        )
    }

    func testCachedAddChildMatchesUncachedForTabIndentedChildren() throws {
        let source = "# Root\n- a\n\t- b\n"
        let nodes = LeafspanMindMapProjection.nodes(in: source)
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: source)
        let cached = LeafspanMindMapEditing.addChildWithOutcome(
            in: source,
            parentID: 1,
            cachedNodes: nodes,
            cachedLineStartOffsets: offsets
        )
        let uncached = LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 1)

        XCTAssertEqual(cached?.source, "# Root\n- a\n\t- New idea\n\t- b\n")
        XCTAssertEqual(cached?.source, uncached?.source)
        XCTAssertEqual(cached?.nodeID, uncached?.nodeID)
    }

    func testAddChildUnderHeadingMatchesIndentedListChildren() throws {
        let source = "# Root\n  - x\n"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 0)
        )

        XCTAssertEqual(outcome.source, "# Root\n  - New idea\n  - x\n")
        XCTAssertEqual(parentTitles(outcome.source)["x"], "Root")
    }

    func testAddChildRefusesAnEditThatWouldReparentAnExistingNode() {
        // Any list item written in Root's section sits before the skip-level
        // heading and would adopt it, so the edit must be rejected.
        XCTAssertNil(LeafspanMindMapEditing.addChild(in: "# Root\n### Deep\n", parentID: 0))
    }

    func testMoveListBranchAsChildMatchesExistingChildIndentation() throws {
        let source = "# Root\n- a\n\t- b\n- c"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: source,
                nodeID: 3,
                relativeTo: 1,
                placement: .child
            )
        )

        XCTAssertEqual(outcome.source, "# Root\n- a\n    - c\n\t- b")
        XCTAssertEqual(outcome.movedNodeID, 2)
        XCTAssertEqual(
            parentTitles(outcome.source),
            ["Root": "", "a": "Root", "c": "a", "b": "a"]
        )
    }

    // MARK: - Heading dragged as a child

    func testHeadingMovedAsChildKeepsTargetListChildren() throws {
        let source = "# R\n## A\n- x\n## B\n- y"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: source,
                nodeID: try nodeID("B", in: source),
                relativeTo: try nodeID("A", in: source),
                placement: .child
            )
        )

        XCTAssertEqual(outcome.source, "# R\n## A\n- x\n### B\n- y")
        XCTAssertEqual(outcome.movedNodeID, 3)
        XCTAssertEqual(
            parentTitles(outcome.source),
            ["R": "", "A": "R", "x": "A", "B": "A", "y": "B"]
        )
    }

    func testHeadingMovedAsChildKeepsDeeperHeadingsWithTheTarget() throws {
        let source = "# T\n### Deep\n## S\n## X"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: source,
                nodeID: 3,
                relativeTo: 0,
                placement: .child
            )
        )

        XCTAssertEqual(outcome.source, "# T\n### Deep\n## X\n## S")
        XCTAssertEqual(parentTitles(outcome.source)["Deep"], "T")
        XCTAssertEqual(parentTitles(outcome.source)["X"], "T")
    }

    func testFollowingHeadingMovedIntoLeafHeadingLandsInsideIt() throws {
        // The target's "first descendant" must not be searched inside the
        // moved section itself, which used to place B before A.
        let source = "# R\n## A\n## B\n- b1"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: source,
                nodeID: 2,
                relativeTo: 1,
                placement: .child
            )
        )

        XCTAssertEqual(outcome.source, "# R\n## A\n### B\n- b1")
        XCTAssertEqual(parentTitles(outcome.source)["B"], "A")
        XCTAssertEqual(parentTitles(outcome.source)["b1"], "B")
    }

    // MARK: - First child is only the immediately following deeper node

    func testAddChildToLeafWhenALaterSiblingHasChildren() throws {
        let list = "# R\n- A\n- B\n  - B1"
        let listOutcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: list, parentID: 1)
        )
        XCTAssertEqual(listOutcome.source, "# R\n- A\n  - New idea\n- B\n  - B1")
        XCTAssertEqual(listOutcome.nodeID, 2)
        XCTAssertEqual(parentTitles(listOutcome.source)["New idea"], "A")
        XCTAssertEqual(parentTitles(listOutcome.source)["B1"], "B")

        let headings = "# R\n## A\n## B\n### B1"
        let headingOutcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: headings, parentID: 1)
        )
        XCTAssertEqual(headingOutcome.source, "# R\n## A\n- New idea\n## B\n### B1")
        XCTAssertEqual(parentTitles(headingOutcome.source)["New idea"], "A")
        XCTAssertEqual(parentTitles(headingOutcome.source)["B1"], "B")
    }

    func testMoveIntoLeafListItemWhenALaterSiblingHasChildren() throws {
        let source = "# R\n- A\n- B\n  - B1\n- C"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: source,
                nodeID: 4,
                relativeTo: 1,
                placement: .child
            )
        )

        XCTAssertEqual(outcome.source, "# R\n- A\n  - C\n- B\n  - B1")
        XCTAssertEqual(parentTitles(outcome.source)["C"], "A")
        XCTAssertEqual(parentTitles(outcome.source)["B1"], "B")
    }

    // MARK: - List item block ends before a following paragraph

    func testAddSiblingOnNestedItemFollowedByParagraphStaysInTheList() throws {
        let source = "## A\n- a1\n  - a11\n\nSummary paragraph\n## B"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addSiblingWithOutcome(in: source, nodeID: 2)
        )

        XCTAssertEqual(
            outcome.source,
            "## A\n- a1\n  - a11\n  - New idea\n\nSummary paragraph\n## B"
        )
        XCTAssertEqual(outcome.nodeID, 3)
        XCTAssertEqual(parentTitles(outcome.source)["New idea"], "a1")
    }

    func testAddSiblingOnTopLevelItemFollowedByFenceStaysBeforeTheFence() throws {
        let source = "# R\n- a\n\n```\ncode\n```\n"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addSiblingWithOutcome(in: source, nodeID: 1)
        )

        XCTAssertEqual(outcome.source, "# R\n- a\n- New idea\n\n```\ncode\n```\n")
        XCTAssertEqual(parentTitles(outcome.source)["New idea"], "R")
    }

    func testLastListItemFollowedByParagraphCanBeDeletedShiftedAndMoved() throws {
        let source = "# R\n- a\n- b\n\nPara"
        XCTAssertTrue(
            LeafspanMindMapEditing.actionAvailability(in: source, nodeID: 2).canDeleteLeaf
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: source, nodeID: 2),
            "# R\n- a\n\nPara"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.shiftNodeSubtree(in: source, nodeID: 2, deeper: true),
            "# R\n- a\n  - b\n\nPara"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.moveNodeToAdjacentSibling(
                in: source,
                nodeID: 2,
                direction: .up
            )?.source,
            "# R\n- b\n- a\n\nPara"
        )
    }

    func testLazyContinuationStillBelongsToTheListItem() {
        // Without a blank line the paragraph continues the item, so the
        // existing safety checks must keep rejecting these edits.
        let source = "# Root\n- First\nUnindented text\n- Second"
        XCTAssertFalse(
            LeafspanMindMapEditing.actionAvailability(in: source, nodeID: 1).canDeleteLeaf
        )
        XCTAssertNil(
            LeafspanMindMapEditing.moveNodeToAdjacentSibling(
                in: source,
                nodeID: 1,
                direction: .down
            )
        )
    }

    // MARK: - CRLF

    func testCRLFAppendSiblingAtEndAndRollbackRestoreTheSource() throws {
        let terminated = "# R\r\n- a\r\n"
        let appended = try XCTUnwrap(
            LeafspanMindMapEditing.addSiblingWithOutcome(in: terminated, nodeID: 1)
        )
        XCTAssertEqual(appended.source, "# R\r\n- a\r\n- New idea\r\n")
        XCTAssertEqual(appended.nodeID, 2)
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: appended.source, nodeID: appended.nodeID),
            terminated
        )

        let unterminated = "# R\r\n- a"
        let appendedUnterminated = try XCTUnwrap(
            LeafspanMindMapEditing.addSiblingWithOutcome(in: unterminated, nodeID: 1)
        )
        XCTAssertEqual(appendedUnterminated.source, "# R\r\n- a\r\n- New idea")
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(
                in: appendedUnterminated.source,
                nodeID: appendedUnterminated.nodeID
            ),
            unterminated
        )
    }

    func testCRLFAddChildAtEndKeepsTheTrailingLineBreak() throws {
        let source = "# R\r\n- a\r\n"
        let outcome = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 1)
        )
        XCTAssertEqual(outcome.source, "# R\r\n- a\r\n  - New idea\r\n")
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: outcome.source, nodeID: outcome.nodeID),
            source
        )
    }

    func testCRLFDeletingTheLastSectionKeepsTheTrailingLineBreak() {
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteNodeSubtree(in: "# R\r\n## A\r\n- x\r\n", nodeID: 1),
            "# R\r\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteNodeSubtree(in: "# R\r\n- a\r\n- b", nodeID: 2),
            "# R\r\n- a"
        )
    }

    func testCRLFCreateMapAppendsWithTheDocumentSeparator() {
        XCTAssertEqual(
            LeafspanMindMapEditing.createMap(in: "Notes\r\n", title: "Map"),
            "Notes\r\n\r\n# Map\r\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.createMap(in: "Notes\n", title: "Map"),
            "Notes\n\n# Map\n"
        )
    }

    func testMindMapAndBlockClassifierSkipYAMLFrontmatterAndPreserveLineIDs() throws {
        let source = [
            "\u{FEFF}---",
            "title: Study Guide",
            "# YAML comment",
            "tags:",
            "  - swift",
            "    - nested-four-spaces",
            "  - architecture",
            "---",
            "# Main Topic",
            "- Child A",
            "    indented code under list? no, 6 spaces needed",
            "      indented code",
        ].joined(separator: "\r\n")

        let nodes = LeafspanMindMapProjection.nodes(in: source)
        XCTAssertEqual(nodes.map(\.title), ["Main Topic", "Child A"])
        XCTAssertEqual(nodes.map(\.id), [8, 9])

        let directFlags = LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: source)
        let suppliedFlags = LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: source, nodes: nodes)
        XCTAssertEqual(directFlags, suppliedFlags)
        // Frontmatter lines (including 4-space indented YAML lines) must never be flagged as code.
        XCTAssertEqual(Array(directFlags.prefix(8)), Array(repeating: false, count: 8))
        XCTAssertFalse(directFlags[9])
        XCTAssertTrue(directFlags[11])

        let addedChild = try XCTUnwrap(
            LeafspanMindMapEditing.addChildWithOutcome(in: source, parentID: 8, title: "Child B")
        )
        XCTAssertEqual(addedChild.nodeID, 9)
        XCTAssertTrue(addedChild.source.hasPrefix("\u{FEFF}---\r\ntitle: Study Guide\r\n"))

        let renamed = try XCTUnwrap(
            LeafspanMindMapEditing.rename(in: source, nodeID: 8, to: "Updated Topic")
        )
        XCTAssertEqual(
            LeafspanMindMapProjection.nodes(in: renamed).map(\.title),
            ["Updated Topic", "Child A"]
        )
        XCTAssertTrue(renamed.contains("  - swift\r\n"))
    }

    func testMindMapAndBlockClassifierHandleBOMLineZeroAndFragmentBaseIndent() throws {
        let bomHeading = "\u{FEFF}# BOM Root\n- Child"
        let headingNodes = LeafspanMindMapProjection.nodes(in: bomHeading)
        XCTAssertEqual(headingNodes.map(\.title), ["BOM Root", "Child"])
        XCTAssertEqual(headingNodes.map(\.id), [0, 1])

        let renamedHeading = try XCTUnwrap(
            LeafspanMindMapEditing.rename(in: bomHeading, nodeID: 0, to: "Renamed Root")
        )
        XCTAssertEqual(renamedHeading, "\u{FEFF}# Renamed Root\n- Child")

        let bomList = "\u{FEFF}- BOM List Root\n    not indented code because list contentIndent is 2"
        let listNodes = LeafspanMindMapProjection.nodes(in: bomList)
        XCTAssertEqual(listNodes.map(\.title), ["BOM List Root"])
        XCTAssertEqual(
            LeafspanMarkdownBlockClassifier.blockCodeLineFlags(in: bomList),
            [false, false]
        )

        let unclosed = "---\n- Not Frontmatter\n# Real Heading"
        XCTAssertEqual(
            LeafspanMindMapProjection.nodes(in: unclosed).map(\.title),
            ["Not Frontmatter", "Real Heading"]
        )

        let fragment = "---\n- Fragment Item\n"
        XCTAssertEqual(
            LeafspanMindMapProjection.nodes(in: fragment, baseIndent: 2).map(\.title),
            ["Fragment Item"]
        )
    }

    func testBOMLineZeroMovesAndRootDeletionsKeepBOMAtFileStart() throws {
        // 1. Heading moves on BOM-prefixed documents must never carry U+FEFF into mid-file lines.
        let bomHeadings = "\u{FEFF}# First\n# Second\n"
        let movedHeadingAfter = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: bomHeadings,
                nodeID: 0,
                relativeTo: 1,
                placement: .after
            )
        )
        XCTAssertEqual(movedHeadingAfter.source, "\u{FEFF}# Second\n# First\n")
        XCTAssertEqual(movedHeadingAfter.movedNodeID, 1)
        XCTAssertEqual(
            LeafspanMindMapProjection.nodes(in: movedHeadingAfter.source).map(\.title),
            ["Second", "First"]
        )

        let movedHeadingChild = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: bomHeadings,
                nodeID: 0,
                relativeTo: 1,
                placement: .child
            )
        )
        XCTAssertEqual(movedHeadingChild.source, "\u{FEFF}# Second\n## First\n")
        XCTAssertEqual(parentTitles(movedHeadingChild.source), ["Second": "", "First": "Second"])

        let movedSecondBeforeFirst = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: bomHeadings,
                nodeID: 1,
                relativeTo: 0,
                placement: .before
            )
        )
        XCTAssertEqual(movedSecondBeforeFirst.source, "\u{FEFF}# Second\n# First\n")
        XCTAssertEqual(
            LeafspanMindMapProjection.nodes(in: movedSecondBeforeFirst.source).map(\.title),
            ["Second", "First"]
        )

        // 2. List moves on BOM-prefixed documents must preserve BOM at byte 0 and keep moved items parseable.
        let bomLists = "\u{FEFF}- First\n- Second\n"
        let movedListChild = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: bomLists,
                nodeID: 0,
                relativeTo: 1,
                placement: .child
            )
        )
        XCTAssertEqual(movedListChild.source, "\u{FEFF}- Second\n  - First\n")
        XCTAssertEqual(parentTitles(movedListChild.source), ["Second": "", "First": "Second"])

        // 3. Deleting a BOM-prefixed line-0 node keeps BOM when content remains and avoids stray BOM when empty.
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: bomLists, nodeID: 0),
            "\u{FEFF}- Second\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteNodeSubtree(in: "\u{FEFF}# A\n## A1\n# B\n", nodeID: 0),
            "\u{FEFF}# B\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteNodeSubtree(in: "\u{FEFF}- A\n  - A1\n- B\n", nodeID: 0),
            "\u{FEFF}- B\n"
        )
        XCTAssertEqual(
            LeafspanMindMapEditing.deleteLeaf(in: "\u{FEFF}- Only\n", nodeID: 0),
            ""
        )
    }

    func testCRLFListShiftAndMovePreserveBlankLinesAndUnterminatedTail() throws {
        // 1. Blank "\r" lines inside a CRLF list subtree must not block outdent/promote or gain spaces on indent/demote.
        let spacedCRLF = "# R\r\n- A\r\n  - B\r\n\r\n    - B1\r\n"
        let promoted = try XCTUnwrap(
            LeafspanMindMapEditing.shiftNodeSubtree(in: spacedCRLF, nodeID: 2, deeper: false)
        )
        XCTAssertEqual(promoted, "# R\r\n- A\r\n- B\r\n\r\n  - B1\r\n")

        let demotedBack = try XCTUnwrap(
            LeafspanMindMapEditing.shiftNodeSubtree(in: promoted, nodeID: 2, deeper: true)
        )
        XCTAssertEqual(demotedBack, spacedCRLF)

        let movedOut = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: spacedCRLF,
                nodeID: 2,
                relativeTo: 1,
                placement: .before
            )
        )
        XCTAssertEqual(movedOut.source, "# R\r\n- B\r\n\r\n  - B1\r\n- A\r\n")

        // 2. Unterminated CRLF reordering must keep CRLF between lines without leaving a dangling trailing "\r".
        let unterminatedHeadings = "# First\r\n# Second"
        let movedUnterminatedAfter = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: unterminatedHeadings,
                nodeID: 0,
                relativeTo: 1,
                placement: .after
            )
        )
        XCTAssertEqual(movedUnterminatedAfter.source, "# Second\r\n# First")
        XCTAssertFalse(movedUnterminatedAfter.source.hasSuffix("\r"))

        let movedUnterminatedChild = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: unterminatedHeadings,
                nodeID: 0,
                relativeTo: 1,
                placement: .child
            )
        )
        XCTAssertEqual(movedUnterminatedChild.source, "# Second\r\n## First")

        let unterminatedLists = "- First\r\n- Second"
        let movedListBefore = try XCTUnwrap(
            LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
                in: unterminatedLists,
                nodeID: 1,
                relativeTo: 0,
                placement: .before
            )
        )
        XCTAssertEqual(movedListBefore.source, "- Second\r\n- First")
    }
}
