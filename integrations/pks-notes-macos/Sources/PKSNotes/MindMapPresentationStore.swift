import Combine
import CoreGraphics
import Foundation

/// Session-local presentation memory for Mind Map.
///
/// Markdown remains the only document authority. This store keeps only lightweight
/// viewport/collapse state so the heavy canvas can be released when another
/// document surface is shown without losing the user's spatial context.
@MainActor
final class MindMapPresentationStore: ObservableObject {
    struct Snapshot: Equatable {
        let revision: UInt64
        let zoom: CGFloat
        let viewportOffset: CGSize
        let collapsedNodeIDs: Set<Int>
    }

    private var snapshots: [String: Snapshot] = [:]
    private var recency: [String] = []
    private let capacity = 48

    func snapshot(for identity: String) -> Snapshot? {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty, let snapshot = snapshots[key] else { return nil }
        touch(key)
        return snapshot
    }

    func removePath(_ item: URL) {
        let removal = WorkspacePathRemoval(url: item)
        snapshots = removal.removingPathKeys(snapshots)
        recency.removeAll { removal.containsIdentity($0) || snapshots[$0] == nil }
    }

    func replacePath(_ old: URL, with new: URL) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        snapshots = mutation.rebasingPathKeys(snapshots)
        var seen: Set<String> = []
        recency = recency.compactMap { identity in
            let rebased = mutation.rebasedIdentity(identity)
            guard snapshots[rebased] != nil, seen.insert(rebased).inserted else { return nil }
            return rebased
        }
    }

    func save(
        identity: String,
        revision: UInt64,
        zoom: CGFloat,
        viewportOffset: CGSize,
        collapsedNodeIDs: Set<Int>
    ) {
        let key = normalizedIdentity(identity)
        guard !key.isEmpty,
              zoom.isFinite, zoom > 0,
              viewportOffset.width.isFinite,
              viewportOffset.height.isFinite else { return }
        snapshots[key] = Snapshot(
            revision: revision,
            zoom: zoom,
            viewportOffset: viewportOffset,
            collapsedNodeIDs: collapsedNodeIDs
        )
        touch(key)
        while recency.count > capacity {
            let evicted = recency.removeFirst()
            snapshots.removeValue(forKey: evicted)
        }
    }

    private func touch(_ key: String) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }

    private func normalizedIdentity(_ identity: String) -> String {
        let trimmed = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("draft:") { return trimmed }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed).standardizedFileURL.path
        }
        return trimmed
    }
}
