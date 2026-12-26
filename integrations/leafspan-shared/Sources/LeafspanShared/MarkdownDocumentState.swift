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
    public private(set) var diskModifiedAt: Date?
    public private(set) var lastConflictCopyURL: URL?
    public private(set) var textEncoding: LeafspanTextEncodingKind
    public private(set) var lineEnding: LeafspanLineEnding

    public init(
        fileURL: URL? = nil,
        anonymousDraftID: UUID? = nil,
        draft: String = "",
        baseline: String? = nil,
        revision: UInt64 = 0,
        diskModifiedAt: Date? = nil,
        lastConflictCopyURL: URL? = nil,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf
    ) {
        self.fileURL = fileURL
        self.anonymousDraftID = anonymousDraftID
        self.draft = draft
        self.baseline = baseline ?? draft
        self.revision = revision
        self.diskModifiedAt = diskModifiedAt
        self.lastConflictCopyURL = lastConflictCopyURL
        self.textEncoding = textEncoding
        self.lineEnding = lineEnding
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

    /// Update the known on-disk modification timestamp after a serialized
    /// save in the same process without altering `baseline` or `isDirty`.
    public mutating func advanceDiskModifiedAt(_ date: Date?) {
        guard let date else { return }
        diskModifiedAt = date
    }

    public mutating func markSaved(to url: URL? = nil, diskModifiedAt: Date? = nil) {
        if let url {
            fileURL = url
            anonymousDraftID = nil
        }
        if let diskModifiedAt {
            self.diskModifiedAt = diskModifiedAt
        }
        lastConflictCopyURL = nil
        baseline = draft
    }

    public mutating func markConflictSaved(conflictURL: URL, diskModifiedAt: Date?) {
        self.diskModifiedAt = diskModifiedAt
        self.lastConflictCopyURL = conflictURL
        baseline = draft
    }

    public mutating func reset(
        to url: URL?,
        content: String,
        anonymousDraftID: UUID? = nil,
        diskModifiedAt: Date? = nil,
        textEncoding: LeafspanTextEncodingKind = .utf8,
        lineEnding: LeafspanLineEnding = .lf
    ) {
        fileURL = url
        self.anonymousDraftID = anonymousDraftID
        draft = content
        baseline = content
        self.diskModifiedAt = diskModifiedAt
        lastConflictCopyURL = nil
        self.textEncoding = textEncoding
        self.lineEnding = lineEnding
        revision &+= 1
    }
}

/// One shared Markdown file persistence authority for both platform hosts.
public enum LeafspanMarkdownFileIO {
    public static func load(
        from url: URL,
        filePresenter: NSFilePresenter? = nil
    ) throws -> LeafspanMarkdownDocumentState {
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url, filePresenter: filePresenter)
        guard case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let mod = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        return LeafspanMarkdownDocumentState(
            fileURL: url,
            draft: decoded.textNormalizedLF,
            diskModifiedAt: mod,
            textEncoding: decoded.encoding,
            lineEnding: decoded.originalLineEnding
        )
    }

    @discardableResult
    public static func save(
        _ state: LeafspanMarkdownDocumentState,
        to url: URL? = nil,
        filePresenter: NSFilePresenter? = nil
    ) throws -> LeafspanMarkdownDocumentState {
        guard let target = url ?? state.fileURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let outcome = try LeafspanSafeFileWriter.writeTextAtomically(
            state.draft,
            to: target,
            expectedModifiedAt: state.diskModifiedAt,
            encoding: state.textEncoding,
            lineEnding: state.lineEnding,
            filePresenter: filePresenter
        )
        var saved = state
        switch outcome {
        case .written(let modifiedAt):
            saved.markSaved(to: target, diskModifiedAt: modifiedAt)
        case .conflictSaved(let conflictURL, let modifiedAt):
            saved.markConflictSaved(conflictURL: conflictURL, diskModifiedAt: modifiedAt)
        }
        return saved
    }
}
