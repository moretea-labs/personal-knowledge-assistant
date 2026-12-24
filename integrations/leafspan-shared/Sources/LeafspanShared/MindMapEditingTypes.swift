import Foundation

public enum LeafspanMindMapDropPlacement: Equatable, Sendable {
    case before
    case child
    case after
}

public enum LeafspanMindMapSiblingMoveDirection: Equatable, Sendable {
    case up
    case down
}

public enum LeafspanMindMapEditAction: String, Equatable, Sendable {
    case createMap
    case addChild
    case addSibling
    case rename
    case move
    case promote
    case demote
    case deleteNode
    case deleteBranch
    case edit
}

public struct LeafspanMindMapEditTransaction: Equatable, Sendable {
    public let beforeSource: String
    public let afterSource: String
    public let beforeSelectionID: Int?
    public let afterSelectionID: Int?
    public let action: LeafspanMindMapEditAction

    public init?(
        beforeSource: String,
        afterSource: String,
        beforeSelectionID: Int?,
        afterSelectionID: Int?,
        action: LeafspanMindMapEditAction
    ) {
        guard beforeSource != afterSource else { return nil }
        self.beforeSource = beforeSource
        self.afterSource = afterSource
        self.beforeSelectionID = beforeSelectionID
        self.afterSelectionID = afterSelectionID
        self.action = action
    }

    public var reversed: LeafspanMindMapEditTransaction {
        LeafspanMindMapEditTransaction(
            uncheckedBeforeSource: afterSource,
            afterSource: beforeSource,
            beforeSelectionID: afterSelectionID,
            afterSelectionID: beforeSelectionID,
            action: action
        )
    }

    private init(
        uncheckedBeforeSource beforeSource: String,
        afterSource: String,
        beforeSelectionID: Int?,
        afterSelectionID: Int?,
        action: LeafspanMindMapEditAction
    ) {
        self.beforeSource = beforeSource
        self.afterSource = afterSource
        self.beforeSelectionID = beforeSelectionID
        self.afterSelectionID = afterSelectionID
        self.action = action
    }
}

public enum LeafspanMindMapDropPlacementResolver {
    public static func placement(
        sourceIsList: Bool,
        targetIsList: Bool,
        locationY: Double,
        targetHeight: Double
    ) -> LeafspanMindMapDropPlacement {
        guard sourceIsList == targetIsList,
              locationY.isFinite,
              targetHeight.isFinite,
              targetHeight > 0 else {
            return .child
        }

        let edgeZone = min(16, targetHeight * 0.25)
        if locationY < edgeZone {
            return .before
        }
        if locationY > targetHeight - edgeZone {
            return .after
        }
        return .child
    }
}

public struct LeafspanMindMapMoveOutcome: Equatable, Sendable {
    public let source: String
    public let movedNodeID: Int

    public init(source: String, movedNodeID: Int) {
        self.source = source
        self.movedNodeID = movedNodeID
    }
}

public struct LeafspanMindMapActionAvailability: Equatable, Sendable {
    public let canMoveUp: Bool
    public let canMoveDown: Bool
    public let canPromote: Bool
    public let canDemote: Bool
    public let canDeleteLeaf: Bool

    public init(
        canMoveUp: Bool,
        canMoveDown: Bool,
        canPromote: Bool,
        canDemote: Bool,
        canDeleteLeaf: Bool
    ) {
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.canPromote = canPromote
        self.canDemote = canDemote
        self.canDeleteLeaf = canDeleteLeaf
    }
}
