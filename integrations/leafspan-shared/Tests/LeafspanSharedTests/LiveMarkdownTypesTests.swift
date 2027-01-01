@testable import LeafspanShared
import XCTest

final class LiveMarkdownTypesTests: XCTestCase {
    func testTableAlignmentSeparatorAndCycle() {
        XCTAssertEqual(LeafspanTableAlignment.none.markdownSeparator, "---")
        XCTAssertEqual(LeafspanTableAlignment.left.markdownSeparator, ":---")
        XCTAssertEqual(LeafspanTableAlignment.center.markdownSeparator, ":---:")
        XCTAssertEqual(LeafspanTableAlignment.right.markdownSeparator, "---:")

        XCTAssertEqual(LeafspanTableAlignment.none.next, .left)
        XCTAssertEqual(LeafspanTableAlignment.left.next, .center)
        XCTAssertEqual(LeafspanTableAlignment.center.next, .right)
        XCTAssertEqual(LeafspanTableAlignment.right.next, .none)
    }

    func testTableMutationsAndBoundaryGuards() {
        let base = LeafspanLiveMarkdownTable(
            range: NSRange(location: 0, length: 20),
            headers: ["Name", "Score"],
            alignments: [.left],
            rows: [["Alice"]]
        )

        XCTAssertEqual(base.updatingHeader(at: 1, to: "Points").headers, ["Name", "Points"])
        XCTAssertEqual(base.updatingHeader(at: 5, to: "Ignored"), base)
        XCTAssertEqual(base.updatingHeader(at: -1, to: "Ignored"), base)

        let updatedCell = base.updatingCell(row: 0, column: 1, to: "42")
        XCTAssertEqual(updatedCell.rows, [["Alice", "42"]])
        XCTAssertEqual(base.updatingCell(row: 2, column: 0, to: "Noop"), base)
        XCTAssertEqual(base.updatingCell(row: 0, column: 3, to: "Noop"), base)

        let withRow = updatedCell.addingRow()
        XCTAssertEqual(withRow.rows, [["Alice", "42"], ["", ""]])
        XCTAssertEqual(withRow.removingRow(at: 0).rows, [["", ""]])
        XCTAssertEqual(withRow.removingRow(at: 5), withRow)

        let withCol = base.addingColumn(title: "Note")
        XCTAssertEqual(withCol.headers, ["Name", "Score", "Note"])
        XCTAssertEqual(withCol.alignments, [.left, .none])
        XCTAssertEqual(withCol.rows, [["Alice", "", ""]])

        let removedCol = withCol.removingColumn(at: 1)
        XCTAssertEqual(removedCol.headers, ["Name", "Note"])
        XCTAssertEqual(removedCol.alignments, [.left])
        XCTAssertEqual(removedCol.rows, [["Alice", ""]])
        XCTAssertEqual(removedCol.removingColumn(at: 99), removedCol)

        let singleCol = removedCol.removingColumn(at: 1)
        XCTAssertEqual(singleCol.headers, ["Name"])
        XCTAssertEqual(singleCol.removingColumn(at: 0), singleCol)

        let cycled = base.cyclingAlignment(at: 1)
        XCTAssertEqual(cycled.alignments, [.left, .left])
        XCTAssertEqual(cycled.cyclingAlignment(at: 1).alignments, [.left, .center])
        XCTAssertEqual(base.cyclingAlignment(at: 4), base)
    }

    func testTableSerializedMarkdownEscapingAndEmptyCells() {
        let table = LeafspanLiveMarkdownTable(
            range: NSRange(location: 0, length: 10),
            headers: [" A|B ", ""],
            alignments: [.center, .right],
            rows: [["line1\nline2"]]
        )

        let expected = [
            "| A\\|B |   |",
            "| :---: | ---: |",
            "| line1 line2 |   |"
        ].joined(separator: "\n")
        XCTAssertEqual(table.serializedMarkdown(), expected)

        let emptyHeaders = LeafspanLiveMarkdownTable(
            range: NSRange(location: 0, length: 0),
            headers: [],
            alignments: [],
            rows: [[]]
        )
        XCTAssertEqual(emptyHeaders.serializedMarkdown(), "|   |\n| --- |\n|   |")
    }

    func testTableReplacingInSourceClampsOutOfBoundsRange() {
        let table = LeafspanLiveMarkdownTable(
            range: NSRange(location: 6, length: 3),
            headers: ["H"],
            alignments: [.none],
            rows: [["V"]]
        )
        let source = "Intro OLD Outro"
        let replaced = table.replacing(in: source)
        XCTAssertEqual(replaced, "Intro | H |\n| --- |\n| V | Outro")

        let clampedTable = LeafspanLiveMarkdownTable(
            range: NSRange(location: -5, length: 999),
            headers: ["X"],
            alignments: [],
            rows: []
        )
        XCTAssertEqual(clampedTable.replacing(in: "abc"), "| X |\n| --- |")
    }

    func testFrontmatterSummarySplitAndBodyStartLineIndex() {
        let plain = "# Title\nBody"
        let plainSplit = LeafspanLiveFrontmatterSummary.split(in: plain)
        XCTAssertNil(plainSplit.summary)
        XCTAssertEqual(plainSplit.body, plain)
        XCTAssertEqual(plainSplit.bodyStartLineIndex, 0)

        let withBOM = "\u{FEFF}---\ntitle: Demo\ntags: [a, b]\n---\n# Heading\nText"
        let bomSplit = LeafspanLiveFrontmatterSummary.split(in: withBOM)
        XCTAssertNotNil(bomSplit.summary)
        XCTAssertEqual(bomSplit.summary?.tags, ["a", "b"])
        XCTAssertEqual(bomSplit.body, "# Heading\nText")
        XCTAssertEqual(bomSplit.bodyStartLineIndex, 4)

        let dotTerminated = "---\ntitle: End\n...\nAfter"
        let dotSplit = LeafspanLiveFrontmatterSummary.split(in: dotTerminated)
        XCTAssertEqual(dotSplit.body, "After")
        XCTAssertEqual(dotSplit.bodyStartLineIndex, 3)
    }

    func testRichBlockKindHasSameCaseAndIsActive() {
        let table = LeafspanLiveMarkdownTable(range: NSRange(location: 0, length: 1), headers: ["H"], alignments: [], rows: [])
        XCTAssertTrue(LeafspanLiveRichBlockKind.math(source: "a").hasSameCase(as: .math(source: "b")))
        XCTAssertTrue(LeafspanLiveRichBlockKind.mermaid(source: "1").hasSameCase(as: .mermaid(source: "2")))
        XCTAssertTrue(LeafspanLiveRichBlockKind.image(alt: "a", path: "p1").hasSameCase(as: .image(alt: "b", path: "p2")))
        XCTAssertTrue(
            LeafspanLiveRichBlockKind.leafnoteEmbed(path: "a", pageIndex: 0, caption: "c")
                .hasSameCase(as: .leafnoteEmbed(path: "b", pageIndex: 2, caption: "d"))
        )
        XCTAssertTrue(LeafspanLiveRichBlockKind.table(table).hasSameCase(as: .table(table)))
        XCTAssertFalse(LeafspanLiveRichBlockKind.math(source: "a").hasSameCase(as: .mermaid(source: "a")))

        let block = LeafspanLiveRichBlock(id: "b1", range: NSRange(location: 10, length: 5), kind: .math(source: "x"))
        XCTAssertFalse(block.isActive(selection: NSRange(location: 9, length: 0)))
        XCTAssertTrue(block.isActive(selection: NSRange(location: 10, length: 0)))
        XCTAssertTrue(block.isActive(selection: NSRange(location: 15, length: 0)))
        XCTAssertFalse(block.isActive(selection: NSRange(location: 16, length: 0)))
        XCTAssertTrue(block.isActive(selection: NSRange(location: 5, length: 5)))
        XCTAssertTrue(block.isActive(selection: NSRange(location: 15, length: 3)))
        XCTAssertFalse(block.isActive(selection: NSRange(location: 16, length: 4)))
    }

    func testRichBlockRemappingShiftedEditingIDs() {
        XCTAssertEqual(
            LeafspanLiveRichBlock.remappingShiftedEditingIDs([], previousBlocks: [], updatedBlocks: []),
            []
        )

        let previous = [
            LeafspanLiveRichBlock(id: "keep", range: NSRange(location: 0, length: 4), kind: .math(source: "x")),
            LeafspanLiveRichBlock(id: "shifted-math", range: NSRange(location: 10, length: 6), kind: .math(source: "y")),
            LeafspanLiveRichBlock(id: "changed-kind", range: NSRange(location: 20, length: 6), kind: .math(source: "z")),
            LeafspanLiveRichBlock(id: "removed", range: NSRange(location: 30, length: 4), kind: .mermaid(source: "m"))
        ]
        let updated = [
            LeafspanLiveRichBlock(id: "keep", range: NSRange(location: 2, length: 4), kind: .math(source: "x")),
            LeafspanLiveRichBlock(id: "new-math-id", range: NSRange(location: 10, length: 6), kind: .math(source: "y2")),
            LeafspanLiveRichBlock(id: "new-mermaid-id", range: NSRange(location: 20, length: 6), kind: .mermaid(source: "z"))
        ]

        let remapped = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
            ["keep", "shifted-math", "changed-kind", "removed", "unknown"],
            previousBlocks: previous,
            updatedBlocks: updated
        )
        XCTAssertEqual(remapped, ["keep", "new-math-id"])
    }

    func testLiveMarkdownLineIsActive() {
        let line = LeafspanLiveMarkdownLine(
            lineRange: NSRange(location: 5, length: 8),
            fullLineRange: NSRange(location: 5, length: 9),
            kind: .paragraph,
            syntaxPrefixRange: nil,
            inlineSpans: []
        )
        XCTAssertFalse(line.isActive(selection: NSRange(location: 4, length: 0)))
        XCTAssertTrue(line.isActive(selection: NSRange(location: 5, length: 0)))
        XCTAssertTrue(line.isActive(selection: NSRange(location: 13, length: 0)))
        XCTAssertFalse(line.isActive(selection: NSRange(location: 14, length: 0)))
        XCTAssertTrue(line.isActive(selection: NSRange(location: 1, length: 4)))
        XCTAssertFalse(line.isActive(selection: NSRange(location: 14, length: 2)))
    }

    func testTableEditorStateStableIDsAndUndoRedo() {
        let base = LeafspanLiveMarkdownTable(
            range: NSRange(location: 0, length: 30),
            headers: ["A", "B", "C"],
            alignments: [.none, .left, .right],
            rows: [
                ["r0c0", "r0c1", "r0c2"],
                ["r1c0", "r1c1", "r1c2"],
                ["r2c0", "r2c1", "r2c2"]
            ]
        )
        var state = LeafspanTableEditorState(initialTable: base)
        XCTAssertFalse(state.hasUnsavedChanges)
        XCTAssertFalse(state.canUndo)
        XCTAssertFalse(state.canRedo)

        let originalRowIDs = state.rowIDs
        let originalColIDs = state.columnIDs

        // Remove middle row: survivors retain exact UUID identities.
        state.removeRow(at: 1)
        XCTAssertTrue(state.hasUnsavedChanges)
        XCTAssertTrue(state.canUndo)
        XCTAssertEqual(state.rowIDs, [originalRowIDs[0], originalRowIDs[2]])
        XCTAssertEqual(state.table.rows, [["r0c0", "r0c1", "r0c2"], ["r2c0", "r2c1", "r2c2"]])

        // Remove middle column: survivors retain exact UUID identities.
        state.removeColumn(at: 1)
        XCTAssertEqual(state.columnIDs, [originalColIDs[0], originalColIDs[2]])
        XCTAssertEqual(state.table.headers, ["A", "C"])

        // Undo column removal restores original column ID and content.
        XCTAssertTrue(state.undo())
        XCTAssertEqual(state.columnIDs, originalColIDs)
        XCTAssertEqual(state.table.headers, ["A", "B", "C"])
        XCTAssertTrue(state.canRedo)

        // Undo row removal restores exact initial table and clears dirty flag.
        XCTAssertTrue(state.undo())
        XCTAssertEqual(state.rowIDs, originalRowIDs)
        XCTAssertEqual(state.table, base)
        XCTAssertFalse(state.hasUnsavedChanges)

        // Redo re-applies row removal cleanly.
        XCTAssertTrue(state.redo())
        XCTAssertEqual(state.rowIDs, [originalRowIDs[0], originalRowIDs[2]])
        XCTAssertTrue(state.hasUnsavedChanges)

        // Removing the last remaining column is blocked.
        state.removeColumn(at: 2)
        state.removeColumn(at: 1)
        XCTAssertEqual(state.table.headers.count, 1)
        let beforeBlockedRemove = state
        state.removeColumn(at: 0)
        XCTAssertEqual(state, beforeBlockedRemove)
    }
}
