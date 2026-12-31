import LeafspanShared
import SwiftUI

struct IPadWikiLinkSuggestionBar: View {
    @Binding var text: String
    let selection: NSRange
    let candidates: [LeafspanWikiLinkCandidate]
    let currentNoteURL: URL?
    let workspaceRoot: URL?
    let theme: IPadActiveTheme
    var currentHeadings: [LeafspanMarkdownHeading] = []
    var maxColumnWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var hasMarkedText: Bool = false
    let onInsertedRange: (NSRange) -> Void
    var onCommitEdit: ((_ before: String, _ after: String, _ caretRange: NSRange) -> Void)? = nil
    var onResolveNoteHeadings: ((String) -> [String])? = nil
    var onCreateAndLink: ((String) -> String?)? = nil

    private var activeQuery: LeafspanWikiLinkQuery? {
        guard selection.length == 0, !hasMarkedText else { return nil }
        return LeafspanWikiLinkParser.activeQuery(in: text, caretUTF16Offset: selection.location)
    }

    private var rankedCandidates: [LeafspanWikiLinkCandidate] {
        guard let activeQuery, !activeQuery.isHeadingMode else { return [] }
        let currentRel = currentNoteURL.map { LeafspanWikiLinkCandidate.relativePath(for: $0, root: workspaceRoot) }
        return LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: activeQuery.noteQuery,
            excludingRelativePath: currentRel,
            limit: 6
        )
    }

    private var rankedHeadings: [String] {
        guard let activeQuery, let headingQuery = activeQuery.headingQuery else { return [] }
        let rawHeadings: [String]
        if activeQuery.isSameDocumentHeading {
            rawHeadings = currentHeadings.map(\.title)
        } else {
            rawHeadings = onResolveNoteHeadings?(activeQuery.noteQuery) ?? []
        }
        return LeafspanWikiLinkMatcher.rankHeadings(rawHeadings, query: headingQuery, limit: 6)
    }

    private var creatableTitle: String? {
        guard let activeQuery, onCreateAndLink != nil else { return nil }
        return LeafspanWikiLinkMatcher.creatableNoteTitle(for: activeQuery, candidates: candidates)
    }

    private var duplicateTitles: Set<String> {
        var counts: [String: Int] = [:]
        for c in rankedCandidates {
            counts[c.title, default: 0] += 1
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }

    private var hasSuggestionsToDisplay: Bool {
        guard let activeQuery else { return false }
        if activeQuery.isHeadingMode {
            return !rankedHeadings.isEmpty
        }
        return !rankedCandidates.isEmpty || creatableTitle != nil
    }

    var body: some View {
        if let query = activeQuery, hasSuggestionsToDisplay {
            let duplicates = duplicateTitles
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if query.isHeadingMode {
                        ForEach(rankedHeadings, id: \.self) { heading in
                            Button {
                                insertHeading(heading, for: query)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "number")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(theme.accent)
                                    Text(heading)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(theme.surface))
                                .overlay(
                                    Capsule().strokeBorder(theme.accent.opacity(0.25), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.wikilink.heading.\(heading)")
                        }
                    } else {
                        ForEach(rankedCandidates) { candidate in
                            Button {
                                insert(candidate, for: query)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: candidate.symbolName)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.accent)
                                    Text(candidate.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                    if candidate.isCloudPlaceholder {
                                        Image(systemName: "icloud.and.arrow.down")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(theme.mutedInk)
                                    }
                                    if duplicates.contains(candidate.title), let folder = candidate.parentFolder {
                                        Text(folder)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.mutedInk)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(theme.surface))
                                .overlay(
                                    Capsule().strokeBorder(theme.accent.opacity(0.25), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.wikilink.suggestion.\(candidate.id)")
                        }

                        if let title = creatableTitle {
                            Button {
                                createAndInsert(title: title, for: query)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.accent)
                                    Text(String(format: String(localized: "Create & Link “%@”"), title))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(theme.accent.opacity(0.10)))
                                .overlay(
                                    Capsule().strokeBorder(theme.accent.opacity(0.35), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.wikilink.createAndLink")
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
            .transition(.opacity)
            .frame(maxWidth: maxColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, bottomPadding)
            .accessibilityIdentifier("leafspan.wikilink.suggestion.bar")
        }
    }

    static func applying(
        _ candidate: LeafspanWikiLinkCandidate,
        to text: String,
        replacing range: NSRange
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let query = LeafspanWikiLinkQuery(query: candidate.title, replaceRangeUTF16: range)
        return LeafspanWikiLinkApplier.applyCandidate(candidate, for: query, in: text)
    }

    private func insert(_ candidate: LeafspanWikiLinkCandidate, for query: LeafspanWikiLinkQuery) {
        guard !hasMarkedText else { return }
        let before = text
        guard let result = LeafspanWikiLinkApplier.applyCandidate(candidate, for: query, in: before) else { return }
        commitEdit(before: before, after: result.updated, nextCaretUTF16: result.nextCaretUTF16)
    }

    static func resolvedHeadingTargetLink(
        forNoteQuery noteQuery: String,
        candidates: [LeafspanWikiLinkCandidate]
    ) -> String {
        let trimmed = noteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return noteQuery }
        let markdownCandidates = candidates.filter { candidate in
            let ext = (candidate.relativePath as NSString).pathExtension.lowercased()
            return ext == "md" || ext == "markdown"
        }
        if let exactPathMatch = markdownCandidates.first(where: {
            $0.linkTarget.caseInsensitiveCompare(trimmed) == .orderedSame
                || $0.relativePath.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return exactPathMatch.linkTarget
        }
        if let titleMatch = markdownCandidates.first(where: {
            $0.title.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return titleMatch.linkTarget
        }
        return trimmed
    }

    static func applyingHeading(
        _ heading: String,
        for query: LeafspanWikiLinkQuery,
        candidates: [LeafspanWikiLinkCandidate],
        in text: String
    ) -> (updated: String, nextCaretUTF16: Int)? {
        let resolvedTarget: String? = query.isSameDocumentHeading
            ? nil
            : resolvedHeadingTargetLink(forNoteQuery: query.noteQuery, candidates: candidates)
        return LeafspanWikiLinkApplier.applyHeading(
            heading,
            targetLink: resolvedTarget,
            for: query,
            in: text
        )
    }

    private func insertHeading(_ heading: String, for query: LeafspanWikiLinkQuery) {
        guard !hasMarkedText else { return }
        let before = text
        guard let result = Self.applyingHeading(
            heading,
            for: query,
            candidates: candidates,
            in: before
        ) else { return }
        commitEdit(before: before, after: result.updated, nextCaretUTF16: result.nextCaretUTF16)
    }

    private func createAndInsert(title: String, for query: LeafspanWikiLinkQuery) {
        guard !hasMarkedText else { return }
        let createdTarget = onCreateAndLink?(title) ?? title
        let before = text
        guard let result = LeafspanWikiLinkApplier.applyCreateAndLink(
            target: createdTarget,
            for: query,
            in: before
        ) else { return }
        commitEdit(before: before, after: result.updated, nextCaretUTF16: result.nextCaretUTF16)
    }

    private func commitEdit(before: String, after: String, nextCaretUTF16: Int) {
        let caretRange = NSRange(location: nextCaretUTF16, length: 0)
        if let onCommitEdit {
            onCommitEdit(before, after, caretRange)
        } else {
            text = after
            onInsertedRange(caretRange)
        }
    }
}

struct IPadTagSuggestionBar: View {
    @Binding var text: String
    let selection: NSRange
    let tags: [LeafspanTagSummary]
    let theme: IPadActiveTheme
    var maxColumnWidth: CGFloat? = nil
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0
    var hasMarkedText: Bool = false
    let onInsertedRange: (NSRange) -> Void
    var onCommitEdit: ((_ before: String, _ after: String, _ caretRange: NSRange) -> Void)? = nil

    private var activeQuery: LeafspanTagQuery? {
        guard selection.length == 0, !hasMarkedText else { return nil }
        return LeafspanTagAutocompleteParser.activeQuery(in: text, caretUTF16Offset: selection.location)
    }

    private var rankedTags: [LeafspanTagSummary] {
        guard let activeQuery else { return [] }
        return LeafspanTagAutocompleteMatcher.rank(tags: tags, query: activeQuery.query, limit: 8)
    }

    var body: some View {
        if let query = activeQuery, !rankedTags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(rankedTags) { tag in
                        Button {
                            insert(tag, for: query)
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag.hashDisplay)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(1)
                                if tag.documentCount > 0 {
                                    Text("\(tag.documentCount)")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.mutedInk)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(theme.surface))
                            .overlay(
                                Capsule().strokeBorder(theme.accent.opacity(0.25), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.tag.suggestion.\(tag.name)")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
            .transition(.opacity)
            .frame(maxWidth: maxColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, bottomPadding)
            .accessibilityIdentifier("leafspan.tag.suggestion.bar")
        }
    }

    private func insert(_ tag: LeafspanTagSummary, for query: LeafspanTagQuery) {
        guard !hasMarkedText else { return }
        let before = text
        guard let result = LeafspanTagAutocompleteApplier.applying(tag.name, for: query, in: before) else { return }
        let caretRange = NSRange(location: result.nextCaretUTF16, length: 0)
        if let onCommitEdit {
            onCommitEdit(before, result.updated, caretRange)
        } else {
            text = result.updated
            onInsertedRange(caretRange)
        }
    }
}


enum IPadWikiLinkAutocompleteSupport {
    static func candidates(
        from documents: [LeafspanDocument],
        protectedPaths: Set<String>,
        workspaceRoot: URL?
    ) -> [LeafspanWikiLinkCandidate] {
        let visibleDocs = IPadLockedNotePrivacyPolicy.filterDocuments(
            documents,
            protectedPaths: protectedPaths
        )
        return visibleDocs.map { doc in
            let isCloud = LeafspanCloudFileInspector.isDataless(doc.url)
                || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: doc.url)
            return LeafspanWikiLinkCandidate(
                document: doc,
                workspaceRoot: workspaceRoot,
                isCloudPlaceholder: isCloud
            )
        }
    }

    @MainActor
    static func headings(
        forNoteQuery noteQuery: String,
        workspace: IPadWorkspaceCoordinator,
        protectedPaths: Set<String>,
        activeNoteURL: URL? = nil,
        activeDraft: String? = nil
    ) -> [String] {
        headings(
            forNoteQuery: noteQuery,
            documents: workspace.flattenedOpenableDocuments,
            workspaceRoot: workspace.root,
            protectedPaths: protectedPaths,
            activeNoteURL: activeNoteURL,
            activeDraft: activeDraft
        )
    }

    static func headings(
        forNoteQuery noteQuery: String,
        documents: [LeafspanDocument],
        workspaceRoot: URL?,
        protectedPaths: Set<String>,
        activeNoteURL: URL? = nil,
        activeDraft: String? = nil
    ) -> [String] {
        let trimmed = noteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let visibleMarkdown = IPadLockedNotePrivacyPolicy.filterDocuments(
            documents,
            protectedPaths: protectedPaths
        ).filter { $0.kind == .markdown }

        let matched = visibleMarkdown.first { doc in
            let candidate = LeafspanWikiLinkCandidate(document: doc, workspaceRoot: workspaceRoot)
            return candidate.linkTarget.caseInsensitiveCompare(trimmed) == .orderedSame
                || candidate.relativePath.caseInsensitiveCompare(trimmed) == .orderedSame
        } ?? visibleMarkdown.first { doc in
            let candidate = LeafspanWikiLinkCandidate(document: doc, workspaceRoot: workspaceRoot)
            return candidate.title.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        guard let matched else { return [] }

        let targetURL = matched.url.standardizedFileURL
        if let activeNoteURL,
           targetURL == activeNoteURL.standardizedFileURL,
           let activeDraft {
            return LeafspanMarkdownParser.headings(in: activeDraft).map(\.title)
        }

        guard !LeafspanPathSecurity.isSymbolicLink(at: targetURL),
              !LeafspanCloudFileInspector.isDataless(targetURL),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: targetURL) else {
            return []
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 512 * 1024 {
            return []
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: targetURL),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return []
        }
        return LeafspanMarkdownParser.headings(in: decoded.textNormalizedLF).map(\.title)
    }

    @MainActor
    static func createNoteForWikiLink(
        title: String,
        near currentNoteURL: URL?,
        workspace: IPadWorkspaceCoordinator
    ) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let dir = currentNoteURL?.deletingLastPathComponent()
        guard let created = workspace.createNewNote(
            title: trimmed,
            inDirectory: dir,
            selectImmediately: false
        ) else {
            return nil
        }
        return LeafspanWikiLinkCandidate(document: created, workspaceRoot: workspace.root).linkTarget
    }
}
