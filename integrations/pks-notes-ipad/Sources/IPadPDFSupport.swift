import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

actor IPadPDFWriteCoordinator {
    static let shared = IPadPDFWriteCoordinator()

    func write(_ doc: PDFDocument, to targetURL: URL) -> Bool {
        let fm = FileManager.default
        let dir = targetURL.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        guard doc.write(to: tempURL) else {
            return false
        }

        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }

        var coordinationError: NSError?
        var replaced = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                _ = try fm.replaceItemAt(coordinatedURL, withItemAt: tempURL)
                replaced = true
            } catch {
                replaced = false
            }
        }
        if replaced && coordinationError == nil {
            return true
        }
        if (try? fm.replaceItemAt(targetURL, withItemAt: tempURL)) != nil {
            return true
        }
        return false
    }
}

final class IPadPDFDocumentMemoryCache: @unchecked Sendable {
    static let shared = IPadPDFDocumentMemoryCache()

    private let cache: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 4
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private var generationByPath: [String: UInt64] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        lock.unlock()
    }

    func cachedDocument(for url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let mtimeMs = Int64((mtime * 1000).rounded())
        let fileSize = values?.fileSize ?? 0
        lock.lock()
        let generation = generationByPath[path] ?? 0
        lock.unlock()
        let key = "\(path)#\(mtimeMs)#\(fileSize)#g\(generation)" as NSString
        return cache.object(forKey: key)
    }

    func load(url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let mtimeMs = Int64((mtime * 1000).rounded())
        let fileSize = values?.fileSize ?? 0
        lock.lock()
        let generation = generationByPath[path] ?? 0
        lock.unlock()
        let key = "\(path)#\(mtimeMs)#\(fileSize)#g\(generation)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let loaded = IPadCoordinatedFileReader.loadPDF(from: url), loaded.pageCount > 0 else {
            return nil
        }
        let estimatedCost = max(1, values?.fileSize ?? (loaded.pageCount * 64 * 1024))
        cache.setObject(loaded, forKey: key, cost: estimatedCost)
        lock.lock()
        keysByPath[path, default: []].insert(key)
        lock.unlock()
        return loaded
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        generationByPath[path, default: 0] &+= 1
        let keys = keysByPath.removeValue(forKey: path) ?? []
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }
}

enum IPadPDFInkTool: Hashable {
    case pen
    case marker
    case eraser
}

struct IPadPDFNoteDraft: Identifiable {
    let id = UUID()
    let page: PDFPage
    let existingAnnotation: PDFAnnotation?
    let excerpt: String?
}

struct IPadPDFHighlightRequest: Equatable {
    enum Action {
        case add(color: UIColor, subtype: PDFAnnotationSubtype)
        case removeInSelection
        case clearSelection
    }

    let id = UUID()
    let action: Action

    static func add(color: UIColor, subtype: PDFAnnotationSubtype) -> IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .add(color: color, subtype: subtype))
    }

    static var removeInSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .removeInSelection)
    }

    static var clearSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .clearSelection)
    }

    static func == (lhs: IPadPDFHighlightRequest, rhs: IPadPDFHighlightRequest) -> Bool {
        lhs.id == rhs.id
    }
}

struct IPadSelectedPDFAnnotation: Identifiable {
    let id = UUID()
    let page: PDFPage
    let annotation: PDFAnnotation
    let excerpt: String
}

enum IPadPDFAnnotationUndoEntry {
    case added([(PDFPage, PDFAnnotation)])
    case removed([(PDFPage, PDFAnnotation)])
    case colorChanged(page: PDFPage, annotation: PDFAnnotation, oldColor: UIColor, newColor: UIColor)
    case borderWidthChanged(page: PDFPage, annotation: PDFAnnotation, oldWidth: CGFloat, newWidth: CGFloat)
    case contentsChanged(page: PDFPage, annotation: PDFAnnotation, oldContents: String?, newContents: String?)
}

struct IPadPDFOutlineItem: Identifiable {
    let id: String
    let title: String
    let level: Int
    let pageNumber: Int

    static func extract(from document: PDFDocument) -> [IPadPDFOutlineItem] {
        guard let root = document.outlineRoot else { return [] }
        var items: [IPadPDFOutlineItem] = []
        func visit(_ outline: PDFOutline, level: Int) {
            for idx in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: idx) else { continue }
                if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !label.isEmpty,
                   let page = child.destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        items.append(IPadPDFOutlineItem(
                            id: "\(items.count)-\(pageIndex)",
                            title: label,
                            level: level,
                            pageNumber: pageIndex + 1
                        ))
                    }
                }
                if child.numberOfChildren > 0 && items.count < 300 {
                    visit(child, level: level + 1)
                }
            }
        }
        visit(root, level: 0)
        return items
    }
}

struct IPadPDFSearchHit: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let selection: PDFSelection
}

struct IPadPDFHighlightItem: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let noteContents: String?
    let typeSymbolName: String
    let color: UIColor
    let page: PDFPage
    let annotation: PDFAnnotation

    static func extract(from document: PDFDocument) -> [IPadPDFHighlightItem] {
        var items: [IPadPDFHighlightItem] = []
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            for (aIdx, ann) in page.annotations.enumerated() {
                guard ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" || ann.type == "Text" else { continue }
                let noteText = ann.contents?.trimmingCharacters(in: .whitespacesAndNewlines)
                let symbol: String
                switch ann.type {
                case "Underline": symbol = "underline"
                case "StrikeOut": symbol = "strikethrough"
                case "Text": symbol = "note.text"
                default: symbol = "highlighter"
                }
                let excerpt: String
                if ann.type == "Text" {
                    excerpt = (noteText?.isEmpty == false) ? noteText! : String(localized: "Note")
                } else {
                    let rawText = page.selection(for: ann.bounds)?.string?
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    excerpt = rawText.isEmpty ? String(localized: "Highlighted passage") : rawText
                }
                items.append(IPadPDFHighlightItem(
                    id: "\(idx)-\(aIdx)-\(ObjectIdentifier(ann).hashValue)",
                    pageNumber: idx + 1,
                    excerpt: excerpt,
                    noteContents: ann.type == "Text" ? nil : noteText,
                    typeSymbolName: symbol,
                    color: ann.color,
                    page: page,
                    annotation: ann
                ))
            }
        }
        return items
    }
}

final class IPadPDFInkCanvasView: PKCanvasView {
    var pencilOnlyMode = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if pencilOnlyMode,
           let touches = event?.allTouches,
           !touches.isEmpty,
           touches.allSatisfy({ $0.type != .pencil }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

