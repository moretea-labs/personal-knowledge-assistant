import Foundation
import Observation
import LeafspanShared

/// Identifies one pane slot in Leafspan's max-2-pane workbench.
enum WorkbenchSlot: String, Hashable, Sendable {
    case primary
    case secondary
}

/// Independent, fine-grained observable editing session for one open Markdown document.
/// Decouples per-document editing state (draft, baseline, dirty flag, reading mode)
/// from Vault-wide workspace state, enabling future Note A + Note B split editing
/// and multi-window support without duplicating workspace file indexes.
@MainActor
@Observable
final class DocumentSession: Identifiable {
    let id: UUID
    private var documentState: LeafspanMarkdownDocumentState
    private(set) var isDirty: Bool = false
    var textEncoding: LeafspanTextEncodingKind
    var lineEnding: LeafspanLineEnding
    var readingMode: ReadingMode
    var showingMindMap: Bool

    var fileURL: URL? { documentState.fileURL }
    var anonymousDraftID: UUID? { documentState.anonymousDraftID }
    var draft: String { documentState.draft }
    var baseline: String { documentState.baseline }
    var revision: UInt64 { documentState.revision }

    init(
        id: UUID = UUID(),
        fileURL: URL? = nil,
        anonymousDraftID: UUID? = nil,
        draft: String = "",
        baseline: String? = nil,
        revision: UInt64 = 0,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf,
        readingMode: ReadingMode = .read,
        showingMindMap: Bool = false
    ) {
        self.id = id
        self.documentState = LeafspanMarkdownDocumentState(
            fileURL: fileURL,
            anonymousDraftID: anonymousDraftID,
            draft: draft,
            baseline: baseline,
            revision: revision
        )
        self.textEncoding = textEncoding
        self.lineEnding = lineEnding
        self.readingMode = readingMode
        self.showingMindMap = showingMindMap
        self.isDirty = self.documentState.isDirty
    }

    var displayTitle: String { documentState.displayTitle }

    private func syncDirtyState() {
        let dirty = documentState.isDirty
        if isDirty != dirty {
            isDirty = dirty
        }
    }

    func updateDraft(_ newValue: String) {
        documentState.updateDraft(newValue)
        syncDirtyState()
    }

    func replacePath(_ old: URL, with new: URL) {
        guard let current = fileURL else { return }
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        if let rebased = mutation.rebased(current) {
            documentState.rebindFileURL(rebased)
        }
    }

    func markSaved(to url: URL? = nil) {
        documentState.markSaved(to: url)
        syncDirtyState()
    }

    func reset(
        to url: URL?,
        content: String,
        anonymousDraftID: UUID? = nil,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf
    ) {
        self.textEncoding = textEncoding
        self.lineEnding = lineEnding
        documentState.reset(to: url, content: content, anonymousDraftID: anonymousDraftID)
        syncDirtyState()
    }
}

/// Type-safe max-2-pane workbench state supporting single-document, PDF + Note/MindMap,
/// and future Note A + Note B dual-session workflows.
@MainActor
@Observable
final class DualPaneWorkbenchState {
    enum SlotItem: Equatable {
        case markdown(DocumentSession.ID)
        case pdf(URL)
        case image(URL)
    }

    private(set) var primary: SlotItem?
    private(set) var secondary: SlotItem?
    private(set) var focusedSlot: WorkbenchSlot = .primary

    var isDualPane: Bool {
        primary != nil && secondary != nil
    }

    var paneCount: Int {
        (primary == nil ? 0 : 1) + (secondary == nil ? 0 : 1)
    }

    func openPrimary(_ item: SlotItem) {
        primary = item
        if secondary == item {
            secondary = nil
        }
        focusedSlot = .primary
    }

    /// Opens or replaces the secondary pane. Enforces the strict max-2-pane rule:
    /// if no primary pane exists yet, promotes directly to primary instead.
    func openSecondary(_ item: SlotItem) {
        guard primary != nil else {
            openPrimary(item)
            return
        }
        guard primary != item else {
            focusedSlot = .primary
            return
        }
        secondary = item
        focusedSlot = .secondary
    }

    func closeSecondary() {
        secondary = nil
        focusedSlot = .primary
    }

    func promoteSecondaryToPrimary() {
        guard let sec = secondary else { return }
        primary = sec
        secondary = nil
        focusedSlot = .primary
    }

    func swapPanes() {
        guard let pri = primary, let sec = secondary else { return }
        primary = sec
        secondary = pri
        focusedSlot = focusedSlot == .primary ? .secondary : .primary
    }

    func removePath(_ item: URL) {
        let removal = WorkspacePathRemoval(url: item)
        if let primary, isRemoved(primary, by: removal) {
            self.primary = secondary
            secondary = nil
            focusedSlot = .primary
            return
        }
        if let secondary, isRemoved(secondary, by: removal) {
            self.secondary = nil
            focusedSlot = .primary
        }
    }

    func replacePath(_ old: URL, with new: URL) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        primary = primary.map { rebased($0, using: mutation) }
        secondary = secondary.map { rebased($0, using: mutation) }
    }

    private func isRemoved(_ item: SlotItem, by removal: WorkspacePathRemoval) -> Bool {
        switch item {
        case .markdown:
            return false
        case .pdf(let url), .image(let url):
            return removal.contains(url)
        }
    }

    private func rebased(_ item: SlotItem, using mutation: WorkspacePathMutation) -> SlotItem {
        switch item {
        case .markdown:
            return item
        case .pdf(let url):
            return .pdf(mutation.rebased(url) ?? url)
        case .image(let url):
            return .image(mutation.rebased(url) ?? url)
        }
    }

    func focus(_ slot: WorkbenchSlot) {
        if slot == .secondary && secondary == nil {
            focusedSlot = .primary
        } else {
            focusedSlot = slot
        }
    }
}
