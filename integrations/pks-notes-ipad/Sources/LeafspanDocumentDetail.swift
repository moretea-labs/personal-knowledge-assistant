import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct LeafspanDocumentDetail: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var initialPresentationMode: LeafspanDocumentPresentationMode? = nil
    var onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil

    var body: some View {
        Group {
            if let document {
                switch document.kind {
                case .markdown:
                    MarkdownFilePreview(
                        url: document.url,
                        initialPresentationMode: initialPresentationMode,
                        onPresentationModeChange: onPresentationModeChange
                    )
                case .pdf:
                    PDFFilePreview(
                        url: document.url,
                        workspaceRoot: workspaceRoot,
                        onStudyModeChange: onStudyModeChange
                    )
                case .image:
                    LocalImagePreview(url: document.url)
                case .mindMap:
                    ExternalMindMapImportView(url: document.url)
                case .folder, .other:
                    ContentUnavailableView(
                        String(localized: "Select a Document"),
                        systemImage: "doc.text"
                    )
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Select a Document"),
                    systemImage: "doc.text",
                    description: Text(
                        String(localized: "Choose a note, PDF, image, or mind map from the file list.")
                    )
                )
            }
        }
    }
}

private final class IPadMindMapUndoTarget: NSObject, ObservableObject {
    var apply: ((LeafspanMindMapEditTransaction) -> Void)?

    func registerUndo(
        for transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager?,
        actionName: String
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            target.perform(
                transaction.reversed,
                undoManager: undoManager,
                actionName: actionName
            )
        }
        undoManager.setActionName(actionName)
    }

    private func perform(
        _ transaction: LeafspanMindMapEditTransaction,
        undoManager: UndoManager,
        actionName: String
    ) {
        apply?(transaction)
        registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: actionName
        )
    }
}

private enum IPadMarkdownMode: CaseIterable, Equatable {
    case read
    case edit
    case mindMap

    init(sharedMode: LeafspanDocumentPresentationMode?) {
        switch sharedMode {
        case .edit:
            self = .edit
        case .mindMap:
            self = .mindMap
        default:
            self = .read
        }
    }

    var sharedMode: LeafspanDocumentPresentationMode {
        switch self {
        case .read:
            .read
        case .edit:
            .edit
        case .mindMap:
            .mindMap
        }
    }

    var title: String {
        switch self {
        case .read:
            String(localized: "Read")
        case .edit:
            String(localized: "Edit")
        case .mindMap:
            String(localized: "Mind Map")
        }
    }

    var symbolName: String {
        switch self {
        case .read:
            "book"
        case .edit:
            "square.and.pencil"
        case .mindMap:
            "point.3.connected.trianglepath.dotted"
        }
    }
}

private enum IPadMarkdownPresentation {
    case document
    case studyNote
}

private struct MarkdownFilePreview: View {
    let url: URL
    var presentation: IPadMarkdownPresentation = .document
    var insertionRequest: Binding<String?>? = nil
    var onOpenLink: ((URL) -> Bool)? = nil
    var initialPresentationMode: LeafspanDocumentPresentationMode? = nil
    var onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil

    @Environment(\.undoManager) private var undoManager
    @StateObject private var mindMapUndoTarget = IPadMindMapUndoTarget()
    @State private var mindMapSelectionRequest: Int?
    @State private var document = LeafspanMarkdownDocumentState()
    @State private var mode: IPadMarkdownMode = .read
    @State private var expandedRichBlock: IPadExpandedRichBlock?
    @State private var autosaveTask: Task<Void, Never>?
    @State private var loadFailed = false
    @State private var saveFailed = false
    @State private var loadedURL: URL?

    var body: some View {
        Group {
            if mode == .mindMap {
                IPadMindMapPreview(
                    markdown: Binding(
                        get: { document.draft },
                        set: { document.updateDraft($0) }
                    ),
                    selectionRequest: $mindMapSelectionRequest,
                    onCommit: commitMindMapTransaction
                )
            } else if mode == .edit {
                TextEditor(
                    text: Binding(
                        get: { document.draft },
                        set: { document.updateDraft($0) }
                    )
                )
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, LeafspanDesignMetrics.regularHorizontalPadding)
                .accessibilityLabel(String(localized: "Markdown Editor"))
            } else if let expandedRichBlock {
                IPadRichBlockExpandedView(
                    block: expandedRichBlock,
                    onClose: {
                        self.expandedRichBlock = nil
                    }
                )
            } else {
                IPadMarkdownReader(
                    markdown: document.draft,
                    onExpand: {
                        expandedRichBlock = $0
                    }
                )
                .environment(
                    \.openURL,
                    OpenURLAction { link in
                        if onOpenLink?(link) == true {
                            return .handled
                        }
                        return .systemAction
                    }
                )
            }
        }
        .overlay {
            if loadFailed {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
        .task(id: url) {
            loadedURL = nil
            undoManager?.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapSelectionRequest = nil
            configureMindMapUndoTarget()
            do {
                document = try LeafspanMarkdownFileIO.load(from: url)
                loadFailed = false
                saveFailed = false
                mode = IPadMarkdownMode(
                    sharedMode: initialPresentationMode
                )
                onPresentationModeChange?(mode.sharedMode)
                expandedRichBlock = nil
                loadedURL = url
                applyPendingReference()
            } catch {
                document = LeafspanMarkdownDocumentState()
                loadFailed = true
            }
        }
        .onChange(of: insertionRequest?.wrappedValue) { _, _ in
            applyPendingReference()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if presentation == .studyNote {
                HStack(spacing: 8) {
                    Text(url.deletingPathExtension().lastPathComponent)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    modePicker
                    if document.isDirty {
                        Button {
                            save()
                        } label: {
                            Label(String(localized: "Save"), systemImage: "square.and.arrow.down")
                                .labelStyle(.iconOnly)
                        }
                        .accessibilityLabel(String(localized: "Save"))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial)
            }
        }
        .toolbar {
            if presentation == .document {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    modePicker
                    if document.isDirty {
                        Button {
                            save()
                        } label: {
                            Label(String(localized: "Save"), systemImage: "square.and.arrow.down")
                        }
                    }
                }
            }
        }
        .onChange(of: document.revision) { _, _ in
            scheduleAutosave()
        }
        .alert(
            String(localized: "Unable to Save Document"),
            isPresented: $saveFailed
        ) {
            Button(String(localized: "OK"), role: .cancel) {}
        }
        .focusedSceneValue(
            \.leafspanDocumentCommands,
            documentCommandActions
        )
        .onDisappear {
            autosaveTask?.cancel()
            if document.isDirty && !loadFailed {
                save()
            }
            undoManager?.removeAllActions(withTarget: mindMapUndoTarget)
            mindMapUndoTarget.apply = nil
        }
    }

    private var modePicker: some View {
        Menu {
            ForEach(IPadMarkdownMode.allCases, id: \.self) { candidate in
                Button {
                    setMode(candidate)
                } label: {
                    if candidate == mode {
                        Label(candidate.title, systemImage: "checkmark")
                    } else {
                        Label(candidate.title, systemImage: candidate.symbolName)
                    }
                }
            }
        } label: {
            Label(mode.title, systemImage: mode.symbolName)
        }
        .disabled(loadFailed)
    }

    private var documentCommandActions: IPadDocumentCommandActions {
        .init(
            canSave: document.isDirty && !loadFailed,
            save: save,
            toggleEditing: toggleEditingMode,
            toggleMindMap: toggleMindMapMode
        )
    }

    private func setMode(_ newMode: IPadMarkdownMode) {
        guard !loadFailed else { return }
        expandedRichBlock = nil
        mode = newMode
        onPresentationModeChange?(newMode.sharedMode)
    }

    private func toggleEditingMode() {
        setMode(mode == .edit ? .read : .edit)
    }

    private func toggleMindMapMode() {
        setMode(mode == .mindMap ? .read : .mindMap)
    }

    private func configureMindMapUndoTarget() {
        mindMapUndoTarget.apply = { transaction in
            document.updateDraft(transaction.afterSource)
            mindMapSelectionRequest = transaction.afterSelectionID
        }
    }

    private func commitMindMapTransaction(
        _ transaction: LeafspanMindMapEditTransaction
    ) {
        mindMapUndoTarget.registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: mindMapUndoActionName(transaction.action)
        )
        document.updateDraft(transaction.afterSource)
        mindMapSelectionRequest = transaction.afterSelectionID
    }

    private func mindMapUndoActionName(
        _ action: LeafspanMindMapEditAction
    ) -> String {
        switch action {
        case .createMap:
            return String(localized: "Create Mind Map")
        case .addChild, .addSibling:
            return String(localized: "Add Mind Map Node")
        case .rename:
            return String(localized: "Rename Mind Map Node")
        case .move:
            return String(localized: "Move Mind Map Node")
        case .promote, .demote:
            return String(localized: "Change Mind Map Level")
        case .deleteNode:
            return String(localized: "Delete Mind Map Node")
        case .deleteBranch:
            return String(localized: "Delete Mind Map Branch")
        }
    }

    private func applyPendingReference() {
        guard loadedURL == url, !loadFailed,
              let insertionRequest,
              let reference = insertionRequest.wrappedValue,
              !reference.isEmpty else { return }

        let separator: String
        if document.draft.isEmpty {
            separator = ""
        } else if document.draft.hasSuffix("\n\n") {
            separator = ""
        } else if document.draft.hasSuffix("\n") {
            separator = "\n"
        } else {
            separator = "\n\n"
        }
        document.updateDraft(document.draft + separator + reference + "\n")
        insertionRequest.wrappedValue = nil
        setMode(.edit)
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        guard document.isDirty, !loadFailed else { return }

        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, document.isDirty, !loadFailed else { return }
            save()
        }
    }

    private func save() {
        do {
            document = try LeafspanMarkdownFileIO.save(document)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }
}

private struct ExternalMindMapImportView: View {
    private enum SourceFormat {
        case opml
        case xmind
        case mindNode
        case unsupported
    }

    let url: URL

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @State private var markdown = ""
    @State private var selectionRequest: Int?
    @State private var isLoaded = false
    @State private var loadError: String?
    @State private var importError: String?

    private var sourceFormat: SourceFormat {
        switch url.pathExtension.lowercased() {
        case "opml":
            .opml
        case "xmind":
            .xmind
        case "mindnode":
            .mindNode
        default:
            .unsupported
        }
    }

    private var isImportable: Bool {
        sourceFormat != .unsupported
    }

    var body: some View {
        Group {
            if isImportable {
                if let loadError {
                    ContentUnavailableView(
                        String(localized: "Unable to Import Mind Map"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError)
                    )
                } else if isLoaded {
                    IPadMindMapPreview(
                        markdown: $markdown,
                        selectionRequest: $selectionRequest,
                        onCommit: { transaction in
                            markdown = transaction.afterSource
                            selectionRequest = transaction.afterSelectionID
                        }
                    )
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Mind Map Import"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(
                        String(localized: "This mind map format is not yet available for direct import on iPad. Open it in Leafspan on Mac to convert it to editable Markdown.")
                    )
                )
            }
        }
        .task(id: url) {
            guard isImportable else { return }
            isLoaded = false
            loadError = nil
            selectionRequest = nil

            do {
                switch sourceFormat {
                case .opml:
                    let data = try Data(contentsOf: url)
                    markdown = try LeafspanOPMLMindMapImport.markdown(from: data)
                case .xmind:
                    markdown = try LeafspanXMindImport.markdown(from: url)
                case .mindNode:
                    markdown = try LeafspanMindNodeImport.markdown(from: url)
                case .unsupported:
                    return
                }
                isLoaded = true
            } catch {
                markdown = ""
                loadError = error.localizedDescription
            }
        }
        .toolbar {
            if isImportable, isLoaded, loadError == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importAsMarkdown()
                    } label: {
                        Label(
                            String(localized: "Import as Markdown"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                }
            }
        }
        .alert(
            String(localized: "Unable to Import Mind Map"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                importError = nil
            }
        } message: {
            Text(importError ?? "")
        }
    }

    private func importAsMarkdown() {
        do {
            let destination = availableMarkdownDestination()
            try Data(markdown.utf8).write(to: destination, options: .atomic)
            workspace.refresh()
            workspace.selectDocument(at: destination)
            guard workspace.selectedDocument?.url.standardizedFileURL.path
                    == destination.standardizedFileURL.path else {
                throw CocoaError(.fileReadUnknown)
            }
            importError = nil
        } catch {
            importError = error.localizedDescription
        }
    }

    private func availableMarkdownDestination() -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent

        let direct = directory
            .appendingPathComponent(stem)
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: direct.path) else {
            return direct
        }

        let imported = directory
            .appendingPathComponent(stem + " Imported")
            .appendingPathExtension("md")
        guard FileManager.default.fileExists(atPath: imported.path) else {
            return imported
        }

        var suffix = 2
        while true {
            let candidate = directory
                .appendingPathComponent(stem + " Imported " + String(suffix))
                .appendingPathExtension("md")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }
}

private struct LocalImagePreview: View {
    let url: URL

    var body: some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding()
            } else {
                ContentUnavailableView(
                    String(localized: "Unable to Open Document"),
                    systemImage: "exclamationmark.triangle"
                )
            }
        }
    }
}

private enum IPadStudyPane: Hashable {
    case pdf
    case note
}

private struct IPadStudyNotePicker: View {
    let notes: [LeafspanDocument]
    let onSelect: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filteredNotes: [LeafspanDocument] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return notes }
        return notes.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.url.path.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(filteredNotes) { note in
                Button {
                    onSelect(note.url)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.name)
                            .foregroundStyle(.primary)
                        Text(note.url.deletingLastPathComponent().lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(String(localized: "Choose Study Note"))
            .searchable(text: $search)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
    }
}

private struct PDFFilePreview: View {
    let url: URL
    let workspaceRoot: URL?
    var onStudyModeChange: ((Bool) -> Void)? = nil

    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @State private var document: PDFDocument?
    @State private var studyNoteURL: URL?
    @State private var showsStudyNote = false
    @State private var studyPane: IPadStudyPane = .pdf
    @State private var isChoosingStudyNote = false
    @State private var studyNoteError: String?
    @State private var pendingPageReference: String?
    @State private var currentPage = 1
    @State private var loadFailed = false
    @State private var copiedReference = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if showsStudyNote, studyNoteURL != nil, geometry.size.width < 840 {
                    Picker(String(localized: "Study View"), selection: $studyPane) {
                        Text(String(localized: "PDF")).tag(IPadStudyPane.pdf)
                        Text(String(localized: "Notes")).tag(IPadStudyPane.note)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                if showsStudyNote, let studyNoteURL {
                    if geometry.size.width >= 840 {
                        HStack(spacing: 0) {
                            pdfSurface
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Rectangle()
                                .fill(Color.primary.opacity(0.09))
                                .frame(width: 1)
                            MarkdownFilePreview(
                                url: studyNoteURL,
                                presentation: .studyNote,
                                insertionRequest: $pendingPageReference,
                                onOpenLink: openStudyNoteLink
                            )
                            .id(studyNoteURL)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else if studyPane == .note {
                        MarkdownFilePreview(
                            url: studyNoteURL,
                            presentation: .studyNote,
                            insertionRequest: $pendingPageReference,
                            onOpenLink: openStudyNoteLink
                        )
                        .id(studyNoteURL)
                    } else {
                        pdfSurface
                    }
                } else {
                    pdfSurface
                }
            }
        }
        .task(id: url) {
            document = nil
            loadFailed = false
            currentPage = 1
            showsStudyNote = false
            studyPane = .pdf
            pendingPageReference = nil
            let adjacent = url.deletingPathExtension().appendingPathExtension("md")
            let stored = UserDefaults.standard.string(forKey: studyNotePreferenceKey)
                .map { URL(fileURLWithPath: $0) }
            if let stored, FileManager.default.fileExists(atPath: stored.path) {
                studyNoteURL = stored
            } else if FileManager.default.fileExists(atPath: adjacent.path) {
                studyNoteURL = adjacent
            } else {
                studyNoteURL = nil
            }
            if let loaded = PDFDocument(url: url), loaded.pageCount > 0 {
                document = loaded
            } else {
                loadFailed = true
            }
        }
        .onChange(of: showsStudyNote) { _, active in
            onStudyModeChange?(active)
        }
        .onDisappear {
            onStudyModeChange?(false)
        }
        .sheet(isPresented: $isChoosingStudyNote) {
            IPadStudyNotePicker(
                notes: availableNotes,
                onSelect: chooseStudyNote
            )
        }
        .alert(
            String(localized: "Unable to Create Study Note"),
            isPresented: Binding(
                get: { studyNoteError != nil },
                set: { if !$0 { studyNoteError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                studyNoteError = nil
            }
        } message: {
            Text(studyNoteError ?? "")
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let document {
                    Button {
                        goToPreviousPage()
                    } label: {
                        Label(
                            String(localized: "Previous Page"),
                            systemImage: "chevron.left"
                        )
                    }
                    .disabled(currentPage <= 1)

                    Text(
                        String(
                            format: String(localized: "Page %d of %d"),
                            currentPage,
                            document.pageCount
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    Button {
                        goToNextPage()
                    } label: {
                        Label(
                            String(localized: "Next Page"),
                            systemImage: "chevron.right"
                        )
                    }
                    .disabled(currentPage >= document.pageCount)

                    Menu {
                        if studyNoteURL != nil {
                            Button {
                                showsStudyNote.toggle()
                                studyPane = .pdf
                            } label: {
                                Label(
                                    showsStudyNote
                                        ? String(localized: "Hide Study Note")
                                        : String(localized: "Show Study Note"),
                                    systemImage: showsStudyNote ? "rectangle" : "rectangle.split.2x1"
                                )
                            }
                        }
                        Button {
                            isChoosingStudyNote = true
                        } label: {
                            Label(String(localized: "Choose Study Note"), systemImage: "doc.text")
                        }
                        Button {
                            createStudyNote()
                        } label: {
                            Label(String(localized: "New Study Note"), systemImage: "doc.badge.plus")
                        }
                        if studyNoteURL != nil, pageReference != nil {
                            Button {
                                insertCurrentPageReference()
                            } label: {
                                Label(
                                    String(localized: "Insert Page Reference"),
                                    systemImage: "text.badge.plus"
                                )
                            }
                        }
                    } label: {
                        Label(String(localized: "Study Notes"), systemImage: "rectangle.split.2x1")
                    }

                    if pageReference != nil {
                        Button {
                            copyPageReference()
                        } label: {
                            Label(
                                copiedReference
                                    ? String(localized: "Copied")
                                    : String(localized: "Copy Page Reference"),
                                systemImage: copiedReference
                                    ? "checkmark"
                                    : "link"
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var pdfSurface: some View {
        if let document {
            PDFKitReader(document: document, currentPage: $currentPage)
        } else if loadFailed {
            ContentUnavailableView(
                String(localized: "Unable to Open Document"),
                systemImage: "exclamationmark.triangle"
            )
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private var studyNotePreferenceKey: String {
        "leafspan.ipad.study-note." + url.standardizedFileURL.path
    }

    private var availableNotes: [LeafspanDocument] {
        func flatten(_ entries: [LeafspanDocument]) -> [LeafspanDocument] {
            entries.flatMap { entry -> [LeafspanDocument] in
                (entry.kind == .markdown ? [entry] : []) + flatten(entry.children)
            }
        }
        return flatten(workspace.documents)
    }

    private func chooseStudyNote(_ selected: URL) {
        pendingPageReference = nil
        studyNoteURL = selected
        UserDefaults.standard.set(
            selected.standardizedFileURL.path,
            forKey: studyNotePreferenceKey
        )
        showsStudyNote = true
        studyPane = .note
    }

    private func openStudyNoteLink(_ link: URL) -> Bool {
        guard let workspaceRoot,
              let target = LeafspanPDFNavigationTarget(url: link),
              let linkedPDF = resolveWorkspaceLink(link, root: workspaceRoot),
              sameFile(linkedPDF, url)
        else {
            return false
        }

        let pageCount = document?.pageCount ?? target.page
        currentPage = min(max(1, target.page), max(1, pageCount))
        studyPane = .pdf
        return true
    }

    private func resolveWorkspaceLink(_ link: URL, root: URL) -> URL? {
        let rawPath = link.path.removingPercentEncoding ?? link.path
        let relativePath = rawPath.hasPrefix("/")
            ? String(rawPath.dropFirst())
            : rawPath
        guard !relativePath.isEmpty else { return nil }

        let canonicalRoot = root.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let candidate = canonicalRoot
            .appendingPathComponent(relativePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL

        let rootPrefix = canonicalRoot.path.hasSuffix("/")
            ? canonicalRoot.path
            : canonicalRoot.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else { return nil }
        return candidate
    }

    private func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        ==
        rhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
    }

    private func insertCurrentPageReference() {
        guard studyNoteURL != nil, let pageReference else { return }
        showsStudyNote = true
        studyPane = .note
        pendingPageReference = pageReference
    }

    private func createStudyNote() {
        let directory = url.deletingLastPathComponent()
        let title = url.deletingPathExtension().lastPathComponent
        let note = directory.appendingPathComponent(title + " - Notes.md")
        do {
            if !FileManager.default.fileExists(atPath: note.path) {
                let markdown = "# " + title + "\n\n"
                try Data(markdown.utf8).write(to: note, options: .atomic)
            }
            workspace.refresh()
            chooseStudyNote(note)
            studyNoteError = nil
        } catch {
            studyNoteError = error.localizedDescription
        }
    }

    private func goToPreviousPage() {
        currentPage = max(1, currentPage - 1)
    }

    private func goToNextPage() {
        guard let document else { return }
        currentPage = min(document.pageCount, currentPage + 1)
    }

    private var pageReference: String? {
        guard let workspaceRoot else { return nil }
        return LeafspanPDFPageReference.markdown(
            for: url,
            page: currentPage,
            root: workspaceRoot
        )
    }

    private func copyPageReference() {
        guard let pageReference else { return }
        platform.copyText(pageReference)
        copiedReference = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedReference = false
        }
    }
}

private struct PDFKitReader: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(currentPage: $currentPage)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.currentPage = $currentPage

        if view.document !== document {
            view.document = document
        }

        let targetIndex = min(
            max(0, currentPage - 1),
            max(0, document.pageCount - 1)
        )
        if let targetPage = document.page(at: targetIndex),
           view.currentPage !== targetPage {
            view.go(to: targetPage)
        }
        context.coordinator.publishPage(from: view)
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        var currentPage: Binding<Int>
        private weak var view: PDFView?
        private var token: NSObjectProtocol?

        init(currentPage: Binding<Int>) {
            self.currentPage = currentPage
        }

        func attach(to view: PDFView) {
            self.view = view
            token = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                guard let self, let view else { return }
                self.publishPage(from: view)
            }
        }

        func detach() {
            if let token {
                NotificationCenter.default.removeObserver(token)
            }
            token = nil
            view = nil
        }

        func publishPage(from view: PDFView) {
            guard let document = view.document,
                  let page = view.currentPage else {
                return
            }
            let value = document.index(for: page) + 1
            if currentPage.wrappedValue != value {
                currentPage.wrappedValue = value
            }
        }
    }
}


private struct IPadMindMapPreview: View {
    @Binding var markdown: String
    @Binding var selectionRequest: Int?
    let onCommit: (LeafspanMindMapEditTransaction) -> Void

    @State private var nodes: [LeafspanMindMapNode] = []
    @State private var layout = LeafspanMindMapLayoutGeometry(
        placements: [],
        size: CGSize(width: 560, height: 320)
    )
    @State private var collapsed: Set<Int> = []
    @State private var selectedID: Int?
    @State private var zoom: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero
    @State private var didFitCurrentLayout = false
    @State private var renameText = ""
    @State private var showsRenamePrompt = false
    @State private var newMapTitle = ""
    @State private var showsCreateMapPrompt = false
    @State private var pendingBranchDeletion: String?
    @State private var selectedAvailability = LeafspanMindMapActionAvailability(
        canMoveUp: false,
        canMoveDown: false,
        canPromote: false,
        canDemote: false,
        canDeleteLeaf: false
    )
    @State private var canDeleteSelectedBranch = false
    @State private var dropTargetID: Int?
    @State private var dragSessionID = UUID().uuidString

    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            if nodes.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 34, weight: .regular))
                        .foregroundStyle(.secondary)

                    VStack(spacing: 6) {
                        Text(String(localized: "Mind Map"))
                            .font(.title3.weight(.semibold))
                        Text(
                            String(localized: "Add headings or list items to build a mind map.")
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }

                    Button {
                        newMapTitle = String(localized: "New Mind Map")
                        showsCreateMapPrompt = true
                    } label: {
                        Label(
                            String(localized: "Create Mind Map"),
                            systemImage: "plus"
                        )
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                canvas(viewport: geometry.size)
                    .onAppear {
                        fitIfNeeded(viewport: geometry.size)
                    }
                    .onChange(of: layout) { _, _ in
                        fitIfNeeded(viewport: geometry.size)
                    }
                    .onChange(of: geometry.size) { _, size in
                        if !didFitCurrentLayout {
                            fitIfNeeded(viewport: size)
                        }
                    }
            }
        }
        .task(id: markdown) {
            let oldNodes = nodes
            let oldSelectedID = selectedID
            let oldCollapsed = collapsed
            let sourceSnapshot = markdown
            let projected = await Task.detached(priority: .userInitiated) {
                LeafspanMindMapProjection.nodes(in: sourceSnapshot)
            }.value
            guard !Task.isCancelled else { return }

            let projectedIDs = Set(projected.map(\.id))
            if oldNodes.isEmpty {
                collapsed = oldCollapsed.intersection(projectedIDs)
                selectedID = oldSelectedID.flatMap {
                    projectedIDs.contains($0) ? $0 : nil
                }
            } else {
                let mapping = LeafspanMindMapProjection.lineIndexMap(
                    from: oldNodes,
                    to: projected
                )
                collapsed = Set(oldCollapsed.compactMap {
                    mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
                })
                selectedID = oldSelectedID.flatMap {
                    mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
                }
            }
            if let requestedID = selectionRequest {
                selectedID = projectedIDs.contains(requestedID)
                    ? requestedID
                    : projected.first?.id
                selectionRequest = nil
            }
            nodes = projected
            refreshSelectedActions()
            rebuildLayout()
        }
        .onChange(of: collapsed) { _, _ in
            rebuildLayout()
        }
        .onChange(of: selectedID) { _, _ in
            refreshSelectedActions()
        }
        .alert(
            String(localized: "Create Mind Map"),
            isPresented: $showsCreateMapPrompt
        ) {
            TextField(String(localized: "Mind Map Title"), text: $newMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Create")) {
                createMindMap()
            }
        }
        .alert(
            String(localized: "Rename Node"),
            isPresented: $showsRenamePrompt
        ) {
            TextField(String(localized: "Node Title"), text: $renameText)
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Rename")) {
                renameSelectedNode()
            }
        }
        .confirmationDialog(
            String(localized: "Delete Branch?"),
            isPresented: Binding(
                get: { pendingBranchDeletion != nil },
                set: { if !$0 { pendingBranchDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete Branch"), role: .destructive) {
                confirmBranchDeletion()
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                pendingBranchDeletion = nil
            }
        } message: {
            Text(String(localized: "This removes the selected node and its Markdown subtree."))
        }
    }

    private func canvas(viewport: CGSize) -> some View {
        let effectiveZoom = clampedZoom(zoom * liveMagnification)
        let effectiveOffset = CGSize(
            width: viewportOffset.width + dragTranslation.width,
            height: viewportOffset.height + dragTranslation.height
        )
        let placementsByID = Dictionary(
            uniqueKeysWithValues: layout.placements.map { ($0.id, $0) }
        )
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: nodes)

        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedID = nil
                }

            Canvas { context, _ in
                for placement in layout.placements {
                    guard let parentID = placement.parentID,
                          let parent = placementsByID[parentID] else {
                        continue
                    }
                    let start = screenPoint(
                        CGPoint(
                            x: parent.center.x + parent.size.width / 2,
                            y: parent.center.y
                        ),
                        viewport: viewport,
                        zoom: effectiveZoom,
                        offset: effectiveOffset
                    )
                    let end = screenPoint(
                        CGPoint(
                            x: placement.center.x - placement.size.width / 2,
                            y: placement.center.y
                        ),
                        viewport: viewport,
                        zoom: effectiveZoom,
                        offset: effectiveOffset
                    )
                    let bend = max(28, (end.x - start.x) * 0.45)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(
                        to: end,
                        control1: CGPoint(x: start.x + bend, y: start.y),
                        control2: CGPoint(x: end.x - bend, y: end.y)
                    )
                    context.stroke(
                        path,
                        with: .color(.secondary.opacity(0.32)),
                        lineWidth: max(0.75, effectiveZoom)
                    )
                }
            }
            .allowsHitTesting(false)

            ForEach(layout.placements, id: \.id) { placement in
                if let node = nodes.first(where: { $0.id == placement.id }) {
                    nodeCard(
                        node,
                        isParent: parentIDs.contains(node.id)
                    )
                    .frame(
                        width: placement.size.width,
                        height: placement.size.height
                    )
                    .draggable(dragPayload(for: node.id))
                    .dropDestination(for: String.self) { items, location in
                        handleNodeDrop(
                            items,
                            onto: node.id,
                            locationY: location.y,
                            targetHeight: placement.size.height
                        )
                    } isTargeted: { targeted in
                        if targeted {
                            dropTargetID = node.id
                        } else if dropTargetID == node.id {
                            dropTargetID = nil
                        }
                    }
                    .scaleEffect(effectiveZoom)
                    .position(
                        screenPoint(
                            placement.center,
                            viewport: viewport,
                            zoom: effectiveZoom,
                            offset: effectiveOffset
                        )
                    )
                }
            }

            VStack {
                HStack {
                    Spacer()

                    HStack(spacing: 0) {
                        Button {
                            adjustZoom(by: 0.84, viewport: viewport)
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Zoom Out"))

                        Button {
                            fit(viewport: viewport)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Fit Mind Map"))

                        Button {
                            adjustZoom(by: 1.18, viewport: viewport)
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Zoom In"))
                    }
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }

                Spacer()

                if selectedID != nil {
                    HStack(spacing: 0) {
                        Button {
                            addChildToSelected()
                        } label: {
                            Image(systemName: "arrow.turn.down.right")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Child"))

                        Button {
                            addSiblingToSelected()
                        } label: {
                            Image(systemName: "plus")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Sibling"))

                        Button {
                            beginRenameSelectedNode()
                        } label: {
                            Image(systemName: "pencil")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Rename"))

                        Menu {
                            Button {
                                moveSelected(.up)
                            } label: {
                                Label(String(localized: "Move Up"), systemImage: "arrow.up")
                            }
                            .disabled(!selectedAvailability.canMoveUp)

                            Button {
                                moveSelected(.down)
                            } label: {
                                Label(String(localized: "Move Down"), systemImage: "arrow.down")
                            }
                            .disabled(!selectedAvailability.canMoveDown)

                            Divider()

                            Button {
                                shiftSelected(deeper: false)
                            } label: {
                                Label(String(localized: "Promote"), systemImage: "arrow.left")
                            }
                            .disabled(!selectedAvailability.canPromote)

                            Button {
                                shiftSelected(deeper: true)
                            } label: {
                                Label(String(localized: "Demote"), systemImage: "arrow.right")
                            }
                            .disabled(!selectedAvailability.canDemote)

                            Divider()

                            Button(role: .destructive) {
                                deleteSelectedLeaf()
                            } label: {
                                Label(String(localized: "Delete Node"), systemImage: "trash")
                            }
                            .disabled(!selectedAvailability.canDeleteLeaf)

                            Button(role: .destructive) {
                                requestBranchDeletion()
                            } label: {
                                Label(String(localized: "Delete Branch"), systemImage: "trash.slash")
                            }
                            .disabled(!canDeleteSelectedBranch)
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.subheadline)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
            }
            .padding(12)
        }
        .contentShape(Rectangle())
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 1)
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    viewportOffset.width += value.translation.width
                    viewportOffset.height += value.translation.height
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .updating($liveMagnification) { value, state, _ in
                    state = value
                }
                .onEnded { value in
                    let nextZoom = clampedZoom(zoom * value)
                    viewportOffset =
                        LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
                            viewportOffset,
                            from: zoom,
                            to: nextZoom,
                            anchor: CGPoint(
                                x: viewport.width / 2,
                                y: viewport.height / 2
                            ),
                            viewport: viewport
                        )
                    zoom = nextZoom
                }
        )
    }

    private func nodeCard(
        _ node: LeafspanMindMapNode,
        isParent: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedID = node.id
            } label: {
                Text(node.title)
                    .font(node.depth == 0 ? .headline : .body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isParent {
                Button {
                    if !collapsed.insert(node.id).inserted {
                        collapsed.remove(node.id)
                    }
                } label: {
                    Image(
                        systemName: collapsed.contains(node.id)
                            ? "chevron.right"
                            : "chevron.down"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    collapsed.contains(node.id)
                        ? String(localized: "Expand Branch")
                        : String(localized: "Collapse Branch")
                )
            }
        }
        .padding(.horizontal, 14)
        .background(
            dropTargetID == node.id
                ? Color.accentColor.opacity(0.18)
                : (selectedID == node.id
                    ? Color.accentColor.opacity(0.12)
                    : Color(uiColor: .secondarySystemBackground))
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func dragPayload(for nodeID: Int) -> String {
        "leafspan-mindmap-node:\(dragSessionID):\(nodeID)"
    }

    private func draggedNodeID(
        from items: [String],
        targetID: Int
    ) -> Int? {
        let prefix = "leafspan-mindmap-node:\(dragSessionID):"
        guard let payload = items.first(where: { $0.hasPrefix(prefix) }),
              let nodeID = Int(payload.dropFirst(prefix.count)),
              nodeID != targetID,
              nodes.contains(where: { $0.id == nodeID }) else {
            return nil
        }
        return nodeID
    }

    private func handleNodeDrop(
        _ items: [String],
        onto targetID: Int,
        locationY: CGFloat,
        targetHeight: CGFloat
    ) -> Bool {
        defer { dropTargetID = nil }
        guard let draggedID = draggedNodeID(
            from: items,
            targetID: targetID
        ) else {
            return false
        }

        let sourceIsList = LeafspanMindMapEditing.isListNode(
            in: markdown,
            nodeID: draggedID
        )
        let targetIsList = LeafspanMindMapEditing.isListNode(
            in: markdown,
            nodeID: targetID
        )
        let placement = LeafspanMindMapDropPlacementResolver.placement(
            sourceIsList: sourceIsList,
            targetIsList: targetIsList,
            locationY: Double(locationY),
            targetHeight: Double(targetHeight)
        )

        guard let outcome = LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
            in: markdown,
            nodeID: draggedID,
            relativeTo: targetID,
            placement: placement
        ) else {
            return false
        }

        if placement == .child {
            collapsed.remove(targetID)
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.movedNodeID,
            action: .move
        )
        return true
    }

    private func refreshSelectedActions() {
        guard let selectedID else {
            selectedAvailability = .init(
                canMoveUp: false,
                canMoveDown: false,
                canPromote: false,
                canDemote: false,
                canDeleteLeaf: false
            )
            canDeleteSelectedBranch = false
            return
        }
        selectedAvailability = LeafspanMindMapEditing.actionAvailability(
            in: markdown,
            nodeID: selectedID
        )
        canDeleteSelectedBranch = LeafspanMindMapEditing.deleteNodeSubtree(
            in: markdown,
            nodeID: selectedID
        ) != nil
    }

    private func createMindMap() {
        let title = newMapTitle.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !title.isEmpty else { return }

        let source = LeafspanMindMapEditing.createMap(
            in: markdown,
            title: title
        )
        let rootID = LeafspanMindMapProjection.nodes(in: source).first?.id
        commitEditedMarkdown(
            source,
            preferredNodeID: rootID,
            action: .createMap
        )
    }

    private func addChildToSelected() {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addChildWithOutcome(
                in: markdown,
                parentID: selectedID
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.nodeID,
            action: .addChild
        )
    }

    private func addSiblingToSelected() {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.addSiblingWithOutcome(
                in: markdown,
                nodeID: selectedID
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.nodeID,
            action: .addSibling
        )
    }

    private func beginRenameSelectedNode() {
        guard let selectedID,
              let node = nodes.first(where: { $0.id == selectedID }) else {
            return
        }
        renameText = node.title
        showsRenamePrompt = true
    }

    private func renameSelectedNode() {
        guard let selectedID,
              let source = LeafspanMindMapEditing.rename(
                in: markdown,
                nodeID: selectedID,
                to: renameText
              ) else {
            return
        }
        commitEditedMarkdown(
            source,
            selectionOriginID: selectedID,
            action: .rename
        )
    }

    private func moveSelected(
        _ direction: LeafspanMindMapSiblingMoveDirection
    ) {
        guard let selectedID,
              let outcome = LeafspanMindMapEditing.moveNodeToAdjacentSibling(
                in: markdown,
                nodeID: selectedID,
                direction: direction
              ) else {
            return
        }
        commitEditedMarkdown(
            outcome.source,
            preferredNodeID: outcome.movedNodeID,
            action: .move
        )
    }

    private func shiftSelected(deeper: Bool) {
        guard let selectedID,
              let source = LeafspanMindMapEditing.shiftNodeSubtree(
                in: markdown,
                nodeID: selectedID,
                deeper: deeper
              ) else {
            return
        }
        commitEditedMarkdown(
            source,
            selectionOriginID: selectedID,
            action: deeper ? .demote : .promote
        )
    }

    private func deleteSelectedLeaf() {
        guard let selectedID,
              let source = LeafspanMindMapEditing.deleteLeaf(
                in: markdown,
                nodeID: selectedID
              ) else {
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(
            in: nodes
        )[selectedID]
        commitEditedMarkdown(
            source,
            selectionOriginID: parentID,
            action: .deleteNode
        )
    }

    private func requestBranchDeletion() {
        guard let selectedID else { return }
        pendingBranchDeletion = LeafspanMindMapEditing.deleteNodeSubtree(
            in: markdown,
            nodeID: selectedID
        )
    }

    private func confirmBranchDeletion() {
        guard let selectedID,
              let source = pendingBranchDeletion else {
            pendingBranchDeletion = nil
            return
        }
        let parentID = LeafspanMindMapProjection.parentByID(
            in: nodes
        )[selectedID]
        pendingBranchDeletion = nil
        commitEditedMarkdown(
            source,
            selectionOriginID: parentID,
            action: .deleteBranch
        )
    }

    private func commitEditedMarkdown(
        _ source: String,
        preferredNodeID: Int? = nil,
        selectionOriginID: Int? = nil,
        action: LeafspanMindMapEditAction
    ) {
        let beforeSource = markdown
        let beforeSelectionID = selectedID
        let oldNodes = nodes
        let oldCollapsed = collapsed
        let oldSelection = selectionOriginID ?? selectedID
        let projected = LeafspanMindMapProjection.nodes(in: source)
        let projectedIDs = Set(projected.map(\.id))
        let mapping = LeafspanMindMapProjection.lineIndexMap(
            from: oldNodes,
            to: projected
        )

        let afterSelectionID: Int?
        if let preferredNodeID,
           projectedIDs.contains(preferredNodeID) {
            afterSelectionID = preferredNodeID
        } else if let oldSelection {
            afterSelectionID = mapping[oldSelection]
                ?? (projectedIDs.contains(oldSelection) ? oldSelection : nil)
                ?? projected.first?.id
        } else {
            afterSelectionID = projected.first?.id
        }

        guard let transaction = LeafspanMindMapEditTransaction(
            beforeSource: beforeSource,
            afterSource: source,
            beforeSelectionID: beforeSelectionID,
            afterSelectionID: afterSelectionID,
            action: action
        ) else {
            return
        }

        onCommit(transaction)
        nodes = projected
        collapsed = Set(oldCollapsed.compactMap {
            mapping[$0] ?? (projectedIDs.contains($0) ? $0 : nil)
        })
        selectedID = afterSelectionID
        refreshSelectedActions()
        rebuildLayout()
    }

    private func rebuildLayout() {
        let visible = LeafspanMindMapProjection.visibleNodes(
            in: nodes,
            collapsed: collapsed
        )
        var sizes: [Int: CGSize] = [:]
        sizes.reserveCapacity(visible.count)
        for node in visible {
            let width: CGFloat = node.depth == 0 ? 220 : 236
            let font = node.depth == 0
                ? UIFont.preferredFont(forTextStyle: .headline)
                : UIFont.preferredFont(forTextStyle: .body)
            let bounds = (node.title as NSString).boundingRect(
                with: CGSize(width: width - 68, height: 1_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font],
                context: nil
            )
            let baseHeight: CGFloat = node.depth == 0 ? 58 : 54
            sizes[node.id] = CGSize(
                width: width,
                height: max(baseHeight, ceil(bounds.height + 24))
            )
        }

        layout = LeafspanMindMapTreeLayout.layout(
            nodes: visible,
            nodeSizes: sizes,
            margin: 36,
            columnStride: 290,
            siblingGap: 22,
            rootGap: 36
        )
        didFitCurrentLayout = false
    }

    private func fitIfNeeded(viewport: CGSize) {
        guard !didFitCurrentLayout else { return }
        fit(viewport: viewport)
        didFitCurrentLayout = true
    }

    private func adjustZoom(by factor: CGFloat, viewport: CGSize) {
        let nextZoom = clampedZoom(zoom * factor)
        guard nextZoom != zoom else { return }

        viewportOffset = LeafspanMindMapViewportGeometry.offsetPreservingAnchor(
            viewportOffset,
            from: zoom,
            to: nextZoom,
            anchor: CGPoint(
                x: viewport.width / 2,
                y: viewport.height / 2
            ),
            viewport: viewport
        )
        zoom = nextZoom
        didFitCurrentLayout = true
    }

    private func fit(viewport: CGSize) {
        guard let fitted =
            LeafspanMindMapViewportGeometry.fittingViewport(
                placements: layout.placements,
                mapSize: layout.size,
                viewport: viewport
            ) else {
            zoom = 1
            viewportOffset = .zero
            return
        }
        zoom = clampedZoom(fitted.zoom)
        viewportOffset = fitted.offset
    }

    private func screenPoint(
        _ point: CGPoint,
        viewport: CGSize,
        zoom: CGFloat,
        offset: CGSize
    ) -> CGPoint {
        CGPoint(
            x: viewport.width / 2 + offset.width
                + (point.x - layout.size.width / 2) * zoom,
            y: viewport.height / 2 + offset.height
                + (point.y - layout.size.height / 2) * zoom
        )
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(2.2, max(0.32, value))
    }
}
