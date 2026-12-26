import CoreGraphics
import CoreText
import Foundation
import SwiftUI

// MARK: - Cross-Platform Excalidraw Handwritten Font Stack (iOS + macOS)

public enum LeafspanSketchFont {
    private final class Cache: @unchecked Sendable {
        static let shared = Cache()

        let lock = NSLock()
        var didResolveHandwritten = false
        var latinRegularName: String?
        var latinBoldName: String?
        var cjkRegularNames: [String] = []
        var cjkBoldNames: [String] = []

        let ctFontCache: NSCache<NSString, AnyObject> = {
            let c = NSCache<NSString, AnyObject>()
            c.countLimit = 128
            return c
        }()
    }

    private static func clampedFontSize(_ size: CGFloat) -> CGFloat {
        if size.isFinite {
            return min(512, max(6, size))
        }
        return size == .infinity ? 512 : 6
    }

    public static func ctFont(
        for family: LeafspanCanvasFontFamily,
        size: CGFloat,
        bold: Bool = false
    ) -> CTFont {
        let clampedSize = clampedFontSize(size)
        let halfPt = Int((clampedSize * 2).rounded())
        let key = "\(family.rawValue)|\(halfPt)|\(bold ? 1 : 0)" as NSString
        if let hit = Cache.shared.ctFontCache.object(forKey: key) {
            return hit as! CTFont
        }

        let quantizedSize = CGFloat(halfPt) / 2.0
        let built: CTFont
        switch family {
        case .handwritten:
            built = handwrittenCTFont(size: quantizedSize, bold: bold)
        case .sans:
            built = CTFontCreateUIFontForLanguage(
                .system,
                quantizedSize,
                nil
            ) ?? CTFontCreateWithName("HelveticaNeue" as CFString, quantizedSize, nil)
        case .code:
            let name = bold ? "Menlo-Bold" : "Menlo-Regular"
            built = CTFontCreateWithName(name as CFString, quantizedSize, nil)
        }
        Cache.shared.ctFontCache.setObject(built, forKey: key)
        return built
    }

    public static func swiftUIFont(
        for family: LeafspanCanvasFontFamily,
        size: CGFloat,
        bold: Bool = false
    ) -> Font {
        switch family {
        case .handwritten:
            return Font(ctFont(for: .handwritten, size: size, bold: bold))
        case .sans:
            return .system(size: clampedFontSize(size), weight: bold ? .semibold : .medium)
        case .code:
            return Font(ctFont(for: .code, size: size, bold: bold))
        }
    }

    public static func measureText(
        _ text: String,
        font: CTFont,
        maxWidth: CGFloat
    ) -> CGSize {
        let attr: [NSAttributedString.Key: Any] = [
            kCTFontAttributeName as NSAttributedString.Key: font
        ]
        let attrStr = NSAttributedString(string: text, attributes: attr)
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr as CFAttributedString)
        let clampedMaxWidth: CGFloat
        if maxWidth.isFinite {
            clampedMaxWidth = min(10_000, max(20, maxWidth))
        } else {
            clampedMaxWidth = maxWidth == .infinity ? 10_000 : 20
        }
        let fitSize = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrStr.length),
            nil,
            CGSize(width: clampedMaxWidth, height: 2000),
            nil
        )
        return CGSize(width: ceil(fitSize.width), height: ceil(fitSize.height))
    }

    private static func firstAvailableFontName(from candidates: [String]) -> String? {
        for name in candidates {
            let desc = CTFontDescriptorCreateWithNameAndSize(name as CFString, 14)
            if let matched = CTFontDescriptorCreateMatchingFontDescriptors(desc, nil) as? [CTFontDescriptor],
               !matched.isEmpty {
                return name
            }
        }
        return nil
    }

    private static func availableFontNames(from candidates: [String]) -> [String] {
        candidates.filter { name in
            let desc = CTFontDescriptorCreateWithNameAndSize(name as CFString, 14)
            guard let matched = CTFontDescriptorCreateMatchingFontDescriptors(desc, nil) as? [CTFontDescriptor] else {
                return false
            }
            return !matched.isEmpty
        }
    }

    private static func ensureResolvedHandwrittenNames() -> (latinRegular: String?, latinBold: String?, cjkRegular: [String], cjkBold: [String]) {
        let cache = Cache.shared
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if !cache.didResolveHandwritten {
            cache.latinRegularName = firstAvailableFontName(from: [
                "ChalkboardSE-Regular", "Chalkboard", "Noteworthy-Light", "MarkerFelt-Thin"
            ])
            cache.latinBoldName = firstAvailableFontName(from: [
                "ChalkboardSE-Bold", "Chalkboard-Bold", "Noteworthy-Bold", "MarkerFelt-Wide"
            ])
            cache.cjkRegularNames = availableFontNames(from: [
                "STKaitiSC-Regular", "Kaiti SC", "STKaiTi-TC-Regular", "PingFangSC-Regular"
            ])
            cache.cjkBoldNames = availableFontNames(from: [
                "STKaitiSC-Bold", "Kaiti SC Bold", "STKaiTi-TC-Bold", "STKaitiSC-Regular", "PingFangSC-Medium"
            ])
            cache.didResolveHandwritten = true
        }
        return (cache.latinRegularName, cache.latinBoldName, cache.cjkRegularNames, cache.cjkBoldNames)
    }

    private static func handwrittenCTFont(size: CGFloat, bold: Bool) -> CTFont {
        let resolved = ensureResolvedHandwrittenNames()
        let latinName = bold ? resolved.latinBold : resolved.latinRegular
        let baseFont: CTFont = latinName.map { CTFontCreateWithName($0 as CFString, size, nil) }
            ?? (CTFontCreateUIFontForLanguage(.system, size, nil)
                ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil))

        let cjkNames = bold ? resolved.cjkBold : resolved.cjkRegular
        guard !cjkNames.isEmpty else {
            return baseFont
        }
        let cascadeDescriptors = cjkNames.map {
            CTFontDescriptorCreateWithNameAndSize($0 as CFString, size)
        }
        let attrs: [CFString: Any] = [
            kCTFontCascadeListAttribute: cascadeDescriptors as CFArray
        ]
        let mergedDesc = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        return CTFontCreateCopyWithAttributes(baseFont, size, nil, mergedDesc)
    }
}

// MARK: - Shared SwiftUI Excalidraw Shapes (iOS + macOS)

public struct LeafspanSketchOutlineShape: Shape {
    public let shape: LeafspanCanvasNodeShape
    public let seed: String
    public let pass: Int
    public let roughness: CGFloat

    public init(shape: LeafspanCanvasNodeShape, seed: String, pass: Int, roughness: CGFloat = 1.0) {
        self.shape = shape
        self.seed = seed
        self.pass = pass
        self.roughness = roughness
    }

    public func path(in rect: CGRect) -> Path {
        let passes = LeafspanSketchGeometry.cachedShapeCGPaths(for: shape, in: rect, seed: seed, roughness: roughness)
        guard passes.indices.contains(pass) else { return Path() }
        return Path(passes[pass])
    }
}

public struct LeafspanSketchHachureShape: Shape {
    public let shape: LeafspanCanvasNodeShape
    public let seed: String
    public let crossHatch: Bool
    public let roughness: CGFloat

    public init(shape: LeafspanCanvasNodeShape, seed: String, crossHatch: Bool = false, roughness: CGFloat = 1.0) {
        self.shape = shape
        self.seed = seed
        self.crossHatch = crossHatch
        self.roughness = roughness
    }

    public func path(in rect: CGRect) -> Path {
        let hatch = LeafspanSketchGeometry.cachedHachureCGPath(
            for: shape,
            in: rect,
            seed: seed,
            crossHatch: crossHatch,
            roughness: roughness
        )
        return Path(hatch)
    }
}

private func isValidShapeRect(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite
        && rect.origin.y.isFinite
        && rect.size.width.isFinite
        && rect.size.height.isFinite
        && rect.maxX.isFinite
        && rect.maxY.isFinite
        && rect.size.width > 0
        && rect.size.height > 0
}

public struct LeafspanDiamondShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        guard isValidShapeRect(rect) else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

public struct LeafspanParallelogramShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        guard isValidShapeRect(rect) else { return Path() }
        let slant = min(22, rect.width * 0.16)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + slant, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - slant, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

public struct LeafspanHexagonShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        guard isValidShapeRect(rect) else { return Path() }
        let notch = min(20, rect.width * 0.15)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + notch, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + notch, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

public struct LeafspanDatabaseShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        guard isValidShapeRect(rect) else { return Path() }
        let ry = min(11, rect.height * 0.16)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + ry))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + ry),
            control1: CGPoint(x: rect.minX, y: rect.minY - ry * 0.35),
            control2: CGPoint(x: rect.maxX, y: rect.minY - ry * 0.35)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - ry))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - ry),
            control1: CGPoint(x: rect.maxX, y: rect.maxY + ry * 0.35),
            control2: CGPoint(x: rect.minX, y: rect.maxY + ry * 0.35)
        )
        path.closeSubpath()
        return path
    }
}

public struct LeafspanDocumentShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        guard isValidShapeRect(rect) else { return Path() }
        let wave = min(10, rect.height * 0.16)
        let r = min(8, rect.width * 0.08)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - wave))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - wave * 0.4),
            control1: CGPoint(x: rect.minX + rect.width * 0.65, y: rect.maxY - wave * 2.1),
            control2: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY + wave * 0.9)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Cross-Platform CoreGraphics Diagram Renderer (PNG/PDF Export + Thumbnails)

public enum LeafspanSketchCGContextRenderer {
    private static func cgColor(fromHex hex: String?) -> CGColor? {
        guard let rgb = LeafspanDiagramPalette.parseHexRGB(hex) else { return nil }
        return CGColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
    }

    private struct DiagramRenderPalette {
        let defaultInk = CGColor(red: 0.12, green: 0.14, blue: 0.17, alpha: 1.0)
        let defaultAccent = CGColor(red: 0.18, green: 0.36, blue: 0.58, alpha: 1.0)
        let stickyDefaultFill = CGColor(red: 1.0, green: 0.96, blue: 0.72, alpha: 1.0)
        let stickyDefaultStroke = CGColor(red: 0.90, green: 0.55, blue: 0.12, alpha: 0.65)
        let whiteColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    }

    private struct DiagramRenderTransform {
        let scale: CGFloat
        let originOffset: CGPoint
        let compactThumbnail: Bool

        func mapPoint(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: originOffset.x + pt.x * scale, y: originOffset.y + pt.y * scale)
        }
    }

    public static func drawDiagram(
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector],
        in context: CGContext,
        scale: CGFloat = 1.0,
        originOffset: CGPoint = .zero,
        compactThumbnail: Bool = false
    ) {
        guard scale.isFinite, scale > 0, originOffset.x.isFinite, originOffset.y.isFinite else { return }
        let nodesByID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let palette = DiagramRenderPalette()
        let transform = DiagramRenderTransform(
            scale: scale,
            originOffset: originOffset,
            compactThumbnail: compactThumbnail
        )

        for conn in connectors {
            drawConnector(conn, nodesByID: nodesByID, in: context, transform: transform, palette: palette)
        }

        for node in nodes {
            drawNode(node, in: context, transform: transform, palette: palette)
        }
    }

    private static func drawConnector(
        _ conn: LeafspanCanvasConnector,
        nodesByID: [String: LeafspanCanvasNode],
        in context: CGContext,
        transform: DiagramRenderTransform,
        palette: DiagramRenderPalette
    ) {
        guard let from = nodesByID[conn.fromNodeID],
              let to = nodesByID[conn.toNodeID],
              from.x.isFinite, from.y.isFinite, from.width.isFinite, from.height.isFinite,
              to.x.isFinite, to.y.isFinite, to.width.isFinite, to.height.isFinite else { return }
        let c1 = transform.mapPoint(CGPoint(x: from.x, y: from.y))
        let c2 = transform.mapPoint(CGPoint(x: to.x, y: to.y))
        let s1 = CGSize(
            width: max(18, CGFloat(from.width) * transform.scale),
            height: max(12, CGFloat(from.height) * transform.scale)
        )
        let s2 = CGSize(
            width: max(18, CGFloat(to.width) * transform.scale),
            height: max(12, CGFloat(to.height) * transform.scale)
        )
        guard c1.x.isFinite, c1.y.isFinite,
              c2.x.isFinite, c2.y.isFinite,
              s1.width.isFinite, s1.height.isFinite,
              s2.width.isFinite, s2.height.isFinite else { return }

        let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
        let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
        guard start.x.isFinite, start.y.isFinite,
              end.x.isFinite, end.y.isFinite else { return }
        let sketch = LeafspanSketchGeometry.connectorSketch(
            from: start,
            to: end,
            style: conn.style,
            seed: conn.id,
            roughness: transform.compactThumbnail ? 0.65 : 1.0,
            arrowLength: transform.compactThumbnail ? 6.5 : 11.5
        )

        context.saveGState()
        context.setStrokeColor(palette.defaultInk.copy(alpha: 0.82) ?? palette.defaultInk)
        context.setLineWidth(transform.compactThumbnail ? 1.2 : 2.0)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if conn.style == .dashed {
            let dash: [CGFloat] = transform.compactThumbnail ? [4, 3] : [7, 5]
            context.setLineDash(phase: 0, lengths: dash)
        }
        context.addPath(sketch.curve.cgPath())
        context.strokePath()

        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(palette.defaultInk)
        context.addPath(sketch.arrowhead.cgPath())
        context.strokePath()
        context.restoreGState()

        if !transform.compactThumbnail,
           let rawLabel = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawLabel.isEmpty {
            drawConnectorLabel(
                rawLabel,
                from: start,
                to: end,
                fontFamily: conn.effectiveFontFamily,
                in: context,
                palette: palette
            )
        }
    }

    private static func drawConnectorLabel(
        _ rawLabel: String,
        from start: CGPoint,
        to end: CGPoint,
        fontFamily: LeafspanCanvasFontFamily,
        in context: CGContext,
        palette: DiagramRenderPalette
    ) {
        let mid = CGPoint(x: start.x + (end.x - start.x) / 2, y: start.y + (end.y - start.y) / 2)
        guard mid.x.isFinite, mid.y.isFinite else { return }
        let labelFont = LeafspanSketchFont.ctFont(for: fontFamily, size: 12.5, bold: false)
        let textSize = LeafspanSketchFont.measureText(rawLabel, font: labelFont, maxWidth: 200)
        guard textSize.width.isFinite, textSize.height.isFinite else { return }
        let pillRect = CGRect(
            x: mid.x - textSize.width / 2 - 7,
            y: mid.y - textSize.height / 2 - 3,
            width: textSize.width + 14,
            height: textSize.height + 6
        )
        guard pillRect.origin.x.isFinite, pillRect.origin.y.isFinite,
              pillRect.maxX.isFinite, pillRect.maxY.isFinite else { return }
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        context.saveGState()
        context.setFillColor(palette.whiteColor.copy(alpha: 0.95) ?? palette.whiteColor)
        context.addPath(pillPath)
        context.fillPath()
        context.setStrokeColor(CGColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 1.0))
        context.setLineWidth(0.8)
        context.addPath(pillPath)
        context.strokePath()
        context.restoreGState()

        drawCenteredText(
            rawLabel,
            font: labelFont,
            color: palette.defaultInk,
            in: pillRect.insetBy(dx: 7, dy: 3),
            alignment: .center,
            context: context
        )
    }

    private static func drawNode(
        _ node: LeafspanCanvasNode,
        in context: CGContext,
        transform: DiagramRenderTransform,
        palette: DiagramRenderPalette
    ) {
        guard node.x.isFinite, node.y.isFinite, node.width.isFinite, node.height.isFinite else { return }
        let center = transform.mapPoint(CGPoint(x: node.x, y: node.y))
        let w = max(transform.compactThumbnail ? 22 : 60, CGFloat(node.width) * transform.scale)
        let h = max(transform.compactThumbnail ? 14 : 36, CGFloat(node.height) * transform.scale)
        let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        guard center.x.isFinite, center.y.isFinite,
              w.isFinite, h.isFinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.width > 0, rect.height > 0 else { return }
        let customFill = cgColor(fromHex: node.fillColorHex)
        let customStroke = cgColor(fromHex: node.strokeColorHex)
        let strokeColor = customStroke ?? (node.shape == .sticky ? palette.stickyDefaultStroke : palette.defaultInk)
        let roughness = CGFloat(node.effectiveRoughness) * (transform.compactThumbnail ? 0.65 : 1.0)
        let basePath = cgPath(for: node.shape, in: rect, scale: transform.scale)

        drawNodeBackground(
            for: node,
            in: rect,
            basePath: basePath,
            customFill: customFill,
            roughness: roughness,
            context: context,
            compactThumbnail: transform.compactThumbnail,
            palette: palette
        )

        if node.shape != .text || customStroke != nil {
            drawNodeOutline(
                for: node,
                in: rect,
                strokeColor: strokeColor,
                roughness: roughness,
                context: context,
                compactThumbnail: transform.compactThumbnail
            )
        }

        drawNodeTitle(for: node, in: rect, context: context, transform: transform, inkColor: palette.defaultInk)
    }

    private static func drawNodeBackground(
        for node: LeafspanCanvasNode,
        in rect: CGRect,
        basePath: CGPath,
        customFill: CGColor?,
        roughness: CGFloat,
        context: CGContext,
        compactThumbnail: Bool,
        palette: DiagramRenderPalette
    ) {
        guard node.shape != .text else {
            if let customFill {
                context.saveGState()
                context.setFillColor(customFill.copy(alpha: 0.45) ?? customFill)
                context.addPath(basePath)
                context.fillPath()
                context.restoreGState()
            }
            return
        }

        let fillStyle = node.effectiveFillStyle
        let paperWash: CGColor
        if fillStyle == .solid {
            paperWash = customFill ?? (node.shape == .sticky ? palette.stickyDefaultFill : palette.whiteColor)
        } else {
            let tint = customFill ?? (palette.defaultAccent.copy(alpha: 0.14) ?? palette.defaultAccent)
            paperWash = tint.copy(alpha: 0.24) ?? tint
        }
        context.saveGState()
        context.setFillColor(paperWash)
        context.addPath(basePath)
        context.fillPath()
        context.restoreGState()

        guard fillStyle == .hachure || fillStyle == .crossHatch else { return }
        let baseHatch = customFill ?? (palette.defaultAccent.copy(alpha: 0.32) ?? palette.defaultAccent)
        let hatchColor = baseHatch.copy(alpha: 0.65) ?? baseHatch
        let hatch = LeafspanSketchGeometry.cachedHachureCGPath(
            for: node.shape,
            in: rect,
            seed: node.id,
            crossHatch: fillStyle == .crossHatch,
            roughness: roughness,
            spacing: compactThumbnail ? 5.5 : nil
        )
        context.saveGState()
        context.setStrokeColor(hatchColor)
        context.setLineWidth(compactThumbnail ? 0.9 : 1.35)
        context.setLineCap(.round)
        context.addPath(hatch)
        context.strokePath()
        context.restoreGState()
    }

    private static func drawNodeOutline(
        for node: LeafspanCanvasNode,
        in rect: CGRect,
        strokeColor: CGColor,
        roughness: CGFloat,
        context: CGContext,
        compactThumbnail: Bool
    ) {
        let outlinePasses = LeafspanSketchGeometry.cachedShapeCGPaths(
            for: node.shape,
            in: rect,
            seed: node.id,
            roughness: roughness
        )
        for (passIdx, cgPath) in outlinePasses.enumerated() {
            context.saveGState()
            context.setStrokeColor(strokeColor.copy(alpha: passIdx == 0 ? 0.95 : 0.62) ?? strokeColor)
            context.setLineWidth(compactThumbnail ? 1.0 : (passIdx == 0 ? 1.75 : 1.35))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(cgPath)
            context.strokePath()
            context.restoreGState()
        }
    }

    private static func drawNodeTitle(
        for node: LeafspanCanvasNode,
        in rect: CGRect,
        context: CGContext,
        transform: DiagramRenderTransform,
        inkColor: CGColor
    ) {
        let fontSize = transform.compactThumbnail ? max(6.5, min(11, 13.5 * transform.scale)) : 14.5
        let font = LeafspanSketchFont.ctFont(
            for: node.effectiveFontFamily,
            size: fontSize,
            bold: node.shape != .text
        )
        let padX: CGFloat = transform.compactThumbnail ? 3 : (node.shape == .diamond ? 24 : 14)
        let innerRect = rect.insetBy(dx: padX, dy: transform.compactThumbnail ? 2 : 6)
        drawCenteredText(
            node.title,
            font: font,
            color: inkColor,
            in: innerRect,
            alignment: node.shape == .sticky ? .left : .center,
            context: context
        )
    }

    private static func cgPath(for shape: LeafspanCanvasNodeShape, in rect: CGRect, scale: CGFloat) -> CGPath {
        switch shape {
        case .rectangle:
            let cr = min(max(3, 8 * scale), min(rect.width, rect.height) / 2)
            return CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
        case .rounded:
            let cr = min(rect.width, rect.height) / 2
            return CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
        case .diamond:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        case .ellipse:
            return CGPath(ellipseIn: rect, transform: nil)
        case .text:
            return CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
        case .sticky:
            let cr = min(max(4, 10 * scale), min(rect.width, rect.height) / 2)
            return CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
        case .parallelogram:
            let slant = min(22 * scale, rect.width * 0.16)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: rect.minX + slant, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - slant, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
            return p
        case .hexagon:
            let notch = min(20 * scale, rect.width * 0.15)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: rect.minX + notch, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX - notch, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + notch, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        case .database, .document, .subprocess:
            let cr = min(max(4, 10 * scale), min(rect.width, rect.height) / 2)
            return CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
        }
    }

    private static func drawCenteredText(
        _ text: String,
        font: CTFont,
        color: CGColor,
        in rect: CGRect,
        alignment: CTTextAlignment,
        context: CGContext
    ) {
        guard rect.width > 4, rect.height > 4, !text.isEmpty else { return }
        var align = alignment
        let setting = withUnsafePointer(to: &align) { ptr in
            CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: ptr
            )
        }
        let style = withUnsafePointer(to: setting) { ptr in
            CTParagraphStyleCreate(ptr, 1)
        }
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
            kCTParagraphStyleAttributeName: style,
        ]
        guard let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary) else { return }
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: CFAttributedStringGetLength(attrStr)),
            nil,
            CGSize(width: rect.width, height: rect.height),
            nil
        )
        let dy = max(0, (rect.height - fit.height) / 2)
        let box = CGRect(x: rect.minX, y: rect.minY + dy, width: rect.width, height: min(rect.height, ceil(fit.height) + 4))

        context.saveGState()
        // CoreText draws in an upward-Y coordinate space; flip locally inside `box`.
        context.translateBy(x: box.minX, y: box.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        let framePath = CGPath(rect: CGRect(origin: .zero, size: box.size), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), framePath, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

public extension LeafspanDiagramPalette {
    static func color(fromHex hex: String?) -> Color? {
        guard let rgb = parseHexRGB(hex) else { return nil }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

public extension LeafspanDiagramSwatch {
    var previewColor: Color {
        Color(red: previewRed, green: previewGreen, blue: previewBlue)
    }
}
