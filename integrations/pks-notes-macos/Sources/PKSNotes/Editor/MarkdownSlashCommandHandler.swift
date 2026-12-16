import AppKit
import Foundation
import LeafspanShared

extension Notification.Name {
    static let leafspanOpenInSecondarySplitPane = Notification.Name("LeafspanOpenInSecondarySplitPane")
}

/// Expands inline slash commands (`/flow`, `/seq`, `/arch`, `/state`, `/mindmap`,
/// `/canvas`, `/link`) and drives the non-activating caret suggestion popover.
@MainActor
enum MarkdownSlashCommandHandler {
    static func handleKeyDown(_ event: NSEvent, model: NotesModel?) -> Bool {
        if WikiLinkPopoverController.shared.handleNavigationKeyDown(event) {
            return true
        }
        if SlashCommandPopoverController.shared.handleNavigationKeyDown(event) {
            return true
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.isEmpty && (event.keyCode == 48 || event.keyCode == 36),
           let textView = MarkdownNativeCommand.activeTextView(),
           !textView.hasMarkedText(),
           textView.selectedRange().length == 0,
           let match = LeafspanSlashCommandParser.match(
               in: textView.string,
               caretUTF16Offset: textView.selectedRange().location
           ) {
            SlashCommandPopoverController.shared.dismiss()
            return execute(match.command, replacing: match.tokenRangeUTF16, in: textView, model: model)
        }

        // Refresh or dismiss the live slash & wikilink popovers right after normal typing/backspace.
        if modifiers.isEmpty || modifiers == .shift {
            SlashCommandPopoverController.shared.scheduleRefresh(for: model)
            WikiLinkPopoverController.shared.scheduleRefresh(for: model)
        } else {
            SlashCommandPopoverController.shared.dismiss()
            WikiLinkPopoverController.shared.dismiss()
        }
        return false
    }

    @discardableResult
    static func execute(
        _ command: LeafspanSlashCommand,
        replacing tokenRange: NSRange,
        in textView: NSTextView,
        model: NotesModel?
    ) -> Bool {
        let isChinese = AppLanguage.current.resolved == .simplifiedChinese
        if command == .interactiveCanvas {
            return expandInteractiveCanvas(
                replacing: tokenRange,
                in: textView,
                model: model,
                isChinese: isChinese
            )
        }
        guard let snippet = command.expansionSnippet(chinese: isChinese) else {
            return false
        }
        replaceToken(
            tokenRange,
            with: snippet,
            in: textView,
            placeCaretInsideWikilink: command == .wikilink
        )
        if command == .wikilink {
            WikiLinkPopoverController.shared.scheduleRefresh(for: model)
        }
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
