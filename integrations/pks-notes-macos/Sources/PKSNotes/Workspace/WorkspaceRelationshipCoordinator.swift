import Foundation
import LeafspanShared

/// Owns workspace backlink scanning, related-note retrieval, and knowledge-link
/// resolution/navigation for macOS (`ARCH-03` / `IDX-01` seam).
///
/// Writes UI results directly into the existing `WorkspaceRelationshipPresentationState`
/// so relationship refreshes never trigger root `NotesModel.objectWillChange`.
@MainActor
final class WorkspaceRelationshipCoordinator {
    struct Host {
        let root: () -> URL?
        let selected: () -> URL?
        let previewPDF: () -> URL?
        let previewLeafnote: () -> URL?
        let previewImage: () -> URL?
        let draft: () -> String
        let globalFileIndexReady: () -> Bool
        let globalFileIndexSnapshot: () -> WorkspaceFileIndexSnapshot?
        let globalFileIndexRevision: () -> UInt64
        let ensureGlobalFileIndex: () async -> Bool
        let libraryProvider: () -> (any LibrarySearchProviding)?
        let message: () -> String?
        let setMessage: (String?) -> Void
        let openSourceLink: (URL) -> Void
        let requestMarkdownAnchor: (String, URL) -> Void
        let requestMarkdownAnchorIfNavigationStarted: (String?, URL) -> Void
        let openFile: (URL, Int?, LeafspanPDFSourceAnchor?, Int?) -> Void
    }

    private let presentation: WorkspaceRelationshipPresentationState
    private var backlinkTask: Task<Void, Never>?
    private var relatedTask: Task<Void, Never>?
    private var knowledgeLinkTask: Task<Void, Never>?
    private var relationshipTargetURL: URL?
    private var backlinkParseCache = WorkspaceBacklinkParseCache()
    private var cloudBacklinkCursor = 0

    init(presentation: WorkspaceRelationshipPresentationState) {
        self.presentation = presentation
    }

    func cancelTasks() {
        backlinkTask?.cancel()
        relatedTask?.cancel()
    }

    func cancelBacklinks() {
        backlinkTask?.cancel()
    }

    func cancelAll() {
        backlinkTask?.cancel()
        relatedTask?.cancel()
        knowledgeLinkTask?.cancel()
    }

    func resetForWorkspaceSwitch() {
        backlinkTask?.cancel()
        relatedTask?.cancel()
        knowledgeLinkTask?.cancel()
        relationshipTargetURL = nil
        cloudBacklinkCursor = 0
        // A detached scan may still finish after cancellation. Swapping the
        // cache object isolates any late writes to the old workspace instance.
        backlinkParseCache = WorkspaceBacklinkParseCache()
    }

    func loadRelationships(
        for targetURL: URL?,
        draftText: String? = nil,
        host: Host
    ) {
        guard let target = targetURL?.standardizedFileURL else {
            relationshipTargetURL = nil
            backlinkTask?.cancel()
            relatedTask?.cancel()
            presentation.backlinks = []
            presentation.backlinkSkippedCloudFiles = 0
            presentation.loadingBacklinks = false
            presentation.relatedHits = []
            presentation.relatedError = nil
            presentation.loadingRelated = false
            return
        }
        let keepExisting = (relationshipTargetURL == target)
        relationshipTargetURL = target
        refreshBacklinks(for: target, keepExisting: keepExisting, host: host)
        let isMarkdown = ["md", "markdown"].contains(target.pathExtension.lowercased())
        if isMarkdown {
            let sourceText = draftText ?? (target == host.selected()?.standardizedFileURL ? host.draft() : "")
            loadRelatedNotes(for: target, draftText: sourceText, keepExisting: keepExisting, host: host)
        } else {
            relatedTask?.cancel()
            presentation.relatedHits = []
            presentation.relatedError = nil
            presentation.loadingRelated = false
        }
    }

    func loadBacklinks(for targetURL: URL?, host: Host) {
        guard let target = targetURL?.standardizedFileURL else { return }
        relationshipTargetURL = target
        refreshBacklinks(for: target, host: host)
    }

    /// Cloud-only backlinks remain excluded by default: opt in to a bounded
    /// download batch instead of silently hydrating an entire large vault.
    func loadMoreCloudBacklinks(for explicitTarget: URL? = nil, host: Host) {
        guard !presentation.loadingBacklinks,
              presentation.backlinkSkippedCloudFiles > 0,
              let target = (explicitTarget ?? relationshipTargetURL ?? host.previewPDF() ?? host.selected())?.standardizedFileURL else {
            return
        }
        relationshipTargetURL = target
        refreshBacklinks(for: target, hydrateCloudLimit: 6, host: host)
    }

    func refreshBacklinks(
        for note: URL,
        files suppliedFiles: [NoteItem]? = nil,
        hydrateCloudLimit: Int = 0,
        keepExisting: Bool = false,
        host: Host
    ) {
        guard let root = host.root() else { return }
        backlinkTask?.cancel()
        if hydrateCloudLimit == 0 {
            if !keepExisting {
                presentation.backlinks = []
                presentation.backlinkSkippedCloudFiles = 0
            }
            cloudBacklinkCursor = 0
        }
        let startCursor = cloudBacklinkCursor
        if !keepExisting || hydrateCloudLimit > 0 {
            presentation.loadingBacklinks = true
        }
        backlinkTask = Task { [weak self] in
            guard let self else { return }
            let snapshot: [NoteItem]
            let fileIndex: WorkspaceFileIndexSnapshot?
            if let suppliedFiles {
                snapshot = suppliedFiles
                fileIndex = nil
            } else {
                guard await host.ensureGlobalFileIndex() else {
                    guard !Task.isCancelled, host.root() == root else { return }
                    self.presentation.loadingBacklinks = false
                    return
                }
                snapshot = []
                fileIndex = host.globalFileIndexSnapshot()
            }
            guard !Task.isCancelled, host.root() == root else { return }

            let parseCache = self.backlinkParseCache
            let scanTask = Task.detached(priority: .utility) {
                var nextCursor = startCursor
                if hydrateCloudLimit > 0 {
                    let sources = fileIndex?.markdownFiles
                        ?? WorkspaceBacklinks.markdownFiles(snapshot)
                    var attempted = 0
                    while nextCursor < sources.count && attempted < hydrateCloudLimit {
                        guard !Task.isCancelled else { break }
                        let source = sources[nextCursor]
                        nextCursor += 1
                        guard source != note,
                              WorkspaceFiles.isDataless(source) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) else { continue }
                        attempted += 1
                        try? await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(source)
                    }
                    if nextCursor == sources.count { nextCursor = 0 }
                }
                let scan = WorkspaceBacklinks.scan(
                    target: note,
                    root: root,
                    files: snapshot,
                    fileIndex: fileIndex,
                    parseCache: parseCache
                )
                return (scan, nextCursor)
            }
            let (scan, nextCursor) = await withTaskCancellationHandler {
                await scanTask.value
            } onCancel: {
                scanTask.cancel()
            }
            guard !Task.isCancelled,
                  self.relationshipTargetURL == note.standardizedFileURL,
                  host.root() == root else { return }
            self.cloudBacklinkCursor = nextCursor
            self.presentation.backlinks = scan.backlinks
            self.presentation.backlinkSkippedCloudFiles = scan.skippedDatalessFiles
            if scan.skippedUnavailableFiles > 0, host.message() == nil {
                host.setMessage(String(
                    format: AppLanguage.current.text(
                        "Some notes could not be checked for links: %d"
                    ),
                    scan.skippedUnavailableFiles
                ))
            }
            self.presentation.loadingBacklinks = false
        }
    }

    private func loadRelatedNotes(
        for note: URL,
        draftText: String,
        keepExisting: Bool = false,
        host: Host
    ) {
        let standardized = note.standardizedFileURL
        relatedTask?.cancel()
        if !keepExisting {
            presentation.relatedHits = []
            presentation.relatedError = nil
            presentation.loadingRelated = true
        }
        let title = standardized.deletingPathExtension().lastPathComponent
        let queryText = String((title + " " + String(draftText.prefix(420))).prefix(500))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !queryText.isEmpty else {
            presentation.loadingRelated = false
            return
        }

        guard let provider = host.libraryProvider() else {
            presentation.loadingRelated = false
            return
        }
        relatedTask = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await provider.search(
                    queryText,
                    mode: "related",
                    limit: 8,
                    excludeURI: standardized.path
                )
                guard !Task.isCancelled, self.relationshipTargetURL == standardized else { return }

                var seen: Set<String> = []
                self.presentation.relatedHits = results.filter { hit in
                    if hit.localFileURL?.standardizedFileURL == standardized { return false }
                    return seen.insert(hit.documentId).inserted
                }
                self.presentation.loadingRelated = false
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, self.relationshipTargetURL == standardized else { return }
                self.presentation.relatedHits = []
                self.presentation.relatedError = "Related search unavailable."
                self.presentation.loadingRelated = false
            }
        }
    }

    func relationshipLinkPresentations(
        for links: [MindMapLink],
        from sourceNote: URL,
        host: Host
    ) async -> [RelationshipLinkPresentation]? {
        guard let root = host.root() else { return nil }
        if links.isEmpty { return [] }
        guard await host.ensureGlobalFileIndex(),
              !Task.isCancelled,
              host.root() == root,
              let fileIndex = host.globalFileIndexSnapshot() else { return nil }
        let indexRevision = host.globalFileIndexRevision()

        let source = sourceNote.standardizedFileURL
        let resolver = Task.detached(priority: .utility) {
            let normalizedSource = source.resolvingSymlinksInPath()
            return links.map { link -> RelationshipLinkPresentation in
                let target = link.target.trimmingCharacters(in: .whitespacesAndNewlines)
                if target.hasPrefix("#") {
                    return RelationshipLinkPresentation(link: link, kind: .currentDocument)
                }
                if let url = URL(string: target),
                   ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    return RelationshipLinkPresentation(
                        link: link,
                        kind: .web(host: url.host ?? "")
                    )
                }
                guard let resolved = fileIndex.resolve(target, from: source) else {
                    return RelationshipLinkPresentation(link: link, kind: .unavailable)
                }
                let normalized = resolved.standardizedFileURL.resolvingSymlinksInPath()
                if normalized == normalizedSource {
                    return RelationshipLinkPresentation(link: link, kind: .currentDocument)
                }
                switch normalized.pathExtension.lowercased() {
                case "md", "markdown":
                    return RelationshipLinkPresentation(link: link, kind: .leafspanNote)
                case "pdf":
                    return RelationshipLinkPresentation(link: link, kind: .leafspanPDF)
                default:
                    return RelationshipLinkPresentation(link: link, kind: .workspaceFile)
                }
            }
        }
        let presentations = await withTaskCancellationHandler {
            await resolver.value
        } onCancel: {
            resolver.cancel()
        }
        guard !Task.isCancelled,
              host.root() == root,
              host.globalFileIndexRevision() == indexRevision else { return nil }
        return presentations
    }

    func resolveLocalKnowledgeLinkURL(
        _ target: String,
        relativeTo linkSource: URL? = nil,
        host: Host
    ) -> URL? {
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.hasPrefix("#"), let root = host.root() else { return nil }
        if let external = URL(string: value),
           ["http", "https"].contains(external.scheme?.lowercased() ?? "") {
            return nil
        }
        let primaryContext = host.selected() ?? host.previewLeafnote() ?? host.previewPDF() ?? root
        let anchorSource = linkSource.map { $0.standardizedFileURL } ?? primaryContext
        if let linkURL = Self.encodedLinkURL(from: value),
           let direct = WorkspaceFiles.resolve(linkURL, from: anchorSource, in: root),
           FileManager.default.fileExists(atPath: direct.path) {
            return direct.standardizedFileURL
        }
        if host.globalFileIndexReady(),
           let fileIndex = host.globalFileIndexSnapshot(),
           let resolved = fileIndex.resolve(value, from: anchorSource) {
            return resolved.standardizedFileURL
        }
        return nil
    }

    func knowledgeLinkHealth(
        _ target: String,
        relativeTo linkSource: URL? = nil,
        host: Host
    ) -> MindMapLinkHealth {
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return .broken }

        if let external = URL(string: value),
           ["http", "https"].contains(external.scheme?.lowercased() ?? "") {
            return .external
        }
        guard let root = host.root() else { return .pending }

        let primaryContext = host.selected() ?? host.previewLeafnote() ?? host.previewPDF() ?? root
        let anchorSource = linkSource.map { $0.standardizedFileURL } ?? primaryContext

        if value.hasPrefix("#") {
            return .valid
        }

        if let linkURL = Self.encodedLinkURL(from: value),
           let direct = WorkspaceFiles.resolve(linkURL, from: anchorSource, in: root),
           FileManager.default.fileExists(atPath: direct.path)
            || LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: direct) {
            return .valid
        }

        if host.globalFileIndexReady() {
            if let fileIndex = host.globalFileIndexSnapshot(),
               fileIndex.resolve(value, from: anchorSource) != nil {
                return .valid
            }
            return .broken
        }

        return .pending
    }

    func openKnowledgeLink(
        _ target: String,
        relativeTo linkSource: URL? = nil,
        onUnresolved: (() -> Void)? = nil,
        openResolved: ((_ resolved: URL, _ fragment: String?) -> Void)? = nil,
        host: Host
    ) -> Bool {
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }

        knowledgeLinkTask?.cancel()
        if let external = URL(string: value),
           ["http", "https"].contains(external.scheme?.lowercased() ?? "") {
            host.openSourceLink(external)
            return true
        }
        guard let root = host.root() else {
            if let onUnresolved { onUnresolved() }
            else { host.setMessage(AppLanguage.current.text("Link target not available or is ambiguous in this directory.")) }
            return false
        }

        let primaryContext = host.selected() ?? host.previewLeafnote() ?? host.previewPDF() ?? root
        let anchorSource = linkSource.map { $0.standardizedFileURL } ?? primaryContext

        if value.hasPrefix("#"),
           linkSource == nil || linkSource?.standardizedFileURL == host.selected()?.standardizedFileURL,
           let selected = host.selected(),
           ["md", "markdown"].contains(selected.pathExtension.lowercased()),
           let fragment = WorkspaceFiles.knowledgeFragment(in: value) {
            host.requestMarkdownAnchor(fragment, selected)
            host.setMessage(nil)
            return true
        }

        if let linkURL = Self.encodedLinkURL(from: value),
           let direct = WorkspaceFiles.resolve(linkURL, from: anchorSource, in: root),
           FileManager.default.fileExists(atPath: direct.path) {
            openResolvedKnowledgeLink(value, resolved: direct, openResolved: openResolved, host: host)
            return true
        }

        if host.globalFileIndexReady(),
           let fileIndex = host.globalFileIndexSnapshot(),
           let resolved = fileIndex.resolve(value, from: anchorSource) {
            openResolvedKnowledgeLink(value, resolved: resolved, openResolved: openResolved, host: host)
            return true
        }

        guard !host.globalFileIndexReady() else {
            if let onUnresolved { onUnresolved() }
            else { host.setMessage(AppLanguage.current.text("Link target not available or is ambiguous in this directory.")) }
            return false
        }

        let sourceNote = anchorSource
        host.setMessage(AppLanguage.current.text("Scanning files…"))
        knowledgeLinkTask = Task { [weak self] in
            guard let self else { return }
            let indexReady = await host.ensureGlobalFileIndex()
            guard !Task.isCancelled,
                  host.root() == root,
                  (host.selected() ?? host.previewLeafnote() ?? host.previewPDF() ?? root) == primaryContext else { return }
            guard indexReady else {
                if let onUnresolved { onUnresolved() }
                else { host.setMessage(AppLanguage.current.text("Link target not available or is ambiguous in this directory.")) }
                return
            }

            guard let fileIndex = host.globalFileIndexSnapshot(),
                  let resolved = fileIndex.resolve(value, from: sourceNote) else {
                if let onUnresolved { onUnresolved() }
                else { host.setMessage(AppLanguage.current.text("Link target not available or is ambiguous in this directory.")) }
                return
            }

            host.setMessage(nil)
            self.openResolvedKnowledgeLink(value, resolved: resolved, openResolved: openResolved, host: host)
        }
        return true
    }

    static func leafnotePage(fromFragment rawFragment: String?) -> Int? {
        guard let rawFragment else { return nil }
        let cleaned = rawFragment
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !cleaned.isEmpty else { return nil }
        if cleaned.hasPrefix("page-"), let num = Int(cleaned.dropFirst(5)), num >= 1 {
            return num
        }
        if cleaned.hasPrefix("page="), let num = Int(cleaned.dropFirst(5)), num >= 1 {
            return num
        }
        if cleaned.hasPrefix("p"), let num = Int(cleaned.dropFirst(1)), num >= 1 {
            return num
        }
        if let num = Int(cleaned), num >= 1 {
            return num
        }
        return nil
    }

    static func encodedLinkURL(from value: String) -> URL? {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.contains("://"), let url = URL(string: trimmed) {
            return url
        }
        let parts = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let rawPath = parts.first else {
            return nil
        }
        let normalizedPath = String(rawPath).removingPercentEncoding ?? String(rawPath)
        guard let encodedPath = normalizedPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        if parts.count == 2 {
            let encodedFrag = String(parts[1]).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                ?? String(parts[1])
            return URL(string: "\(encodedPath)#\(encodedFrag)")
        }
        return URL(string: encodedPath)
    }

    static func pdfTarget(fromFragment rawFragment: String?) -> (page: Int?, anchor: PDFSourceAnchor?) {
        guard let rawFragment else { return (nil, nil) }
        let clean = rawFragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return (nil, nil) }
        let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? clean
        guard let syntheticURL = URL(string: "leafspan://pdf#\(encoded)") else { return (nil, nil) }
        let anchor = PDFPageReference.anchor(from: syntheticURL)
        let page = anchor?.page ?? PDFPageReference.page(from: syntheticURL)
        return (page, anchor)
    }

    private func openResolvedKnowledgeLink(
        _ value: String,
        resolved: URL,
        openResolved: ((_ resolved: URL, _ fragment: String?) -> Void)? = nil,
        host: Host
    ) {
        if let openResolved {
            openResolved(resolved, WorkspaceFiles.knowledgeFragment(in: value))
            return
        }
        let linkURL = Self.encodedLinkURL(from: value) ?? URL(string: value)
        let ext = resolved.pathExtension.lowercased()
        let isPDF = ext == "pdf"
        let isLeafnote = ext == "leafnote"
        let anchor = isPDF ? linkURL.flatMap(PDFPageReference.anchor(from:)) : nil
        let page = isPDF ? anchor?.page ?? linkURL.flatMap(PDFPageReference.page(from:)) : nil
        let fragment = isPDF ? nil : WorkspaceFiles.knowledgeFragment(in: value)
        let leafnotePage = isLeafnote ? Self.leafnotePage(fromFragment: fragment) : nil
        host.openFile(resolved, page, anchor, leafnotePage)
        if !isLeafnote {
            host.requestMarkdownAnchorIfNavigationStarted(fragment, resolved)
        }
    }
}
