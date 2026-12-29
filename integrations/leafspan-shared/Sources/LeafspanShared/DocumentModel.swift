import Foundation
import UniformTypeIdentifiers

public enum LeafspanDocumentKind: String, Codable, Hashable, Sendable {
    case folder
    case markdown
    case pdf
    case image
    case mindMap
    case handwritten
    case other

    public init(url: URL, isDirectory: Bool = false) {
        if isDirectory {
            self = .folder
            return
        }

        let pathExtension = url.pathExtension.lowercased()
        switch pathExtension {
        case "md", "markdown":
            self = .markdown
            return
        case "pdf":
            self = .pdf
            return
        case "leafnote":
            self = .handwritten
            return
        case "mindnode", "xmind", "opml":
            self = .mindMap
            return
        case "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "svg", "avif":
            self = .image
            return
        case "":
            self = .other
            return
        default:
            break
        }

        if let type = UTType(filenameExtension: pathExtension),
           type.conforms(to: .image) {
            self = .image
            return
        }

        self = .other
    }

    public var opensInsideLeafspan: Bool {
        switch self {
        case .markdown, .pdf, .image, .mindMap, .handwritten:
            true
        case .folder, .other:
            false
        }
    }

    /// Version history snapshots are regular-file based; `.folder` and `.handwritten`
    /// (`.leafnote` directory packages) are not supported by `LeafspanDocumentVersionHistory`.
    public var supportsVersionHistory: Bool {
        switch self {
        case .markdown, .pdf, .image, .mindMap, .other:
            true
        case .folder, .handwritten:
            false
        }
    }
}

public struct LeafspanDocument: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let kind: LeafspanDocumentKind
    public let children: [LeafspanDocument]
    public let modifiedAt: Date?

    public init(
        url: URL,
        kind: LeafspanDocumentKind,
        children: [LeafspanDocument] = [],
        modifiedAt: Date? = nil
    ) {
        self.url = url
        self.kind = kind
        self.children = children
        self.modifiedAt = modifiedAt
        self.id = url.standardizedFileURL.path
        self.name = (kind == .markdown || kind == .handwritten)
            ? url.deletingPathExtension().lastPathComponent
            : url.lastPathComponent
    }
}
