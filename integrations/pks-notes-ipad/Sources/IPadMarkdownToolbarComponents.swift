import LeafspanShared
import SwiftUI

/// Horizontal Markdown formatting & quick-insert bar shared by iPad and compact iPhone (`IOS-PHONE-02`).
struct IPadMarkdownQuickInsertBar: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.locale) private var locale

    let theme: IPadActiveTheme
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onInsertSnippet: (String) -> Void
    let onInsertSketch: (LeafspanHandwrittenStarterTemplate) -> Void
    let onShowAssetPicker: () -> Void
    var onDismissKeyboard: (() -> Void)? = nil

    private var isCompact: Bool { horizontalSizeClass == .compact }
    private var buttonHeight: CGFloat { isCompact ? 42 : 38 }

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 16) {
            HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button(action: onUndo) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(canUndo ? theme.ink : theme.mutedInk)
                            .frame(minWidth: 36, minHeight: buttonHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canUndo)
                    .accessibilityLabel(String(localized: "Undo"))

                    Button(action: onRedo) {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(canRedo ? theme.ink : theme.mutedInk)
                            .frame(minWidth: 36, minHeight: buttonHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canRedo)
                    .accessibilityLabel(String(localized: "Redo"))

                    Rectangle()
                        .fill(theme.hairline)
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 2)

                    quickInsertButton(label: "H1", snippet: "\n# ")
                    quickInsertButton(label: "H2", snippet: "\n## ")
                    quickInsertButton(symbol: "bold", snippet: "**text**", accessibility: String(localized: "Bold"))
                    quickInsertButton(symbol: "italic", snippet: "*text*", accessibility: String(localized: "Italic"))
                    quickInsertButton(symbol: "text.quote", snippet: "\n> ", accessibility: String(localized: "Quote"))
                    quickInsertButton(symbol: "chevron.left.forwardslash.chevron.right", snippet: "\n```\n\n```\n", accessibility: String(localized: "Code Block"))
                    quickInsertButton(symbol: "list.bullet", snippet: "\n- ", accessibility: String(localized: "Bullet List"))
                    quickInsertButton(symbol: "list.number", snippet: "\n1. ", accessibility: String(localized: "Numbered List"))
                    quickInsertButton(symbol: "checklist", snippet: "\n- [ ] ", accessibility: String(localized: "Checklist"))
                    quickInsertButton(symbol: "link", snippet: "[title](url)", accessibility: String(localized: "Link"))
                    quickInsertButton(symbol: "link.badge.plus", snippet: "[[]]", accessibility: String(localized: "Wiki Link"))
                    Menu {
                        Button {
                            onInsertSketch(.flowchart)
                        } label: {
                            Label(String(localized: "Flowchart"), systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        Button {
                            onInsertSketch(.blank)
                        } label: {
                            Label(String(localized: "Blank"), systemImage: "pencil.and.scribble")
                        }
                        Menu {
                            let studyLanguage = LeafspanStudyLanguage.resolve(locale: locale)
                            ForEach(LeafspanMermaidTemplate.allCases) { template in
                                Button {
                                    onInsertSnippet("\n\(template.markdownSnippet(language: studyLanguage))\n")
                                } label: {
                                    Label(template.localizedTitle(language: studyLanguage), systemImage: template.symbolName)
                                }
                            }
                        } label: {
                            Label(
                                LeafspanMermaidTemplate.menuTitle(language: LeafspanStudyLanguage.resolve(locale: locale)),
                                systemImage: "rectangle.3.group"
                            )
                        }
                        Divider()
                        Button(action: onShowAssetPicker) {
                            Label(String(localized: "Insert Existing Sketch / Image…"), systemImage: "photo.on.rectangle.angled")
                        }
                    } label: {
                        Image(systemName: "pencil.and.scribble")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(minWidth: 40, minHeight: buttonHeight)
                            .contentShape(Rectangle())
                    } primaryAction: {
                        onInsertSketch(.flowchart)
                    }
                    .accessibilityLabel(String(localized: "Insert Sketch"))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .clipped()
            if let onDismissKeyboard {
                Rectangle()
                    .fill(theme.hairline)
                    .frame(width: 1, height: 18)
                Button(action: onDismissKeyboard) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .frame(minWidth: 42, minHeight: buttonHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Hide Keyboard"))
                .accessibilityIdentifier("leafspan.markdown.hideKeyboard")
                .padding(.trailing, 4)
            }
            }
            .frame(maxWidth: isCompact ? .infinity : 700)
        }
    }

    private func quickInsertButton(label: String, snippet: String) -> some View {
        Button {
            onInsertSnippet(snippet)
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(theme.ink)
                .frame(minWidth: 40, minHeight: buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickInsertButton(symbol: String, snippet: String, accessibility: String) -> some View {
        Button {
            onInsertSnippet(snippet)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.ink)
                .frame(minWidth: 40, minHeight: buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
    }
}

/// Adaptive Markdown heading outline popover (iPad) / half-sheet (iPhone compact).
struct IPadMarkdownOutlineSheet: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    let headings: [LeafspanMarkdownHeading]
    let theme: IPadActiveTheme
    let onSelectHeading: (Int) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(headings.enumerated()), id: \.element.id) { idx, heading in
                        Button {
                            onSelectHeading(idx)
                        } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(heading.level == 1 ? theme.accent : theme.mutedInk.opacity(0.45))
                                    .frame(width: 3, height: heading.level == 1 ? 16 : 12)

                                Text(heading.title)
                                    .font(heading.level == 1 ? .subheadline.weight(.semibold) : .subheadline)
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 0)
                            }
                            .padding(.leading, CGFloat(max(0, heading.level - 1)) * 14)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .background(theme.canvas)
            .navigationTitle(String(localized: "Outline"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if IPadMarkdownCompactModalPolicy.shouldShowDoneButton(isCompact: horizontalSizeClass == .compact) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Done")) {
                            dismiss()
                        }
                        .accessibilityIdentifier("leafspan.markdown.outline.done")
                    }
                }
            }
        }
        .adaptivePopoverFrame(width: 300, height: 380)
        .presentationDetents([.medium, .large])
    }
}

/// Resolves internal `leafspan-wikilink://` and relative file links for iOS Markdown previews.
enum IPadMarkdownLinkResolver {
    /// Extracts a percent-decoded, non-empty `#fragment` from a Markdown or WikiLink URL.
    static func decodedFragment(from link: URL) -> String? {
        let raw: String?
        if link.scheme?.lowercased() == LeafspanWikiLinkCodec.scheme {
            raw = LeafspanWikiLinkCodec.decodeTarget(from: link)?.fragment
        } else {
            let direct = link.fragment
            if let direct, !direct.isEmpty {
                raw = direct
            } else if let hashIndex = link.relativeString.firstIndex(of: "#") {
                raw = String(link.relativeString[link.relativeString.index(after: hashIndex)...])
            } else {
                raw = nil
            }
        }
        guard let raw else { return nil }
        let decoded = (raw.removingPercentEncoding ?? raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    /// Matches a decoded `#fragment` string against `LeafspanMarkdownHeading.id`
    /// using the shared `LeafspanWorkspaceIndexParser.headingSlug` contract.
    static func matchingHeadingID(
        forFragment rawFragment: String,
        in headings: [LeafspanMarkdownHeading]
    ) -> Int? {
        let decoded = (rawFragment.removingPercentEncoding ?? rawFragment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return nil }
        if let exact = headings.first(where: { $0.title.localizedCaseInsensitiveCompare(decoded) == .orderedSame }) {
            return exact.id
        }
        let wantedSlug = LeafspanWorkspaceIndexParser.headingSlug(decoded)
        guard !wantedSlug.isEmpty else { return nil }
        return headings.first(where: { LeafspanWorkspaceIndexParser.headingSlug($0.title) == wantedSlug })?.id
    }

    /// Resolves a same-document `#anchor` link to the matching `LeafspanMarkdownHeading.id`
    /// using the shared `LeafspanWorkspaceIndexParser.headingSlug` normalization contract.
    static func matchingHeadingID(
        forAnchorURL link: URL,
        in headings: [LeafspanMarkdownHeading]
    ) -> Int? {
        guard LeafspanLinkKind.classify(url: link, rawString: link.relativeString) == .sameDocumentAnchor,
              let fragment = decodedFragment(from: link) else {
            return nil
        }
        return matchingHeadingID(forFragment: fragment, in: headings)
    }

    enum LinkOpenDisposition: Equatable {
        case handled
        case systemAction
        case discarded

        var openURLResult: OpenURLAction.Result {
            switch self {
            case .handled: .handled
            case .systemAction: .systemAction
            case .discarded: .discarded
            }
        }
    }

    static func linkOpenDisposition(
        for link: URL,
        onOpenLink: ((URL) -> Bool)?,
        openInternal: (URL) -> Bool
    ) -> LinkOpenDisposition {
        if onOpenLink?(link) == true || openInternal(link) {
            return .handled
        }
        return LeafspanLinkKind.classify(url: link, rawString: link.absoluteString) == .externalWeb
            ? .systemAction
            : .discarded
    }

    static func openURLActionResult(
        for link: URL,
        onOpenLink: ((URL) -> Bool)?,
        openInternal: (URL) -> Bool
    ) -> OpenURLAction.Result {
        linkOpenDisposition(for: link, onOpenLink: onOpenLink, openInternal: openInternal).openURLResult
    }

    @MainActor
    static func applyPendingAnchor(
        _ pending: IPadPendingMarkdownAnchor?,
        loadedURL: URL?,
        documentURL: URL,
        loadFailed: Bool,
        draft: String,
        cachedHeadings: [LeafspanMarkdownHeading],
        mode: IPadMarkdownMode,
        isLivePreviewEngine: Bool,
        setMode: (IPadMarkdownMode) -> Void,
        scrollToHeading: (Int) -> Void,
        consumeToken: ((UInt64) -> Void)?
    ) {
        guard let pending,
              !loadFailed,
              loadedURL?.standardizedFileURL == documentURL.standardizedFileURL else {
            return
        }
        if mode == .mindMap {
            setMode(isLivePreviewEngine ? .edit : .read)
        }
        let pool = cachedHeadings.isEmpty ? LeafspanMarkdownParser.headings(in: draft) : cachedHeadings
        if let headingID = matchingHeadingID(forFragment: pending.fragment, in: pool) {
            scrollToHeading(headingID)
        }
        consumeToken?(pending.token)
    }

    @MainActor
    static func openOrScrollToAnchor(
        link: URL,
        sourceURL: URL,
        draft: String,
        cachedHeadings: [LeafspanMarkdownHeading],
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        scrollToHeading: (Int) -> Void
    ) -> Bool {
        let headingPool = cachedHeadings.isEmpty ? LeafspanMarkdownParser.headings(in: draft) : cachedHeadings
        if let headingID = matchingHeadingID(forAnchorURL: link, in: headingPool) {
            scrollToHeading(headingID)
            return true
        }
        if let match = resolve(link: link, sourceURL: sourceURL, workspace: workspace),
           match.kind == .markdown,
           match.url.standardizedFileURL == sourceURL.standardizedFileURL,
           let fragment = decodedFragment(from: link) {
            if let headingID = matchingHeadingID(forFragment: fragment, in: headingPool) {
                scrollToHeading(headingID)
                return true
            }
            return false
        }
        return open(link: link, sourceURL: sourceURL, workspace: workspace, foundation: foundation)
    }

    @MainActor
    static func open(
        link: URL,
        sourceURL: URL,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState
    ) -> Bool {
        guard let match = resolve(link: link, sourceURL: sourceURL, workspace: workspace) else {
            return false
        }
        if match.kind == .pdf, let nav = LeafspanPDFNavigationTarget(url: link) {
            foundation.enqueuePDFNavigation(target: nav, for: match)
        } else if match.kind == .handwritten,
                  let page = leafnotePageNumber(from: link) {
            foundation.updateSession(document: match) { session in
                session.viewport.page = page
            }
        } else if match.kind == .markdown,
                  let fragment = decodedFragment(from: link) {
            foundation.enqueueMarkdownAnchor(fragment: fragment, for: match)
        }
        if foundation.isSplit, foundation.interaction.companionDocumentID == match.id {
            foundation.focusPane(.companion)
            return true
        }
        if foundation.isSplit, foundation.interaction.primaryDocumentID == match.id {
            foundation.focusPane(.primary)
            return true
        }
        workspace.selectedDocument = match
        return true
    }

    /// Opens an embedded `.leafnote` sketch as the primary document, preserving any 0-based page anchor.
    @MainActor
    static func openLeafnote(
        _ doc: LeafspanDocument,
        pageIndex: Int? = nil,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState
    ) {
        if let pageIndex, pageIndex >= 0 {
            foundation.updateSession(document: doc) { session in
                session.viewport.page = pageIndex + 1
            }
        }
        workspace.selectedDocument = doc
    }

    /// Opens an embedded `.leafnote` sketch in the companion split pane, preserving any 0-based page anchor.
    @MainActor
    static func splitLeafnote(
        _ doc: LeafspanDocument,
        pageIndex: Int? = nil,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController? = nil
    ) {
        guard IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: doc.url,
            isAppLocked: appLock?.isLocked ?? false,
            protectedPaths: appLock?.contentProtectedNotePaths ?? []
        ) else {
            return
        }
        if let pageIndex, pageIndex >= 0 {
            foundation.updateSession(document: doc) { session in
                session.viewport.page = pageIndex + 1
            }
        }
        foundation.activateCompanion(doc)
    }

    @MainActor
    static func resolve(
        link: URL,
        sourceURL: URL,
        workspace: IPadWorkspaceCoordinator
    ) -> LeafspanDocument? {
        if link.scheme == "leafspan-wikilink" {
            return resolveWikiLink(link, sourceURL: sourceURL, workspace: workspace)
        }
        if link.isFileURL || link.scheme == nil {
            return resolveFileLink(link, sourceURL: sourceURL, workspace: workspace)
        }
        return nil
    }

    @MainActor
    private static func resolveWikiLink(
        _ link: URL,
        sourceURL: URL,
        workspace: IPadWorkspaceCoordinator
    ) -> LeafspanDocument? {
        guard let decoded = LeafspanWikiLinkCodec.decodeTarget(from: link) else { return nil }
        let targetName = decoded.target
        let openable = workspace.flattenedOpenableDocuments

        if targetName.contains("/") {
            let normalized = targetName.lowercased()
            let suffixes = ["", ".md", ".markdown", ".pdf", ".leafnote"].map { "/" + normalized + $0 }
            if let pathMatch = openable.first(where: { doc in
                let stdPath = doc.url.standardizedFileURL.path.lowercased()
                return suffixes.contains { stdPath.hasSuffix($0) }
            }) {
                return pathMatch
            }
        }

        let matchesTarget: (LeafspanDocument) -> Bool = { doc in
            doc.name.localizedCaseInsensitiveCompare(targetName) == .orderedSame
                || doc.url.lastPathComponent.localizedCaseInsensitiveCompare(targetName) == .orderedSame
        }
        let sourceDirPath = sourceURL.deletingLastPathComponent().standardizedFileURL.path
        if let siblingMatch = openable.first(where: {
            $0.url.deletingLastPathComponent().standardizedFileURL.path == sourceDirPath && matchesTarget($0)
        }) {
            return siblingMatch
        }
        if let rootDirPath = workspace.root?.standardizedFileURL.path,
           let rootMatch = openable.first(where: {
               $0.url.deletingLastPathComponent().standardizedFileURL.path == rootDirPath && matchesTarget($0)
           }) {
            return rootMatch
        }
        return openable.first(where: matchesTarget)
    }

    @MainActor
    private static func resolveFileLink(
        _ link: URL,
        sourceURL: URL,
        workspace: IPadWorkspaceCoordinator
    ) -> LeafspanDocument? {
        if link.isFileURL {
            return resolveCandidate(link.standardizedFileURL, workspace: workspace)
        }
        let cleanPath = link.path
        guard !cleanPath.isEmpty else { return nil }
        if !cleanPath.hasPrefix("/") {
            let candidate = sourceURL.deletingLastPathComponent()
                .appendingPathComponent(cleanPath)
                .standardizedFileURL
            if let direct = resolveCandidate(candidate, workspace: workspace) {
                return direct
            }
        }
        guard let root = workspace.root else { return nil }
        let rel = cleanPath.hasPrefix("/") ? String(cleanPath.dropFirst()) : cleanPath
        guard !rel.isEmpty else { return nil }
        let rootResolved = root.appendingPathComponent(rel).standardizedFileURL
        return resolveCandidate(rootResolved, workspace: workspace)
    }

    @MainActor
    private static func resolveCandidate(
        _ candidate: URL,
        workspace: IPadWorkspaceCoordinator
    ) -> LeafspanDocument? {
        if let direct = workspace.document(at: candidate) {
            return direct
        }
        if candidate.pathExtension.isEmpty {
            for ext in ["md", "markdown"] {
                if let fallback = workspace.document(at: candidate.appendingPathExtension(ext)) {
                    return fallback
                }
            }
        }
        return nil
    }

    /// Parses a 0-based `.leafnote` page index from an embed anchor or link fragment (`#page-3`, `#p3`, `#p.3`, `#3`).
    static func leafnotePageIndex(fromAnchor rawAnchor: String?) -> Int? {
        LeafspanMarkdownLeafnoteEmbeds.optionalPageIndex(fromFragment: rawAnchor)
    }

    static func leafnotePageNumber(from link: URL) -> Int? {
        leafnotePageIndex(fromAnchor: link.fragment).map { $0 + 1 }
    }
}

/// Resolves initial and external page-jump navigation for `IPadHandwrittenNoteView`.
enum IPadHandwrittenPageNavigationPolicy {
    static func initialPageIndex(
        explicitPage: Int?,
        sessionPage: Int?,
        pageCount: Int
    ) -> Int {
        let oneBased = max(1, explicitPage ?? sessionPage ?? 1)
        let safeCount = max(1, pageCount)
        return min(max(0, oneBased - 1), safeCount - 1)
    }

    static func externalPageIndex(
        requestedPage: Int?,
        currentIndex: Int,
        pageCount: Int,
        latestSessionPage: Int?
    ) -> Int? {
        guard let requestedPage, requestedPage > 0, pageCount > 0 else { return nil }
        // Ignore stale intermediate initialPage deliveries if the session has already moved on.
        if let latestSessionPage, latestSessionPage != requestedPage {
            return nil
        }
        let clamped = min(max(0, requestedPage - 1), pageCount - 1)
        return clamped == currentIndex ? nil : clamped
    }

    static func makeDefaultDocumentDescriptor() -> (descriptor: LeafspanInkDocumentDescriptor, initialLayer: LeafspanInkLayerDescriptor) {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let initialLayer = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-page-1"),
            pageID: pageID
        )
        let descriptor = LeafspanInkDocumentDescriptor(
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkCanvasSize(width: 1024, height: 1366)
                    )
                )
            ],
            layers: [initialLayer]
        )
        return (descriptor, initialLayer)
    }
}

/// Adaptive segmented Read / Edit / Mind Map pill shared by iPad and iPhone toolbars.
struct IPadMarkdownModePill: View {
    let mode: IPadMarkdownMode
    let compact: Bool
    let disabled: Bool
    var isLivePreview: Bool = false
    let theme: IPadActiveTheme
    let onSelectMode: (IPadMarkdownMode) -> Void

    var body: some View {
        let modes: [IPadMarkdownMode] = isLivePreview ? [.edit, .mindMap] : [.read, .edit, .mindMap]
        HStack(spacing: 2) {
            ForEach(modes, id: \.self) { candidate in
                let isSelected = candidate == mode
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        onSelectMode(candidate)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: candidate.symbolName)
                            .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                        if !compact || isSelected {
                            Text(candidate.title)
                                .font(.system(size: compact ? 12 : 13, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: !compact, vertical: false)
                        }
                    }
                    .foregroundStyle(isSelected ? theme.ink : theme.secondaryInk)
                    .padding(.horizontal, compact ? 10 : 12)
                    .padding(.vertical, compact ? 5 : 6)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(theme.canvas)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(theme.hairline, lineWidth: 0.5)
                                )
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title)
                .accessibilityIdentifier("leafspan.markdown.mode.\(String(describing: candidate))")
            }
        }
        .padding(3)
        .background(
            Capsule(style: .continuous)
                .fill(theme.surface)
        )
        .disabled(disabled)
    }
}

/// Native keyboard-attached Markdown formatting accessory for iPhone & iPad (`IOS-PHONE-02`).
struct IPadMarkdownKeyboardAccessory: View {
    let theme: IPadActiveTheme
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onApplyCommand: (MarkdownEditCommand) -> Void
    let onSmartPaste: () -> Void
    let onIndent: (Bool) -> Void
    let onInsertSnippet: (String) -> Void
    let onInsertSketch: () -> Void
    let onShowAssetPicker: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                accessoryButton(symbol: "arrow.uturn.backward", label: String(localized: "Undo"), action: onUndo)
                    .disabled(!canUndo)
                accessoryButton(symbol: "arrow.uturn.forward", label: String(localized: "Redo"), action: onRedo)
                    .disabled(!canRedo)
                accessoryButton(symbol: "doc.on.clipboard", label: String(localized: "Smart Paste"), action: onSmartPaste)
                Divider().frame(height: 16).padding(.horizontal, 2)
                Button { onApplyCommand(.heading(2)) } label: {
                    Text("H2")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Heading 2"))
                accessoryButton(symbol: "bold", label: String(localized: "Bold")) { onApplyCommand(.bold) }
                accessoryButton(symbol: "italic", label: String(localized: "Italic")) { onApplyCommand(.italic) }
                accessoryButton(symbol: "checklist", label: String(localized: "Checklist")) { onApplyCommand(.task) }
                accessoryButton(symbol: "increase.indent", label: String(localized: "Increase Indent")) { onIndent(false) }
                accessoryButton(symbol: "decrease.indent", label: String(localized: "Decrease Indent")) { onIndent(true) }
                accessoryButton(symbol: "text.quote", label: String(localized: "Quote")) { onApplyCommand(.quote) }
                accessoryButton(symbol: "chevron.left.forwardslash.chevron.right", label: String(localized: "Code")) { onApplyCommand(.inlineCode) }
                accessoryButton(symbol: "link.badge.plus", label: String(localized: "Link")) { onInsertSnippet("[[]]") }
                accessoryButton(symbol: "pencil.and.scribble", label: String(localized: "Insert Sketch"), action: onInsertSketch)
                accessoryButton(symbol: "photo.on.rectangle.angled", label: String(localized: "Insert Existing Sketch / Image"), action: onShowAssetPicker)
            }
            .foregroundStyle(theme.ink)
        }
    }

    private func accessoryButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(minWidth: 32, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

struct IPadEditorEngineToggleButton: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    let theme: IPadActiveTheme
    let compact: Bool

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                editorEngineModeRaw = isLive
                    ? LeafspanMarkdownEditorEngineMode.classicSource.rawValue
                    : LeafspanMarkdownEditorEngineMode.livePreview.rawValue
            }
        } label: {
            Image(systemName: isLive ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
                .font(.system(size: compact ? 13.5 : 15, weight: .medium))
                .foregroundStyle(isLive ? theme.accent : theme.ink)
                .frame(width: compact ? 30 : 32, height: compact ? 30 : 32)
                .background(
                    Circle().fill(compact ? theme.surface : .clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isLive
                ? String(localized: "Switch to Classic Source & Split")
                : String(localized: "Switch to Live Preview")
        )
        .accessibilityIdentifier("leafspan.markdown.engineToggle")
    }
}

struct IPadMarkdownStudyNoteHeaderBar: View {
    let url: URL
    let mode: IPadMarkdownMode
    let isLivePreview: Bool
    let isDirty: Bool
    let loadFailed: Bool
    let theme: IPadActiveTheme
    let voiceEngine: LeafspanVoiceCaptureEngine
    let onSelectMode: (IPadMarkdownMode) -> Void
    let onToggleVoice: () -> Void
    let onSave: () -> Void
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accent)
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
            IPadCloudStatusBadge(url: url)
            Spacer(minLength: 4)
            IPadMarkdownModePill(
                mode: mode,
                compact: true,
                disabled: loadFailed,
                isLivePreview: isLivePreview,
                theme: theme,
                onSelectMode: onSelectMode
            )
            IPadLiveVoiceToolbarButton(engine: voiceEngine, theme: theme, compact: true, onTap: onToggleVoice)
            if isDirty {
                Button(action: onSave) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.accent)
                        .frame(
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Save"))
            }
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.secondaryInk)
                        .frame(
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Close Companion"))
                .accessibilityIdentifier("leafspan.companion.close")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(theme.sidebarCanvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 0.5)
        }
    }
}
