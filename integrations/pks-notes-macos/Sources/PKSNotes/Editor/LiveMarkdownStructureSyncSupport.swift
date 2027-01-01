import Foundation
import LeafspanShared

enum LiveMarkdownStructureSyncSupport {
    struct StructureSyncResult: Equatable, Sendable {
        let updatedText: String
        let frontmatter: LeafspanLiveFrontmatterSummary?
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [MacLiveDocumentSegment]
        let referenceDefinitions: [String: String]
        let editingBlockIDs: Set<String>
        let lastSplicedTextHash: Int
        let lastSplicedTextLength: Int
    }

    struct SpliceSegmentResult: Equatable, Sendable {
        let updatedText: String
        let richBlocks: [LeafspanLiveRichBlock]
        let segments: [MacLiveDocumentSegment]
        let editingBlockIDs: Set<String>
        let lastSplicedTextHash: Int
        let lastSplicedTextLength: Int
        let shouldScheduleStructureRefresh: Bool
    }

    nonisolated static func resetSpliceDedupSentinel(hash: inout Int, length: inout Int) {
        hash = 0
        length = -1
    }

    nonisolated static func consumeSpliceDedupSentinel(for newValue: String, hash: Int, length: inout Int) -> Bool {
        let len = (newValue as NSString).length
        if newValue.hashValue == hash && len == length {
            length = -1
            return true
        }
        return false
    }

    nonisolated static func computeTableSaveSync(
        in currentText: String,
        table: LeafspanLiveMarkdownTable,
        updatedTable: LeafspanLiveMarkdownTable,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult {
        let updatedText = updatedTable.replacing(in: currentText)
        let updatedBlocks = LiveMarkdownTextEditor.mightContainRichBlock(updatedText)
            ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks
            : []
        let nextEditingIDs: Set<String>
        if updatedBlocks.isEmpty {
            nextEditingIDs = []
        } else if let editedBlock = previousBlocks.first(where: { $0.range == table.range }) {
            let replacementLen = (updatedText as NSString).length - (currentText as NSString).length + table.range.length
            nextEditingIDs = LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                editedBlock: editedBlock,
                updatedBlocks: updatedBlocks,
                replacementUTF16Length: replacementLen
            )
        } else {
            nextEditingIDs = LeafspanLiveRichBlock.remappingShiftedEditingIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                updatedBlocks: updatedBlocks
            )
        }
        return buildStructureSyncResult(
            currentText: currentText,
            updatedText: updatedText,
            updatedBlocks: updatedBlocks,
            nextEditingIDs: nextEditingIDs
        )
    }

    nonisolated static func computeRichBlockSourceUpdateSync(
        in currentText: String,
        block: LeafspanLiveRichBlock,
        updatedBlockSource: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult? {
        let currentNS = currentText as NSString
        guard block.range.location >= 0, NSMaxRange(block.range) <= currentNS.length else { return nil }
        var remaining = editingBlockIDs
        remaining.remove(block.id)
        let updatedText = currentNS.replacingCharacters(in: block.range, with: updatedBlockSource)
        let updatedBlocks = LiveMarkdownTextEditor.mightContainRichBlock(updatedText)
            ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks
            : []
        let nextEditingIDs: Set<String> = updatedBlocks.isEmpty
            ? []
            : LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                remaining,
                previousBlocks: previousBlocks,
                editedBlock: block,
                updatedBlocks: updatedBlocks,
                replacementUTF16Length: (updatedBlockSource as NSString).length
            )
        return buildStructureSyncResult(
            currentText: currentText,
            updatedText: updatedText,
            updatedBlocks: updatedBlocks,
            nextEditingIDs: nextEditingIDs
        )
    }

    nonisolated static func computeRichBlockDuplicateSync(
        in currentText: String,
        block: LeafspanLiveRichBlock,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> StructureSyncResult? {
        guard let duplicate = LeafspanLiveRichBlockActions.duplicatingBlock(block, in: currentText) else {
            return nil
        }
        let updatedText = duplicate.updatedText
        let updatedBlocks = LiveMarkdownTextEditor.mightContainRichBlock(updatedText)
            ? LeafspanLiveMarkdownEngine.parse(updatedText).richBlocks
            : []
        let replacementLength = NSMaxRange(duplicate.insertedRange) - block.range.location
        let nextEditingIDs: Set<String> = updatedBlocks.isEmpty
            ? []
            : LeafspanLiveMarkdownEngine.remappingEditingBlockIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                editedBlock: block,
                updatedBlocks: updatedBlocks,
                replacementUTF16Length: replacementLength
            )
        return buildStructureSyncResult(
            currentText: currentText,
            updatedText: updatedText,
            updatedBlocks: updatedBlocks,
            nextEditingIDs: nextEditingIDs
        )
    }

    nonisolated static func computeSpliceSegmentSync(
        in currentText: String,
        range: NSRange,
        replacement: String,
        previousBlocks: [LeafspanLiveRichBlock],
        editingBlockIDs: Set<String>
    ) -> SpliceSegmentResult? {
        let ns = currentText as NSString
        let safeLoc = min(max(0, range.location), ns.length)
        let safeLen = min(max(0, range.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let updated = ns.replacingCharacters(in: safeRange, with: replacement)
        guard updated != currentText else { return nil }
        let delta = (replacement as NSString).length - safeLen
        let shifted = LeafspanLiveMarkdownEngine.shiftingRichBlocks(previousBlocks, after: NSMaxRange(safeRange), by: delta)
        let nextEditingIDs = shifted == previousBlocks
            ? editingBlockIDs
            : LeafspanLiveRichBlock.remappingShiftedEditingIDs(
                editingBlockIDs,
                previousBlocks: previousBlocks,
                updatedBlocks: shifted
            )
        let nextSegments = shifted.isEmpty ? [] : MacLiveDocumentSegment.split(text: updated, richBlocks: shifted)
        return SpliceSegmentResult(
            updatedText: updated,
            richBlocks: shifted,
            segments: nextSegments,
            editingBlockIDs: nextEditingIDs,
            lastSplicedTextHash: updated.hashValue,
            lastSplicedTextLength: (updated as NSString).length,
            shouldScheduleStructureRefresh: LiveMarkdownTextEditor.mightContainRichBlock(replacement)
        )
    }

    private nonisolated static func buildStructureSyncResult(
        currentText: String,
        updatedText: String,
        updatedBlocks: [LeafspanLiveRichBlock],
        nextEditingIDs: Set<String>
    ) -> StructureSyncResult {
        let frontmatter = updatedText.hasPrefix("---") ? LeafspanLiveMarkdownEngine.extractFrontmatter(in: updatedText) : nil
        let segments = updatedBlocks.isEmpty ? [] : MacLiveDocumentSegment.split(text: updatedText, richBlocks: updatedBlocks)
        let refs = updatedText.contains("]:") ? LeafspanLiveMarkdownEngine.extractReferenceDefinitions(in: updatedText) : [:]
        let textChanged = updatedText != currentText
        return StructureSyncResult(
            updatedText: updatedText,
            frontmatter: frontmatter,
            richBlocks: updatedBlocks,
            segments: segments,
            referenceDefinitions: refs,
            editingBlockIDs: nextEditingIDs,
            lastSplicedTextHash: textChanged ? updatedText.hashValue : 0,
            lastSplicedTextLength: textChanged ? (updatedText as NSString).length : -1
        )
    }
}
