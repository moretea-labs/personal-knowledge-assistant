import AppKit
import Foundation
import LeafspanShared

extension Notification.Name {
    static let leafspanOpenInSecondarySplitPane = Notification.Name("LeafspanOpenInSecondarySplitPane")
}

/// Expands inline slash commands (`/flow`, `/seq`, `/arch`, `/state`, `/mindmap`,
/// `/canvas`, `/link`) when the user presses Tab or Return in the Markdown editor.
@MainActor
enum MarkdownSlashCommandHandler {
    static func handleKeyDown(_ event: NSEvent, model: NotesModel?) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isEmpty else { return false }
        // Tab (48) or Return (36)
        guard event.keyCode == 48 || event.keyCode == 36 else { return false }
        guard let textView = MarkdownNativeCommand.activeTextView(),
              !textView.hasMarkedText() else { return false }

        let selection = textView.selectedRange()
        guard selection.length == 0 else { return false }

        let currentText = textView.string
        guard let match = LeafspanSlashCommandParser.match(
            in: currentText,
            caretUTF16Offset: selection.location
        ) else {
            return false
        }

        let isChinese = AppLanguage.current.resolved == .simplifiedChinese

        if match.command == .interactiveCanvas {
            return expandInteractiveCanvas(
                replacing: match.tokenRangeUTF16,
                in: textView,
                model: model,
                isChinese: isChinese
            )
        }

        guard let snippet = match.command.expansionSnippet(chinese: isChinese) else {
            return false
        }
        replaceToken(match.tokenRangeUTF16, with: snippet, in: textView, placeCaretInsideWikilink: match.command == .wikilink)
        return true
    }

    private static func expandInteractiveCanvas(
        replacing tokenRange: NSRange,
        in textView: NSTextView,
        model: NotesModel?,
        isChinese: Bool
    ) -> Bool {
        guard let model, let root = model.root else { return false }
        let directory = model.selected?.deletingLastPathComponent() ?? root
        let noteStem = model.selected?.deletingPathExtension().lastPathComponent
        let baseTitle: String
        if let noteStem, !noteStem.isEmpty {
            baseTitle = isChinese ? "\(noteStem) 流程图" : "\(noteStem) Flowchart"
        } else {
            baseTitle = isChinese ? "流程图" : "Flowchart"
        }
        let expectedRange = tokenRange
        Task { @MainActor in
            do {
                let created = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                    baseTitle: baseTitle,
                    in: directory,
                    chinese: isChinese
                )
                let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: created)
                let currentLen = (textView.string as NSString).length
                if expectedRange.location + expectedRange.length <= currentLen {
                    replaceToken(expectedRange, with: embed, in: textView, placeCaretInsideWikilink: false)
                }
                model.refresh()
                NotificationCenter.default.post(name: .leafspanOpenInSecondarySplitPane, object: created)
            } catch {
                model.message = error.localizedDescription
            }
        }
        return true
    }

    private static func replaceToken(
        _ range: NSRange,
        with replacement: String,
        in textView: NSTextView,
        placeCaretInsideWikilink: Bool
    ) {
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            let caretOffset = placeCaretInsideWikilink
                ? range.location + 2
                : range.location + (replacement as NSString).length
            textView.setSelectedRange(NSRange(location: caretOffset, length: 0))
            textView.scrollRangeToVisible(NSRange(location: caretOffset, length: 0))
        }
    }
}
