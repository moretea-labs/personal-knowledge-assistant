import SwiftUI
import MarkdownUI

/// Independent secondary Markdown pane for Note A + Note B dual-pane对照写作.
/// Driven directly by an @Observable DocumentSession so edits never re-evaluate
/// the primary document pane or the root window chrome.
struct SecondaryNotePaneView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let session: DocumentSession
    var isActive: Bool = false
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let widthAdjustment: Double
    let root: URL?
    /// Opens an internal (relative/root/file) link found in this pane's note.
    /// The note's own URL is passed so relative paths resolve from its directory.
    var onOpenInternalLink: (URL, URL?) -> Void = { _, _ in }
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

            if session.readingMode == .read {
                previewContent
            } else {
                editorContent
            }
        }
        .background(theme.canvas)
        .onDisappear {
            let pendingSave = saveTask
            saveTask = nil
            let session = session
            Task { @MainActor in
                pendingSave?.cancel()
                await pendingSave?.value
                _ = await DocumentSessionPersistence.flush(session)
            }
        }
        .accessibilityIdentifier("pks-secondary-note-pane")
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
                LeafspanHoverIconButton(
                    symbol: session.readingMode == .read ? "square.and.pencil" : "book",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                ) {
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
            TextEditor(text: draftBinding)
                .font(.system(
                    size: theme.typography.bodySize + fontAdjustment,
                    design: theme.typography.design
                ))
                .lineSpacing(CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9))
                .foregroundColor(theme.ink)
                .tint(theme.linkColor)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: contentWidth)
                .padding(.leading, horizontalInset)
                .padding(.trailing, max(horizontalInset, 28))
                .padding(.vertical, NotesGeometry.documentInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.canvas)
                .background {
                    EditorTextViewProbe { textView, scrollView in
                        NotesGeometry.configureMarkdownEditorTextView(textView)
                        LeafspanScrollChrome.apply(to: scrollView)
                    }
                    .frame(width: 0, height: 0)
                }
                .accessibilityIdentifier("pks-secondary-note-editor")
        }
    }

    private var previewContent: some View {
        GeometryReader { geometry in
            let horizontalInset: CGFloat = geometry.size.width < 560 ? 20 : NotesGeometry.documentInset
            let contentWidth = NotesGeometry.adaptiveDocumentWidth(
                viewportWidth: geometry.size.width,
                preferredWidth: theme.typography.pageWidth + widthAdjustment,
                horizontalInset: horizontalInset
            )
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
                            trackedHeadingLevels: []
                        ))
                        .font(.system(
                            size: theme.typography.bodySize + fontAdjustment,
                            design: theme.typography.design
                        ))
                        .markdownImageProvider(LocalMarkdownImageProvider(note: session.fileURL, root: root))
                        .environment(\.openURL, OpenURLAction { url in
                            if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                                return .systemAction
                            }
                            // In-note `#heading` anchors would otherwise scroll the primary
                            // pane; the secondary pane has no anchor scrolling yet.
                            guard url.scheme == nil || url.isFileURL,
                                  !url.relativeString.hasPrefix("#") else { return .discarded }
                            onOpenInternalLink(url, session.fileURL)
                            return .handled
                        })
                        .textSelection(.enabled)
                } else {
                    ProgressView(language.text("Preparing Markdown preview…"))
                        .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
                .frame(maxWidth: contentWidth, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.leading, horizontalInset)
                .padding(.trailing, max(horizontalInset, 28))
                .padding(.vertical, NotesGeometry.documentInset)
                .background {
                    EnclosingScrollViewProbe { scrollView in
                        LeafspanScrollChrome.apply(to: scrollView)
                    }
                    .frame(width: 0, height: 0)
                }
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    session.readingMode = .edit
                })
            }
            .background(theme.canvas)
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

    private func scheduleAutoSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            guard !Task.isCancelled, session.isDirty, let url = session.fileURL else { return }
            let snapshot = session.draft
            let revision = session.revision
            let writeError = await DocumentSessionPersistence.writeSnapshot(snapshot, to: url)
            guard !Task.isCancelled else { return }
            if let writeError {
                saveError = writeError
            } else {
                if session.revision == revision {
                    session.markSaved()
                }
                saveError = nil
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
