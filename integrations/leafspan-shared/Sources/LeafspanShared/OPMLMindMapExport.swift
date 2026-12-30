import CoreGraphics
import Foundation

/// Safe, bounded OPML export from Leafspan's canonical Markdown mind-map source.
public enum LeafspanOPMLMindMapExport {
    public static let maxOutlineDepth = 64

    public enum Failure: LocalizedError, Sendable, Equatable {
        case empty
        case tooDeep

        public var errorDescription: String? {
            localizedDescription(for: .resolve())
        }

        public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
            switch self {
            case .empty:
                language.localized(
                    en: "No headings or list nodes were found.",
                    zh: "未找到标题或列表节点。",
                    ja: "見出しまたはリストノードが見つかりません。"
                )
            case .tooDeep:
                language.localized(
                    en: "This mind map is nested too deeply (maximum 64 levels).",
                    zh: "此思维导图层级过深（最多 64 层）。",
                    ja: "このマインドマップは階層が深すぎます（最大 64 階層）。"
                )
            }
        }
    }

    public static func exportOPML(
        _ markdown: String,
        title: String = "Leafspan Mind Map"
    ) throws -> Data {
        let nodes = LeafspanMindMapProjection.nodes(in: markdown)
        guard !nodes.isEmpty else { throw Failure.empty }
        guard nodes.allSatisfy({ $0.depth < maxOutlineDepth }) else { throw Failure.tooDeep }

        let cleanDocTitle = LeafspanMindMapImportSupport.flattenOneLine(title)
        let documentTitle = cleanDocTitle.isEmpty ? "Leafspan Mind Map" : cleanDocTitle

        var output = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>\(xmlAttribute(documentTitle))</title></head>
          <body>
        """
        output += "\n"

        var depthStack: [Int] = []
        for node in nodes {
            while let last = depthStack.last, last >= node.depth {
                depthStack.removeLast()
                output += String(repeating: "  ", count: depthStack.count + 2) + "</outline>\n"
            }
            let escapedTitle = LeafspanMindMapImportSupport.escapeInlineText(node.title)
            let nodeTitle: String
            if escapedTitle == node.title {
                nodeTitle = node.title
            } else {
                nodeTitle = String(try AttributedString(markdown: escapedTitle).characters)
            }
            output += String(repeating: "  ", count: depthStack.count + 2)
                + "<outline text=\"\(xmlAttribute(nodeTitle))\">\n"
            depthStack.append(node.depth)
        }

        while !depthStack.isEmpty {
            depthStack.removeLast()
            output += String(repeating: "  ", count: depthStack.count + 2) + "</outline>\n"
        }

        output += "  </body>\n</opml>\n"
        return Data(output.utf8)
    }

    private static func xmlAttribute(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F:
                continue
            case 0x09:
                output += "&#9;"
            case 0x0A:
                output += "&#10;"
            case 0x0D:
                output += "&#13;"
            case 0x26:
                output += "&amp;"
            case 0x3C:
                output += "&lt;"
            case 0x3E:
                output += "&gt;"
            case 0x22:
                output += "&quot;"
            case 0x27:
                output += "&apos;"
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}

/// Shared PNG raster budget for Mind Map canvas image export across macOS and iPadOS.
public enum LeafspanMindMapExportBudget {
    public static let pngScale: CGFloat = 2
    public static let minimumPNGScale: CGFloat = 0.75
    public static let maxRasterPixels: CGFloat = 20_000_000

    /// Keep normal exports at 2×, while scaling down large maps inside the raster cap.
    public static func recommendedPNGScale(size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite else {
            return nil
        }
        let area = size.width * size.height
        guard area.isFinite, area > 0 else { return nil }
        let budgetScale = sqrt(maxRasterPixels / area)
        var scale = min(pngScale, budgetScale)
        guard scale.isFinite else { return nil }
        while scale >= minimumPNGScale, !allowsPNG(size: size, scale: scale) {
            scale = scale.nextDown
        }
        guard scale.isFinite, scale >= minimumPNGScale else { return nil }
        return scale
    }

    public static func allowsPNG(size: CGSize, scale: CGFloat = pngScale) -> Bool {
        guard size.width > 0, size.height > 0, scale > 0,
              size.width.isFinite, size.height.isFinite, scale.isFinite else {
            return false
        }
        let area = size.width * size.height
        guard area.isFinite, area > 0 else { return false }
        let pixels = area * scale * scale
        return pixels.isFinite && pixels <= maxRasterPixels
    }
}
