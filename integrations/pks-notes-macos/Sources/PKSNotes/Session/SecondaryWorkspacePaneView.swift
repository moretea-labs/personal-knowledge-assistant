import SwiftUI
import PDFKit

/// Represents any supported document (or an inline file picker) hosted in the
/// trailing (right) pane of Leafspan's dual-pane workspace.
@MainActor
enum SecondaryPaneContent {
    case emptyPicker
    case markdown(DocumentSession)
    case pdf(URL)
    case image(URL)
    case leafnote(URL)

    var fileURL: URL? {
        switch self {
        case .emptyPicker:
            return nil
        case .markdown(let session):
            return session.fileURL
        case .pdf(let url), .image(let url), .leafnote(let url):
            return url
        }
    }

    var markdownSession: DocumentSession? {
        if case .markdown(let session) = self { return session }
        return nil
    }

    var isEmptyPicker: Bool {
        if case .emptyPicker = self { return true }
        return false
    }

    var iconName: String {
        switch self {
        case .emptyPicker:
            return "rectangle.split.2x1"
        case .markdown:
            return "doc.text"
        case .pdf:
            return "doc.richtext"
        case .image:
            return "photo"
        case .leafnote:
            return "pencil.and.scribble"
        }
    }

    func displayTitle(language: AppLanguage) -> String {
        switch self {
        case .emptyPicker:
            return language.text("Choose File…")
        case .markdown(let session):
            return session.displayTitle
        case .pdf(let url), .image(let url):
            return url.lastPathComponent
        case .leafnote(let url):
            return url.deletingPathExtension().lastPathComponent
        }
    }

    func rebased(using mutation: WorkspacePathMutation) -> SecondaryPaneContent {
        switch self {
        case .emptyPicker:
            return .emptyPicker
        case .markdown(let session):
            session.replacePath(mutation.oldURL, with: mutation.newURL)
            return .markdown(session)
        case .pdf(let url):
            return .pdf(mutation.rebased(url) ?? url)
        case .image(let url):
            return .image(mutation.rebased(url) ?? url)
        case .leafnote(let url):
            return .leafnote(mutation.rebased(url) ?? url)
        }
    }
}

private final class FocusAwareSecondaryPDFView: PDFView {
    var onActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }
}

/// Lightweight, self-contained PDFKit viewer for the secondary split pane so
/// users can view PDF + PDF, PDF + Whiteboard, or PDF + Image independently.
struct StandaloneSecondaryPDFView: NSViewRepresentable {
    let url: URL
    var document: PDFDocument? = nil
    var controller: PDFReaderController? = nil
    var requestedPage: Int? = nil
    var requestedAnchor: PDFSourceAnchor? = nil
    var navigationSequence: Int = 0
    var onActivate: (() -> Void)? = nil

    final class Coordinator {
        var loadedURL: URL?
        weak var loadedDocument: PDFDocument?
        weak var controller: PDFReaderController?
        var loadTask: Task<Void, Never>?
        var lastNavigationSequence: Int = 0
        var pendingRequestedPage: Int?
        var pendingRequestedAnchor: PDFSourceAnchor?

        func recordNavigation(sequence: Int, page: Int?, anchor: PDFSourceAnchor?) {
            lastNavigationSequence = sequence
            pendingRequestedPage = page
            pendingRequestedAnchor = anchor
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> PDFView {
        let view = FocusAwareSecondaryPDFView()
        view.onActivate = onActivate
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .textBackgroundColor
        context.coordinator.controller = controller
        loadIfNeeded(into: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if let focusAware = nsView as? FocusAwareSecondaryPDFView {
            focusAware.onActivate = onActivate
        }
        context.coordinator.controller = controller
        loadIfNeeded(into: nsView, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        coordinator.loadTask?.cancel()
        coordinator.loadTask = nil
        let controller = coordinator.controller
        Task { @MainActor in
            controller?.detach(view: nsView)
        }
    }

    private func applyDocument(_ document: PDFDocument, to view: PDFView, url: URL, coordinator: Coordinator) {
        coordinator.loadedDocument = document
        if let activeController = coordinator.controller {
            activeController.attach(
                view: view,
                document: document,
                url: url,
                requestedPage: coordinator.pendingRequestedPage,
                requestedAnchor: coordinator.pendingRequestedAnchor
            )
        } else {
            view.document = document
        }
    }

    private func syncNavigationIfNeeded(into view: PDFView, coordinator: Coordinator) {
        guard coordinator.lastNavigationSequence != navigationSequence else { return }
        coordinator.recordNavigation(
            sequence: navigationSequence,
            page: requestedPage,
            anchor: requestedAnchor
        )
        if view.document != nil, requestedAnchor != nil || requestedPage != nil {
            coordinator.controller?.applyRequestedSource(page: requestedPage, anchor: requestedAnchor)
        }
    }

    private func loadIfNeeded(into view: PDFView, coordinator: Coordinator) {
        let standardized = url.standardizedFileURL
        if let document {
            if coordinator.loadedURL == standardized, coordinator.loadedDocument === document {
                syncNavigationIfNeeded(into: view, coordinator: coordinator)
                return
            }
            coordinator.loadedURL = standardized
            coordinator.recordNavigation(
                sequence: navigationSequence,
                page: requestedPage,
                anchor: requestedAnchor
            )
            coordinator.loadTask?.cancel()
            coordinator.loadTask = nil
            applyDocument(document, to: view, url: standardized, coordinator: coordinator)
            return
        }

        if coordinator.loadedURL == standardized {
            syncNavigationIfNeeded(into: view, coordinator: coordinator)
            return
        }
        coordinator.loadedURL = standardized
        coordinator.loadedDocument = nil
        coordinator.recordNavigation(
            sequence: navigationSequence,
            page: requestedPage,
            anchor: requestedAnchor
        )
        coordinator.loadTask?.cancel()
        view.document = nil
        coordinator.loadTask = Task { @MainActor in
            let result = await PDFDocumentLoading.load(standardized)
            guard !Task.isCancelled, coordinator.loadedURL == standardized else { return }
            if case .success(let document) = result {
                applyDocument(document, to: view, url: standardized, coordinator: coordinator)
            } else {
                view.document = nil
            }
        }
    }
}

/// Universal trailing (right) pane capable of hosting Markdown, PDF, Image,
/// Leafnote Whiteboard, or an inline file picker for arbitrary split combinations.
struct SecondaryWorkspacePaneView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let content: SecondaryPaneContent
    let isActive: Bool
    var pdfReaderController: PDFReaderController? = nil
    var pdfRequestedPage: Int? = nil
    var pdfRequestedAnchor: PDFSourceAnchor? = nil
    var pdfNavigationSequence: Int = 0
    var jumpRequest: SecondaryNoteJumpRequest? = nil
    var findRequestSequence: UInt64 = 0
    var navigationHistory: DocumentNavigationHistory? = nil
    let theme: NotesTheme
    let fontAdjustment: Double
    let lineAdjustment: Double
    let widthAdjustment: Double
    let root: URL?
    let proUnlocked: Bool
    let onRequestPro: () -> Void
    let primaryURL: URL?
    let availableFiles: [NoteItem]
    let recentFiles: [URL]
    let onActivate: () -> Void
    let onSelectFile: (URL) -> Void
    let onOpenInternalLink: (URL, URL?) -> Bool
    var onHeadingNotFound: (() -> Void)? = nil
    let onSwitchFile: () -> Void
    let onSwapWithPrimary: @MainActor () async -> Void
    let onPromoteToPrimary: () -> Void
    let onClose: () -> Void
    var leafnoteInsertionRequest: (text: String, sequence: Int)? = nil
    var onLeafnoteInsertionConsumed: ((Int) -> Void)? = nil

    @State private var pickerQuery: String = ""
    @State private var isDropTargeted = false
    @State private var isPaneHovered = false

    var body: some View {
        Group {
            if case .markdown(let session) = content {
                SecondaryNotePaneView(
                    session: session,
                    isActive: isActive,
                    showsScrollOutlineRail: isActive || isPaneHovered,
                    jumpRequest: jumpRequest,
                    findRequestSequence: findRequestSequence,
                    navigationHistory: navigationHistory,
                    onActivate: onActivate,
                    theme: theme,
                    fontAdjustment: fontAdjustment,
                    lineAdjustment: lineAdjustment,
                    widthAdjustment: widthAdjustment,
                    root: root,
                    onOpenInternalLink: onOpenInternalLink,
                    onHeadingNotFound: onHeadingNotFound,
                    onSwitchNote: onSwitchFile,
                    onSwapWithPrimary: onSwapWithPrimary,
                    onPromoteToPrimary: onPromoteToPrimary,
                    onClose: onClose
                )
                .id(session.id)
            } else {
                VStack(spacing: 0) {
                    nonMarkdownHeaderBar
                    nonMarkdownBody
                }
                .background(theme.canvas)
            }
        }
        .onHover { hovering in
            isPaneHovered = hovering
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                onActivate()
            }
        )
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(theme.brandAccent, lineWidth: 2)
                    .background(theme.brandAccent.opacity(0.06))
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first(where: { WorkspaceFiles.opensInsideLeafspan($0) }) else {
                return false
            }
            onActivate()
            onSelectFile(first)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-secondary-workspace-pane")
    }

    private var nonMarkdownHeaderBar: some View {
        LeafspanSecondaryToolbarBar {
            Circle()
                .fill(isActive ? theme.brandAccent : Color.secondary.opacity(0.28))
                .frame(width: 6, height: 6)
                .help(language.text(isActive ? "Active pane" : "Click to focus this pane"))
            Button(action: onSwitchFile) {
                LeafspanHoverContainer { hovered in
                    LeafspanToolbarPillLabel(
                        title: content.displayTitle(language: language),
                        systemImage: content.iconName,
                        showsChevron: true,
                        hovered: hovered
                    )
                }
            }
            .buttonStyle(.plain)
            .help(language.text("Switch split pane file"))

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 2) {
                if !content.isEmptyPicker {
                    LeafspanHoverIconButton(
                        symbol: "arrow.left.arrow.right",
                        size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                        cornerRadius: LeafspanRawTokens.Radius.smallControl,
                        symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                    ) {
                        Task { await onSwapWithPrimary() }
                    }
                    .help(language.text("Swap panes"))
                    .accessibilityLabel(language.text("Swap panes"))

                    LeafspanHoverIconButton(
                        symbol: "arrow.up.right.square",
                        size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                        cornerRadius: LeafspanRawTokens.Radius.smallControl,
                        symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                    ) {
                        onPromoteToPrimary()
                    }
                    .help(language.text("Open file only"))
                    .accessibilityLabel(language.text("Open file only"))
                }

                LeafspanHoverIconButton(
                    symbol: "xmark",
                    size: LeafspanRawTokens.HorizontalRhythm.controlHeight,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl,
                    symbolSize: LeafspanRawTokens.HorizontalRhythm.iconSize
                ) {
                    onClose()
                }
                .help(language.text("Close split pane"))
                .accessibilityLabel(language.text("Close split pane"))
            }
        }
        .opacity(isActive ? 1.0 : 0.72)
    }

    @ViewBuilder
    private var nonMarkdownBody: some View {
        switch content {
        case .emptyPicker:
            emptyPickerView
        case .pdf(let url):
            SecondaryPDFPaneView(
                url: url,
                language: language,
                controller: pdfReaderController,
                requestedPage: pdfRequestedPage,
                requestedAnchor: pdfRequestedAnchor,
                navigationSequence: pdfNavigationSequence,
                isActive: isActive,
                onActivate: onActivate
            )
            .id(url.standardizedFileURL)
        case .image(let url):
            ImageReaderView(url: url, language: language)
                .id(url.standardizedFileURL)
        case .leafnote(let url):
            LeafnoteCanvasView(
                url: url,
                isActive: isActive,
                proUnlocked: proUnlocked,
                onRequestPro: onRequestPro,
                onOpenLink: { link in onOpenInternalLink(link, url) },
                insertionRequest: leafnoteInsertionRequest,
                onInsertionConsumed: onLeafnoteInsertionConsumed
            )
            .id(url.standardizedFileURL)
        case .markdown:
            EmptyView()
        }
    }

    private var filteredPickerFiles: [NoteItem] {
        let primaryPath = primaryURL?.standardizedFileURL.path
        let trimmed = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let openable = availableFiles.filter { item in
            !item.isFolder
                && WorkspaceFiles.opensInsideLeafspan(item.url)
                && item.url.standardizedFileURL.path != primaryPath
        }
        if trimmed.isEmpty {
            // Prioritize recent openable files first, then workspace files
            let recentPaths = Set(recentFiles.map { $0.standardizedFileURL.path })
            let recentItems = recentFiles.compactMap { url -> NoteItem? in
                let stdPath = url.standardizedFileURL.path
                guard stdPath != primaryPath, WorkspaceFiles.opensInsideLeafspan(url) else { return nil }
                return openable.first(where: { $0.url.standardizedFileURL.path == stdPath })
            }
            let others = openable.filter { !recentPaths.contains($0.url.standardizedFileURL.path) }
            return Array((recentItems + others).prefix(40))
        }
        return Array(openable.filter { item in
            item.name.lowercased().contains(trimmed)
                || item.url.lastPathComponent.lowercased().contains(trimmed)
                || relativePath(for: item.url).lowercased().contains(trimmed)
        }.prefix(40))
    }

    private func relativePath(for url: URL) -> String {
        guard let root else { return url.deletingLastPathComponent().lastPathComponent }
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.deletingLastPathComponent().path
        if filePath == rootPath { return "" }
        if filePath.hasPrefix(rootPath + "/") {
            return String(filePath.dropFirst(rootPath.count + 1))
        }
        return url.deletingLastPathComponent().lastPathComponent
    }

    private var emptyPickerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(language.text("Open a File in Right Pane"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(language.text("Click any file in the sidebar, drag a file here, or pick one below."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField(language.text("Search files in workspace…"), text: $pickerQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !pickerQuery.isEmpty {
                    Button {
                        pickerQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(language.text("Clear search"))
                    .accessibilityLabel(language.text("Clear search"))
                    .accessibilityIdentifier("pks-secondary-picker-clear")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
            )

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredPickerFiles.isEmpty {
                        Text(language.text("No matching files found"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 20)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        ForEach(filteredPickerFiles) { item in
                            Button {
                                onSelectFile(item.url)
                            } label: {
                                LeafspanHoverContainer { hovered in
                                    HStack(spacing: 8) {
                                        Image(systemName: item.iconName)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            let folder = relativePath(for: item.url)
                                            if !folder.isEmpty {
                                                Text(folder)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(hovered ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05) : Color.clear)
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
