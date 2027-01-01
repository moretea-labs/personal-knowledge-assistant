import LeafspanShared
import SwiftUI
import MarkdownUI

private struct OptionalReadingPositionRestoration: ViewModifier {
    let identity: String
    let history: DocumentNavigationHistory?
    let ready: Bool
    let hasExplicitTarget: Bool

    func body(content: Content) -> some View {
        if let history {
            content.modifier(ReadingPositionRestoration(
                identity: identity,
                history: history,
                ready: ready,
                hasExplicitTarget: hasExplicitTarget
            ))
        } else {
            content
        }
    }
}

struct SecondaryNoteJumpRequest: Equatable {
    let id: UUID
    let heading: MarkdownOutlineHeading?
    let lineIndex: Int?

    init(heading: MarkdownOutlineHeading) {
        self.id = UUID()
        self.heading = heading
        self.lineIndex = nil
    }

    init(lineIndex: Int) {
        self.id = UUID()
        self.heading = nil
        self.lineIndex = lineIndex
    }
}

/// Independent secondary Markdown pane for Note A + Note B dual-pane对照写作.
/// Driven directly by an @Observable DocumentSession so edits never re-evaluate
/// the primary document pane or the root window chrome.
struct SecondaryNotePaneView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: DocumentSession
    var isActive: Bool = false
    var showsScrollOutlineRail: Bool = true
    var jumpRequest: SecondaryNoteJumpRequest? = nil
    var findRequestSequence: UInt64 = 0
    var navigationHistory: DocumentNavigationHistory? = nil
    var onActivate: (() -> Void)? = nil
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let widthAdjustment: Double
    let root: URL?
    /// Opens an internal (relative/root/file) link found in this pane's note.
    /// The note's own URL is passed so relative paths resolve from its directory.
    /// Returns `true` if the link resolved to a valid target.
    var onOpenInternalLink: (URL, URL?) -> Bool = { _, _ in false }
    var onHeadingNotFound: (() -> Void)? = nil
    var onSwitchNote: (() -> Void)? = nil
    let onSwapWithPrimary: @MainActor () async -> Void
    let onPromoteToPrimary: () -> Void
    let onClose: () -> Void

    private struct PreviewParseKey: Hashable {
        let sessionID: UUID
        let revision: UInt64
    }

    @State private var saveTask: Task<Void, Never>?
    @State private var saveError: String?
    @State private var isFlushingSave = false
    @State private var parsedContent: MarkdownContent?
    @State private var parsedSessionID: UUID?
    @State private var parsedRevision: UInt64?
    @State private var outlineHeadings: [MarkdownOutlineHeading] = []
    @State private var headingTitles: [Int: String] = [:]
    @State private var lastHandledJumpID: UUID?
    @State private var lastHandledFindSequence: UInt64 = 0
    @State private var liveJumpRequest: LiveMarkdownJumpRequest? = nil
    @State private var liveFindSequence: UInt64 = 0
    @State private var classicFindSequence: UInt64 = 0
    @State private var classicFocusController = ClassicSourceFocusController()
    @State private var classicHasMarkedText = false
    @StateObject private var headingLocationStore = MarkdownHeadingLocationStore()
    @StateObject private var editorPositionTracker = MarkdownEditorPositionTracker()
    @StateObject private var editorFocusObserver = SecondaryEditorFocusObserver()
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey) private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    private var editorEngineMode: LeafspanMarkdownEditorEngineMode {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw)
    }

    private var effectiveDocumentIdentity: String {
        session.fileURL?.standardizedFileURL.path ?? session.id.uuidString
    }

    private var scrollHeadings: [MarkdownOutlineHeading] {
        MarkdownOutline.scrollHeadings(from: outlineHeadings)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if let saveError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(saveError).font(.caption).lineLimit(1)
                    Spacer(minLength: 0)
                    Button(language.text("Dismiss")) { self.saveError = nil }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Color(nsColor: .controlBackgroundColor))
            }

            if editorEngineMode != .livePreview && session.readingMode == .read {
                previewContent
            } else {
                editorContent
            }
        }
        .background(theme.canvas)
        .onAppear {
            lastHandledFindSequence = findRequestSequence
        }
        .onChange(of: findRequestSequence) { _, _ in
            applyPendingFindRequest()
        }
        .task(id: PreviewParseKey(sessionID: session.id, revision: session.revision)) {
            let raw = session.draft
            let headings = await Task.detached(priority: .utility) {
                MarkdownOutline.headings(in: raw)
            }.value
            guard !Task.isCancelled else { return }
            if outlineHeadings != headings {
                outlineHeadings = headings
                var titles: [Int: String] = [:]
                for h in headings {
                    titles[h.id] = h.title
                }
                headingTitles = titles
            }
        }
        .onDisappear {
            handlePaneDisappear()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-secondary-note-pane")
    }

    private func handlePaneDisappear() {
        editorFocusObserver.detach()
        editorPositionTracker.detach()
        let pendingSave = saveTask
        saveTask = nil
        let session = session
        Task { @MainActor in
            pendingSave?.cancel()
            await pendingSave?.value
            _ = await DocumentSessionPersistence.flush(session)
        }
    }

    private var headerBar: some View {
        LeafspanSecondaryToolbarBar {
            Circle()
                .fill(isActive ? theme.brandAccent : Color.secondary.opacity(0.28))
                .frame(width: 6, height: 6)
                .help(language.text(isActive ? "Active pane" : "Click to focus this pane"))
            if let onSwitchNote {
                Button(action: onSwitchNote) {
                    LeafspanHoverContainer { hovered in
                        LeafspanToolbarPillLabel(
                            title: session.displayTitle,
                            systemImage: "doc.text",
                            showsChevron: true,
                            hovered: hovered
                        )
                    }
                }
                .buttonStyle(.plain)
                .help(language.text("Switch split pane note"))
            } else {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: "doc.text")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(
                            size: LeafspanRawTokens.HorizontalRhythm.opticalSymbolSize(for: "doc.text"),
                            weight: .regular
                        ))
                        .frame(
                            width: LeafspanRawTokens.HorizontalRhythm.iconBoxSize,
                            height: LeafspanRawTokens.HorizontalRhythm.iconBoxSize
                        )
                        .foregroundStyle(.secondary)
                    Text(session.displayTitle)
                        .font(.system(size: LeafspanRawTokens.HorizontalRhythm.labelSize, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(session.fileURL?.path ?? session.displayTitle)
                }
            }
            if session.isDirty {
                Circle()
                    .fill(theme.brandAccent)
                    .frame(width: 6, height: 6)
                    .help(language.text("Unsaved changes"))
            }
            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 2) {
                if editorEngineMode != .livePreview {
                    LeafspanHoverIconButton(
                        symbol: session.readingMode == .read ? "square.and.pencil" : "book",
                        size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                        cornerRadius: LeafspanRawTokens.Radius.smallControl,
                        symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                    ) {
                        onActivate?()
                        if session.readingMode == .edit {
                            runAfterSaveFlush {
                                session.readingMode = .read
                            }
                        } else {
                            session.readingMode = .edit
                        }
                    }
                    .disabled(isFlushingSave)
                    .help(language.text(session.readingMode == .read ? "Edit" : "Read"))
                    .accessibilityLabel(language.text(session.readingMode == .read ? "Edit" : "Read"))
                    .accessibilityIdentifier("pks-secondary-note-mode-toggle")
                }

                LeafspanHoverIconButton(
                    symbol: "arrow.left.arrow.right",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                ) {
                    runAfterSaveFlushAsync(onSwapWithPrimary)
                }
                .disabled(isFlushingSave)
                .help(language.text("Swap panes"))
                .accessibilityLabel(language.text("Swap panes"))
                .accessibilityIdentifier("pks-secondary-note-swap")

                LeafspanHoverIconButton(
                    symbol: "arrow.up.right.square",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                ) {
                    runAfterSaveFlush(onPromoteToPrimary)
                }
                .disabled(isFlushingSave)
                .help(language.text("Open note only"))
                .accessibilityLabel(language.text("Open note only"))
                .accessibilityIdentifier("pks-secondary-note-promote")

                LeafspanHoverIconButton(
                    symbol: "xmark",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                ) {
                    runAfterSaveFlush(onClose)
                }
                .disabled(isFlushingSave)
                .help(language.text("Close split pane"))
                .accessibilityLabel(language.text("Close split pane"))
                .accessibilityIdentifier("pks-secondary-note-close")
            }
        }
        .opacity(isActive ? 1.0 : 0.72)
    }

    private var editorContent: some View {
        let draftBinding = Binding<String>(
            get: { session.draft },
            set: { newValue in
                session.updateDraft(newValue)
                scheduleAutoSave()
            }
        )
        return GeometryReader { geometry in
            let horizontalInset: CGFloat = geometry.size.width < 560 ? 20 : NotesGeometry.documentInset
            let contentWidth = NotesGeometry.adaptiveDocumentWidth(
                viewportWidth: geometry.size.width,
                preferredWidth: theme.typography.pageWidth + widthAdjustment,
                horizontalInset: horizontalInset
            )
            let editorLayoutInsets = LiveMarkdownEditorLayoutInsets(
                contentWidth: contentWidth,
                horizontalInset: horizontalInset,
                trailingMinimumInset: max(horizontalInset, 28),
                topInset: NotesGeometry.documentInset,
                bottomInset: NotesGeometry.documentInset
            )
            Group {
                if editorEngineMode == .livePreview {
                    LiveMarkdownTextEditor(
                        text: draftBinding,
                        theme: theme,
                        fontSize: theme.typography.bodySize + fontAdjustment,
                        lineSpacing: CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9),
                        onOpenTags: nil,
                        onOpenLink: { link in
                            SecondaryNoteLinkPolicy.editorOpenHandled(
                                for: link,
                                draft: session.draft,
                                sourceURL: session.fileURL,
                                onJumpToHeading: { matched in
                                    let identity = session.fileURL?.standardizedFileURL.path ?? session.id.uuidString
                                    liveJumpRequest = LiveMarkdownJumpRequest(
                                        utf16Offset: matched.utf16Offset,
                                        noteURL: session.fileURL?.standardizedFileURL,
                                        documentIdentity: identity,
                                        sequence: (liveJumpRequest?.sequence ?? 0) &+ 1
                                    )
                                },
                                onHeadingNotFound: { onHeadingNotFound?() },
                                onOpenInternalLink: onOpenInternalLink,
                                openExternal: { NSWorkspace.shared.open($0) }
                            )
                        },
                        onConfigureTextView: { textView, scrollView in
                            NotesGeometry.configureMarkdownEditorTextView(textView)
                            scrollView.hasHorizontalScroller = false
                            LeafspanScrollChrome.apply(to: scrollView)
                            let identity = session.fileURL?.standardizedFileURL.path ?? session.id.uuidString
                            editorPositionTracker.tracksOutlineActivity = showsScrollOutlineRail
                            editorPositionTracker.attach(to: textView, identity: identity)
                            editorFocusObserver.attach(to: textView) {
                                onActivate?()
                            }
                        },
                        onResolveDroppedFileURLs: {
                            LeafspanDropLinkFormatter.formatDroppedFileLinks($0, relativeTo: session.fileURL, workspaceRoot: root)
                        },
                        workspaceRoot: root,
                        currentNoteURL: session.fileURL,
                        documentIdentity: session.fileURL?.standardizedFileURL.path ?? session.id.uuidString,
                        layoutInsets: editorLayoutInsets,
                        jumpRequest: liveJumpRequest,
                        findRequestSequence: liveFindSequence,
                        onFocusDidBegin: { onActivate?() }
                    )
                    .onAppear {
                        classicFocusController.acknowledgeFindSequence(classicFindSequence)
                    }
                } else {
                    let bodySize = theme.typography.bodySize + fontAdjustment
                    TextEditor(text: draftBinding)
                        .font(theme.resolvedBodyFont(size: bodySize))
                        .lineSpacing(CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9))
                        .foregroundColor(theme.ink)
                        .tint(theme.linkColor)
                        .scrollContentBackground(.hidden)
                        .overlay(alignment: .topLeading) {
                            ClassicSourceEmptyPlaceholderOverlay(
                                text: session.draft,
                                hasMarkedText: classicHasMarkedText,
                                language: language,
                                bodySize: bodySize,
                                design: theme.typography.design,
                                bodyFont: theme.resolvedBodyFont(size: bodySize),
                                ink: theme.ink
                            )
                        }
                        .background {
                            EditorTextViewProbe { textView, scrollView in
                                classicFocusController.onMarkedTextChanged = { hasMarked in
                                    if classicHasMarkedText != hasMarked {
                                        classicHasMarkedText = hasMarked
                                    }
                                }
                                classicFocusController.attach(textView)
                                classicFocusController.updateDocumentIdentity(effectiveDocumentIdentity)
                                NotesGeometry.configureMarkdownEditorTextView(textView)
                                scrollView.hasHorizontalScroller = false
                                LeafspanScrollChrome.apply(to: scrollView)
                                let sideInset = LiveMarkdownEditorLayoutInsets.horizontalContainerInset(
                                    viewportWidth: scrollView.contentSize.width,
                                    contentWidth: editorLayoutInsets.contentWidth,
                                    horizontalInset: editorLayoutInsets.horizontalInset,
                                    trailingMinimumInset: editorLayoutInsets.trailingMinimumInset
                                )
                                textView.textContainerInset = NSSize(
                                    width: sideInset,
                                    height: max(NotesGeometry.markdownSectionVerticalInset, editorLayoutInsets.topInset)
                                )
                                editorPositionTracker.tracksOutlineActivity = showsScrollOutlineRail
                                editorPositionTracker.attach(to: textView, identity: effectiveDocumentIdentity)
                                editorFocusObserver.attach(to: textView) {
                                    onActivate?()
                                }
                                _ = classicFocusController.applyJumpRequestIfNeeded(
                                    liveJumpRequest,
                                    currentNoteURL: session.fileURL,
                                    currentDocumentIdentity: effectiveDocumentIdentity
                                )
                                _ = classicFocusController.applyFindRequestIfNeeded(
                                    sequence: classicFindSequence,
                                    currentDocumentIdentity: effectiveDocumentIdentity
                                )
                            }
                            .frame(width: 0, height: 0)
                        }
                        .onChange(of: liveJumpRequest) { _, req in
                            _ = classicFocusController.applyJumpRequestIfNeeded(
                                req,
                                currentNoteURL: session.fileURL,
                                currentDocumentIdentity: effectiveDocumentIdentity
                            )
                        }
                        .onChange(of: effectiveDocumentIdentity) { _, identity in
                            classicFocusController.updateDocumentIdentity(identity)
                            _ = classicFocusController.applyJumpRequestIfNeeded(
                                liveJumpRequest,
                                currentNoteURL: session.fileURL,
                                currentDocumentIdentity: identity
                            )
                        }
                        .onDisappear {
                            classicFocusController.invalidate()
                        }
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
                .overlay(alignment: .trailing) {
                    if showsScrollOutlineRail, !scrollHeadings.isEmpty {
                        MarkdownEditorScrollOutline(
                            headings: scrollHeadings,
                            activity: editorPositionTracker.outlineActivity,
                            ink: theme.ink,
                            onSelect: { heading in
                                liveJumpRequest = LiveMarkdownJumpRequest(
                                    utf16Offset: heading.utf16Offset,
                                    noteURL: session.fileURL?.standardizedFileURL,
                                    documentIdentity: effectiveDocumentIdentity,
                                    sequence: (liveJumpRequest?.sequence ?? 0) &+ 1
                                )
                            }
                        )
                        .transition(.opacity)
                    }
                }
                .onChange(of: showsScrollOutlineRail) { _, shown in
                    editorPositionTracker.tracksOutlineActivity = shown
                }
                .onChange(of: jumpRequest?.id) { _, _ in
                    applyPendingEditorJump()
                }
                .onAppear {
                    applyPendingEditorJump()
                }
                .accessibilityIdentifier("pks-secondary-note-editor")
        }
    }

    private func applyPendingFindRequest() {
        guard findRequestSequence != 0, findRequestSequence != lastHandledFindSequence else { return }
        lastHandledFindSequence = findRequestSequence
        if session.readingMode == .read {
            session.readingMode = .edit
        }
        if editorEngineMode == .livePreview {
            classicFocusController.acknowledgeFindSequence(classicFindSequence)
            liveFindSequence &+= 1
            return
        }
        classicFindSequence &+= 1
        _ = classicFocusController.applyFindRequestIfNeeded(
            sequence: classicFindSequence,
            currentDocumentIdentity: effectiveDocumentIdentity
        )
    }

    private func applyPendingEditorJump() {
        guard let request = jumpRequest, request.id != lastHandledJumpID else { return }
        let targetOffset: Int
        if let heading = request.heading {
            lastHandledJumpID = request.id
            targetOffset = heading.utf16Offset
        } else if let lineIndex = request.lineIndex {
            lastHandledJumpID = request.id
            targetOffset = utf16Offset(forLineIndex: lineIndex, in: session.draft)
        } else {
            return
        }
        liveJumpRequest = LiveMarkdownJumpRequest(
            utf16Offset: targetOffset,
            noteURL: session.fileURL?.standardizedFileURL,
            documentIdentity: effectiveDocumentIdentity,
            sequence: (liveJumpRequest?.sequence ?? 0) &+ 1
        )
    }

    private func utf16Offset(forLineIndex targetLine: Int, in text: String) -> Int {
        guard targetLine > 0 else { return 0 }
        var currentLine = 0
        var offset = 0
        for scalar in text.unicodeScalars {
            if currentLine == targetLine { break }
            offset += scalar.utf16.count
            if scalar == "\n" {
                currentLine += 1
            }
        }
        return offset
    }

    private var previewContent: some View {
        GeometryReader { geometry in
            let horizontalInset: CGFloat = geometry.size.width < 560 ? 20 : NotesGeometry.documentInset
            let contentWidth = NotesGeometry.adaptiveDocumentWidth(
                viewportWidth: geometry.size.width,
                preferredWidth: theme.typography.pageWidth + widthAdjustment,
                horizontalInset: horizontalInset
            )
            let trackedLevels = Set(outlineHeadings.map(\.level))
            ScrollViewReader { scroll in
                ScrollView {
                    Group {
                        if let parsedContent {
                            MarkdownPreviewContentView(content: parsedContent)
                                .equatable()
                                .markdownTheme(MarkdownReadingThemeCache.theme(
                                    for: theme,
                                    fontAdjustment: fontAdjustment,
                                    lineAdjustment: lineAdjustment,
                                    centerDocumentTitle: true,
                                    headingSectionID: nil,
                                    trackedHeadingLevels: trackedLevels
                                ))
                                .font(theme.resolvedBodyFont(size: theme.typography.bodySize + fontAdjustment))
                                .markdownImageProvider(LocalMarkdownImageProvider(note: session.fileURL, root: root))
                                .environment(\.openURL, OpenURLAction { url in
                                    SecondaryNoteLinkPolicy.previewOpenResult(
                                        for: url,
                                        draft: session.draft,
                                        sourceURL: session.fileURL,
                                        onJumpToHeading: { matched in
                                            if let targetID = headingLocationStore.targetID(for: matched.id) {
                                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                                    scroll.scrollTo(targetID, anchor: .top)
                                                }
                                            }
                                        },
                                        onHeadingNotFound: { onHeadingNotFound?() },
                                        onOpenInternalLink: onOpenInternalLink
                                    )
                                })
                                .textSelection(.enabled)
                        } else {
                            ProgressView(language.text("Preparing Markdown preview…"))
                                .frame(maxWidth: .infinity, minHeight: 160)
                        }
                    }
                    .coordinateSpace(.named("markdown-reading-content"))
                    .background {
                        GeometryReader { contentGeometry in
                            let quantizedMinY = (contentGeometry.frame(in: .named("markdown-reading-viewport")).minY / 4).rounded() * 4
                            Color.clear.preference(
                                key: MarkdownContentOriginKey.self,
                                value: quantizedMinY
                            )
                        }
                    }
                    .frame(maxWidth: contentWidth, alignment: .topLeading)
                    .clipped()
                    .padding(.leading, horizontalInset)
                    .padding(.trailing, max(horizontalInset, scrollHeadings.isEmpty ? 28 : 38))
                    .padding(.vertical, NotesGeometry.documentInset)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .background {
                        EnclosingScrollViewProbe { scrollView in
                            scrollView.hasHorizontalScroller = false
                            LeafspanScrollChrome.apply(to: scrollView)
                        }
                        .frame(width: 0, height: 0)
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        session.readingMode = .edit
                    })
                }
                .modifier(OptionalReadingPositionRestoration(
                    identity: effectiveDocumentIdentity,
                    history: navigationHistory,
                    ready: parsedContent != nil,
                    hasExplicitTarget: jumpRequest != nil
                ))
                .coordinateSpace(.named("markdown-reading-viewport"))
                .onPreferenceChange(MarkdownHeadingLocationsKey.self) { newLocations in
                    headingLocationStore.replace(with: newLocations)
                    applyPendingPreviewJump(scroll: scroll)
                }
                .onPreferenceChange(MarkdownContentOriginKey.self) { contentOriginY in
                    headingLocationStore.updateContentOrigin(
                        contentOriginY ?? 0,
                        viewportHeight: geometry.size.height
                    )
                }
                .overlay {
                    if showsScrollOutlineRail, parsedContent != nil, !scrollHeadings.isEmpty {
                        MarkdownPreviewScrollOutline(
                            headings: scrollHeadings,
                            titles: headingTitles,
                            headingLocationStore: headingLocationStore,
                            ink: theme.ink,
                            viewportHeight: geometry.size.height
                        ) { heading, targetID in
                            if let targetID {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    scroll.scrollTo(targetID, anchor: .top)
                                }
                            } else if let fallbackID = headingLocationStore.targetID(for: heading.id) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    scroll.scrollTo(fallbackID, anchor: .top)
                                }
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .onChange(of: session.id) { _, _ in
                    headingLocationStore.reset()
                }
                .onChange(of: outlineHeadings) { _, next in
                    headingLocationStore.configure(
                        headings: next,
                        titles: headingTitles,
                        viewportHeight: geometry.size.height
                    )
                    applyPendingPreviewJump(scroll: scroll)
                }
                .onChange(of: jumpRequest?.id) { _, _ in
                    headingLocationStore.configure(
                        headings: outlineHeadings,
                        titles: headingTitles,
                        viewportHeight: geometry.size.height
                    )
                    applyPendingPreviewJump(scroll: scroll)
                }
                .onAppear {
                    headingLocationStore.configure(
                        headings: outlineHeadings,
                        titles: headingTitles,
                        viewportHeight: geometry.size.height
                    )
                    applyPendingPreviewJump(scroll: scroll)
                }
                .background(theme.canvas)
            }
        }
        .overlay {
            theme.splitPreviewWash
                .allowsHitTesting(false)
        }
        .task(id: PreviewParseKey(sessionID: session.id, revision: session.revision)) {
            if parsedContent != nil && parsedSessionID == session.id && parsedRevision == session.revision {
                return
            }
            let raw = session.draft
            let sid = session.id
            let rev = session.revision
            let parsed = await Task.detached(priority: .userInitiated) {
                MarkdownContent(MindMapOutline.previewMarkdown(in: raw))
            }.value
            guard !Task.isCancelled else { return }
            parsedContent = parsed
            parsedSessionID = sid
            parsedRevision = rev
        }
        .accessibilityIdentifier("pks-secondary-note-preview")
    }

    private func applyPendingPreviewJump(scroll: ScrollViewProxy) {
        guard let request = jumpRequest, request.id != lastHandledJumpID else { return }
        if let heading = request.heading {
            if let targetID = headingLocationStore.targetID(for: heading.id) {
                lastHandledJumpID = request.id
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    scroll.scrollTo(targetID, anchor: .top)
                }
            }
        } else if request.lineIndex != nil {
            // Switch to edit mode so line-level backlink jumps land on the exact line.
            session.readingMode = .edit
        }
    }

    private func scheduleAutoSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            guard !Task.isCancelled, session.isDirty else { return }
            let result = await DocumentSessionPersistence.flush(session)
            guard !Task.isCancelled else { return }
            switch result {
            case .saved:
                saveError = nil
            case .unavailable:
                saveError = language.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            case .failed(let error):
                saveError = error
            }
        }
    }

    private func runAfterSaveFlushAsync(
        _ action: @escaping @MainActor () async -> Void
    ) {
        guard !isFlushingSave else { return }
        isFlushingSave = true
        Task { @MainActor in
            defer { isFlushingSave = false }
            guard await flushSaveIfNeeded() else { return }
            await action()
        }
    }

    private func runAfterSaveFlush(_ action: @escaping @MainActor () -> Void) {
        guard !isFlushingSave else { return }
        isFlushingSave = true
        Task { @MainActor in
            defer { isFlushingSave = false }
            guard await flushSaveIfNeeded() else { return }
            action()
        }
    }

    @MainActor
    private func flushSaveIfNeeded() async -> Bool {
        let pendingSave = saveTask
        saveTask = nil

        // Cancellation cannot stop a detached writer that already began. Join it
        // before the explicit flush so an older autosave can never finish last.
        pendingSave?.cancel()
        await pendingSave?.value

        switch await DocumentSessionPersistence.flush(session) {
        case .saved:
            saveError = nil
            return true
        case .unavailable:
            saveError = language.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
            return false
        case .failed(let error):
            saveError = error
            return false
        }
    }

}

@MainActor
private final class SecondaryEditorFocusObserver: ObservableObject {
    weak var textView: NSTextView?
    private var observer: NSObjectProtocol?

    func attach(to textView: NSTextView, onBeginEditing: @escaping () -> Void) {
        if self.textView === textView && observer != nil { return }
        detach()
        self.textView = textView
        observer = NotificationCenter.default.addObserver(
            forName: NSText.didBeginEditingNotification,
            object: textView,
            queue: .main
        ) { _ in
            Task { @MainActor in
                onBeginEditing()
            }
        }
    }

    func detach() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        textView = nil
    }
}
