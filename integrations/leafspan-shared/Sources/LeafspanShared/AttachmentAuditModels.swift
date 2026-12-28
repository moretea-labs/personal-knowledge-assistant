import Foundation

public struct LeafspanOrphanedAttachment: Equatable, Sendable {
    public let url: URL
    public let relativePath: String
    public let byteSize: UInt64

    public init(url: URL, relativePath: String, byteSize: UInt64) {
        self.url = url
        self.relativePath = relativePath
        self.byteSize = byteSize
    }
}

public enum LeafspanAttachmentReferenceKind: String, Equatable, Sendable, Codable {
    case markdownLink
    case markdownEmbed
    case markdownReferenceDefinition
    case wikiLink
    case wikiEmbed
    case htmlEmbed
    case sidecarReference
}

public struct LeafspanAttachmentReferenceEdge: Equatable, Sendable {
    public let sourceRelativePath: String
    public let targetRelativePath: String?
    public let rawTarget: String
    public let kind: LeafspanAttachmentReferenceKind
    public let isCrossFolder: Bool
    public let isResolved: Bool

    public init(
        sourceRelativePath: String,
        targetRelativePath: String?,
        rawTarget: String,
        kind: LeafspanAttachmentReferenceKind,
        isCrossFolder: Bool,
        isResolved: Bool
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.targetRelativePath = targetRelativePath
        self.rawTarget = rawTarget
        self.kind = kind
        self.isCrossFolder = isCrossFolder
        self.isResolved = isResolved
    }
}

public struct LeafspanAttachmentNodeSummary: Equatable, Sendable {
    public let relativePath: String
    public let url: URL
    public let byteSize: UInt64
    public let referencedBy: [String]

    public var referenceCount: Int { referencedBy.count }

    public init(relativePath: String, url: URL, byteSize: UInt64, referencedBy: [String]) {
        self.relativePath = relativePath
        self.url = url
        self.byteSize = byteSize
        self.referencedBy = referencedBy
    }
}

public struct LeafspanAttachmentReferenceGraph: Equatable, Sendable {
    public let edges: [LeafspanAttachmentReferenceEdge]
    public let attachmentNodes: [LeafspanAttachmentNodeSummary]

    public var brokenReferences: [LeafspanAttachmentReferenceEdge] {
        edges.filter { !$0.isResolved }
    }

    public init(
        edges: [LeafspanAttachmentReferenceEdge] = [],
        attachmentNodes: [LeafspanAttachmentNodeSummary] = []
    ) {
        self.edges = edges
        self.attachmentNodes = attachmentNodes
    }

    public func referencingSources(forAttachmentRelativePath path: String) -> [String] {
        attachmentNodes.first(where: { $0.relativePath == path })?.referencedBy ?? []
    }
}

/// Reason orphan detection was suppressed during an attachment audit so callers
/// never misinterpret an incomplete scan as a clean vault with zero orphans.
public enum LeafspanAttachmentAuditIncompleteReason: Equatable, Sendable {
    case cloudPlaceholders
    case unreadableSources
    case cloudPlaceholdersAndUnreadableSources
}

public struct LeafspanAttachmentAuditReport: Equatable, Sendable {
    public let scannedNotes: Int
    public let scannedSidecars: Int
    public let scannedAttachments: Int
    public let orphanedAttachments: [LeafspanOrphanedAttachment]
    public let referenceGraph: LeafspanAttachmentReferenceGraph
    public let skippedCloudPlaceholderCount: Int
    public let unreadableSourceCount: Int

    public var isCloudAuditIncomplete: Bool {
        skippedCloudPlaceholderCount > 0
    }

    public var hasUnreadableSources: Bool {
        unreadableSourceCount > 0
    }

    public var isAuditIncomplete: Bool {
        isCloudAuditIncomplete || hasUnreadableSources
    }

    public var auditIncompleteReason: LeafspanAttachmentAuditIncompleteReason? {
        switch (isCloudAuditIncomplete, hasUnreadableSources) {
        case (true, true):
            return .cloudPlaceholdersAndUnreadableSources
        case (true, false):
            return .cloudPlaceholders
        case (false, true):
            return .unreadableSources
        case (false, false):
            return nil
        }
    }

    public var reclaimableBytes: UInt64 {
        orphanedAttachments.reduce(0) { $0 + $1.byteSize }
    }

    public init(
        scannedNotes: Int,
        scannedSidecars: Int = 0,
        scannedAttachments: Int,
        orphanedAttachments: [LeafspanOrphanedAttachment],
        referenceGraph: LeafspanAttachmentReferenceGraph = LeafspanAttachmentReferenceGraph(),
        skippedCloudPlaceholderCount: Int = 0,
        unreadableSourceCount: Int = 0
    ) {
        self.scannedNotes = scannedNotes
        self.scannedSidecars = scannedSidecars
        self.scannedAttachments = scannedAttachments
        self.orphanedAttachments = orphanedAttachments
        self.referenceGraph = referenceGraph
        self.skippedCloudPlaceholderCount = skippedCloudPlaceholderCount
        self.unreadableSourceCount = unreadableSourceCount
    }
}
