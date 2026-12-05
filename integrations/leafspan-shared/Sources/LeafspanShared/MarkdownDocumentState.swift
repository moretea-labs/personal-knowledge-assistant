import Foundation

/// Cross-platform persistence state for one Markdown document.
///
/// Platform hosts own view/window behavior, while the draft/baseline/revision
/// authority stays here so macOS and iPadOS cannot drift into separate models.
public struct LeafspanMarkdownDocumentState: Equatable, Sendable {
    public private(set) var fileURL: URL?
    public private(set) var anonymousDraftID: UUID?
    public private(set) var draft: String
    public private(set) var baseline: String
    public private(set) var revision: UInt64

    public init(
        fileURL: URL? = nil,
        anonymousDraftID: UUID? = nil,
        draft: String = "",
        baseline: String? = nil,
        revision: UInt64 = 0
    ) {
        self.fileURL = fileURL
        self.anonymousDraftID = anonymousDraftID
        self.draft = draft
        self.baseline = baseline ?? draft
        self.revision = revision
    }

    public var isDirty: Bool {
        (fileURL != nil || anonymousDraftID != nil) && draft != baseline
    }

    public var displayTitle: String {
        if let fileURL {
            return fileURL.deletingPathExtension().lastPathComponent
        }
        return "Untitled"
    }

    public mutating func updateDraft(_ newValue: String) {
        guard newValue != draft else { return }
        draft = newValue
        revision &+= 1
    }

    /// Rebind the document to a moved/renamed file without changing content,
    /// baseline, revision or dirty state.
    public mutating func rebindFileURL(_ url: URL?) {
        fileURL = url
    }

    public mutating func markSaved(to url: URL? = nil) {
        if let url {
            fileURL = url
            anonymousDraftID = nil
        }
        baseline = draft
    }

    public mutating func reset(
        to url: URL?,
        content: String,
        anonymousDraftID: UUID? = nil
    ) {
        fileURL = url
        self.anonymousDraftID = anonymousDraftID
        draft = content
        baseline = content
        revision &+= 1
    }
}

/// One shared UTF-8 Markdown file authority for both platform hosts.
public enum LeafspanMarkdownFileIO {
    public static func load(from url: URL) throws -> LeafspanMarkdownDocumentState {
        let content = try String(contentsOf: url, encoding: .utf8)
        return LeafspanMarkdownDocumentState(fileURL: url, draft: content)
    }

    @discardableResult
    public static func save(
        _ state: LeafspanMarkdownDocumentState,
        to url: URL? = nil
    ) throws -> LeafspanMarkdownDocumentState {
        guard let target = url ?? state.fileURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        try state.draft.write(to: target, atomically: true, encoding: .utf8)
        var saved = state
        saved.markSaved(to: target)
        return saved
    }
}
