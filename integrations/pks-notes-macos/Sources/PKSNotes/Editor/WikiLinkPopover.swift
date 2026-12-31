import AppKit
import Combine
import LeafspanShared
import SwiftUI

enum WikiLinkCandidateCollector {
    static func isSupportedLinkTarget(_ item: NoteItem) -> Bool {
        guard !item.isFolder,
              !LeafspanCloudConflictDetector.isConflictCopyFilename(item.url.lastPathComponent) else {
            return false
        }
        return item.isMarkdown
            || item.isPDF
            || item.isLeafnote
            || item.isMindMapPackage
            || item.isImage
    }

    /// Collects deduplicated WikiLink candidates across both the complete-vault
    /// flat index (for unexpanded subfolders) and the live sidebar tree (for
    /// freshly created notes not yet reflected in the background index).
    static func collect(
        treeItems: [NoteItem],
        globalItems: [NoteItem],
        root: URL?
    ) -> [LeafspanWikiLinkCandidate] {
        var seenPaths = Set<String>()
        var candidates: [LeafspanWikiLinkCandidate] = []

        func appendIfSupported(_ item: NoteItem) {
            guard isSupportedLinkTarget(item) else { return }
            let pathKey = item.url.standardizedFileURL.path
            guard seenPaths.insert(pathKey).inserted else { return }
            let rel = LeafspanWikiLinkCandidate.relativePath(for: item.url, root: root)
            let target = item.isMarkdown ? (rel as NSString).deletingPathExtension : rel
            let isCloud = WorkspaceFiles.isDataless(item.url)
                || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: item.url)
            candidates.append(LeafspanWikiLinkCandidate(
                title: item.name,
                relativePath: rel,
                linkTarget: target.isEmpty ? item.name : target,
                symbolName: item.iconName,
                isCloudPlaceholder: isCloud
            ))
        }

        func walk(_ items: [NoteItem]) {
            for item in items {
                if let children = item.children {
                    walk(children)
                } else {
                    appendIfSupported(item)
                }
            }
        }

        for item in globalItems {
            appendIfSupported(item)
        }
        walk(treeItems)
        return candidates
    }

    static func resolveHeadings(
        forNoteQuery noteQuery: String,
        treeItems: [NoteItem],
        globalItems: [NoteItem],
        root: URL?,
        activeNoteURL: URL? = nil,
        activeDraft: String = ""
    ) -> (targetLink: String, headings: [String])? {
        let trimmed = noteQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let matched = findMarkdownNote(matching: trimmed, treeItems: treeItems, globalItems: globalItems, root: root) else {
            return nil
        }

        let rel = LeafspanWikiLinkCandidate.relativePath(for: matched.url, root: root)
        let rawTarget = (rel as NSString).deletingPathExtension
        let targetLink = rawTarget.isEmpty ? matched.name : rawTarget
        let stdURL = matched.url.standardizedFileURL

        if let activeNoteURL, stdURL == activeNoteURL.standardizedFileURL {
            return (targetLink, LeafspanMarkdownParser.headings(in: activeDraft).map(\.title))
        }

        guard !LeafspanPathSecurity.isSymbolicLink(at: stdURL),
              !WorkspaceFiles.isDataless(stdURL),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: stdURL) else {
            return (targetLink, [])
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: stdURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 512 * 1024 {
            return (targetLink, [])
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: stdURL),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) else {
            return (targetLink, [])
        }
        return (targetLink, LeafspanMarkdownParser.headings(in: decoded.textNormalizedLF).map(\.title))
    }

    private static func findMarkdownNote(
        matching trimmedQuery: String,
        treeItems: [NoteItem],
        globalItems: [NoteItem],
        root: URL?
    ) -> NoteItem? {
        var seenPaths = Set<String>()
        var allNotes: [NoteItem] = []

        func collectItem(_ item: NoteItem) {
            guard !item.isFolder,
                  item.isMarkdown,
                  !LeafspanCloudConflictDetector.isConflictCopyFilename(item.url.lastPathComponent) else {
                return
            }
            let key = item.url.standardizedFileURL.path
            if seenPaths.insert(key).inserted {
                allNotes.append(item)
            }
        }

        func walk(_ items: [NoteItem]) {
            for item in items {
                if let children = item.children {
                    walk(children)
                } else {
                    collectItem(item)
                }
            }
        }

        for item in globalItems { collectItem(item) }
        walk(treeItems)

        return allNotes.first { item in
            let rel = LeafspanWikiLinkCandidate.relativePath(for: item.url, root: root)
            let linkTarget = (rel as NSString).deletingPathExtension
            return item.name.caseInsensitiveCompare(trimmedQuery) == .orderedSame
                || linkTarget.caseInsensitiveCompare(trimmedQuery) == .orderedSame
                || rel.caseInsensitiveCompare(trimmedQuery) == .orderedSame
        }
    }
}

enum WikiLinkPopoverItem: Identifiable, Equatable {
    case note(LeafspanWikiLinkCandidate)
    case heading(title: String, targetLink: String?)
    case createNote(title: String)

    var id: String {
        switch self {
        case .note(let candidate):
            return "note:\(candidate.id)"
        case .heading(let title, let targetLink):
            return "heading:\(targetLink ?? "")#\(title)"
        case .createNote(let title):
            return "create:\(title)"
        }
    }

    var rowHeight: CGFloat {
        switch self {
        case .note(let candidate):
            return candidate.relativePath != candidate.title ? 42 : 30
        case .heading(_, let targetLink):
            return targetLink != nil ? 42 : 30
        case .createNote:
            return 32
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .note(let candidate):
            return "pks-wikilink-candidate.\(candidate.id)"
        case .heading(let title, _):
            return "pks-wikilink-heading.\(title)"
        case .createNote:
            return "pks-wikilink-create"
        }
    }
}

enum WikiLinkPopoverSupport {
    static func buildItems(
        query: LeafspanWikiLinkQuery,
        candidates: [LeafspanWikiLinkCandidate],
        excludingRelativePath: String?,
        currentDraft: String,
        resolveTargetHeadings: (String) -> (targetLink: String, headings: [String])?,
        allowCreateAndLink: Bool
    ) -> [WikiLinkPopoverItem] {
        if query.isHeadingMode {
            let headingQuery = query.headingQuery ?? ""
            if query.isSameDocumentHeading {
                let rawHeadings = LeafspanMarkdownParser.headings(in: currentDraft).map(\.title)
                return LeafspanWikiLinkMatcher.rankHeadings(rawHeadings, query: headingQuery, limit: 8)
                    .map { .heading(title: $0, targetLink: nil) }
            }
            guard let resolved = resolveTargetHeadings(query.noteQuery) else {
                return []
            }
            return LeafspanWikiLinkMatcher.rankHeadings(resolved.headings, query: headingQuery, limit: 8)
                .map { .heading(title: $0, targetLink: resolved.targetLink) }
        }

        var items = LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: query.noteQuery,
            excludingRelativePath: excludingRelativePath,
            limit: 8
        ).map(WikiLinkPopoverItem.note)

        if allowCreateAndLink,
           let creatable = LeafspanWikiLinkMatcher.creatableNoteTitle(for: query, candidates: candidates) {
            items.append(.createNote(title: creatable))
        }
        return items
    }

    static func replacementString(
        for item: WikiLinkPopoverItem,
        query: LeafspanWikiLinkQuery,
        in text: String,
        createNoteTarget: ((String) -> String?)? = nil
    ) -> (replacement: String, caretOffsetUTF16: Int)? {
        let applied: (updated: String, nextCaretUTF16: Int)?
        switch item {
        case .note(let candidate):
            applied = LeafspanWikiLinkApplier.applyCandidate(candidate, for: query, in: text)
        case .heading(let title, let targetLink):
            applied = LeafspanWikiLinkApplier.applyHeading(title, targetLink: targetLink, for: query, in: text)
        case .createNote(let title):
            guard let createdTarget = createNoteTarget?(title) else { return nil }
            applied = LeafspanWikiLinkApplier.applyCreateAndLink(target: createdTarget, for: query, in: text)
        }
        guard let applied else { return nil }
        let repLen = applied.nextCaretUTF16 - query.replaceRangeUTF16.location
        guard repLen >= 0 else { return nil }
        let nsUpdated = applied.updated as NSString
        guard query.replaceRangeUTF16.location + repLen <= nsUpdated.length else { return nil }
        let replacement = nsUpdated.substring(
            with: NSRange(location: query.replaceRangeUTF16.location, length: repLen)
        )
        return (replacement, applied.nextCaretUTF16)
    }
}

@MainActor
final class WikiLinkPopoverModel: ObservableObject {
    @Published var items: [WikiLinkPopoverItem] = []
    @Published var selectedIndex: Int = 0
    @Published var language: AppLanguage = .current

    var candidates: [LeafspanWikiLinkCandidate] {
        get {
            items.compactMap { item in
                if case .note(let candidate) = item { return candidate }
                return nil
            }
        }
        set {
            items = newValue.map(WikiLinkPopoverItem.note)
        }
    }

    var onSelect: ((WikiLinkPopoverItem) -> Void)?

    func moveSelection(delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + items.count) % items.count
    }

    var currentSelection: WikiLinkPopoverItem? {
        guard items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }
}

private struct WikiLinkPopoverView: View {
    @ObservedObject var state: WikiLinkPopoverModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: state.items.count > 6) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.items.enumerated()), id: \.element.id) { index, item in
                        rowButton(item: item, isSelected: index == state.selectedIndex)
                    }
                }
                .padding(6)
            }
            .onChange(of: state.selectedIndex) { _, newIndex in
                guard state.items.indices.contains(newIndex) else { return }
                proxy.scrollTo(state.items[newIndex].id, anchor: .center)
            }
        }
        .frame(width: 310)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .accessibilityIdentifier("pks-wikilink-popover")
    }

    private func rowButton(item: WikiLinkPopoverItem, isSelected: Bool) -> some View {
        Button {
            state.onSelect?(item)
        } label: {
            rowLabel(for: item, isSelected: isSelected)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(item.id)
        .accessibilityIdentifier(item.accessibilityIdentifier)
    }

    @ViewBuilder
    private func rowLabel(for item: WikiLinkPopoverItem, isSelected: Bool) -> some View {
        switch item {
        case .note(let candidate):
            HStack(spacing: 8) {
                Image(systemName: candidate.symbolName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(candidate.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    if candidate.relativePath != candidate.title {
                        Text(candidate.relativePath)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if candidate.isCloudPlaceholder {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
        case .heading(let title, let targetLink):
            HStack(spacing: 8) {
                Image(systemName: "number")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                    if let targetLink {
                        Text(targetLink)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
            }
        case .createNote(let title):
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 18)
                Text(state.language.localized(
                    en: "Create & Link “\(title)”",
                    zh: "创建并链接“\(title)”",
                    ja: "「\(title)」を作成してリンク"
                ))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                Spacer(minLength: 8)
            }
        }
    }
}

@MainActor
final class WikiLinkPopoverController {
    static let shared = WikiLinkPopoverController()

    private let state = WikiLinkPopoverModel()
    private var panel: NSPanel?
    private weak var activeTextView: NSTextView?
    private weak var activeModel: NotesModel?
    private var activeQuery: LeafspanWikiLinkQuery?
    private var refreshTask: Task<Void, Never>?
    private var indexObserver: AnyCancellable?

    var isVisible: Bool {
        panel?.isVisible == true && !state.items.isEmpty
    }

    func scheduleRefresh(for model: NotesModel?) {
        activeModel = model
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 25_000_000)
            guard !Task.isCancelled else { return }
            self.refreshNow(model: model)
        }
    }

    func refreshNow(model: NotesModel?) {
        guard let model,
              let textView = MarkdownNativeCommand.activeTextView(),
              !textView.hasMarkedText(),
              textView.selectedRange().length == 0 else {
            dismiss()
            return
        }
        let caret = textView.selectedRange().location
        guard let query = LeafspanWikiLinkParser.activeQuery(in: textView.string, caretUTF16Offset: caret) else {
            dismiss()
            return
        }

        if !model.globalFileIndexReady {
            model.prepareGlobalFileIndex()
            observeGlobalIndexRefresh(for: model)
        } else {
            indexObserver = nil
        }

        let candidates = Self.collectCandidates(from: model)
        let currentRel = model.selected.map { LeafspanWikiLinkCandidate.relativePath(for: $0, root: model.root) }
        let items = WikiLinkPopoverSupport.buildItems(
            query: query,
            candidates: candidates,
            excludingRelativePath: currentRel,
            currentDraft: model.draft.isEmpty ? textView.string : model.draft,
            resolveTargetHeadings: { noteQuery in
                WikiLinkCandidateCollector.resolveHeadings(
                    forNoteQuery: noteQuery,
                    treeItems: model.files,
                    globalItems: model.globalFiles,
                    root: model.root,
                    activeNoteURL: model.selected,
                    activeDraft: model.draft
                )
            },
            allowCreateAndLink: model.root != nil
        )
        guard !items.isEmpty else {
            if model.globalFileIndexReady || query.isSameDocumentHeading {
                dismiss()
            } else {
                // Keep indexObserver alive so notes in unexpanded subfolders
                // appear automatically once the background vault scan finishes.
                state.items = []
                panel?.orderOut(nil)
            }
            return
        }

        activeTextView = textView
        activeModel = model
        activeQuery = query
        state.language = AppLanguage.current
        if state.items != items {
            state.items = items
            state.selectedIndex = 0
        }
        state.onSelect = { [weak self] item in
            self?.commit(item)
        }
        showPanel(anchoredTo: textView, tokenRange: query.replaceRangeUTF16)
    }

    func handleNavigationKeyDown(_ event: NSEvent) -> Bool {
        guard isVisible else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 125:
            state.moveSelection(delta: 1)
            return true
        case 126:
            state.moveSelection(delta: -1)
            return true
        case 53:
            dismiss()
            return true
        case 48, 36:
            if let selected = state.currentSelection {
                commit(selected)
                return true
            }
            return false
        default:
            return false
        }
    }

    func revalidateCaret(in textView: NSTextView) {
        guard isVisible else { return }
        guard !textView.hasMarkedText(),
              textView.selectedRange().length == 0,
              LeafspanWikiLinkParser.activeQuery(
                  in: textView.string,
                  caretUTF16Offset: textView.selectedRange().location
              ) != nil else {
            dismiss()
            return
        }
        refreshNow(model: activeModel)
    }

    func dismiss() {
        refreshTask?.cancel()
        indexObserver = nil
        activeQuery = nil
        state.items = []
        panel?.orderOut(nil)
    }

    private func observeGlobalIndexRefresh(for model: NotesModel) {
        guard indexObserver == nil else { return }
        indexObserver = model.$globalFileIndexRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model, self.activeModel === model else { return }
                if model.globalFileIndexReady {
                    self.indexObserver = nil
                }
                self.refreshNow(model: model)
            }
    }

    private func commit(_ item: WikiLinkPopoverItem) {
        guard let textView = activeTextView,
              let query = activeQuery else {
            dismiss()
            return
        }
        let model = activeModel
        dismiss()
        let currentText = textView.string
        let currentLen = (currentText as NSString).length
        let range = query.replaceRangeUTF16
        guard range.location + range.length <= currentLen else { return }

        guard let edit = WikiLinkPopoverSupport.replacementString(
            for: item,
            query: query,
            in: currentText,
            createNoteTarget: { title in
                guard let model,
                      let createdURL = model.newNote(
                          named: title,
                          in: model.selected?.deletingLastPathComponent() ?? model.root,
                          activateAfterCreation: false
                      ) else {
                    return nil
                }
                let rel = LeafspanWikiLinkCandidate.relativePath(for: createdURL, root: model.root)
                let target = (rel as NSString).deletingPathExtension
                return target.isEmpty ? createdURL.deletingPathExtension().lastPathComponent : target
            }
        ) else {
            return
        }

        if textView.shouldChangeText(in: range, replacementString: edit.replacement) {
            textView.textStorage?.replaceCharacters(in: range, with: edit.replacement)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: edit.caretOffsetUTF16, length: 0))
            textView.scrollRangeToVisible(NSRange(location: edit.caretOffsetUTF16, length: 0))
        }
    }

    private func showPanel(anchoredTo textView: NSTextView, tokenRange: NSRange) {
        let panel = ensurePanel()
        let width: CGFloat = 310
        let rowsHeight = state.items.reduce(CGFloat(0)) { total, item in
            total + item.rowHeight
        }
        let height = min(300, max(44, rowsHeight + 14))

        var actual = NSRange(location: 0, length: 0)
        let caretRect = textView.firstRect(
            forCharacterRange: NSRange(location: tokenRange.location, length: 0),
            actualRange: &actual
        )
        var originX = caretRect.minX
        var originY = caretRect.minY - height - 6
        if let screenFrame = textView.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            if originY < screenFrame.minY + 12 {
                originY = caretRect.maxY + 6
            }
            originX = min(max(screenFrame.minX + 8, originX), screenFrame.maxX - width - 8)
        }
        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
        if let parent = textView.window, panel.parent !== parent {
            parent.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 310, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.contentView = NSHostingView(rootView: WikiLinkPopoverView(state: state))
        self.panel = panel
        return panel
    }

    static func collectCandidates(from model: NotesModel) -> [LeafspanWikiLinkCandidate] {
        WikiLinkCandidateCollector.collect(
            treeItems: model.files,
            globalItems: model.globalFiles,
            root: model.root
        )
    }
}
