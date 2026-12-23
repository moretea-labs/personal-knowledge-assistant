import LeafspanShared
import SwiftUI

struct IPadAdaptiveMarkdownTextEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    @Binding var text: String
    @Binding var selectionBox: Any?
    let appearance: IPadAppearanceStore
    let onOpenTags: () -> Void
    let onOpenLink: ((URL) -> Bool)?
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil
    var wikiLinkCandidates: [LeafspanWikiLinkCandidate] = []
    var headings: [LeafspanMarkdownHeading] = []
    var scrollToHeadingID: Binding<Int?>? = nil
    var undoBridge: IPadMarkdownEditorUndoBridge? = nil

    private var isLive: Bool {
        LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview
    }

    var body: some View {
        if isLive {
            IPadLiveMarkdownEditor(
                text: $text, selectionBox: $selectionBox, theme: appearance.theme,
                fontSize: appearance.readingScale.bodyPointSize, lineSpacing: appearance.readingScale.lineSpacing,
                useSerifFont: appearance.fontStyle == .serif, onOpenTags: onOpenTags, onOpenLink: onOpenLink,
                workspaceRoot: workspaceRoot, currentNoteURL: currentNoteURL, wikiLinkCandidates: wikiLinkCandidates,
                headings: headings, scrollToHeadingID: scrollToHeadingID, undoBridge: undoBridge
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
