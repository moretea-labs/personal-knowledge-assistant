import Foundation

public struct LeafspanInkPageID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct LeafspanInkLayerID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct LeafspanInkDocumentPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct LeafspanInkNormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = min(max(0, x), 1)
        self.y = min(max(0, y), 1)
    }
}

public struct LeafspanInkCanvasSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = max(1, width)
        self.height = max(1, height)
    }
}

public struct LeafspanInkCoordinateSpace: Codable, Equatable, Sendable {
    public var canvasSize: LeafspanInkCanvasSize

    public init(canvasSize: LeafspanInkCanvasSize) {
        self.canvasSize = canvasSize
    }

    public func normalize(
        _ point: LeafspanInkDocumentPoint
    ) -> LeafspanInkNormalizedPoint {
        LeafspanInkNormalizedPoint(
            x: point.x / canvasSize.width,
            y: point.y / canvasSize.height
        )
    }

    public func denormalize(
        _ point: LeafspanInkNormalizedPoint
    ) -> LeafspanInkDocumentPoint {
        LeafspanInkDocumentPoint(
            x: point.x * canvasSize.width,
            y: point.y * canvasSize.height
        )
    }
}

public enum LeafspanInkToolKind: String, Codable, CaseIterable, Hashable, Sendable {
    case pen
    case highlighter
    case eraser
    case lasso
}

public struct LeafspanInkColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(
        red: Double,
        green: Double,
        blue: Double,
        alpha: Double = 1
    ) {
        self.red = min(max(0, red), 1)
        self.green = min(max(0, green), 1)
        self.blue = min(max(0, blue), 1)
        self.alpha = min(max(0, alpha), 1)
    }

    public static let black = LeafspanInkColor(
        red: 0,
        green: 0,
        blue: 0
    )
}

public struct LeafspanInkToolState: Codable, Equatable, Sendable {
    public var kind: LeafspanInkToolKind
    public var color: LeafspanInkColor
    public var width: Double
    public var opacity: Double

    public init(
        kind: LeafspanInkToolKind = .pen,
        color: LeafspanInkColor = .black,
        width: Double = 3,
        opacity: Double = 1
    ) {
        self.kind = kind
        self.color = color
        self.width = max(0.5, width)
        self.opacity = min(max(0, opacity), 1)
    }

    public static let defaultPen = LeafspanInkToolState()
    public static let defaultHighlighter = LeafspanInkToolState(
        kind: .highlighter,
        color: .init(red: 1, green: 0.85, blue: 0.2, alpha: 0.45),
        width: 14,
        opacity: 0.45
    )
}

public enum LeafspanInkPayloadFormat: String, Codable, Hashable, Sendable {
    case pencilKitDrawingV1
}

public struct LeafspanInkPageDescriptor: Codable, Equatable, Sendable {
    public let id: LeafspanInkPageID
    public var coordinateSpace: LeafspanInkCoordinateSpace

    public init(
        id: LeafspanInkPageID,
        coordinateSpace: LeafspanInkCoordinateSpace
    ) {
        self.id = id
        self.coordinateSpace = coordinateSpace
    }
}

public struct LeafspanInkLayerDescriptor: Codable, Equatable, Sendable {
    public let id: LeafspanInkLayerID
    public let pageID: LeafspanInkPageID
    public var payloadFormat: LeafspanInkPayloadFormat
    public var revision: Int

    public init(
        id: LeafspanInkLayerID,
        pageID: LeafspanInkPageID,
        payloadFormat: LeafspanInkPayloadFormat = .pencilKitDrawingV1,
        revision: Int = 0
    ) {
        self.id = id
        self.pageID = pageID
        self.payloadFormat = payloadFormat
        self.revision = max(0, revision)
    }
}

public struct LeafspanInkDocumentDescriptor: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pages: [LeafspanInkPageDescriptor]
    public var layers: [LeafspanInkLayerDescriptor]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        pages: [LeafspanInkPageDescriptor],
        layers: [LeafspanInkLayerDescriptor]
    ) {
        self.schemaVersion = schemaVersion
        self.pages = pages
        self.layers = layers
    }
}

public protocol LeafspanInkLayerStore: Sendable {
    func loadPayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws -> Data?

    func savePayload(
        _ payload: Data,
        for layer: LeafspanInkLayerDescriptor
    ) async throws

    func deletePayload(
        for layer: LeafspanInkLayerDescriptor
    ) async throws
}

public enum LeafspanInkPreviewFormat: String, Codable, Hashable, Sendable {
    case png
    case pdf
}

public protocol LeafspanInkPreviewRendering: Sendable {
    func render(
        payload: Data,
        format: LeafspanInkPayloadFormat,
        page: LeafspanInkPageDescriptor,
        output: LeafspanInkPreviewFormat
    ) async throws -> Data
}

public extension LeafspanInputPolicy {
    static let inkDefault = LeafspanInputPolicy(
        pencilTool: .pen,
        fingerNavigates: true,
        fingerDraws: false,
        keyboardEditsText: false,
        trackpadSelects: true
    )
}
