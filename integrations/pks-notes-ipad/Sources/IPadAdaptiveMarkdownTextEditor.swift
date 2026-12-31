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

import UIKit

enum IPadMarkdownReadingColumnLayout {
    static let maxWidth: CGFloat = 760

    static func resolvedMaxWidth(
        theme: IPadActiveTheme,
        readingScale: IPadReadingScale
    ) -> CGFloat {
        theme.pageWidth ?? readingScale.maxReadingWidth
    }

    static func horizontalMargin(
        viewportWidth: CGFloat,
        maxColumnWidth: CGFloat = maxWidth,
        minimumPadding: CGFloat
    ) -> CGFloat {
        let clampedPadding = max(0, minimumPadding)
        guard viewportWidth > 0, maxColumnWidth > 0 else {
            return clampedPadding
        }
        let targetColumn = min(maxColumnWidth, max(0, viewportWidth - clampedPadding * 2))
        return max(clampedPadding, floor((viewportWidth - targetColumn) / 2))
    }

    static func textContainerInset(
        viewportWidth: CGFloat,
        maxColumnWidth: CGFloat?,
        minimumPadding: CGFloat,
        baseInset: UIEdgeInsets
    ) -> UIEdgeInsets {
        guard let maxColumnWidth, maxColumnWidth > 0 else {
            var inset = baseInset
            let pad = max(0, minimumPadding)
            if pad > 0 {
                inset.left = max(baseInset.left, pad)
                inset.right = max(baseInset.right, pad)
            }
            return inset
        }
        let side = horizontalMargin(
            viewportWidth: viewportWidth,
            maxColumnWidth: maxColumnWidth,
            minimumPadding: minimumPadding
        )
        return UIEdgeInsets(
            top: baseInset.top,
            left: side,
            bottom: baseInset.bottom,
            right: side
        )
    }
}

struct IPadAdaptiveMarkdownTextEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var text: String
    @Binding var selectionBox: Any?
    let appearance: IPadAppearanceStore
    let onOpenTags: () -> Void
    let onOpenLink: ((URL) -> Bool)?
    var forceClassicSource: Bool = false
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var tagSuggestions: [LeafspanTagSummary] = []
    var onResolveNoteHeadings: ((String) -> [String])? = nil
    var onCreateWikiLinkNote: ((String) -> String?)? = nil
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil
    var scrollToRange: Binding<NSRange?>? = nil
    var undoBridge: IPadMarkdownEditorUndoBridge? = nil
    var onCommitProgrammaticEdit: ((_ before: String, _ after: String) -> Void)? = nil
    var isFocusMode: Bool = false
    var onOpenLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onSplitLeafnote: ((LeafspanDocument, Int) -> Void)? = nil
    var onCreateInteractiveCanvas: (() -> Void)? = nil

    private var isLive: Bool {
        !forceClassicSource && LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        let columnMaxWidth = IPadMarkdownReadingColumnLayout.resolvedMaxWidth(
            theme: appearance.theme,
            readingScale: appearance.readingScale
        )
        if isLive {
            IPadLiveMarkdownEditor(
                text: $text, selectionBox: $selectionBox, theme: appearance.theme,
                fontSize: appearance.readingScale.bodyPointSize, lineSpacing: appearance.readingScale.lineSpacing,
                maxColumnWidth: columnMaxWidth,
                useSerifFont: appearance.fontStyle == .serif,
                bodyDesignOverride: appearance.fontStyle == .sans ? nil : appearance.fontStyle.fontDesign,
                onOpenTags: onOpenTags, onOpenLink: onOpenLink,
                workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL, wikiLinkCandidates: wikiLinkCandidates,
                tagSuggestions: tagSuggestions, onResolveNoteHeadings: onResolveNoteHeadings, onCreateWikiLinkNote: onCreateWikiLinkNote,
                headings: headings, scrollToHeadingID: scrollToHeadingID, scrollToRange: scrollToRange, undoBridge: undoBridge,
                onCommitProgrammaticEdit: onCommitProgrammaticEdit,
                isFocusMode: isFocusMode,
                onOpenLeafnote: onOpenLeafnote, onSplitLeafnote: onSplitLeafnote,
                onCreateInteractiveCanvas: onCreateInteractiveCanvas
            )
        } else {
            GeometryReader { proxy in
                let sideMargin = IPadMarkdownReadingColumnLayout.horizontalMargin(
                    viewportWidth: proxy.size.width,
                    maxColumnWidth: columnMaxWidth,
                    minimumPadding: horizontalSizeClass == .compact ? 16 : 24
                )
                classicTextEditor
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentMargins(.horizontal, sideMargin, for: .scrollContent)
                    .contentMargins(.top, 16, for: .scrollContent)
                    .contentMargins(.bottom, 100, for: .scrollContent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var classicTextEditor: some View {
        if #available(iOS 18.0, *) {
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
