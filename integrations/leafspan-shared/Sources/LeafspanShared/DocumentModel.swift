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
        if let type = UTType(filenameExtension: pathExtension),
           type.conforms(to: .image) {
            self = .image
            return
        }

        switch pathExtension {
        case "md", "markdown":
            self = .markdown
        case "pdf":
            self = .pdf
        case "mindnode", "xmind", "opml":
            self = .mindMap
        case "leafnote":
            self = .handwritten
        default:
            self = .other
        }
    }

    public var opensInsideLeafspan: Bool {
        switch self {
        case .markdown, .pdf, .image, .mindMap, .handwritten:
            true
        case .folder, .other:
            false
        }
    }
}

public struct LeafspanDocument: Identifiable, Hashable, Sendable {
    public let url: URL
    public let kind: LeafspanDocumentKind
    public let children: [LeafspanDocument]

    public init(url: URL, kind: LeafspanDocumentKind, children: [LeafspanDocument] = []) {
        self.url = url
        self.kind = kind
        self.children = children
    }

    public var id: String { url.standardizedFileURL.path }

    public var name: String {
        (kind == .markdown || kind == .handwritten) ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }
}
