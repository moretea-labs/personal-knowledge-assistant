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

public enum LeafspanInkCanvasMode: String, Codable, CaseIterable, Hashable, Sendable {
    case paged
    case infinite
}

public enum LeafspanInkPageOrientation: String, Codable, CaseIterable, Hashable, Sendable {
    case portrait
    case landscape
}

public enum LeafspanInkPaperPreset: String, Codable, CaseIterable, Hashable, Sendable {
    case a4
    case a3
    case b5
    case widescreen16x9
    case infinite

    public static var pagedPresets: [LeafspanInkPaperPreset] {
        [.a4, .a3, .b5, .widescreen16x9]
    }

    public func canvasSize(
        orientation: LeafspanInkPageOrientation = .portrait
    ) -> LeafspanInkCanvasSize {
        let base: (Double, Double)
        switch self {
        case .a4:
            base = (840, 1188)
        case .a3:
            base = (1188, 1680)
        case .b5:
            base = (744, 1052)
        case .widescreen16x9:
            return orientation == .portrait
                ? LeafspanInkCanvasSize(width: 810, height: 1440)
                : LeafspanInkCanvasSize(width: 1440, height: 810)
        case .infinite:
            return LeafspanInkCanvasSize(width: 4800, height: 3600)
        }
        if orientation == .landscape {
            return LeafspanInkCanvasSize(width: base.1, height: base.0)
        }
        return LeafspanInkCanvasSize(width: base.0, height: base.1)
    }
}

public enum LeafspanCanvasNodeShape: String, Codable, CaseIterable, Hashable, Sendable {
    case rectangle
    case rounded
    case diamond
    case ellipse
    case text
    case sticky
}

public enum LeafspanCanvasConnectorStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case curved
    case straight
    case dashed
}

public struct LeafspanCanvasNode: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var pageID: LeafspanInkPageID
    public var shape: LeafspanCanvasNodeShape
    public var title: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var fillColorHex: String?
    public var strokeColorHex: String?

    public init(
        id: String = UUID().uuidString,
        pageID: LeafspanInkPageID,
        shape: LeafspanCanvasNodeShape = .rectangle,
        title: String,
        x: Double,
        y: Double,
        width: Double = 160,
        height: Double = 64,
        fillColorHex: String? = nil,
        strokeColorHex: String? = nil
    ) {
        self.id = id
        self.pageID = pageID
        self.shape = shape
        self.title = title
        self.x = x
        self.y = y
        self.width = max(80, width)
        self.height = max(40, height)
        self.fillColorHex = fillColorHex
        self.strokeColorHex = strokeColorHex
    }

    private enum CodingKeys: String, CodingKey {
        case id, pageID, shape, title, x, y, width, height, fillColorHex, strokeColorHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pageID = try c.decode(LeafspanInkPageID.self, forKey: .pageID)
        shape = try c.decode(LeafspanCanvasNodeShape.self, forKey: .shape)
        title = try c.decode(String.self, forKey: .title)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = max(80, try c.decode(Double.self, forKey: .width))
        height = max(40, try c.decode(Double.self, forKey: .height))
        fillColorHex = try c.decodeIfPresent(String.self, forKey: .fillColorHex)
        strokeColorHex = try c.decodeIfPresent(String.self, forKey: .strokeColorHex)
    }
}

public struct LeafspanCanvasConnector: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var pageID: LeafspanInkPageID
    public var fromNodeID: String
    public var toNodeID: String
    public var label: String?
    public var style: LeafspanCanvasConnectorStyle

    public init(
        id: String = UUID().uuidString,
        pageID: LeafspanInkPageID,
        fromNodeID: String,
        toNodeID: String,
        label: String? = nil,
        style: LeafspanCanvasConnectorStyle = .curved
    ) {
        self.id = id
        self.pageID = pageID
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.label = label
        self.style = style
    }

    private enum CodingKeys: String, CodingKey {
        case id, pageID, fromNodeID, toNodeID, label, style
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pageID = try c.decode(LeafspanInkPageID.self, forKey: .pageID)
        fromNodeID = try c.decode(String.self, forKey: .fromNodeID)
        toNodeID = try c.decode(String.self, forKey: .toNodeID)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        style = try c.decodeIfPresent(LeafspanCanvasConnectorStyle.self, forKey: .style) ?? .curved
    }
}

public struct LeafspanInkDocumentDescriptor: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var canvasMode: LeafspanInkCanvasMode
    public var paperPreset: LeafspanInkPaperPreset
    public var orientation: LeafspanInkPageOrientation
    public var pages: [LeafspanInkPageDescriptor]
    public var layers: [LeafspanInkLayerDescriptor]
    public var nodes: [LeafspanCanvasNode]
    public var connectors: [LeafspanCanvasConnector]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        canvasMode: LeafspanInkCanvasMode = .paged,
        paperPreset: LeafspanInkPaperPreset = .a4,
        orientation: LeafspanInkPageOrientation = .portrait,
        pages: [LeafspanInkPageDescriptor],
        layers: [LeafspanInkLayerDescriptor],
        nodes: [LeafspanCanvasNode] = [],
        connectors: [LeafspanCanvasConnector] = []
    ) {
        self.schemaVersion = schemaVersion
        self.canvasMode = canvasMode
        self.paperPreset = paperPreset
        self.orientation = orientation
        self.pages = pages
        self.layers = layers
        self.nodes = nodes
        self.connectors = connectors
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case canvasMode
        case paperPreset
        case orientation
        case pages
        case layers
        case nodes
        case connectors
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        canvasMode = try container.decodeIfPresent(LeafspanInkCanvasMode.self, forKey: .canvasMode) ?? .paged
        paperPreset = try container.decodeIfPresent(LeafspanInkPaperPreset.self, forKey: .paperPreset) ?? .a4
        orientation = try container.decodeIfPresent(LeafspanInkPageOrientation.self, forKey: .orientation) ?? .portrait
        pages = try container.decode([LeafspanInkPageDescriptor].self, forKey: .pages)
        layers = try container.decode([LeafspanInkLayerDescriptor].self, forKey: .layers)
        nodes = try container.decodeIfPresent([LeafspanCanvasNode].self, forKey: .nodes) ?? []
        connectors = try container.decodeIfPresent([LeafspanCanvasConnector].self, forKey: .connectors) ?? []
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
