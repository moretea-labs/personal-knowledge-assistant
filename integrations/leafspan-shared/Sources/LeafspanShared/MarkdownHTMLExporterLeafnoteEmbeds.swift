import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(PencilKit)
import PencilKit
#endif

/// Renders embedded `.leafnote` whiteboard/handwritten packages into portable PNG `data:` URIs
/// for standalone HTML, PDF, PNG, and Print Markdown exports across macOS and iPadOS.
enum LeafspanMarkdownHTMLLeafnoteEmbedRenderer {
    private static let maxManifestBytes = 5 * 1024 * 1024
    private static let maxInkPayloadBytes = 10 * 1024 * 1024
    private static let maxExportPixelWidth: CGFloat = 1600
    private static let maxExportPixelHeight: CGFloat = 1600

    static func isLeafnotePath(_ pathPart: String) -> Bool {
        pathPart.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasSuffix(".leafnote")
    }

    static func inlinePNGDataURI(
        for rawTarget: String,
        baseURL: URL?,
        assetInliner: LeafspanMarkdownHTMLAssetInliner?
    ) -> String? {
        guard let baseURL, let assetInliner else { return nil }
        let (pathPart, fragment) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(rawTarget)
        let trimmedPath = pathPart.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty, isLeafnotePath(trimmedPath) else { return nil }

        let lower = trimmedPath.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            return nil
        }

        let baseDir = baseURL.deletingLastPathComponent().standardizedFileURL
        guard let candidateURL = resolvedPackageCandidateURL(trimmedPath, baseDir: baseDir),
              case .success(let validatedPackageURL) = LeafspanPathSecurity.validateContainedURL(
                candidateURL,
                in: baseDir,
                allowSymlinks: false
              ) else {
            return nil
        }

        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedPackageURL),
              !LeafspanCloudFileInspector.isDataless(validatedPackageURL),
              let packageValues = try? validatedPackageURL.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
              ),
              packageValues.isDirectory == true,
              packageValues.isSymbolicLink != true else {
            return nil
        }

        let requestedPageIndex = LeafspanMarkdownLeafnoteEmbeds.pageIndex(fromFragment: fragment)
        let manifestURL = validatedPackageURL.appendingPathComponent("document.json", isDirectory: false)
        guard case .success(let validatedManifestURL) = LeafspanPathSecurity.validateContainedURL(
                manifestURL,
                in: validatedPackageURL,
                allowSymlinks: false
              ),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedManifestURL),
              !LeafspanCloudFileInspector.isDataless(validatedManifestURL),
              let manifestValues = try? validatedManifestURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
              ),
              manifestValues.isRegularFile == true,
              manifestValues.isSymbolicLink != true,
              (manifestValues.fileSize ?? 0) > 0,
              (manifestValues.fileSize ?? 0) <= maxManifestBytes,
              let manifestData = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedManifestURL),
              let descriptor = try? JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: manifestData),
              descriptor.schemaVersion == LeafspanInkDocumentDescriptor.currentSchemaVersion,
              !descriptor.pages.isEmpty else {
            return nil
        }

        let clampedPageIndex = max(0, min(requestedPageIndex, descriptor.pages.count - 1))
        let cacheKey = "leafnote:\(validatedPackageURL.path)#\(clampedPageIndex)"
        if let cached = assetInliner.cachedDataURI(forKey: cacheKey) {
            return cached
        }

        let pngData: Data?
        if let customRenderer = assetInliner.leafnotePreviewRenderer {
            pngData = customRenderer(validatedPackageURL, clampedPageIndex)
        } else {
            pngData = renderPagePNG(
                packageURL: validatedPackageURL,
                descriptor: descriptor,
                pageIndex: clampedPageIndex
            )
        }

        guard let pngData, !pngData.isEmpty else { return nil }
        return assetInliner.storeInlineData(pngData, mimeType: "image/png", cacheKey: cacheKey)
    }

    private static func resolvedPackageCandidateURL(_ rawPath: String, baseDir: URL) -> URL? {
        let lower = rawPath.lowercased()
        if lower.hasPrefix("file://") {
            guard let parsed = URL(string: rawPath), parsed.isFileURL else { return nil }
            return parsed
        }
        if let relative = URL(string: rawPath, relativeTo: baseDir)?.absoluteURL, relative.isFileURL {
            return relative
        }
        return baseDir.appendingPathComponent(rawPath, isDirectory: true)
    }

    private static func renderPagePNG(
        packageURL: URL,
        descriptor: LeafspanInkDocumentDescriptor,
        pageIndex: Int
    ) -> Data? {
        guard descriptor.pages.indices.contains(pageIndex) else { return nil }
        let page = descriptor.pages[pageIndex]
        let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
        let inkDrawing = loadFirstNonEmptyInkDrawing(
            packageURL: packageURL,
            descriptor: descriptor,
            pageID: page.id
        )

        guard let contentBounds = computeContentBounds(
            inkDrawing: inkDrawing,
            pageNodes: pageNodes,
            pageConnectors: pageConnectors
        ) else {
            return nil
        }

        let sourceRect = centeredSourceRect(for: contentBounds)
        let scale = computeExportScale(for: sourceRect.size)
        let pixelWidth = max(1, Int((sourceRect.width * scale).rounded(.up)))
        let pixelHeight = max(1, Int((sourceRect.height * scale).rounded(.up)))

        guard let ctx = makeRGBAContext(width: pixelWidth, height: pixelHeight) else {
            return nil
        }

        drawInkLayer(inkDrawing, sourceRect: sourceRect, scale: scale, pixelWidth: pixelWidth, pixelHeight: pixelHeight, in: ctx)
        if !pageNodes.isEmpty {
            let originOffset = CGPoint(x: -sourceRect.minX * scale, y: -sourceRect.minY * scale)
            LeafspanSketchCGContextRenderer.drawDiagram(
                nodes: pageNodes,
                connectors: pageConnectors,
                in: ctx,
                scale: scale,
                originOffset: originOffset,
                compactThumbnail: false
            )
        }

        return encodePNG(from: ctx)
    }

    private static func computeContentBounds(
        inkDrawing: Any?,
        pageNodes: [LeafspanDiagramNodeRecord],
        pageConnectors: [LeafspanDiagramConnectorRecord]
    ) -> CGRect? {
        var contentBounds = CGRect.null
        #if canImport(PencilKit)
        if let drawing = inkDrawing as? PKDrawing, !drawing.bounds.isEmpty {
            contentBounds = contentBounds.union(drawing.bounds)
        }
        #endif

        let nodesByID = Dictionary(pageNodes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for node in pageNodes {
            contentBounds = contentBounds.union(CGRect(
                x: node.x - node.width * 0.5,
                y: node.y - node.height * 0.5,
                width: node.width,
                height: node.height
            ))
        }
        for conn in pageConnectors {
            guard let label = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !label.isEmpty,
                  let from = nodesByID[conn.fromNodeID],
                  let to = nodesByID[conn.toNodeID] else { continue }
            let midX = (from.x + to.x) * 0.5
            let midY = (from.y + to.y) * 0.5
            let labelWidth = max(48.0, Double(label.count) * 9.0 + 24.0)
            contentBounds = contentBounds.union(CGRect(x: midX - labelWidth * 0.5, y: midY - 18.0, width: labelWidth, height: 36.0))
        }

        return (!contentBounds.isNull && !contentBounds.isEmpty) ? contentBounds : nil
    }

    private static func centeredSourceRect(for contentBounds: CGRect) -> CGRect {
        let padding: CGFloat = 36
        let sourceRect = contentBounds.insetBy(dx: -padding, dy: -padding)
        let sourceWidth = max(240, sourceRect.width)
        let sourceHeight = max(140, sourceRect.height)
        return CGRect(
            x: sourceRect.midX - sourceWidth * 0.5,
            y: sourceRect.midY - sourceHeight * 0.5,
            width: sourceWidth,
            height: sourceHeight
        )
    }

    private static func computeExportScale(for size: CGSize) -> CGFloat {
        let baseScale: CGFloat = 2.0
        let fitScale = min(
            baseScale,
            min(maxExportPixelWidth / size.width, maxExportPixelHeight / size.height)
        )
        return max(0.5, fitScale)
    }

    private static func makeRGBAContext(width: Int, height: Int) -> CGContext? {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // White paper backdrop so the exported whiteboard snapshot is legible in both light & dark themes.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Flip to top-left origin (y-down) to match LeafspanSketchCGContextRenderer and PencilKit coordinates.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    private static func drawInkLayer(
        _ inkDrawing: Any?,
        sourceRect: CGRect,
        scale: CGFloat,
        pixelWidth: Int,
        pixelHeight: Int,
        in ctx: CGContext
    ) {
        #if canImport(PencilKit)
        guard let drawing = inkDrawing as? PKDrawing, !drawing.bounds.isEmpty else { return }
        let renderedInk = drawing.image(from: sourceRect, scale: scale)
        let cgInk: CGImage?
        #if os(macOS)
        var proposed = CGRect(origin: .zero, size: renderedInk.size)
        cgInk = renderedInk.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
        #else
        cgInk = renderedInk.cgImage
        #endif
        guard let cgInk else { return }
        let targetRect = CGRect(x: 0, y: 0, width: CGFloat(pixelWidth), height: CGFloat(pixelHeight))
        ctx.saveGState()
        ctx.translateBy(x: 0, y: targetRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cgInk, in: targetRect)
        ctx.restoreGState()
        #endif
    }

    private static func encodePNG(from ctx: CGContext) -> Data? {
        guard let cgImage = ctx.makeImage() else { return nil }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }

    #if canImport(PencilKit)
    private static func loadFirstNonEmptyInkDrawing(
        packageURL: URL,
        descriptor: LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) -> PKDrawing? {
        let layersDir = packageURL.appendingPathComponent("layers", isDirectory: true)
        for layer in descriptor.layers where layer.pageID == pageID {
            guard let encodedLayerName = safePackageFilename(layer.id.rawValue) else { continue }
            let payloadURL = layersDir
                .appendingPathComponent(encodedLayerName, isDirectory: false)
                .appendingPathExtension("ink")
            guard case .success(let validatedPayloadURL) = LeafspanPathSecurity.validateContainedURL(
                    payloadURL,
                    in: packageURL,
                    allowSymlinks: false
                  ),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedPayloadURL),
                  !LeafspanCloudFileInspector.isDataless(validatedPayloadURL),
                  let values = try? validatedPayloadURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                  ),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let fileSize = values.fileSize,
                  fileSize > 0,
                  fileSize <= maxInkPayloadBytes,
                  let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedPayloadURL),
                  let drawing = try? PKDrawing(data: data),
                  !drawing.bounds.isEmpty else {
                continue
            }
            return drawing
        }
        return nil
    }
    #else
    private static func loadFirstNonEmptyInkDrawing(
        packageURL: URL,
        descriptor: LeafspanInkDocumentDescriptor,
        pageID: LeafspanInkPageID
    ) -> Any? {
        nil
    }
    #endif

    private static func safePackageFilename(_ identifier: String) -> String? {
        guard !identifier.isEmpty, identifier.utf8.count <= 180 else { return nil }
        let encoded = Data(identifier.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        guard !encoded.isEmpty, encoded.utf8.count <= 240 else { return nil }
        return encoded
    }
}
