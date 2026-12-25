import Foundation
import XCTest
@testable import LeafspanShared

final class MindMapCoreBoundaryTests: XCTestCase {
    func testOrderedListLeadingZerosPreserveCleanTitle() {
        let markdown = [
            "# Root",
            "01. First item",
            "001. Second item",
            "0007) Third item",
            "1234567890. Ten digits ignored"
        ].joined(separator: "\n")

        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), [
            "Root",
            "First item",
            "Second item",
            "Third item"
        ])
        XCTAssertEqual(nodes.map(\.depth), [0, 1, 1, 1])
    }

    func testListMarkersWithTabSeparatorsAndIndentedCodeExclusion() {
        let markdown = [
            "# Plan",
            "-\tTab bullet",
            "1.\tTab ordered",
            "-     Indented code item",
            "    - Nested item"
        ].joined(separator: "\n")

        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), [
            "Plan",
            "Tab bullet",
            "Tab ordered",
            "Nested item"
        ])
    }

    func testATXHeadingsClosingHashesAndInvalidLevels() {
        let markdown = [
            "# Title ###",
            "## C# Language#",
            "### Spaced #",
            "####### Seven hashes ignored",
            "#NoSpace ignored",
            "## "
        ].joined(separator: "\n")

        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), [
            "Title",
            "C# Language#",
            "Spaced"
        ])
        XCTAssertEqual(nodes.map(\.depth), [0, 1, 2])
    }

    func testFencedCodeBlocksIgnoreHeadingsAndRequireMatchingCloseLength() {
        let markdown = [
            "# Top",
            "```markdown",
            "# Inside backtick fence",
            "~ Not closing",
            "`` Not enough backticks",
            "````",
            "## After close",
            "```info`with`backtick",
            "### Not fenced because info contains backtick"
        ].joined(separator: "\n")

        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), [
            "Top",
            "After close",
            "Not fenced because info contains backtick"
        ])
    }

    func testUTF16OffsetsAndCaretRangeWithEmojiAndBounds() {
        let markdown = "# 🚀 Start\nBody 😀\n## 子标题\n"
        let offsets = LeafspanMindMapProjection.lineStartOffsets(in: markdown)
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)

        XCTAssertEqual(offsets.count, 4)
        XCTAssertEqual(LeafspanMindMapProjection.caretRange(atNodeID: 0, lineStartOffsets: offsets), NSRange(location: 0, length: 0))
        XCTAssertEqual(LeafspanMindMapProjection.caretRange(atNodeID: -1, lineStartOffsets: offsets), nil)
        XCTAssertEqual(LeafspanMindMapProjection.caretRange(atNodeID: 99, lineStartOffsets: offsets), nil)

        // Negative and zero clamp to first node
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: -10, lineStartOffsets: offsets, nodes: nodes), 0)
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: 0, lineStartOffsets: offsets, nodes: nodes), 0)
        // Offset on line 2 ("## 子标题") resolves to node id 2
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: offsets[2], lineStartOffsets: offsets, nodes: nodes), 2)
        // Offset past EOF resolves to last node
        XCTAssertEqual(LeafspanMindMapProjection.nodeID(atUTF16Offset: 10_000, lineStartOffsets: offsets, nodes: nodes), 2)
        // Empty inputs return nil
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: 0, lineStartOffsets: [], nodes: nodes))
        XCTAssertNil(LeafspanMindMapProjection.nodeID(atUTF16Offset: 0, lineStartOffsets: offsets, nodes: []))
    }

    func testHierarchyCollapseAndBranchIndices() {
        let nodes: [LeafspanMindMapNode] = [
            .init(id: 0, depth: 0, title: "Root"),
            .init(id: 1, depth: 1, title: "Branch A"),
            .init(id: 2, depth: 2, title: "Leaf A1"),
            .init(id: 3, depth: 1, title: "Branch B"),
            .init(id: 4, depth: 2, title: "Leaf B1"),
            .init(id: 5, depth: 3, title: "SubLeaf B1a")
        ]

        XCTAssertEqual(LeafspanMindMapProjection.parentIDs(in: nodes), [0, 1, 3, 4])
        XCTAssertEqual(LeafspanMindMapProjection.parentByID(in: nodes), [1: 0, 2: 1, 3: 0, 4: 3, 5: 4])
        XCTAssertEqual(LeafspanMindMapProjection.childrenByID(in: nodes), [0: [1, 3], 1: [2], 3: [4], 4: [5]])
        XCTAssertEqual(LeafspanMindMapProjection.branchIndices(nodes), [0: 0, 1: 1, 2: 1, 3: 2, 4: 2, 5: 2])

        let visible = LeafspanMindMapProjection.visibleNodes(in: nodes, collapsed: [1, 4])
        XCTAssertEqual(visible.map(\.id), [0, 1, 3, 4])
    }

    func testRebasedNodeIDsDisambiguatesDuplicateTitlesBySubtreeFingerprint() {
        let oldNodes: [LeafspanMindMapNode] = [
            .init(id: 0, depth: 0, title: "Root"),
            .init(id: 1, depth: 1, title: "Details", attachedBodyFingerprint: 111),
            .init(id: 2, depth: 1, title: "Details", attachedBodyFingerprint: 222)
        ]
        // Swapped order with unique body fingerprints
        let newNodes: [LeafspanMindMapNode] = [
            .init(id: 0, depth: 0, title: "Root"),
            .init(id: 5, depth: 1, title: "Details", attachedBodyFingerprint: 222),
            .init(id: 9, depth: 1, title: "Details", attachedBodyFingerprint: 111)
        ]

        let map = LeafspanMindMapProjection.lineIndexMap(from: oldNodes, to: newNodes)
        XCTAssertEqual(map[0], 0)
        XCTAssertEqual(map[1], 9)
        XCTAssertEqual(map[2], 5)
        XCTAssertEqual(LeafspanMindMapProjection.rebasedNodeIDs([1], from: oldNodes, to: newNodes), [9])
    }

    func testLeadingBOMAndFrontmatterAreHandledCleanly() {
        let markdown = "\u{FEFF}# BOM Heading\n- Child"
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        XCTAssertEqual(nodes.map(\.title), ["BOM Heading", "Child"])
    }

    func testAttachedBodyFingerprintIgnoresCommonIndentAndOuterBlanks() {
        let mdA = "# Topic\n\n  line 1\n    line 2\n\n"
        let mdB = "# Topic\nline 1\n  line 2"
        let nodesA = LeafspanMindMapProjection.nodes(in: mdA)
        let nodesB = LeafspanMindMapProjection.nodes(in: mdB)
        XCTAssertEqual(nodesA.count, 1)
        XCTAssertEqual(nodesB.count, 1)
        XCTAssertEqual(nodesA[0].attachedBodyFingerprint, nodesB[0].attachedBodyFingerprint)
    }

    func testNegativeAndMinBaseIndentClampSafelyWithoutOverflow() {
        let markdown = [
            "# Root",
            "```md",
            "# Inside fence",
            "```",
            "- Child",
            "  - Grandchild"
        ].joined(separator: "\n")

        let baseline = LeafspanMindMapProjection.nodes(in: markdown, baseIndent: 0)
        XCTAssertEqual(LeafspanMindMapProjection.nodes(in: markdown, baseIndent: -1), baseline)
        XCTAssertEqual(LeafspanMindMapProjection.nodes(in: markdown, baseIndent: Int.min), baseline)
        XCTAssertEqual(baseline.map(\.title), ["Root", "Child", "Grandchild"])
    }

    func testMaxBaseIndentAvoidsOverflowInIndentedCodeAndFenceChecks() {
        let markdown = [
            "# Root",
            "- Child",
            "    - Nested"
        ].joined(separator: "\n")

        for extreme in [Int.max - 3, Int.max - 1, Int.max] {
            let nodes = LeafspanMindMapProjection.nodes(in: markdown, baseIndent: extreme)
            XCTAssertEqual(nodes.map(\.title), ["Root", "Child", "Nested"])
            XCTAssertEqual(nodes.map(\.depth), [0, 1, 2])
        }
    }

    func testCRLFAndLFProduceIdenticalNodesAndBodyFingerprints() {
        let lines = [
            "# Root",
            "Body line 1",
            "  Body line 2",
            "```markdown",
            "# Heading inside CRLF fence",
            "```",
            "- Child A",
            "  Attached note",
            "- Child B",
            "  Attached note"
        ]
        let lf = lines.joined(separator: "\n") + "\n"
        let crlf = lines.joined(separator: "\r\n") + "\r\n"

        let lfNodes = LeafspanMindMapProjection.nodes(in: lf)
        let crlfNodes = LeafspanMindMapProjection.nodes(in: crlf)

        XCTAssertEqual(crlfNodes.map(\.title), ["Root", "Child A", "Child B"])
        XCTAssertEqual(crlfNodes, lfNodes)
    }

    func testCRLFBodyFingerprintDisambiguatesDuplicateTitlesAcrossLineEndings() {
        let lf = [
            "# Root",
            "- Details",
            "  alpha",
            "- Details",
            "  beta"
        ].joined(separator: "\n")
        let crlfReordered = [
            "# Root",
            "- Details",
            "  beta",
            "- Details",
            "  alpha"
        ].joined(separator: "\r\n") + "\r\n"

        let oldNodes = LeafspanMindMapProjection.nodes(in: lf)
        let newNodes = LeafspanMindMapProjection.nodes(in: crlfReordered)
        let map = LeafspanMindMapProjection.lineIndexMap(from: oldNodes, to: newNodes)

        XCTAssertEqual(map[0], 0)
        XCTAssertEqual(map[1], 3)
        XCTAssertEqual(map[3], 1)
    }

    func testMindMapLineSupportCRLFCodeFenceGuardsHeadings() {
        let markdown = [
            "# Root",
            "```swift",
            "## Fake heading inside fence",
            "```",
            "## Real heading"
        ].joined(separator: "\r\n") + "\r\n"
        let lines = markdown.components(separatedBy: "\n")

        XCTAssertNotNil(LeafspanMindMapLineSupport.openingFence(in: lines[1]))
        XCTAssertTrue(LeafspanMindMapLineSupport.closesFence(lines[3], marker: "`", length: 3))
        XCTAssertFalse(LeafspanMindMapLineSupport.closesFence(lines[3], marker: "~", length: 3))
        XCTAssertFalse(LeafspanMindMapLineSupport.closesFence(lines[3], marker: "`", length: 4))
    }
}
