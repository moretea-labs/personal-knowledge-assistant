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
            candidates.append(LeafspanWikiLinkCandidate(
                title: item.name,
                relativePath: rel,
                linkTarget: target.isEmpty ? item.name : target,
                symbolName: item.iconName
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
}

@MainActor
final class WikiLinkPopoverModel: ObservableObject {
    @Published var candidates: [LeafspanWikiLinkCandidate] = []
    @Published var selectedIndex: Int = 0

    var onSelect: ((LeafspanWikiLinkCandidate) -> Void)?

    func moveSelection(delta: Int) {
        guard !candidates.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + candidates.count) % candidates.count
    }

    var currentSelection: LeafspanWikiLinkCandidate? {
        guard candidates.indices.contains(selectedIndex) else { return nil }
        return candidates[selectedIndex]
    }
}

private struct WikiLinkPopoverView: View {
    @ObservedObject var state: WikiLinkPopoverModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: state.candidates.count > 6) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.candidates.enumerated()), id: \.element.id) { index, candidate in
                        let isSelected = index == state.selectedIndex
                        Button {
                            state.onSelect?(candidate)
                        } label: {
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
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(candidate.id)
                        .accessibilityIdentifier("pks-wikilink-candidate.\(candidate.id)")
                    }
                }
                .padding(6)
            }
            .onChange(of: state.selectedIndex) { _, newIndex in
                guard state.candidates.indices.contains(newIndex) else { return }
                proxy.scrollTo(state.candidates[newIndex].id, anchor: .center)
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
}

@MainActor
final class WikiLinkPopoverController {
    static let shared = WikiLinkPopoverController()

    private let state = WikiLinkPopoverModel()
    private var panel: NSPanel?
    private weak var activeTextView: NSTextView?
    private weak var activeModel: NotesModel?
    private var activeRange = NSRange(location: 0, length: 0)
    private var refreshTask: Task<Void, Never>?
    private var indexObserver: AnyCancellable?

    var isVisible: Bool {
        panel?.isVisible == true && !state.candidates.isEmpty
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
        let ranked = LeafspanWikiLinkMatcher.rank(
            candidates: candidates,
            query: query.query,
            excludingRelativePath: currentRel,
            limit: 8
        )
        guard !ranked.isEmpty else {
            if model.globalFileIndexReady {
                dismiss()
            } else {
                // Keep indexObserver alive so notes in unexpanded subfolders
                // appear automatically once the background vault scan finishes.
                state.candidates = []
                panel?.orderOut(nil)
            }
            return
        }

        activeTextView = textView
        activeModel = model
        activeRange = query.replaceRangeUTF16
        if state.candidates != ranked {
            state.candidates = ranked
            state.selectedIndex = 0
        }
        state.onSelect = { [weak self] candidate in
            self?.commit(candidate)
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
        state.candidates = []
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

    private func commit(_ candidate: LeafspanWikiLinkCandidate) {
        guard let textView = activeTextView else {
            dismiss()
            return
        }
        let range = activeRange
        dismiss()
        let currentLen = (textView.string as NSString).length
        guard range.location + range.length <= currentLen else { return }
        let replacement = candidate.insertionMarkdown
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            let caretOffset = range.location + (replacement as NSString).length
            textView.setSelectedRange(NSRange(location: caretOffset, length: 0))
            textView.scrollRangeToVisible(NSRange(location: caretOffset, length: 0))
        }
    }

    private func showPanel(anchoredTo textView: NSTextView, tokenRange: NSRange) {
        let panel = ensurePanel()
        let width: CGFloat = 310
        let rowsHeight = state.candidates.reduce(CGFloat(0)) { total, candidate in
            total + (candidate.relativePath != candidate.title ? 42 : 30)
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
