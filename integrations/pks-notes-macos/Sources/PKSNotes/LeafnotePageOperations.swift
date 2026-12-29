import Foundation
import LeafspanShared

enum LeafnotePageOperations {
    @discardableResult
    static func addPage(
        to descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int {
        let baseSize = descriptor.pages.last?.coordinateSpace.canvasSize
            ?? descriptor.paperPreset.canvasSize(orientation: descriptor.orientation)
        let newPageID = LeafspanInkPageID(rawValue: "page-\(descriptor.pages.count + 1)-\(UUID().uuidString.prefix(6))")
        let newLayerID = LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)")
        let newPage = LeafspanInkPageDescriptor(
            id: newPageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: baseSize)
        )
        let newLayer = LeafspanInkLayerDescriptor(id: newLayerID, pageID: newPageID)
        descriptor.pages.append(newPage)
        descriptor.layers.append(newLayer)
        try await store.saveDocument(descriptor)
        return descriptor.pages.count - 1
    }

    @discardableResult
    static func duplicatePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard let result = LeafspanDiagramMutator.duplicatePage(at: index, in: &descriptor) else {
            return nil
        }
        if let sourceLayer = result.sourceLayer,
           let payload = try await store.loadPayload(for: sourceLayer) {
            try await store.savePayload(payload, for: result.newLayer)
        }
        try await store.saveDocument(descriptor)
        return result.insertIndex
    }

    @discardableResult
    static func deletePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard descriptor.pages.count > 1, descriptor.pages.indices.contains(index) else {
            return nil
        }
        let removedLayers = LeafspanDiagramMutator.deletePage(at: index, in: &descriptor)
        try await store.saveDocument(descriptor)
        for layer in removedLayers {
            try? await store.deletePayload(for: layer)
        }
        return min(index, descriptor.pages.count - 1)
    }

    /// Re-applies a page that `updated` gained (added or duplicated) onto `latest`, a newer
    /// copy of the document that may hold shape edits made while the page operation was
    /// awaiting the store. The page goes right after `anchorPageID` (or at the end) and
    /// brings its layers, nodes, connectors and recognized text along.
    /// Returns the page's index in `latest`, or nil if `updated` has no such page.
    @discardableResult
    static func mergeInsertedPage(
        _ pageID: LeafspanInkPageID,
        from updated: LeafspanInkDocumentDescriptor,
        into latest: inout LeafspanInkDocumentDescriptor,
        after anchorPageID: LeafspanInkPageID?
    ) -> Int? {
        if let existing = latest.pages.firstIndex(where: { $0.id == pageID }) {
            return existing
        }
        guard let page = updated.pages.first(where: { $0.id == pageID }) else { return nil }
        let insertIndex: Int
        if let anchorPageID,
           let anchorIndex = latest.pages.firstIndex(where: { $0.id == anchorPageID }) {
            insertIndex = anchorIndex + 1
        } else {
            insertIndex = latest.pages.count
        }
        latest.pages.insert(page, at: insertIndex)
        latest.layers.append(contentsOf: updated.layers.filter { $0.pageID == pageID })
        latest.nodes.append(contentsOf: updated.nodes.filter { $0.pageID == pageID })
        latest.connectors.append(contentsOf: updated.connectors.filter { $0.pageID == pageID })
        if let text = updated.recognizedTextByPage[pageID.rawValue] {
            latest.recognizedTextByPage[pageID.rawValue] = text
        }
        if let hash = updated.ocrSourceHashesByPage[pageID.rawValue] {
            latest.ocrSourceHashesByPage[pageID.rawValue] = hash
        }
        return insertIndex
    }

    /// Removes `pageID` (and its layers, nodes and connectors) from `latest`.
    /// Returns the index of the page to show next, or nil if `latest` has no such page.
    @discardableResult
    static func mergeDeletedPage(
        _ pageID: LeafspanInkPageID,
        into latest: inout LeafspanInkDocumentDescriptor
    ) -> Int? {
        guard let index = latest.pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        _ = LeafspanDiagramMutator.deletePage(at: index, in: &latest)
        return max(0, min(index, latest.pages.count - 1))
    }
}
