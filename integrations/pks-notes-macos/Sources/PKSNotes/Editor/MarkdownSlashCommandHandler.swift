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
        let language = AppLanguage.current
        let studyLanguage = language.studyLanguage
        if command == .interactiveCanvas {
            return expandInteractiveCanvas(
                replacing: tokenRange,
                in: textView,
                model: model,
                language: language
            )
        }
        guard let payload = command.expansionPayload(language: studyLanguage) else {
            return false
        }
        replaceToken(
            tokenRange,
            with: payload.markdown,
            in: textView,
            caretOffsetUTF16: payload.caretOffsetUTF16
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
        language: AppLanguage
    ) -> Bool {
        guard let model, let root = model.root else { return false }
        let directory = model.selected?.deletingLastPathComponent() ?? root
        let noteStem = model.selected?.deletingPathExtension().lastPathComponent
        let baseTitle: String
        if let noteStem, !noteStem.isEmpty {
            baseTitle = language.localized(
                en: "\(noteStem) Flowchart",
                zh: "\(noteStem) 流程图",
                ja: "\(noteStem) フローチャート"
            )
        } else {
            baseTitle = language.localized(
                en: "Flowchart",
                zh: "流程图",
                ja: "フローチャート"
            )
        }
        let expectedRange = tokenRange
        let expectedRoot = root.standardizedFileURL
        let expectedSelection = model.selected?.standardizedFileURL
        let studyLanguage = language.studyLanguage
        Task { @MainActor [weak textView] in
            do {
                let created = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                    baseTitle: baseTitle,
                    in: directory,
                    language: studyLanguage
                )
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                if let textView,
                   textView.window != nil,
                   FlowchartAsyncCreationGuard.isSameNote(currentSelected: model.selected, expectedSelected: expectedSelection) {
                    let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: created)
                    let currentLen = (textView.string as NSString).length
                    if expectedRange.location + expectedRange.length <= currentLen {
                        replaceToken(
                            expectedRange,
                            with: embed,
                            in: textView,
                            caretOffsetUTF16: (embed as NSString).length
                        )
                    }
                }
                model.refresh()
                NotificationCenter.default.post(name: .leafspanOpenInSecondarySplitPane, object: created)
            } catch {
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                model.message = error.localizedDescription
            }
        }
        return true
    }

    private static func replaceToken(
        _ range: NSRange,
        with replacement: String,
        in textView: NSTextView,
        caretOffsetUTF16: Int
    ) {
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            let caretOffset = range.location + min(max(0, caretOffsetUTF16), (replacement as NSString).length)
            textView.setSelectedRange(NSRange(location: caretOffset, length: 0))
            textView.scrollRangeToVisible(NSRange(location: caretOffset, length: 0))
        }
    }
}
