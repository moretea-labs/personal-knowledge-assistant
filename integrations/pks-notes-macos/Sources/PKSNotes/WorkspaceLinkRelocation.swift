import Foundation
import LeafspanShared

/// Preserve a moved Markdown note's own outgoing links without touching any
/// other file. Markdown is the sole source of truth; no alias database or index.
enum WorkspaceLinkRelocation {
    struct Prepared: Sendable {
        let original: String
        let updated: String
        let sourceStamp: WorkspaceFileStamp
        let encoding: LeafspanTextEncodingKind
        let lineEnding: LeafspanLineEnding

        var hasChanges: Bool {
            updated != original
        }
    }

    struct RelatedEdit: Sendable {
        let source: URL
        let destination: URL
        let original: String
        let updated: String
        let sourceStamp: WorkspaceFileStamp
        let encoding: LeafspanTextEncodingKind
        let lineEnding: LeafspanLineEnding
    }

    struct RelatedPlan: Sendable {
        let edits: [RelatedEdit]
        let skippedCloudFiles: Int
        let skippedUnavailableFiles: Int
        let skippedAmbiguousLinks: Int
        let skippedCloudFileNames: [String]
        let skippedUnavailableFileNames: [String]
        let ambiguousLinkFileNames: [String]

        init(
            edits: [RelatedEdit],
            skippedCloudFiles: Int,
            skippedUnavailableFiles: Int,
            skippedAmbiguousLinks: Int,
            skippedCloudFileNames: [String] = [],
            skippedUnavailableFileNames: [String] = [],
            ambiguousLinkFileNames: [String] = []
        ) {
            self.edits = edits
            self.skippedCloudFiles = skippedCloudFiles
            self.skippedUnavailableFiles = skippedUnavailableFiles
            self.skippedAmbiguousLinks = skippedAmbiguousLinks
            self.skippedCloudFileNames = skippedCloudFileNames
            self.skippedUnavailableFileNames = skippedUnavailableFileNames
            self.ambiguousLinkFileNames = ambiguousLinkFileNames
        }

        var skippedFileNames: [String] {
            skippedCloudFileNames + skippedUnavailableFileNames
        }
    }

    struct ApplyOutcome: Sendable {
        let succeeded: Bool
        let failedFileNames: [String]
        let rollbackFailedFileNames: [String]

        var affectedFileNames: [String] {
            var seen = Set<String>()
            var result: [String] = []
            for name in rollbackFailedFileNames + failedFileNames {
                if seen.insert(name).inserted {
                    result.append(name)
                }
            }
            return result
        }
    }

    /// Capture the canonical Markdown before a path change. The shared opening
    /// reader owns File Provider hydration and stable-stamp validation, so a
    /// dataless iCloud note is never moved with link repair silently skipped.
    static func prepare(
        from source: URL,
        to destination: URL,
        root: URL,
        fileIndex: WorkspaceFileIndexSnapshot
    ) async throws -> Prepared? {
        try await prepare(
            from: source,
            to: destination,
            root: root,
            markdownFiles: fileIndex.linkCandidates.markdownFiles,
            candidateBasenames: fileIndex.linkCandidates.byBasename
        )
    }

    static func prepare(
        from source: URL,
        to destination: URL,
        root: URL,
        markdownFiles: [URL] = [],
        candidateBasenames: [String: [URL]] = [:]
    ) async throws -> Prepared? {
        guard ["md", "markdown"].contains(source.pathExtension.lowercased()) else { return nil }
        guard WorkspaceFiles.contains(source, in: root),
              WorkspaceFiles.contains(destination, in: root) else {
            throw CocoaError(.fileReadNoPermission)
        }

        let (decoded, stamp) = try await WorkspaceFiles.readDecodedForOpening(source)
        let original = decoded.textNormalizedLF

        let movedBetweenFolders =
            source.deletingLastPathComponent().standardizedFileURL
                != destination.deletingLastPathComponent().standardizedFileURL
        var updated = original
        let rawTargets = Set(MindMapOutline.linkOccurrences(in: original, includeImages: true).map(\.link.target))
        for raw in rawTargets.sorted() {
            let path = String(raw.split(separator: "#", maxSplits: 1,
                                        omittingEmptySubsequences: false).first ?? "")
            guard !path.isEmpty, URL(string: path)?.scheme == nil,
                  let target = WorkspaceFiles.resolveLinkedTarget(
                    raw,
                    from: source,
                    in: root,
                    candidates: markdownFiles,
                    candidateBasenames: candidateBasenames
                  ) else { continue }
            let pointsToSelf = target.standardizedFileURL == source.standardizedFileURL
            // Root-relative links to other files survive a source move intact.
            guard pointsToSelf || (movedBetweenFolders && !path.hasPrefix("/")) else {
                continue
            }
            let after = pointsToSelf ? destination : target
            guard let canonical = WorkspaceFiles.canonicalLinkTarget(for: after, in: root) else { continue }
            let fragment = raw.firstIndex(of: "#").map { String(raw[$0...]) } ?? ""
            guard let changed = MindMapOutline.retargetLinks(
                in: updated, from: raw, to: canonical + fragment, includeImages: true
            ) else { continue }
            updated = changed
        }
        return .init(
            original: original,
            updated: updated,
            sourceStamp: stamp,
            encoding: decoded.encoding,
            lineEnding: decoded.originalLineEnding
        )
    }

    /// Prepare Markdown sources whose link semantics change when a file or
    /// folder moves or is renamed. Hydrate only Markdown descendants inside
    /// that folder; unrelated cloud placeholders remain untouched and are reported.
    static func prepareRelatedSources(
        from movingSource: URL,
        to movingDestination: URL,
        movingIsDirectory: Bool,
        root: URL,
        fileIndex: WorkspaceFileIndexSnapshot
    ) async throws -> RelatedPlan {
        try await prepareRelatedSources(
            from: movingSource,
            to: movingDestination,
            movingIsDirectory: movingIsDirectory,
            root: root,
            markdownFiles: fileIndex.linkCandidates.markdownFiles,
            candidateBasenames: fileIndex.linkCandidates.byBasename
        )
    }

    private enum RelatedSourceReadResult {
        case loaded(decoded: LeafspanDecodedText, stamp: WorkspaceFileStamp)
        case skippedCloud
        case skippedUnavailable
    }

    private static let maxRelocationFileBytes = 4_000_000

    static func prepareRelatedSources(
        from movingSource: URL,
        to movingDestination: URL,
        movingIsDirectory: Bool,
        root: URL,
        markdownFiles: [URL],
        candidateBasenames: [String: [URL]]
    ) async throws -> RelatedPlan {
        let movingSource = movingSource.standardizedFileURL
        let movingDestination = movingDestination.standardizedFileURL
        let root = root.standardizedFileURL
        return try await Task.detached(priority: .userInitiated) {
            var edits: [RelatedEdit] = []
            var skippedCloud = 0
            var skippedUnavailable = 0
            var skippedAmbiguousLinks = 0
            var skippedCloudFileNames: [String] = []
            var skippedUnavailableFileNames: [String] = []
            var ambiguousLinkFileNames: [String] = []

            for rawSource in markdownFiles {
                try Task.checkCancellation()
                let source = rawSource.standardizedFileURL
                // The directly moved Markdown file has its own hydration-aware
                // preparation above. Avoid a second writer for the same source.
                if !movingIsDirectory && source == movingSource { continue }

                let sourceMoves = isInsideSubtree(source, root: movingSource)
                let decoded: LeafspanDecodedText
                let stamp: WorkspaceFileStamp
                switch try await readRelatedSource(source, mustHydrate: movingIsDirectory && sourceMoves) {
                case .skippedCloud:
                    skippedCloud += 1
                    skippedCloudFileNames.append(source.lastPathComponent)
                    continue
                case .skippedUnavailable:
                    skippedUnavailable += 1
                    skippedUnavailableFileNames.append(source.lastPathComponent)
                    continue
                case .loaded(let loadedDecoded, let loadedStamp):
                    decoded = loadedDecoded
                    stamp = loadedStamp
                }
                let original = decoded.textNormalizedLF

                let rewritten = rewriteRelatedLinks(
                    in: original,
                    source: source,
                    sourceMoves: sourceMoves,
                    movingSource: movingSource,
                    movingDestination: movingDestination,
                    movingIsDirectory: movingIsDirectory,
                    root: root,
                    markdownFiles: markdownFiles,
                    candidateBasenames: candidateBasenames
                )
                if rewritten.skippedAmbiguousLinks > 0 {
                    skippedAmbiguousLinks += rewritten.skippedAmbiguousLinks
                    ambiguousLinkFileNames.append(source.lastPathComponent)
                }

                if rewritten.updated != original {
                    edits.append(.init(
                        source: source,
                        destination: rebaseURL(source, from: movingSource, to: movingDestination),
                        original: original,
                        updated: rewritten.updated,
                        sourceStamp: stamp,
                        encoding: decoded.encoding,
                        lineEnding: decoded.originalLineEnding
                    ))
                }
            }

            return RelatedPlan(
                edits: edits,
                skippedCloudFiles: skippedCloud,
                skippedUnavailableFiles: skippedUnavailable,
                skippedAmbiguousLinks: skippedAmbiguousLinks,
                skippedCloudFileNames: skippedCloudFileNames,
                skippedUnavailableFileNames: skippedUnavailableFileNames,
                ambiguousLinkFileNames: ambiguousLinkFileNames
            )
        }.value
    }

    /// Prepare Markdown files inside a copied folder. Original sources are read
    /// through the hydration-aware reader so cloud-only descendants participate
    /// in link rewriting; only the copied destination is ever mutated.
    static func prepareCopiedSources(
        from copyingSource: URL,
        to copyingDestination: URL,
        root: URL,
        fileIndex: WorkspaceFileIndexSnapshot
    ) async throws -> RelatedPlan {
        try await prepareCopiedSources(
            from: copyingSource,
            to: copyingDestination,
            root: root,
            markdownFiles: fileIndex.linkCandidates.markdownFiles,
            candidateBasenames: fileIndex.linkCandidates.byBasename
        )
    }

    static func prepareCopiedSources(
        from copyingSource: URL,
        to copyingDestination: URL,
        root: URL,
        markdownFiles: [URL],
        candidateBasenames: [String: [URL]]
    ) async throws -> RelatedPlan {
        let copyingSource = copyingSource.standardizedFileURL
        let copyingDestination = copyingDestination.standardizedFileURL
        let root = root.standardizedFileURL
        return try await Task.detached(priority: .userInitiated) {
            var edits: [RelatedEdit] = []

            for rawSource in markdownFiles {
                try Task.checkCancellation()
                let source = rawSource.standardizedFileURL
                guard isInsideSubtree(source, root: copyingSource) else { continue }

                let (decoded, stamp) = try await readHydratedSource(source)
                let original = decoded.textNormalizedLF
                let updated = rewriteCopiedLinks(
                    in: original,
                    source: source,
                    copyingSource: copyingSource,
                    copyingDestination: copyingDestination,
                    root: root,
                    markdownFiles: markdownFiles,
                    candidateBasenames: candidateBasenames
                )
                if updated != original {
                    edits.append(.init(
                        source: source,
                        destination: rebaseURL(source, from: copyingSource, to: copyingDestination),
                        original: original,
                        updated: updated,
                        sourceStamp: stamp,
                        encoding: decoded.encoding,
                        lineEnding: decoded.originalLineEnding
                    ))
                }
            }

            return RelatedPlan(
                edits: edits,
                skippedCloudFiles: 0,
                skippedUnavailableFiles: 0,
                skippedAmbiguousLinks: 0
            )
        }.value
    }

    private static func isInsideSubtree(_ url: URL, root subtreeRoot: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path == subtreeRoot.path || path.hasPrefix(subtreeRoot.path + "/")
    }

    private static func rebaseURL(_ url: URL, from sourceRoot: URL, to destinationRoot: URL) -> URL {
        let standardized = url.standardizedFileURL
        guard isInsideSubtree(standardized, root: sourceRoot) else { return standardized }
        if standardized == sourceRoot { return destinationRoot }
        let suffix = String(standardized.path.dropFirst(sourceRoot.path.count + 1))
        return destinationRoot.appendingPathComponent(suffix).standardizedFileURL
    }

    private static func readHydratedSource(
        _ source: URL
    ) async throws -> (decoded: LeafspanDecodedText, stamp: WorkspaceFileStamp) {
        if let currentStamp = WorkspaceFiles.fileStamp(source),
           currentStamp.size > maxRelocationFileBytes {
            throw CocoaError(.fileReadUnknown)
        }
        let snapshot = try await WorkspaceFiles.readDecodedForOpening(source)
        guard snapshot.stamp.size <= maxRelocationFileBytes else {
            throw CocoaError(.fileReadUnknown)
        }
        return (snapshot.decoded, snapshot.stamp)
    }

    private static func readRelatedSource(
        _ source: URL,
        mustHydrate: Bool
    ) async throws -> RelatedSourceReadResult {
        if mustHydrate {
            let (decoded, stamp) = try await readHydratedSource(source)
            return .loaded(decoded: decoded, stamp: stamp)
        }
        if WorkspaceFiles.isDataless(source) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) {
            return .skippedCloud
        }
        guard WorkspaceFiles.isRegularFile(source),
              let currentStamp = WorkspaceFiles.fileStamp(source),
              currentStamp.size <= maxRelocationFileBytes,
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: source),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data),
              WorkspaceFiles.fileStamp(source) == currentStamp else {
            return .skippedUnavailable
        }
        return .loaded(decoded: decoded, stamp: currentStamp)
    }

    private static func decodedLinkPath(from raw: String) -> String {
        let pathPart = String(raw.split(
            separator: "#",
            maxSplits: 1,
            omittingEmptySubsequences: false
        ).first ?? "")
        return pathPart.removingPercentEncoding ?? pathPart
    }

    private static func isAmbiguousMovingBasename(
        _ decodedPath: String,
        candidateBasenames: [String: [URL]],
        movingSource: URL
    ) -> Bool {
        guard !decodedPath.contains("/") else { return false }
        let basename = URL(fileURLWithPath: decodedPath)
            .deletingPathExtension().lastPathComponent
        let matches = candidateBasenames[basename] ?? []
        return matches.count > 1 && matches.contains { isInsideSubtree($0, root: movingSource) }
    }

    private static func retargetLink(
        _ raw: String,
        in text: String,
        to destination: URL,
        root: URL
    ) -> String? {
        guard let canonical = WorkspaceFiles.canonicalLinkTarget(for: destination, in: root) else {
            return nil
        }
        let fragment = raw.firstIndex(of: "#").map { String(raw[$0...]) } ?? ""
        return MindMapOutline.retargetLinks(
            in: text,
            from: raw,
            to: canonical + fragment,
            includeImages: true
        )
    }

    private static func rewriteRelatedLinks(
        in original: String,
        source: URL,
        sourceMoves: Bool,
        movingSource: URL,
        movingDestination: URL,
        movingIsDirectory: Bool,
        root: URL,
        markdownFiles: [URL],
        candidateBasenames: [String: [URL]]
    ) -> (updated: String, skippedAmbiguousLinks: Int) {
        var updated = original
        var skippedAmbiguousLinks = 0
        let rawTargets = Set(MindMapOutline.linkOccurrences(in: original, includeImages: true).map(\.link.target))
        for raw in rawTargets.sorted() {
            let decodedPath = decodedLinkPath(from: raw)
            guard !decodedPath.isEmpty, URL(string: decodedPath)?.scheme == nil else { continue }
            guard let linked = WorkspaceFiles.resolveLinkedTarget(
                raw,
                from: source,
                in: root,
                candidates: markdownFiles,
                candidateBasenames: candidateBasenames
            ) else {
                // A basename-only link can refer to more than one note.
                // Never guess which target the user intended; report it
                // when one candidate is part of the path being changed.
                if isAmbiguousMovingBasename(
                    decodedPath,
                    candidateBasenames: candidateBasenames,
                    movingSource: movingSource
                ) {
                    skippedAmbiguousLinks += 1
                }
                continue
            }

            let targetMoves = isInsideSubtree(linked, root: movingSource)
            guard sourceMoves || targetMoves else { continue }

            // Relative links entirely inside a moved folder preserve the
            // same relationship. Root-relative links do not, because the
            // folder's workspace path changes.
            let rootRelative = decodedPath.hasPrefix("/")
            let needsRewrite: Bool
            if movingIsDirectory && sourceMoves && targetMoves {
                needsRewrite = rootRelative
            } else if sourceMoves && !targetMoves {
                needsRewrite = !rootRelative
            } else {
                needsRewrite = true
            }
            guard needsRewrite,
                  let changed = retargetLink(
                      raw,
                      in: updated,
                      to: rebaseURL(linked, from: movingSource, to: movingDestination),
                      root: root
                  ) else { continue }
            updated = changed
        }
        return (updated, skippedAmbiguousLinks)
    }

    private static func rewriteCopiedLinks(
        in original: String,
        source: URL,
        copyingSource: URL,
        copyingDestination: URL,
        root: URL,
        markdownFiles: [URL],
        candidateBasenames: [String: [URL]]
    ) -> String {
        var updated = original
        let rawTargets = Set(MindMapOutline.linkOccurrences(in: original, includeImages: true).map(\.link.target))
        for raw in rawTargets.sorted() {
            let decodedPath = decodedLinkPath(from: raw)
            guard !decodedPath.isEmpty,
                  URL(string: decodedPath)?.scheme == nil,
                  let linked = WorkspaceFiles.resolveLinkedTarget(
                      raw,
                      from: source,
                      in: root,
                      candidates: markdownFiles,
                      candidateBasenames: candidateBasenames
                  ) else { continue }

            let targetInsideCopy = isInsideSubtree(linked, root: copyingSource)
            let rootRelative = decodedPath.hasPrefix("/")
            let needsRewrite = targetInsideCopy ? rootRelative : !rootRelative
            let rewrittenTarget = targetInsideCopy
                ? rebaseURL(linked, from: copyingSource, to: copyingDestination)
                : linked
            guard needsRewrite,
                  let changed = retargetLink(raw, in: updated, to: rewrittenTarget, root: root)
            else { continue }
            updated = changed
        }
        return updated
    }

    static func relatedSourcesAreCurrent(_ plan: RelatedPlan) -> Bool {
        plan.edits.allSatisfy {
            WorkspaceFiles.isRegularFile($0.source)
                && WorkspaceFiles.fileStamp($0.source) == $0.sourceStamp
        }
    }

    private static func matchesOnDisk(
        url: URL,
        expectedText: String,
        encoding: LeafspanTextEncodingKind,
        lineEnding: LeafspanLineEnding
    ) -> Bool {
        guard WorkspaceFiles.isRegularFile(url),
              let stamp = WorkspaceFiles.fileStamp(url),
              !WorkspaceFiles.isDataless(url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: url),
              case .success(let current) = LeafspanTextEncodingPolicy.decode(data),
              current.textNormalizedLF == expectedText,
              current.encoding == encoding,
              current.originalLineEnding == lineEnding,
              WorkspaceFiles.fileStamp(url) == stamp else {
            return false
        }
        return true
    }

    private static func writeEncoded(
        _ text: String,
        encoding: LeafspanTextEncodingKind,
        lineEnding: LeafspanLineEnding,
        to destination: URL
    ) throws {
        let data = LeafspanTextEncodingPolicy.encode(
            text,
            preservingLineEnding: lineEnding,
            encoding: encoding
        )
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destination)
    }

    /// Preflight every destination before writing any repair. The filesystem
    /// move remains authoritative; if another editor changed one source during
    /// the operation, fail closed instead of overwriting it.
    static func apply(_ plan: RelatedPlan) -> Bool {
        applyWithDiagnostics(plan).succeeded
    }

    static func applyWithDiagnostics(_ plan: RelatedPlan) -> ApplyOutcome {
        var preflightFailed: [String] = []
        for edit in plan.edits {
            if !matchesOnDisk(
                url: edit.destination,
                expectedText: edit.original,
                encoding: edit.encoding,
                lineEnding: edit.lineEnding
            ) {
                preflightFailed.append(edit.destination.lastPathComponent)
            }
        }
        if !preflightFailed.isEmpty {
            return ApplyOutcome(
                succeeded: false,
                failedFileNames: preflightFailed,
                rollbackFailedFileNames: []
            )
        }
        var written: [RelatedEdit] = []
        var activeEdit: RelatedEdit?
        do {
            for edit in plan.edits {
                activeEdit = edit
                try writeEncoded(
                    edit.updated,
                    encoding: edit.encoding,
                    lineEnding: edit.lineEnding,
                    to: edit.destination
                )
                written.append(edit)
            }
            return ApplyOutcome(
                succeeded: true,
                failedFileNames: [],
                rollbackFailedFileNames: []
            )
        } catch {
            let failedNames = activeEdit.map { [$0.destination.lastPathComponent] } ?? []
            var rollbackFailedNames: [String] = []
            // Best-effort rollback so a mid-batch write failure does not leave
            // partially updated wikilinks across the workspace; record any file
            // whose rollback fails so the UI can warn the user explicitly.
            for edit in written.reversed() {
                do {
                    try writeEncoded(
                        edit.original,
                        encoding: edit.encoding,
                        lineEnding: edit.lineEnding,
                        to: edit.destination
                    )
                } catch let rollbackError {
                    rollbackFailedNames.append(edit.destination.lastPathComponent)
                    NSLog(
                        "[WorkspaceLinkRelocation] Rollback failed for %@: %@",
                        edit.destination.path,
                        rollbackError.localizedDescription
                    )
                }
            }
            return ApplyOutcome(
                succeeded: false,
                failedFileNames: failedNames,
                rollbackFailedFileNames: rollbackFailedNames
            )
        }
    }

    /// A hydration/read can yield while File Provider or the user changes the
    /// source. Never move a different revision than the one link repair parsed.
    static func sourceIsCurrent(_ prepared: Prepared, at source: URL) -> Bool {
        WorkspaceFiles.isRegularFile(source)
            && WorkspaceFiles.fileStamp(source) == prepared.sourceStamp
    }

    /// Verify the moved file still contains the source we planned against.
    /// Fail closed on concurrent edits/iCloud changes; never overwrite blindly.
    static func apply(_ prepared: Prepared, to destination: URL) -> Bool {
        guard matchesOnDisk(
            url: destination,
            expectedText: prepared.original,
            encoding: prepared.encoding,
            lineEnding: prepared.lineEnding
        ) else {
            return false
        }
        if prepared.updated == prepared.original { return true }
        do {
            try writeEncoded(
                prepared.updated,
                encoding: prepared.encoding,
                lineEnding: prepared.lineEnding,
                to: destination
            )
            return true
        } catch {
            return false
        }
    }


}
