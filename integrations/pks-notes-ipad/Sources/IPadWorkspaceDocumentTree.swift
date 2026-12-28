import Foundation
import LeafspanShared

struct IPadWorkspaceStats: Equatable, Sendable {
    let notes: Int
    let pdfs: Int
    let mindMaps: Int
    let images: Int
}

struct IPadWorkspaceSectionCounts: Equatable, Sendable {
    let all: Int
    let markdown: Int
    let handwritten: Int
    let pdfs: Int
    let mindMaps: Int
}

struct IPadWorkspaceSummary: Sendable {
    let scanned: [LeafspanDocument]
    let flat: [LeafspanDocument]
    let markdown: [LeafspanDocument]
    let handwritten: [LeafspanDocument]
    let pdfs: [LeafspanDocument]
    let mindMaps: [LeafspanDocument]
    let folders: [LeafspanDocument]
    let byPath: [String: LeafspanDocument]
    let stats: IPadWorkspaceStats
    let counts: IPadWorkspaceSectionCounts
    let mtimes: [String: Date]
}

enum IPadWorkspaceDocumentTree {
    nonisolated static func summarize(_ scanned: [LeafspanDocument]) -> IPadWorkspaceSummary {
        var flat: [LeafspanDocument] = []
        var markdownDocs: [LeafspanDocument] = []
        var handwrittenDocs: [LeafspanDocument] = []
        var pdfDocs: [LeafspanDocument] = []
        var mindMapDocs: [LeafspanDocument] = []
        var folders: [LeafspanDocument] = []
        var byPath: [String: LeafspanDocument] = [:]
        var mtimes: [String: Date] = [:]
        var images = 0

        func visit(_ items: [LeafspanDocument]) {
            for item in items {
                let path = item.id
                byPath[path] = item
                if let date = item.modifiedAt {
                    mtimes[path] = date
                }
                if item.kind == .folder {
                    folders.append(item)
                } else if item.kind.opensInsideLeafspan {
                    flat.append(item)
                    switch item.kind {
                    case .markdown: markdownDocs.append(item)
                    case .handwritten: handwrittenDocs.append(item)
                    case .pdf: pdfDocs.append(item)
                    case .mindMap: mindMapDocs.append(item)
                    case .image: images += 1
                    case .folder, .other: break
                    }
                }
                if !item.children.isEmpty {
                    visit(item.children)
                }
            }
        }
        visit(scanned)
        let stats = IPadWorkspaceStats(
            notes: markdownDocs.count + handwrittenDocs.count,
            pdfs: pdfDocs.count,
            mindMaps: mindMapDocs.count,
            images: images
        )
        let counts = IPadWorkspaceSectionCounts(
            all: flat.count,
            markdown: markdownDocs.count,
            handwritten: handwrittenDocs.count,
            pdfs: pdfDocs.count,
            mindMaps: mindMapDocs.count
        )
        return IPadWorkspaceSummary(
            scanned: scanned,
            flat: flat,
            markdown: markdownDocs,
            handwritten: handwrittenDocs,
            pdfs: pdfDocs,
            mindMaps: mindMapDocs,
            folders: folders,
            byPath: byPath,
            stats: stats,
            counts: counts,
            mtimes: mtimes
        )
    }

    static func scanSummary(
        root: URL,
        recursive: Bool,
        priority: TaskPriority
    ) async -> Result<IPadWorkspaceSummary, Error> {
        let worker = Task.detached(priority: priority) { () -> Result<IPadWorkspaceSummary, Error> in
            do {
                return .success(summarize(try IPadCoordinatedFileReader.scanWorkspace(root: root, recursive: recursive)))
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func applyingInsert(
        _ doc: LeafspanDocument,
        into documents: [LeafspanDocument],
        root: URL
    ) -> [LeafspanDocument]? {
        let parentURL = doc.url.deletingLastPathComponent().standardizedFileURL
        let parentPath = parentURL.path
        let rootPath = root.standardizedFileURL.path
        if parentPath == rootPath {
            return insertingSorted(doc, into: documents)
        }
        if let patched = inserting(doc, intoFolderPath: parentPath, in: documents) {
            return patched
        }
        if parentURL.deletingLastPathComponent().standardizedFileURL.path == rootPath {
            let folder = LeafspanDocument(url: parentURL, kind: .folder, children: [doc], modifiedAt: Date())
            return insertingSorted(folder, into: documents)
        }
        return nil
    }

    static func applyingReplace(
        old: LeafspanDocument,
        with newDoc: LeafspanDocument,
        in documents: [LeafspanDocument],
        root: URL
    ) -> [LeafspanDocument]? {
        let withoutOld = removing(id: old.id, from: documents)
        let parentPath = newDoc.url.deletingLastPathComponent().standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if parentPath == rootPath {
            return insertingSorted(newDoc, into: withoutOld)
        }
        return inserting(newDoc, intoFolderPath: parentPath, in: withoutOld)
    }

    static func insertingSorted(_ doc: LeafspanDocument, into list: [LeafspanDocument]) -> [LeafspanDocument] {
        var next = list.filter { $0.id != doc.id }
        next.append(doc)
        next.sort {
            if $0.kind == .folder, $1.kind != .folder { return true }
            if $0.kind != .folder, $1.kind == .folder { return false }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return next
    }

    static func inserting(
        _ doc: LeafspanDocument,
        intoFolderPath targetPath: String,
        in list: [LeafspanDocument]
    ) -> [LeafspanDocument]? {
        for idx in list.indices {
            let item = list[idx]
            guard item.kind == .folder else { continue }
            if item.id == targetPath {
                var next = list
                let updatedChildren = insertingSorted(doc, into: item.children)
                next[idx] = LeafspanDocument(
                    url: item.url,
                    kind: .folder,
                    children: updatedChildren,
                    modifiedAt: Date()
                )
                return next
            }
            if targetPath.hasPrefix(item.id + "/"),
               let updatedChildren = inserting(doc, intoFolderPath: targetPath, in: item.children) {
                var next = list
                next[idx] = LeafspanDocument(
                    url: item.url,
                    kind: .folder,
                    children: updatedChildren,
                    modifiedAt: item.modifiedAt
                )
                return next
            }
        }
        return nil
    }

    static func removing(id: String, from list: [LeafspanDocument]) -> [LeafspanDocument] {
        var result: [LeafspanDocument] = []
        result.reserveCapacity(list.count)
        for item in list {
            if item.id == id { continue }
            if item.kind == .folder && !item.children.isEmpty && id.hasPrefix(item.id + "/") {
                let updatedChildren = removing(id: id, from: item.children)
                result.append(LeafspanDocument(
                    url: item.url,
                    kind: .folder,
                    children: updatedChildren,
                    modifiedAt: item.modifiedAt
                ))
            } else {
                result.append(item)
            }
        }
        return result
    }

    static func findDocument(path: String, in documents: [LeafspanDocument]) -> LeafspanDocument? {
        for document in documents {
            if document.url.standardizedFileURL.path == path {
                return document
            }
            if let child = findDocument(path: path, in: document.children) {
                return child
            }
        }
        return nil
    }
}
