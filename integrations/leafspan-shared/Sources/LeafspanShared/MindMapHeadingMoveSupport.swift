import Foundation

enum LeafspanMindMapHeadingMoveSupport {
    static func insertionPlan(
        targetID: Int,
        targetPosition: Int,
        targetLevel: Int,
        targetEnd: Int,
        placement: LeafspanMindMapDropPlacement,
        parsed: [LeafspanMindMapNode],
        lines: [String],
        headingLevel: (String) -> Int?
    ) -> (insertionLine: Int, desiredLevel: Int)? {
        switch placement {
        case .child:
            guard targetLevel >= 1,
                  targetLevel < 6,
                  parsed.indices.contains(targetPosition) else { return nil }
            let desiredLevel = targetLevel + 1
            let targetDepth = parsed[targetPosition].depth
            let insertionLine = parsed[(targetPosition + 1)...]
                .prefix(while: { $0.depth > targetDepth })
                .first(where: { candidate in
                    guard lines.indices.contains(candidate.id) else { return false }
                    return headingLevel(lines[candidate.id])
                        .map { $0 <= desiredLevel } ?? false
                })?.id ?? targetEnd
            return (insertionLine: insertionLine, desiredLevel: desiredLevel)
        case .before:
            return (insertionLine: targetID, desiredLevel: targetLevel)
        case .after:
            return (insertionLine: targetEnd, desiredLevel: targetLevel)
        }
    }

    static func relevelSubtree(
        _ subtreeLines: [String],
        parsed: [LeafspanMindMapNode],
        sourceRange: Range<Int>,
        delta: Int,
        headingLevel: (String) -> Int?,
        replacingHeadingLevel: (String, Int) -> String?
    ) -> [String]? {
        var moved = subtreeLines
        for candidate in parsed
        where candidate.id >= sourceRange.lowerBound && candidate.id < sourceRange.upperBound {
            let offset = candidate.id - sourceRange.lowerBound
            guard moved.indices.contains(offset),
                  let currentLevel = headingLevel(moved[offset]) else {
                continue
            }
            let (newLevel, overflow) = currentLevel.addingReportingOverflow(delta)
            guard !overflow,
                  let updated = replacingHeadingLevel(moved[offset], newLevel) else {
                return nil
            }
            moved[offset] = updated
        }
        return moved
    }
}
