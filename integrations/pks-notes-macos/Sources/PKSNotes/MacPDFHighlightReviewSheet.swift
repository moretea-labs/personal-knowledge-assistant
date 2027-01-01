import LeafspanShared
import SwiftUI

extension AppLanguage {
    var studyLanguage: LeafspanStudyLanguage {
        switch resolved {
        case .simplifiedChinese: return .simplifiedChinese
        case .japanese: return .japanese
        case .english, .system: return .english
        }
    }
}

struct MacPendingPDFDigestConflict: Equatable {
    let pdfURL: URL
    let existingURL: URL
    let newCopyURL: URL
    let isCloudPlaceholder: Bool
    let markdown: String
}

enum MacPDFStudyDigestSupport {
    enum DigestExportPreparation: Equatable {
        case cloudUnavailable
        case write(url: URL, markdown: String)
        case needsResolution(existingURL: URL, newCopyURL: URL, isCloudPlaceholder: Bool, markdown: String)
    }

    static func digestEntries(
        from annotations: [PDFStudyAnnotation],
        pdfURL: URL,
        root: URL?
    ) -> [LeafspanPDFHighlightDigestEntry] {
        annotations.map { item in
            let citationLink: String? = root.flatMap { workspaceRoot in
                PDFCitationReferenceComposer.destination(
                    for: pdfURL,
                    page: item.page,
                    root: workspaceRoot,
                    anchor: item.anchor
                ).map { "[p.\(item.page)](\($0))" }
            }
            return LeafspanPDFHighlightDigestEntry(
                id: item.id.uuidString,
                pageNumber: item.page,
                kind: highlightKind(for: item.kind),
                excerpt: item.quote,
                note: item.note,
                citationLink: citationLink
            )
        }
    }

    private static func highlightKind(for markup: LeafspanPDFMarkupKind?) -> LeafspanPDFHighlightKind {
        switch markup ?? .highlight {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeOut: return .strikeOut
        case .note: return .note
        }
    }

    static func prepareDigestExport(
        pdfURL: URL,
        annotations: [PDFStudyAnnotation],
        root: URL?,
        language: AppLanguage,
        fileManager: FileManager = .default
    ) -> DigestExportPreparation {
        let entries = digestEntries(from: annotations, pdfURL: pdfURL, root: root)
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let markdown = LeafspanPDFHighlightDigestFormatter.markdown(
            title: title,
            entries: entries,
            includeNotes: true,
            language: language.studyLanguage
        )
        switch LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdfURL, fileManager: fileManager) {
        case .cloudUnavailable:
            return .cloudUnavailable
        case .writeDirect(let destURL):
            return .write(url: destURL, markdown: markdown)
        case .existingConflict(let existingURL, let newCopyURL, let isCloudPlaceholder):
            return .needsResolution(
                existingURL: existingURL,
                newCopyURL: newCopyURL,
                isCloudPlaceholder: isCloudPlaceholder,
                markdown: markdown
            )
        }
    }

    static func reconciledReviewSession(
        _ existing: LeafspanPDFHighlightReviewSession?,
        entries: [LeafspanPDFHighlightDigestEntry]
    ) -> LeafspanPDFHighlightReviewSession {
        guard var session = existing else {
            return LeafspanPDFHighlightReviewSession(entries: entries)
        }
        session.reconciled(with: entries)
        return session
    }
}

@MainActor
final class MacPDFStudyReviewState: ObservableObject {
    @Published var showingReview = false
    @Published var session: LeafspanPDFHighlightReviewSession?
    @Published var targetPDFURL: URL?
    @Published var pendingConflict: MacPendingPDFDigestConflict?

    func startReview(pdf: URL?, annotations: [PDFStudyAnnotation], root: URL?) {
        guard let pdf else { return }
        let entries = MacPDFStudyDigestSupport.digestEntries(from: annotations, pdfURL: pdf, root: root)
        guard !entries.isEmpty else { return }
        let standardized = pdf.standardizedFileURL
        if targetPDFURL?.standardizedFileURL != standardized {
            session = nil
            targetPDFURL = standardized
        }
        session = MacPDFStudyDigestSupport.reconciledReviewSession(session, entries: entries)
        showingReview = true
    }

    func exportDigest(
        pdf: URL?,
        annotations: [PDFStudyAnnotation],
        root: URL?,
        language: AppLanguage,
        onCloudUnavailable: () -> Void,
        onWrite: (URL, String, URL) -> Void
    ) {
        guard let pdf, !annotations.isEmpty else { return }
        switch MacPDFStudyDigestSupport.prepareDigestExport(
            pdfURL: pdf,
            annotations: annotations,
            root: root,
            language: language
        ) {
        case .cloudUnavailable:
            onCloudUnavailable()
        case .write(let destURL, let markdown):
            onWrite(destURL, markdown, pdf)
        case .needsResolution(let existingURL, let newCopyURL, let isCloudPlaceholder, let markdown):
            pendingConflict = MacPendingPDFDigestConflict(
                pdfURL: pdf,
                existingURL: existingURL,
                newCopyURL: newCopyURL,
                isCloudPlaceholder: isCloudPlaceholder,
                markdown: markdown
            )
        }
    }

    func writeDigest(
        to destURL: URL,
        markdown: String,
        pdf: URL,
        language: AppLanguage,
        onFailure: @escaping (String) -> Void,
        onSuccess: @escaping (URL, URL, String) -> Void
    ) {
        Task {
            let wrote = await Task.detached(priority: .userInitiated) { () -> Bool in
                (try? LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: destURL)) != nil
            }.value
            guard wrote else {
                onFailure(language.text("Unable to export study digest."))
                return
            }
            onSuccess(destURL, pdf, "\(language.text("Exported digest")): \(destURL.lastPathComponent)")
        }
    }

    func exportAnnotationsNote(
        for pdf: URL,
        root: URL,
        annotationStore: PDFAnnotationStore,
        language: AppLanguage,
        onFailure: @escaping (String) -> Void,
        onSuccess: @escaping (URL, URL) -> Void
    ) {
        let markdown = annotationStore.exportMarkdown(for: pdf, in: root, language: language)
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let pdfStem = pdf.deletingPathExtension().lastPathComponent
        let baseName = "\(pdfStem) \(language.localized(en: "Highlights", zh: "批注汇总", ja: "ハイライト一覧"))"
        let folder = pdf.deletingLastPathComponent()
        Task {
            let candidate = await Task.detached(priority: .userInitiated) { () -> URL? in
                PDFStudyExportHelper.writeUniqueMarkdown(Data(markdown.utf8), directory: folder, baseName: baseName)
            }.value
            guard let candidate else {
                onFailure(language.localized(
                    en: "Could not export PDF annotations to disk.",
                    zh: "批注导出失败，无法写入文件。",
                    ja: "PDF 注釈をディスクに書き出せませんでした。"
                ))
                return
            }
            onSuccess(candidate, pdf)
        }
    }
}

struct MacPDFStudyDigestModals: ViewModifier {
    @ObservedObject var state: MacPDFStudyReviewState
    @ObservedObject var pdfAnnotationStore: PDFAnnotationStore
    let workspaceRoot: URL?
    let fallbackPDFURL: URL?
    let language: AppLanguage
    let onJumpToPage: (Int) -> Void
    let onWriteDigest: (URL, String, URL) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $state.showingReview) {
                if let pdf = state.targetPDFURL ?? fallbackPDFURL {
                    let entries = MacPDFStudyDigestSupport.digestEntries(
                        from: pdfAnnotationStore.annotations(for: pdf, in: workspaceRoot),
                        pdfURL: pdf,
                        root: workspaceRoot
                    )
                    MacPDFHighlightReviewSheet(
                        title: pdf.deletingPathExtension().lastPathComponent,
                        entries: entries,
                        language: language,
                        session: Binding(
                            get: { MacPDFStudyDigestSupport.reconciledReviewSession(state.session, entries: entries) },
                            set: { state.session = $0 }
                        ),
                        onJumpToPage: onJumpToPage
                    )
                }
            }
            .confirmationDialog(
                language.text("Study Digest Already Exists"),
                isPresented: Binding(
                    get: { state.pendingConflict != nil },
                    set: { if !$0 { state.pendingConflict = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let conflict = state.pendingConflict {
                    if !conflict.isCloudPlaceholder {
                        Button(language.text("Replace Existing")) {
                            state.pendingConflict = nil
                            onWriteDigest(conflict.existingURL, conflict.markdown, conflict.pdfURL)
                        }
                    }
                    Button(language.text("Save as New Copy")) {
                        state.pendingConflict = nil
                        onWriteDigest(conflict.newCopyURL, conflict.markdown, conflict.pdfURL)
                    }
                    Button(language.text("Cancel"), role: .cancel) { state.pendingConflict = nil }
                }
            } message: {
                if let conflict = state.pendingConflict {
                    Text("\(conflict.existingURL.lastPathComponent) — \(language.text("Replace it with the latest highlights or save a new copy?"))")
                }
            }
    }
}

struct MacPDFAnnotationsToolbar: View {
    let language: AppLanguage
    let colorScheme: ColorScheme
    let hasWorkspaceRoot: Bool
    let hasAnnotations: Bool
    @Binding var selectedColorFilter: PDFHighlightColor?
    @Binding var searchQuery: String
    var canUndo: Bool = false
    var canRedo: Bool = false
    var onUndo: () -> Void = {}
    var onRedo: () -> Void = {}
    let onStartStudyReview: () -> Void
    let onExportStudyDigest: () -> Void
    let onExportAnnotations: () -> Void
    let onProjectToMindMap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            colorFilterRow
            if hasAnnotations || !searchQuery.isEmpty {
                searchRow
            }
            if hasAnnotations || hasWorkspaceRoot {
                actionRows
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var colorFilterRow: some View {
        HStack(spacing: 6) {
            Button {
                selectedColorFilter = nil
            } label: {
                Text(language.text("All"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selectedColorFilter == nil ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(
                        selectedColorFilter == nil
                            ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                            : .clear,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selectedColorFilter == nil ? .isSelected : [])
            .accessibilityRemoveTraits(selectedColorFilter == nil ? [] : .isSelected)
            .accessibilityIdentifier("pks-pdf-color-filter-all")

            ForEach(PDFHighlightColor.allCases) { color in
                colorCircleButton(color)
            }
            Spacer(minLength: 0)
            if canUndo || canRedo {
                HStack(spacing: 2) {
                    Button(action: onUndo) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(canUndo ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.35))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canUndo)
                    .help(language.localized(en: "Undo annotation change", zh: "撤销批注修改", ja: "注釈の変更を取り消す"))
                    .accessibilityLabel(language.localized(en: "Undo annotation change", zh: "撤销批注修改", ja: "注釈の変更を取り消す"))
                    .accessibilityIdentifier("pks-pdf-annotations-undo")

                    Button(action: onRedo) {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(canRedo ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.35))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canRedo)
                    .help(language.localized(en: "Redo annotation change", zh: "重做批注修改", ja: "注釈の変更をやり直す"))
                    .accessibilityLabel(language.localized(en: "Redo annotation change", zh: "重做批注修改", ja: "注釈の変更をやり直す"))
                    .accessibilityIdentifier("pks-pdf-annotations-redo")
                }
            }
        }
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(
                language.localized(
                    en: "Search highlights & notes",
                    zh: "搜索批注与摘录",
                    ja: "ハイライトとメモを検索"
                ),
                text: $searchQuery
            )
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .accessibilityIdentifier("pks-pdf-annotations-search")

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(language.localized(en: "Clear search", zh: "清空搜索", ja: "検索をクリア"))
                .accessibilityLabel(language.localized(en: "Clear search", zh: "清空搜索", ja: "検索をクリア"))
                .accessibilityIdentifier("pks-pdf-annotations-search-clear")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private func colorCircleButton(_ color: PDFHighlightColor) -> some View {
        let colorLabel = color.label(language: language)
        return Button {
            selectedColorFilter = (selectedColorFilter == color) ? nil : color
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 12, height: 12)
                .overlay {
                    if selectedColorFilter == color {
                        Circle()
                            .strokeBorder(Color.primary, lineWidth: 1.5)
                            .padding(-2)
                    }
                }
                .frame(width: 20, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(colorLabel)
        .accessibilityLabel(language.localized(
            en: "Filter by \(colorLabel) highlights",
            zh: "按\(colorLabel)批注筛选",
            ja: "\(colorLabel)のハイライトで絞り込む"
        ))
        .accessibilityAddTraits(selectedColorFilter == color ? .isSelected : [])
        .accessibilityRemoveTraits(selectedColorFilter == color ? [] : .isSelected)
        .accessibilityIdentifier("pks-pdf-color-filter-\(color.rawValue)")
    }

    private var actionRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasAnnotations {
                HStack(spacing: 6) {
                    toolbarPill(
                        systemName: "rectangle.stack",
                        title: language.text("Study Review"),
                        help: language.text("Review highlights and notes as flashcards"),
                        identifier: "pks-pdf-study-review",
                        action: onStartStudyReview
                    )
                    if hasWorkspaceRoot {
                        toolbarPill(
                            systemName: "text.book.closed",
                            title: language.text("Export Study Digest"),
                            help: language.text("Export a page-grouped study digest Markdown note"),
                            identifier: "pks-pdf-export-digest",
                            action: onExportStudyDigest
                        )
                    }
                }
            }
            if hasWorkspaceRoot {
                HStack(spacing: 6) {
                    if hasAnnotations {
                        toolbarPill(
                            systemName: "doc.badge.plus",
                            title: language.text("Export Note"),
                            help: language.text("Export all highlights and notes to a Markdown note"),
                            identifier: "pks-pdf-export-annotations",
                            action: onExportAnnotations
                        )
                    }
                    toolbarPill(
                        systemName: "point.3.connected.trianglepath.dotted",
                        title: language.text("Mind Map"),
                        help: language.text("Project PDF outline and highlights into an editable Mind Map with page backlinks"),
                        identifier: "pks-pdf-project-mindmap",
                        action: onProjectToMindMap
                    )
                }
            }
        }
    }

    private func toolbarPill(
        systemName: String,
        title: String,
        help: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                LeafspanIcon(systemName: systemName, size: 12)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityIdentifier(identifier)
    }
}

struct MacPDFHighlightReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let entries: [LeafspanPDFHighlightDigestEntry]
    let language: AppLanguage
    @Binding var session: LeafspanPDFHighlightReviewSession
    let onJumpToPage: (Int) -> Void

    var body: some View {
        VStack(spacing: 16) {
            headerBar
            progressSection

            if session.isComplete {
                completionView
            } else if let card = session.currentCard {
                let content = LeafspanPDFHighlightReviewCardContent(entry: card)
                flashcardView(for: card, content: content)
                actionBar(for: card)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 540, minHeight: 400, idealHeight: 460)
        .onAppear { session.reconciled(with: entries) }
        .onChange(of: entries) { _, nextEntries in
            session.reconciled(with: nextEntries)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Text(language.text("Study Review"))
                .font(.headline)
            Spacer()
            if !session.isComplete && (session.reviewedCount > 0 || session.requeuedCount > 0) {
                Button(language.text("Restart")) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        session.restart()
                    }
                }
                .accessibilityIdentifier("pks-pdf-review-toolbar-restart")
            }
            Button(language.text("Done")) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pks-pdf-review-done")
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(session.reviewedCount) / \(session.totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: session.progressFraction)
        }
    }

    private func flashcardView(
        for card: LeafspanPDFHighlightDigestEntry,
        content: LeafspanPDFHighlightReviewCardContent
    ) -> some View {
        Button {
            guard content.canRevealNote else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                session.toggleReveal()
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                cardTopBadges(for: card, content: content)
                ScrollView {
                    cardBody(content: content)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityIdentifier("pks-pdf-review-card")
    }

    private func cardTopBadges(
        for card: LeafspanPDFHighlightDigestEntry,
        content: LeafspanPDFHighlightReviewCardContent
    ) -> some View {
        HStack(spacing: 8) {
            Text("\(language.text("Page")) \(card.pageNumber)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .foregroundStyle(Color.accentColor)
            if content.isNoteOnly {
                Text(language.text("Note"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if content.canRevealNote {
                Text(language.text(session.isRevealed ? "Click or press Space to hide note" : "Click or press Space to reveal note"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func cardBody(content: LeafspanPDFHighlightReviewCardContent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(content.primaryText)
                .font(.body)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if session.isRevealed, let note = content.revealedNoteText {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("Note"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func actionBar(for card: LeafspanPDFHighlightDigestEntry) -> some View {
        HStack(spacing: 12) {
            Button {
                let page = card.pageNumber
                dismiss()
                onJumpToPage(page)
            } label: {
                Label(language.text("Jump to Page"), systemImage: "arrow.up.right.square")
            }
            .keyboardShortcut("j", modifiers: [])
            .accessibilityIdentifier("pks-pdf-review-jump")

            Spacer()

            Button(language.text("Again (1)")) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.markAgain()
                }
            }
            .keyboardShortcut("1", modifiers: [])
            .accessibilityIdentifier("pks-pdf-review-again")

            Button(language.text("Got It (2)")) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.markGotIt()
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("2", modifiers: [])
            .accessibilityIdentifier("pks-pdf-review-gotIt")
        }
    }

    private var completionView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.accentColor)
            Text(language.text("Review Complete"))
                .font(.title3.weight(.semibold))
            Text(completionSummaryText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(language.text("Review Again")) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        session.restart()
                    }
                }
                .accessibilityIdentifier("pks-pdf-review-restart")

                Button(language.text("Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var completionSummaryText: String {
        switch language.resolved {
        case .simplifiedChinese:
            return "已复习 \(session.reviewedCount) 条（重看 \(session.requeuedCount) 次）。"
        case .japanese:
            return "\(session.reviewedCount) 項目を復習しました（再復習 \(session.requeuedCount) 件）。"
        case .english, .system:
            return "Reviewed \(session.reviewedCount) items (\(session.requeuedCount) repeated)."
        }
    }
}
