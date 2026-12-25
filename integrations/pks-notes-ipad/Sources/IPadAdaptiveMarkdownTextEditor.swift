import LeafspanShared
import SwiftUI

enum IPadMarkdownSplitTransition {
    static func resolvedMode(
        requested newMode: IPadMarkdownMode,
        isLivePreviewEngine: Bool
    ) -> IPadMarkdownMode {
        if isLivePreviewEngine && newMode == .read {
            return .edit
        }
        return newMode
    }

    static func toggledSplitMode(
        currentMode: IPadMarkdownMode,
        isLivePreviewEngine: Bool
    ) -> IPadMarkdownMode {
        if currentMode == .split {
            return isLivePreviewEngine ? .edit : .read
        }
        return .split
    }

    static func usesLivePreviewEditor(
        mode: IPadMarkdownMode,
        isLivePreviewEngine: Bool
    ) -> Bool {
        isLivePreviewEngine && mode != .split
    }

    static func resolvedModeAfterOutlineSelection(
        currentMode: IPadMarkdownMode,
        isLivePreviewEngine: Bool
    ) -> IPadMarkdownMode {
        if currentMode == .split {
            return .split
        }
        if !isLivePreviewEngine && currentMode != .read {
            return .read
        }
        if isLivePreviewEngine && currentMode == .mindMap {
            return .edit
        }
        return currentMode
    }

    static func shouldPresentExpandedRichBlock(
        _ expanded: IPadExpandedRichBlock?,
        mode: IPadMarkdownMode
    ) -> Bool {
        guard expanded != nil else { return false }
        return mode == .read || mode == .split
    }
}

struct IPadAdaptiveMarkdownTextEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    @Binding var text: String
    @Binding var selectionBox: Any?
    let appearance: IPadAppearanceStore
    let onOpenTags: () -> Void
    let onOpenLink: ((URL) -> Bool)?
    var forceClassicSource: Bool = false
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil
    var scrollToRange: Binding<NSRange?>? = nil
    var undoBridge: IPadMarkdownEditorUndoBridge? = nil
    var onCommitProgrammaticEdit: ((_ before: String, _ after: String) -> Void)? = nil
    var onOpenLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int) -> Void)? = nil

    private var isLive: Bool {
        !forceClassicSource && LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        if isLive {
            IPadLiveMarkdownEditor(
                text: $text, selectionBox: $selectionBox, theme: appearance.theme,
                fontSize: appearance.readingScale.bodyPointSize, lineSpacing: appearance.readingScale.lineSpacing,
                useSerifFont: appearance.fontStyle == .serif, onOpenTags: onOpenTags, onOpenLink: onOpenLink,
                workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL, wikiLinkCandidates: wikiLinkCandidates,
                headings: headings, scrollToHeadingID: scrollToHeadingID, scrollToRange: scrollToRange, undoBridge: undoBridge,
                onCommitProgrammaticEdit: onCommitProgrammaticEdit,
                onOpenLeafnote: onOpenLeafnote, onSplitLeafnote: onSplitLeafnote
            )
        } else if #available(iOS 18.0, *) {
            let selectionBinding = Binding<TextSelection?>(
                get: { selectionBox as? TextSelection },
                set: { newValue in
                    guard (selectionBox as? TextSelection) != newValue else { return }
                    selectionBox = newValue
                }
            )
            TextEditor(text: $text, selection: selectionBinding)
        } else {
            TextEditor(text: $text)
        }
    }
}
