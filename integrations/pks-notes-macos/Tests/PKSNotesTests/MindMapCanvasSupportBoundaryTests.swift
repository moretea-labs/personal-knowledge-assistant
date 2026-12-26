import XCTest
@testable import PKSNotes

final class MindMapCanvasSupportBoundaryTests: XCTestCase {
    private func makeNode(id: Int, depth: Int, title: String) -> MindMapNode {
        MindMapNode(id: id, depth: depth, title: title)
    }

    func testLayoutCacheKeyDistinguishesCollapsedCountAndTitleBoundaries() {
        let nodesA = [
            makeNode(id: 0, depth: 0, title: "AB"),
            makeNode(id: 1, depth: 1, title: "C")
        ]
        let nodesB = [
            makeNode(id: 0, depth: 0, title: "A"),
            makeNode(id: 1, depth: 1, title: "BC")
        ]

        let keyA = MindMapLayoutCacheKey(nodes: nodesA, collapsed: [1, 2], density: .standard, style: .classic)
        let keyASame = MindMapLayoutCacheKey(nodes: nodesA, collapsed: [2, 1], density: .standard, style: .classic)
        let keyB = MindMapLayoutCacheKey(nodes: nodesB, collapsed: [1, 2], density: .standard, style: .classic)
        let keyDifferentCollapsed = MindMapLayoutCacheKey(nodes: nodesA, collapsed: [1], density: .standard, style: .classic)
        let keyDifferentStyle = MindMapLayoutCacheKey(nodes: nodesA, collapsed: [1, 2], density: .standard, style: .colorful)

        XCTAssertEqual(keyA, keyASame)
        XCTAssertEqual(keyA.collapsedCount, 2)
        XCTAssertEqual(keyDifferentCollapsed.collapsedCount, 1)
        XCTAssertNotEqual(keyA, keyB)
        XCTAssertNotEqual(keyA, keyDifferentCollapsed)
        XCTAssertNotEqual(keyA, keyDifferentStyle)
    }

    func testExportBudgetRejectsInvalidAndOverflowingSizes() {
        let invalidSizes: [CGSize] = [
            .zero,
            CGSize(width: -100, height: 100),
            CGSize(width: 100, height: -100),
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: 100, height: CGFloat.infinity),
            CGSize(width: 1e200, height: 1e200)
        ]

        for size in invalidSizes {
            XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: size))
            XCTAssertFalse(MindMapExportBudget.allowsPNG(size: size))
        }

        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: CGSize(width: 100, height: 100), scale: CGFloat.nan))
        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: CGSize(width: 100, height: 100), scale: 0))
        XCTAssertEqual(MindMapExportBudget.recommendedPNGScale(size: CGSize(width: 1000, height: 1000)), 2)
        XCTAssertTrue(MindMapExportBudget.allowsPNG(size: CGSize(width: 1000, height: 1000), scale: 2))
        XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: CGSize(width: 100_000, height: 100_000)))
    }

    func testNodeDragPayloadResolveValidatesSessionRevisionAndMembership() {
        let session = UUID()
        let otherSession = UUID()
        let payload = MindMapNodeDragPayload(canvasSessionID: session, revision: 7, nodeID: 2)

        XCTAssertEqual(payload.resolve(in: [1, 2, 3], target: 3, canvasSessionID: session, revision: 7), 2)
        XCTAssertNil(payload.resolve(in: [1, 2, 3], target: 3, canvasSessionID: otherSession, revision: 7))
        XCTAssertNil(payload.resolve(in: [1, 2, 3], target: 3, canvasSessionID: session, revision: 8))
        XCTAssertNil(payload.resolve(in: [1, 3], target: 3, canvasSessionID: session, revision: 7))
        XCTAssertNil(payload.resolve(in: [1, 2], target: 3, canvasSessionID: session, revision: 7))
    }

    func testNodeCreationAnchorAndExpectedRebaseGuards() {
        XCTAssertEqual(
            MindMapNodeCreationAnchor.resolve(selectedID: nil, nodeIDs: [0, 1], rootID: 0, allowsRootFallback: true),
            0
        )
        XCTAssertNil(
            MindMapNodeCreationAnchor.resolve(selectedID: nil, nodeIDs: [0, 1], rootID: 0, allowsRootFallback: false)
        )
        XCTAssertNil(
            MindMapNodeCreationAnchor.resolve(selectedID: 99, nodeIDs: [0, 1], rootID: 0, allowsRootFallback: false)
        )
        XCTAssertEqual(
            MindMapNodeCreationAnchor.resolve(selectedID: 1, nodeIDs: [0, 1], rootID: 0, allowsRootFallback: false),
            1
        )

        let rebase = MindMapExpectedRebase(source: "# Root\n- Child\n", pendingNodeID: 1, nodeID: 2)
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(1, expected: rebase, projectedSource: rebase.source, projectedNodeIDs: [0, 2], fallback: 0),
            2
        )
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(1, expected: rebase, projectedSource: "# Other\n", projectedNodeIDs: [0, 2], fallback: 0),
            0
        )
        XCTAssertEqual(
            MindMapExpectedRebase.resolve(1, expected: rebase, projectedSource: rebase.source, projectedNodeIDs: [0], fallback: 0),
            0
        )
    }

    func testSelectionProjectionAndPendingCreationRollbackGuards() {
        XCTAssertNil(
            MindMapSelectionProjectionState.resolve(
                selectedID: nil,
                oldNodeIDs: [0, 1],
                newNodeIDs: [0, 1],
                lineIndexMap: [0: 0, 1: 1],
                selectionTargetsNewSource: false
            )
        )
        XCTAssertEqual(
            MindMapSelectionProjectionState.resolve(
                selectedID: 1,
                oldNodeIDs: [0, 1],
                newNodeIDs: [0, 2],
                lineIndexMap: [0: 0, 1: 2],
                selectionTargetsNewSource: false
            ),
            2
        )
        XCTAssertNil(
            MindMapSelectionProjectionState.resolve(
                selectedID: 1,
                oldNodeIDs: [0, 1],
                newNodeIDs: [0, 2],
                lineIndexMap: [0: 0, 1: 2],
                selectionTargetsNewSource: true
            )
        )

        let source = "# Root\n- New idea\n"
        XCTAssertNil(MindMapPendingCreation.rollback(in: source, expected: "# Changed\n", nodeID: 1))
        XCTAssertNil(MindMapPendingCreation.rollback(in: "# Root\n- Real\n", expected: "# Root\n- Real\n", nodeID: 1))
        let rolledBack = MindMapPendingCreation.rollback(in: source, expected: source, nodeID: 1)
        XCTAssertNotNil(rolledBack)
        XCTAssertFalse(rolledBack?.contains("New idea") ?? true)
    }

    func testTitleEmphasisToggleDoesNotStripMultiSpanDelimiters() {
        XCTAssertEqual(MindMapTitleEmphasis.toggle("**a** **b**", marker: "**"), "****a** **b****")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("*a* *b*", marker: "*"), "**a* *b**")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("***a*** ***b***", marker: "*"), "****a*** ***b****")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("***Important***", marker: "*"), "**Important**")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("***Important***", marker: "**"), "*Important*")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("**Important**", marker: "**"), "Important")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("*Important*", marker: "*"), "Important")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[ ] ", marker: "**"), "[ ] ")
    }

    func testExportBudgetRejectsUnderflowAndEnforcesMinimumScale() {
        let underflow = CGSize(width: 1e-200, height: 1e-200)
        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: underflow))
        XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: underflow))

        // sqrt(20_000_000 / 0.75^2) ≈ 5962.847 per side
        let tooLargeForMinScale = CGSize(width: 6000, height: 6000)
        XCTAssertNil(MindMapExportBudget.recommendedPNGScale(size: tooLargeForMinScale))
        XCTAssertFalse(MindMapExportBudget.allowsPNG(size: tooLargeForMinScale, scale: MindMapExportBudget.minimumPNGScale))
    }

    func testEditingRevealExpandsCollapsedAncestorsAndOptionallyTarget() {
        let nodes = [
            makeNode(id: 0, depth: 0, title: "Root"),
            makeNode(id: 1, depth: 1, title: "Branch"),
            makeNode(id: 2, depth: 2, title: "Leaf")
        ]
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(revealing: 2, includingNode: false, in: nodes, collapsed: [0, 1, 2]),
            [0, 1]
        )
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(revealing: 2, includingNode: true, in: nodes, collapsed: [0, 1, 2]),
            [0, 1, 2]
        )
        XCTAssertEqual(
            MindMapEditingReveal.collapsedIDsToExpand(revealing: 2, includingNode: true, in: nodes, collapsed: []),
            []
        )
    }

    func testTitleEmphasisToggleGuardsUnsupportedMarkersDelimiterOnlyAndTaskSpans() {
        XCTAssertEqual(MindMapTitleEmphasis.toggle("", marker: "**"), "")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("Title", marker: "_"), "Title")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("Title", marker: ""), "Title")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("**", marker: "**"), "******")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("****", marker: "**"), "********")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("******", marker: "*"), "********")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("*a* **b**", marker: "*"), "**a* **b***")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[ ] **a** **b**", marker: "**"), "[ ] ****a** **b****")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[x] ***Done***", marker: "**"), "[x] *Done*")
    }

    func testDocumentProjectionStateRebasesCollapsedIDsAndDetectsStandardizedURLChanges() {
        let docA = URL(fileURLWithPath: "/tmp/vault/note.md")
        let docASame = URL(fileURLWithPath: "/tmp/vault/sub/../note.md")
        let docB = URL(fileURLWithPath: "/tmp/vault/other.md")

        XCTAssertFalse(MindMapDocumentProjectionState.hasChanged(from: nil, to: nil))
        XCTAssertTrue(MindMapDocumentProjectionState.hasChanged(from: nil, to: docA))
        XCTAssertTrue(MindMapDocumentProjectionState.hasChanged(from: docA, to: nil))
        XCTAssertFalse(MindMapDocumentProjectionState.hasChanged(from: docA, to: docASame))
        XCTAssertTrue(MindMapDocumentProjectionState.hasChanged(from: docA, to: docB))

        XCTAssertEqual(
            MindMapDocumentProjectionState.rebasedCollapsedNodeIDs(
                [1, 3, 9],
                from: docA,
                to: docASame,
                lineIndexMap: [1: 2, 3: 5]
            ),
            [2, 5]
        )
        XCTAssertEqual(
            MindMapDocumentProjectionState.rebasedCollapsedNodeIDs(
                [1, 3],
                from: docA,
                to: docB,
                lineIndexMap: [1: 1, 3: 3]
            ),
            []
        )
    }

    func testBranchDeleteCandidateMatchesOnlyExactSourceRevisionAndExistence() {
        let candidate = MindMapBranchDeleteCandidate(nodeID: 4, source: "# Root\n- Branch\n", revision: 12)
        XCTAssertTrue(candidate.matches(source: "# Root\n- Branch\n", revision: 12, nodeExists: true))
        XCTAssertFalse(candidate.matches(source: "# Root\n- Changed\n", revision: 12, nodeExists: true))
        XCTAssertFalse(candidate.matches(source: "# Root\n- Branch\n", revision: 13, nodeExists: true))
        XCTAssertFalse(candidate.matches(source: "# Root\n- Branch\n", revision: 12, nodeExists: false))
    }

    func testKeyboardSelectionAndInitialSelectionResolverBoundaries() {
        let nodes = [
            makeNode(id: 0, depth: 0, title: "Root"),
            makeNode(id: 1, depth: 1, title: "Branch"),
            makeNode(id: 2, depth: 2, title: "Leaf")
        ]

        XCTAssertNil(MindMapKeyboard.selection(from: nil, in: [], moving: .next))
        XCTAssertEqual(MindMapKeyboard.selection(from: nil, in: nodes, moving: .previous), 2)
        XCTAssertEqual(MindMapKeyboard.selection(from: nil, in: nodes, moving: .next), 0)
        XCTAssertNil(MindMapKeyboard.selection(from: 0, in: nodes, moving: .parentOrCollapse))
        XCTAssertEqual(MindMapKeyboard.selection(from: 2, in: nodes, moving: .parentOrCollapse), 1)
        XCTAssertEqual(MindMapKeyboard.selection(from: 1, in: nodes, moving: .childOrExpand), 2)
        XCTAssertNil(MindMapKeyboard.selection(from: 2, in: nodes, moving: .childOrExpand))
        XCTAssertNil(MindMapKeyboard.selection(from: 1, in: nodes, moving: .fit))

        XCTAssertFalse(MindMapInitialSelectionResolver.shouldCaptureEditorCaret(from: .read))
        XCTAssertEqual(
            MindMapInitialSelectionResolver.resolve(
                preferredUTF16Offset: nil,
                existingNodeID: 2,
                lineStartOffsets: [0, 7, 16],
                nodes: nodes
            ),
            2
        )
        XCTAssertEqual(
            MindMapInitialSelectionResolver.resolve(
                preferredUTF16Offset: nil,
                existingNodeID: 99,
                lineStartOffsets: [0, 7, 16],
                nodes: nodes
            ),
            0
        )
    }

    func testTitleEmphasisTogglePreservesNestedTaskMarkerInsideTaskLabel() {
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[ ] [x] Review PR", marker: "**"), "[ ] **[x] Review PR**")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[x] [ ] Follow up", marker: "*"), "[x] *[ ] Follow up*")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[ ] **[x] Review PR**", marker: "**"), "[ ] [x] Review PR")
        XCTAssertEqual(MindMapTitleEmphasis.toggle("[ ] ***[x] Done***", marker: "*"), "[ ] **[x] Done**")
    }

    func testExportBudgetRecommendedScaleAlwaysSatisfiesAllowsPNG() {
        let sizes: [CGSize] = [
            CGSize(width: 2236, height: 2236),
            CGSize(width: 3000, height: 3000),
            CGSize(width: 4472, height: 4472),
            CGSize(width: 5163, height: 5163),
            CGSize(width: 5962, height: 5962),
            CGSize(width: 1234.5, height: 9876.5)
        ]

        for size in sizes {
            guard let scale = MindMapExportBudget.recommendedPNGScale(size: size) else {
                XCTFail("Expected recommended scale for \(size)")
                continue
            }
            XCTAssertGreaterThanOrEqual(scale, MindMapExportBudget.minimumPNGScale)
            XCTAssertLessThanOrEqual(scale, MindMapExportBudget.pngScale)
            XCTAssertTrue(
                MindMapExportBudget.allowsPNG(size: size, scale: scale),
                "Recommended scale \(scale) exceeded pixel budget for \(size)"
            )
        }
    }
}
