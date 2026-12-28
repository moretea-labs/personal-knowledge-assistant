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

private func clampUnitInterval(_ value: Double) -> Double {
    guard value.isFinite else {
        if value.isNaN { return 0 }
        return value > 0 ? 1 : 0
    }
    return min(max(0, value), 1)
}

public struct LeafspanInkNormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = clampUnitInterval(x)
        self.y = clampUnitInterval(y)
    }
}

public struct LeafspanInkCanvasSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = max(1, width.isFinite ? width : 1)
        self.height = max(1, height.isFinite ? height : 1)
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
        let safeW = canvasSize.width.isFinite && canvasSize.width > 0 ? canvasSize.width : 1
        let safeH = canvasSize.height.isFinite && canvasSize.height > 0 ? canvasSize.height : 1
        let nx = point.x.isFinite ? point.x / safeW : (point.x.isNaN ? 0 : (point.x > 0 ? 1 : 0))
        let ny = point.y.isFinite ? point.y / safeH : (point.y.isNaN ? 0 : (point.y > 0 ? 1 : 0))
        return LeafspanInkNormalizedPoint(x: nx, y: ny)
    }

    public func denormalize(
        _ point: LeafspanInkNormalizedPoint
    ) -> LeafspanInkDocumentPoint {
        let safeW = canvasSize.width.isFinite && canvasSize.width > 0 ? canvasSize.width : 1
        let safeH = canvasSize.height.isFinite && canvasSize.height > 0 ? canvasSize.height : 1
        let dx = clampUnitInterval(point.x) * safeW
        let dy = clampUnitInterval(point.y) * safeH
        return LeafspanInkDocumentPoint(
            x: dx.isFinite ? dx : 0,
            y: dy.isFinite ? dy : 0
        )
    }
}

public enum LeafspanInkToolKind: String, Codable, CaseIterable, Hashable, Sendable {
    case pen
    case highlighter
    case eraser
    case lasso
}

public enum LeafspanInkBrushStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case ballpoint
    case fountainPen
    case pencil
    case watercolor
    case monoline

    public var systemImage: String {
        switch self {
        case .ballpoint:
            return "pencil.tip"
        case .fountainPen:
            return "paintbrush.pointed"
        case .pencil:
            return "pencil"
        case .watercolor:
            return "drop"
        case .monoline:
            return "line.diagonal"
        }
    }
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
        self.red = clampUnitInterval(red)
        self.green = clampUnitInterval(green)
        self.blue = clampUnitInterval(blue)
        self.alpha = clampUnitInterval(alpha)
    }

    public static let black = LeafspanInkColor(
        red: 0,
        green: 0,
        blue: 0
    )
}

public struct LeafspanInkToolState: Codable, Equatable, Sendable {
    public var kind: LeafspanInkToolKind
    public var brushStyle: LeafspanInkBrushStyle
    public var color: LeafspanInkColor
    public var width: Double
    public var opacity: Double

    enum CodingKeys: String, CodingKey {
        case kind
        case brushStyle
        case color
        case width
        case opacity
    }

    public init(
        kind: LeafspanInkToolKind = .pen,
        brushStyle: LeafspanInkBrushStyle = .ballpoint,
        color: LeafspanInkColor = .black,
        width: Double = 3,
        opacity: Double = 1
    ) {
        self.kind = kind
        self.brushStyle = brushStyle
        self.color = color
        self.width = max(0.5, width.isFinite ? width : 3)
        self.opacity = clampUnitInterval(opacity)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(LeafspanInkToolKind.self, forKey: .kind)
        let brushStyle = try container.decodeIfPresent(LeafspanInkBrushStyle.self, forKey: .brushStyle) ?? .ballpoint
        let color = try container.decode(LeafspanInkColor.self, forKey: .color)
        let width = try container.decode(Double.self, forKey: .width)
        let opacity = try container.decode(Double.self, forKey: .opacity)
        self.init(kind: kind, brushStyle: brushStyle, color: color, width: width, opacity: opacity)
    }

    public static let defaultPen = LeafspanInkToolState()
    public static let defaultHighlighter = LeafspanInkToolState(
        kind: .highlighter,
        brushStyle: .ballpoint,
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
    /// Optional per-page paper template override. When `nil`, the document's `paperTemplate` applies.
    public var paperTemplate: LeafspanInkPaperTemplate?

    public init(
        id: LeafspanInkPageID,
        coordinateSpace: LeafspanInkCoordinateSpace,
        paperTemplate: LeafspanInkPaperTemplate? = nil
    ) {
        self.id = id
        self.coordinateSpace = coordinateSpace
        self.paperTemplate = paperTemplate
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case coordinateSpace
        case paperTemplate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(LeafspanInkPageID.self, forKey: .id)
        coordinateSpace = try container.decode(LeafspanInkCoordinateSpace.self, forKey: .coordinateSpace)
        paperTemplate = try container.decodeIfPresent(LeafspanInkPaperTemplate.self, forKey: .paperTemplate)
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

public enum LeafspanInkPaperTemplate: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case dotGrid
    case lined
    case grid
    case cornell
    case blank

    public var id: String { rawValue }
}

public enum LeafspanInkPaperColorStyle: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case theme
    case ivory
    case white
    case coolGray
    case dark

    public var id: String { rawValue }
}

public enum LeafspanNotebookCoverStyle: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case none
    case linenForest
    case linenNavy
    case linenBurgundy
    case minimalSlate
    case minimalCream
    case colorblockTerracotta
    case colorblockSage
    case kraft

    public var id: String { rawValue }

    public var isHardcover: Bool {
        self != .none
    }
}

public enum LeafspanCanvasNodeShape: String, Codable, CaseIterable, Hashable, Sendable {
    case rectangle
    case rounded
    case diamond
    case ellipse
    case parallelogram
    case database
    case document
    case subprocess
    case hexagon
    case text
    case sticky
}

/// Whole-diagram visual style presets applied across all nodes and connectors.
public enum LeafspanDiagramThemePreset: String, Codable, CaseIterable, Hashable, Sendable {
    case sketch
    case modern
    case blueprint
    case colorful
}

public enum LeafspanCanvasConnectorStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case curved
    case elbow
    case straight
    case dashed
}

public enum LeafspanCanvasFillStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case hachure
    case crossHatch
    case solid
}

public enum LeafspanCanvasFontFamily: String, Codable, CaseIterable, Hashable, Sendable {
    case handwritten
    case sans
    case code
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
    public var fillStyle: LeafspanCanvasFillStyle?
    public var fontFamily: LeafspanCanvasFontFamily?
    public var roughness: Double?

    public var effectiveFillStyle: LeafspanCanvasFillStyle {
        if let fillStyle { return fillStyle }
        switch shape {
        case .sticky, .text:
            return .solid
        case .rectangle, .rounded, .diamond, .ellipse, .parallelogram, .database, .document, .subprocess, .hexagon:
            return .hachure
        }
    }

    public var effectiveFontFamily: LeafspanCanvasFontFamily {
        fontFamily ?? .handwritten
    }

    public var effectiveRoughness: Double {
        guard let roughness, roughness.isFinite else { return 1.0 }
        return max(0, min(2.0, roughness))
    }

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
        strokeColorHex: String? = nil,
        fillStyle: LeafspanCanvasFillStyle? = nil,
        fontFamily: LeafspanCanvasFontFamily? = nil,
        roughness: Double? = nil
    ) {
        self.id = id
        self.pageID = pageID
        self.shape = shape
        self.title = title
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = max(80, width.isFinite ? width : 160)
        self.height = max(40, height.isFinite ? height : 64)
        self.fillColorHex = fillColorHex
        self.strokeColorHex = strokeColorHex
        self.fillStyle = fillStyle
        self.fontFamily = fontFamily
        self.roughness = roughness.flatMap { $0.isFinite ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey {
        case id, pageID, shape, title, x, y, width, height, fillColorHex, strokeColorHex, fillStyle, fontFamily, roughness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pageID = try c.decode(LeafspanInkPageID.self, forKey: .pageID)
        shape = try c.decode(LeafspanCanvasNodeShape.self, forKey: .shape)
        title = try c.decode(String.self, forKey: .title)
        let decodedX = try c.decode(Double.self, forKey: .x)
        let decodedY = try c.decode(Double.self, forKey: .y)
        let decodedW = try c.decode(Double.self, forKey: .width)
        let decodedH = try c.decode(Double.self, forKey: .height)
        x = decodedX.isFinite ? decodedX : 0
        y = decodedY.isFinite ? decodedY : 0
        width = max(80, decodedW.isFinite ? decodedW : 160)
        height = max(40, decodedH.isFinite ? decodedH : 64)
        fillColorHex = try c.decodeIfPresent(String.self, forKey: .fillColorHex)
        strokeColorHex = try c.decodeIfPresent(String.self, forKey: .strokeColorHex)
        fillStyle = try c.decodeIfPresent(LeafspanCanvasFillStyle.self, forKey: .fillStyle)
        fontFamily = try c.decodeIfPresent(LeafspanCanvasFontFamily.self, forKey: .fontFamily)
        roughness = (try c.decodeIfPresent(Double.self, forKey: .roughness)).flatMap { $0.isFinite ? $0 : nil }
    }
}

public struct LeafspanCanvasConnector: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var pageID: LeafspanInkPageID
    public var fromNodeID: String
    public var toNodeID: String
    public var label: String?
    public var style: LeafspanCanvasConnectorStyle
    public var fontFamily: LeafspanCanvasFontFamily?

    public var effectiveFontFamily: LeafspanCanvasFontFamily {
        fontFamily ?? .handwritten
    }

    public init(
        id: String = UUID().uuidString,
        pageID: LeafspanInkPageID,
        fromNodeID: String,
        toNodeID: String,
        label: String? = nil,
        style: LeafspanCanvasConnectorStyle = .curved,
        fontFamily: LeafspanCanvasFontFamily? = nil
    ) {
        self.id = id
        self.pageID = pageID
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.label = label
        self.style = style
        self.fontFamily = fontFamily
    }

    private enum CodingKeys: String, CodingKey {
        case id, pageID, fromNodeID, toNodeID, label, style, fontFamily
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pageID = try c.decode(LeafspanInkPageID.self, forKey: .pageID)
        fromNodeID = try c.decode(String.self, forKey: .fromNodeID)
        toNodeID = try c.decode(String.self, forKey: .toNodeID)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        style = try c.decodeIfPresent(LeafspanCanvasConnectorStyle.self, forKey: .style) ?? .curved
        fontFamily = try c.decodeIfPresent(LeafspanCanvasFontFamily.self, forKey: .fontFamily)
    }
}

public struct LeafspanInkDocumentDescriptor: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var canvasMode: LeafspanInkCanvasMode
    public var paperPreset: LeafspanInkPaperPreset
    public var orientation: LeafspanInkPageOrientation
    public var paperTemplate: LeafspanInkPaperTemplate
    public var paperColorStyle: LeafspanInkPaperColorStyle
    /// Optional display name for a custom PDF background template bundled at `templates/background.pdf`.
    public var customPaperTemplateName: String?
    /// Optional notebook cover style for library shelf presentation. `nil` or `.none` shows the live page thumbnail.
    public var coverStyle: LeafspanNotebookCoverStyle?
    public var pages: [LeafspanInkPageDescriptor]
    public var layers: [LeafspanInkLayerDescriptor]
    public var nodes: [LeafspanCanvasNode]
    public var connectors: [LeafspanCanvasConnector]
    public var recognizedTextByPage: [String: String]
    public var ocrSourceHashesByPage: [String: String]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        canvasMode: LeafspanInkCanvasMode = .paged,
        paperPreset: LeafspanInkPaperPreset = .a4,
        orientation: LeafspanInkPageOrientation = .portrait,
        paperTemplate: LeafspanInkPaperTemplate = .dotGrid,
        paperColorStyle: LeafspanInkPaperColorStyle = .theme,
        customPaperTemplateName: String? = nil,
        coverStyle: LeafspanNotebookCoverStyle? = nil,
        pages: [LeafspanInkPageDescriptor],
        layers: [LeafspanInkLayerDescriptor],
        nodes: [LeafspanCanvasNode] = [],
        connectors: [LeafspanCanvasConnector] = [],
        recognizedTextByPage: [String: String] = [:],
        ocrSourceHashesByPage: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.canvasMode = canvasMode
        self.paperPreset = paperPreset
        self.orientation = orientation
        self.paperTemplate = paperTemplate
        self.paperColorStyle = paperColorStyle
        self.customPaperTemplateName = customPaperTemplateName
        self.coverStyle = coverStyle
        self.pages = pages
        self.layers = layers
        self.nodes = nodes
        self.connectors = connectors
        self.recognizedTextByPage = recognizedTextByPage
        self.ocrSourceHashesByPage = ocrSourceHashesByPage
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case canvasMode
        case paperPreset
        case orientation
        case paperTemplate
        case paperColorStyle
        case customPaperTemplateName
        case coverStyle
        case pages
        case layers
        case nodes
        case connectors
        case recognizedTextByPage
        case ocrSourceHashesByPage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        canvasMode = try container.decodeIfPresent(LeafspanInkCanvasMode.self, forKey: .canvasMode) ?? .paged
        paperPreset = try container.decodeIfPresent(LeafspanInkPaperPreset.self, forKey: .paperPreset) ?? .a4
        orientation = try container.decodeIfPresent(LeafspanInkPageOrientation.self, forKey: .orientation) ?? .portrait
        paperTemplate = try container.decodeIfPresent(LeafspanInkPaperTemplate.self, forKey: .paperTemplate) ?? .dotGrid
        paperColorStyle = try container.decodeIfPresent(LeafspanInkPaperColorStyle.self, forKey: .paperColorStyle) ?? .theme
        customPaperTemplateName = try container.decodeIfPresent(String.self, forKey: .customPaperTemplateName)
        coverStyle = try container.decodeIfPresent(LeafspanNotebookCoverStyle.self, forKey: .coverStyle)
        pages = try container.decode([LeafspanInkPageDescriptor].self, forKey: .pages)
        layers = try container.decode([LeafspanInkLayerDescriptor].self, forKey: .layers)
        nodes = try container.decodeIfPresent([LeafspanCanvasNode].self, forKey: .nodes) ?? []
        connectors = try container.decodeIfPresent([LeafspanCanvasConnector].self, forKey: .connectors) ?? []
        recognizedTextByPage = try container.decodeIfPresent([String: String].self, forKey: .recognizedTextByPage) ?? [:]
        ocrSourceHashesByPage = try container.decodeIfPresent([String: String].self, forKey: .ocrSourceHashesByPage) ?? [:]
    }

    /// Resolves the effective paper template for a specific page, falling back to the document default.
    public func effectivePaperTemplate(for page: LeafspanInkPageDescriptor) -> LeafspanInkPaperTemplate {
        page.paperTemplate ?? paperTemplate
    }

    /// Fast deterministic FNV-1a 64-bit fingerprint for incremental per-page OCR indexing.
    public static func ocrPayloadFingerprint(for data: Data) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    /// Returns true when a page's ink payload changed since the last recorded OCR fingerprint.
    public func needsOCRUpdate(forPageID pageID: String, payload: Data) -> Bool {
        if payload.isEmpty {
            let hadText = !(recognizedTextByPage[pageID]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hadHash = ocrSourceHashesByPage[pageID] != nil
            return hadText || hadHash
        }
        return ocrSourceHashesByPage[pageID] != Self.ocrPayloadFingerprint(for: payload)
    }

    /// Searchable text enriched with `[Page N]` markers so global search and Quick Open
    /// can extract the matched 1-based page number directly from hit snippets.
    public var pageAwareSearchableText: String {
        var parts: [String] = []
        for node in nodes {
            let trimmed = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        for connector in connectors {
            if let label = connector.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                parts.append(label)
            }
        }
        var seenPages: Set<String> = []
        for (index, page) in pages.enumerated() {
            let key = page.id.rawValue
            seenPages.insert(key)
            if let text = recognizedTextByPage[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                parts.append("[Page \(index + 1)] \(text)")
            }
        }
        for (key, value) in recognizedTextByPage where !seenPages.contains(key) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        return parts.joined(separator: "\n")
    }

    public var searchableText: String {
        var parts: [String] = []
        for node in nodes {
            let trimmed = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        for connector in connectors {
            if let label = connector.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                parts.append(label)
            }
        }
        var seenPages: Set<String> = []
        for page in pages {
            let key = page.id.rawValue
            seenPages.insert(key)
            if let text = recognizedTextByPage[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                parts.append(text)
            }
        }
        for (key, value) in recognizedTextByPage where !seenPages.contains(key) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(trimmed) }
        }
        return parts.joined(separator: "\n")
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

public extension LeafspanInkDocumentDescriptor {
    /// Builds canonical Markdown linking a `.leafnote` page with OCR text.
    static func linkedOCRMarkdown(
        noteTitleBase: String,
        leafnoteFilename: String,
        pageIndex: Int,
        recognizedText: String
    ) -> String {
        let cleaned = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pageNumber: Int
        if pageIndex < 0 {
            pageNumber = 1
        } else if pageIndex == Int.max {
            pageNumber = Int.max
        } else {
            pageNumber = pageIndex + 1
        }
        let pageRef = "#page-\(pageNumber)"
        return "# \(noteTitleBase)\n\n![[\(leafnoteFilename)\(pageRef)]]\n\n\(cleaned)\n"
    }
}

/// Bounded snapshot undo stack used by canvas-based annotation views.
public struct LeafspanSnapshotUndoHistory<Snapshot: Equatable>: Equatable {
    public private(set) var snapshots: [Snapshot] = []
    public let maxEntries: Int

    public init(maxEntries: Int = 25) {
        self.maxEntries = max(1, maxEntries)
    }

    public var isEmpty: Bool { snapshots.isEmpty }

    public mutating func recordPrevious(_ previous: Snapshot, current: Snapshot) {
        guard previous != current else { return }
        snapshots.append(previous)
        if snapshots.count > maxEntries {
            snapshots.removeFirst(snapshots.count - maxEntries)
        }
    }

    public mutating func popUndo(from current: Snapshot, emptyFallback: Snapshot) -> Snapshot? {
        if let previous = snapshots.popLast() {
            return previous
        }
        if current != emptyFallback {
            return emptyFallback
        }
        return nil
    }

    public mutating func reset() {
        snapshots.removeAll()
    }
}

extension LeafspanSnapshotUndoHistory: Sendable where Snapshot: Sendable {}

/// A saved favorite brush preset combining tool kind, nib style, palette swatch index, and width tier.
/// Storing `swatchIndex` rather than raw RGB ensures ink presets automatically adapt across Light and Dark themes.
public struct LeafspanInkBrushPreset: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: LeafspanInkToolKind
    public var brushStyle: LeafspanInkBrushStyle
    public var swatchIndex: Int
    public var widthTier: Int

    public static let maxPresets = 6
    public static let validSwatchRange = 0...5
    public static let validWidthRange = 0...2

    public init(
        id: String,
        kind: LeafspanInkToolKind,
        brushStyle: LeafspanInkBrushStyle = .ballpoint,
        swatchIndex: Int,
        widthTier: Int
    ) {
        self.id = id
        self.kind = kind == .highlighter ? .highlighter : .pen
        self.brushStyle = self.kind == .highlighter ? .monoline : brushStyle
        self.swatchIndex = min(max(swatchIndex, Self.validSwatchRange.lowerBound), Self.validSwatchRange.upperBound)
        self.widthTier = min(max(widthTier, Self.validWidthRange.lowerBound), Self.validWidthRange.upperBound)
    }

    public static let defaultPresets: [LeafspanInkBrushPreset] = [
        LeafspanInkBrushPreset(
            id: "preset-default-fountain-ink",
            kind: .pen,
            brushStyle: .fountainPen,
            swatchIndex: 0,
            widthTier: 0
        ),
        LeafspanInkBrushPreset(
            id: "preset-default-ballpoint-blue",
            kind: .pen,
            brushStyle: .ballpoint,
            swatchIndex: 1,
            widthTier: 1
        ),
        LeafspanInkBrushPreset(
            id: "preset-default-highlighter-amber",
            kind: .highlighter,
            brushStyle: .monoline,
            swatchIndex: 3,
            widthTier: 2
        ),
    ]

    public func matches(
        kind: LeafspanInkToolKind,
        brushStyle: LeafspanInkBrushStyle,
        swatchIndex: Int,
        widthTier: Int
    ) -> Bool {
        guard kind == .pen || kind == .highlighter else { return false }
        let normalizedBrush: LeafspanInkBrushStyle = kind == .highlighter ? .monoline : brushStyle
        return self.kind == kind
            && self.brushStyle == normalizedBrush
            && self.swatchIndex == swatchIndex
            && self.widthTier == widthTier
    }
}

public enum LeafspanInkBrushPresetStore {
    public struct SaveResult: Equatable, Sendable {
        public let presets: [LeafspanInkBrushPreset]
        public let added: LeafspanInkBrushPreset?
        public let wasDuplicate: Bool
        public let reachedLimit: Bool
    }

    public static func decode(from data: Data?) -> [LeafspanInkBrushPreset] {
        guard let data, !data.isEmpty,
              let decoded = try? JSONDecoder().decode([LeafspanInkBrushPreset].self, from: data) else {
            return LeafspanInkBrushPreset.defaultPresets
        }
        return normalize(decoded)
    }

    public static func encode(_ presets: [LeafspanInkBrushPreset]) -> Data? {
        try? JSONEncoder().encode(normalize(presets))
    }

    public static func normalize(_ presets: [LeafspanInkBrushPreset]) -> [LeafspanInkBrushPreset] {
        var result: [LeafspanInkBrushPreset] = []
        result.reserveCapacity(min(presets.count, LeafspanInkBrushPreset.maxPresets))
        for raw in presets {
            let clamped = LeafspanInkBrushPreset(
                id: raw.id.isEmpty ? UUID().uuidString : raw.id,
                kind: raw.kind,
                brushStyle: raw.brushStyle,
                swatchIndex: raw.swatchIndex,
                widthTier: raw.widthTier
            )
            let isDup = result.contains {
                $0.matches(
                    kind: clamped.kind,
                    brushStyle: clamped.brushStyle,
                    swatchIndex: clamped.swatchIndex,
                    widthTier: clamped.widthTier
                )
            }
            if !isDup {
                result.append(clamped)
            }
            if result.count >= LeafspanInkBrushPreset.maxPresets {
                break
            }
        }
        return result
    }

    public static func saveCurrent(
        kind: LeafspanInkToolKind,
        brushStyle: LeafspanInkBrushStyle,
        swatchIndex: Int,
        widthTier: Int,
        into presets: [LeafspanInkBrushPreset],
        idProvider: () -> String = { "preset-\(UUID().uuidString.lowercased())" }
    ) -> SaveResult {
        guard kind == .pen || kind == .highlighter else {
            return SaveResult(presets: presets, added: nil, wasDuplicate: false, reachedLimit: false)
        }
        let normalizedBrush: LeafspanInkBrushStyle = kind == .highlighter ? .monoline : brushStyle
        let clampedSwatch = min(max(swatchIndex, LeafspanInkBrushPreset.validSwatchRange.lowerBound), LeafspanInkBrushPreset.validSwatchRange.upperBound)
        let clampedWidth = min(max(widthTier, LeafspanInkBrushPreset.validWidthRange.lowerBound), LeafspanInkBrushPreset.validWidthRange.upperBound)

        if presets.contains(where: {
            $0.matches(kind: kind, brushStyle: normalizedBrush, swatchIndex: clampedSwatch, widthTier: clampedWidth)
        }) {
            return SaveResult(presets: presets, added: nil, wasDuplicate: true, reachedLimit: false)
        }

        if presets.count >= LeafspanInkBrushPreset.maxPresets {
            return SaveResult(presets: presets, added: nil, wasDuplicate: false, reachedLimit: true)
        }

        let created = LeafspanInkBrushPreset(
            id: idProvider(),
            kind: kind,
            brushStyle: normalizedBrush,
            swatchIndex: clampedSwatch,
            widthTier: clampedWidth
        )
        var updated = presets
        updated.append(created)
        return SaveResult(presets: updated, added: created, wasDuplicate: false, reachedLimit: false)
    }

    public static func remove(id: String, from presets: [LeafspanInkBrushPreset]) -> [LeafspanInkBrushPreset] {
        presets.filter { $0.id != id }
    }
}
