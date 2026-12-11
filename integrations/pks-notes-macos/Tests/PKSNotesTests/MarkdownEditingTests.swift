import AppKit
import SwiftUI
import XCTest
import LeafspanShared
@testable import PKSNotes

private final class MarkdownUndoProbe: NSObject {
    var didUndo = false
}

final class MarkdownEditingTests: XCTestCase {
    @MainActor
    func testConfiguredEditorRecordsNativeTypingUndoAndRedo() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [], backing: .buffered, defer: true
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        window.contentView = textView
        window.makeFirstResponder(textView)
        NotesGeometry.configureMarkdownEditorTextView(textView)
        XCTAssertTrue(textView.allowsUndo)
        textView.string = "Original"
        textView.insertText("a", replacementRange: NSRange(location: 8, length: 0))

        let undo = try XCTUnwrap(textView.undoManager)
        XCTAssertEqual(textView.string, "Originala")
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(textView.string, "Original")
        XCTAssertTrue(undo.canRedo)
        undo.redo()
        XCTAssertEqual(textView.string, "Originala")
    }

    func testEmphasisCommandsToggleLiveSelectionAndKeepCombinedStyles() {
        let source = "😀 重要"
        let selection = (source as NSString).range(of: "重要")
        let bold = MarkdownEditing.apply(.bold, to: source, selection: selection)
        let unbold = MarkdownEditing.apply(.bold, to: bold.text, selection: bold.selection)
        XCTAssertEqual(bold.text, "😀 **重要**")
        XCTAssertEqual(unbold.text, source)
        XCTAssertEqual((unbold.text as NSString).substring(with: unbold.selection), "重要")

        let italic = MarkdownEditing.apply(.italic, to: "emphasis", selection: NSRange(location: 0, length: 8))
        let unitalic = MarkdownEditing.apply(.italic, to: italic.text, selection: italic.selection)
        XCTAssertEqual(italic.text, "*emphasis*")
        XCTAssertEqual(unitalic.text, "emphasis")

        let boldText = MarkdownEditing.apply(.bold, to: "text", selection: NSRange(location: 0, length: 4))
        let italicText = MarkdownEditing.apply(.italic, to: boldText.text, selection: boldText.selection)
        let removeItalic = MarkdownEditing.apply(.italic, to: italicText.text, selection: italicText.selection)
        let removeBold = MarkdownEditing.apply(.bold, to: removeItalic.text, selection: removeItalic.selection)
        XCTAssertEqual(italicText.text, "***text***")
        XCTAssertEqual(removeItalic.text, "**text**")
        XCTAssertEqual(removeBold.text, "text")
    }

    func testBoldAndItalicCommandsKeepCaretInsideEmptyMarkers() {
        let bold = MarkdownEditing.apply(.bold, to: "", selection: NSRange(location: 0, length: 0))
        let italic = MarkdownEditing.apply(.italic, to: "", selection: NSRange(location: 0, length: 0))

        XCTAssertEqual(bold.text, "****")
        XCTAssertEqual(bold.selection, NSRange(location: 2, length: 0))
        XCTAssertEqual(italic.text, "**")
        XCTAssertEqual(italic.selection, NSRange(location: 1, length: 0))
    }

    func testEmptyEmphasisCommandsToggleOffAndPreserveCombinedStyles() {
        let prefix = "😀"
        let caret = NSRange(location: (prefix as NSString).length, length: 0)

        let bold = MarkdownEditing.apply(.bold, to: prefix, selection: caret)
        let italicOnBold = MarkdownEditing.apply(.italic, to: bold.text, selection: bold.selection)
        let italicOff = MarkdownEditing.apply(.italic, to: italicOnBold.text, selection: italicOnBold.selection)
        let boldOff = MarkdownEditing.apply(.bold, to: italicOff.text, selection: italicOff.selection)
        XCTAssertEqual([italicOnBold.text, italicOff.text, boldOff.text], [prefix + "******", prefix + "****", prefix])
        XCTAssertEqual(boldOff.selection, caret)

        let italic = MarkdownEditing.apply(.italic, to: prefix, selection: caret)
        let boldOnItalic = MarkdownEditing.apply(.bold, to: italic.text, selection: italic.selection)
        let boldOffItalic = MarkdownEditing.apply(.bold, to: boldOnItalic.text, selection: boldOnItalic.selection)
        let italicOffAfterBold = MarkdownEditing.apply(.italic, to: boldOffItalic.text, selection: boldOffItalic.selection)
        XCTAssertEqual([boldOnItalic.text, boldOffItalic.text, italicOffAfterBold.text], [prefix + "******", prefix + "**", prefix])
        XCTAssertEqual(italicOffAfterBold.selection, caret)
    }

    func testInlineCodeCommandTogglesOffLiveSelectionAndPreservesPadding() {
        let selectedCases = [
            "ordinary",
            "  value  ",
            "   ",
            "\nvalue\n",
            "😀 `single` and ``double``",
            "`literal boundary`"
        ]

        for selected in selectedCases {
            let source = "before\(selected)after"
            let selection = (source as NSString).range(of: selected)
            let wrapped = MarkdownEditing.apply(.inlineCode, to: source, selection: selection)
            let unwrapped = MarkdownEditing.apply(.inlineCode, to: wrapped.text, selection: wrapped.selection)

            XCTAssertEqual(unwrapped.text, source, "Failed to toggle inline code for: \(selected)")
            XCTAssertEqual(
                (unwrapped.text as NSString).substring(with: unwrapped.selection),
                selected
            )
        }
    }

    func testInlineCodeUsesSingleBackticksForOrdinaryText() {
        let source = "before ordinary after"
        let selection = (source as NSString).range(of: "ordinary")

        let result = MarkdownEditing.apply(.inlineCode, to: source, selection: selection)

        XCTAssertEqual(result.text, "before `ordinary` after")
        XCTAssertEqual(
            result.selection,
            NSRange(location: selection.location + 1, length: selection.length)
        )
    }

    func testInlineCodeUsesDelimiterLongerThanBacktickRunsInUnicodeSelection() throws {
        let selected = "😀 `single` and ``double``"
        let source = "before \(selected) after"
        let selection = (source as NSString).range(of: selected)
        let delimiter = "```"

        let result = MarkdownEditing.apply(.inlineCode, to: source, selection: selection)

        XCTAssertEqual(result.text, "before \(delimiter) \(selected) \(delimiter) after")
        XCTAssertEqual(
            result.selection,
            NSRange(location: selection.location + 4, length: selection.length)
        )
        XCTAssertEqual((result.text as NSString).substring(with: result.selection), selected)
        let rendered = try AttributedString(markdown: result.text)
        XCTAssertEqual(String(rendered.characters), "before \(selected) after")
    }

    func testInlineCodeKeepsCaretInsideEmptyCodeSpan() {
        let result = MarkdownEditing.apply(.inlineCode, to: "", selection: NSRange(location: 0, length: 0))

        XCTAssertEqual(result.text, "``")
        XCTAssertEqual(result.selection, NSRange(location: 1, length: 0))

        let removed = MarkdownEditing.apply(.inlineCode, to: result.text, selection: result.selection)
        XCTAssertEqual(removed.text, "")
        XCTAssertEqual(removed.selection, NSRange(location: 0, length: 0))
    }

    func testInlineCodePreservesBoundarySpacesAndDoesNotPadWhitespaceOnlySelection() {
        let cases = [
            ("  value  ", "before`   value   `after", 2),
            ("   ", "before`   `after", 1),
            ("\nvalue\n", "before` \nvalue\n `after", 2)
        ]

        for (selected, expected, selectionOffset) in cases {
            let source = "before\(selected)after"
            let selection = (source as NSString).range(of: selected)
            let result = MarkdownEditing.apply(.inlineCode, to: source, selection: selection)

            XCTAssertEqual(result.text, expected)
            XCTAssertEqual(
                result.selection,
                NSRange(location: selection.location + selectionOffset, length: selection.length)
            )
            XCTAssertEqual((result.text as NSString).substring(with: result.selection), selected)
        }
    }

    func testBulletListCommandTogglesOffExistingNestedBullets() {
        let source = "- first\n  * nested\n"
        let result = MarkdownEditing.apply(
            .bullet, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "first\n  nested\n")
    }

    func testTaskCommandConvertsMixedLinesAndPreservesCheckedStateAndBlankLines() {
        let source = "first\n* [X] done\n- bullet\n  \nlast\n"
        let result = MarkdownEditing.apply(
            .task, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "- [ ] first\n- [X] done\n- [ ] bullet\n  \n- [ ] last\n")
    }

    func testTaskListCommandTogglesOffCheckedAndUncheckedItems() {
        let source = "- [ ] todo\n  + [x] done\n"
        let result = MarkdownEditing.apply(
            .task, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "todo\n  done\n")
    }

    func testBulletCommandConvertsOrderedAndTaskItemsWithoutNestingMarkers() {
        let source = "1. first\n- [ ] done\n"
        let result = MarkdownEditing.apply(
            .bullet, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "- first\n- done\n")
    }

    func testMixedBulletSelectionDoesNotDoublePrefixExistingItems() {
        let source = "- already\nplain\n"
        let result = MarkdownEditing.apply(
            .bullet, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "- already\n- plain\n")
    }

    func testTaskCommandCreatesAnEmptyItemInAnEmptyDocument() {
        let result = MarkdownEditing.apply(.task, to: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(result.text, "- [ ] ")
        XCTAssertEqual(result.selection, NSRange(location: 0, length: 6))
    }

    func testHeadingCommandReplacesExistingLevelsAndPreservesBlankLines() {
        let source = "# Title\n  \n### Child\nplain\n###\n    code\n"
        let result = MarkdownEditing.apply(
            .heading(2), to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "## Title\n  \n## Child\n## plain\n## \n    code\n")
    }

    func testHeadingCommandPreservesFencedCodeWhileFormattingSurroundingLines() {
        let source = "Title\n```swift\nlet answer = 42\n```\nSummary"
        let result = MarkdownEditing.apply(
            .heading(2), to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )

        XCTAssertEqual(result.text, "## Title\n```swift\nlet answer = 42\n```\n## Summary")
    }

    func testBulletCommandPreservesFencedAndIndentedCodeAndCanToggleListOff() {
        let source = "first\n```swift\nprint(1)\n```\n    print(2)\nlast\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        XCTAssertEqual(
            MindMapOutline.blockCodeLineFlags(in: source),
            [false, true, true, true, true, false, false]
        )
        let formatted = MarkdownEditing.apply(.bullet, to: source, selection: selection)
        XCTAssertEqual(formatted.text, "- first\n  ```swift\n  print(1)\n  ```\n      print(2)\n- last\n")

        let unformatted = MarkdownEditing.apply(.bullet, to: formatted.text, selection: formatted.selection)
        XCTAssertEqual(unformatted.text, source)
    }

    func testHeadingAndListCommandsPreserveVariableLengthFencedCode() {
        let source = "Title\n````swift\n```\n# still code\n~~~\n````\nSummary\n~~~text\n- still code\n~~~~\nEnd"
        let selection = NSRange(location: 0, length: (source as NSString).length)

        let heading = MarkdownEditing.apply(.heading(2), to: source, selection: selection)
        XCTAssertEqual(
            heading.text,
            "## Title\n````swift\n```\n# still code\n~~~\n````\n## Summary\n~~~text\n- still code\n~~~~\n## End"
        )

        let listed = MarkdownEditing.apply(.bullet, to: source, selection: selection)
        XCTAssertEqual(
            listed.text,
            "- Title\n  ````swift\n  ```\n  # still code\n  ~~~\n  ````\n- Summary\n  ~~~text\n  - still code\n  ~~~~\n- End"
        )
        XCTAssertEqual(
            MarkdownEditing.apply(.bullet, to: listed.text, selection: listed.selection).text,
            source
        )
    }

    func testQuoteCommandTogglesOffOneLevelIncludingNestedQuotes() {
        let source = "> first\n  > > nested\n"
        let result = MarkdownEditing.apply(
            .quote, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "first\n  > nested\n")
    }

    func testQuoteCommandAddsOnlyMissingMarkersAndPreservesBlankSeparators() {
        let source = "> existing\nplain\n    code\n  \nlast\n"
        let result = MarkdownEditing.apply(
            .quote, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "> existing\n> plain\n>     code\n  \n> last\n")
    }

    func testQuoteCommandCreatesAnEmptyBlockQuoteInAnEmptyDocument() {
        let result = MarkdownEditing.apply(.quote, to: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(result.text, "> ")
    }

}

extension MarkdownEditingTests {
    func testOrderedListCommandNumbersSiblingsAndNestedItemsAndTogglesOff() {
        let source = "first\n   nested\nsecond\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let numbered = MarkdownEditing.apply(.ordered, to: source, selection: selection)
        XCTAssertEqual(numbered.text, "1. first\n   1. nested\n2. second\n")
        XCTAssertEqual(
            MarkdownEditing.apply(.ordered, to: numbered.text, selection: numbered.selection).text,
            source
        )
    }

    func testOrderedListCommandNormalizesNestedIndentationToCommonMarkContentColumns() {
        let source = "- first\n  - nested\n    - deeply nested\n- second\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let numbered = MarkdownEditing.apply(.ordered, to: source, selection: selection)

        XCTAssertEqual(
            numbered.text,
            "1. first\n   1. nested\n      1. deeply nested\n2. second\n"
        )
        XCTAssertEqual(
            MindMapOutline.nodes(in: numbered.text).map(\.depth),
            [0, 1, 2, 0]
        )
    }

    func testListCommandsPreserveIndentationForUnmarkedNestedLines() {
        let source = "parent\n  child\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        XCTAssertEqual(MarkdownEditing.apply(.bullet, to: source, selection: selection).text,
                       "- parent\n  - child\n")
        XCTAssertEqual(MarkdownEditing.apply(.task, to: source, selection: selection).text,
                       "- [ ] parent\n  - [ ] child\n")
    }

    func testListCommandsPreserveBlankCRLFLinesAndToggleBackExactly() {
        let source = "first\r\n\r\nlast\r\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let cases: [(MarkdownEditCommand, String)] = [
            (.bullet, "- first\r\n\r\n- last\r\n"),
            (.task, "- [ ] first\r\n\r\n- [ ] last\r\n"),
            (.ordered, "1. first\r\n\r\n2. last\r\n")
        ]

        for (command, expected) in cases {
            let formatted = MarkdownEditing.apply(command, to: source, selection: selection)
            XCTAssertEqual(formatted.text, expected, "Unexpected CRLF formatting for \(command)")
            let restored = MarkdownEditing.apply(command, to: formatted.text, selection: formatted.selection)
            XCTAssertEqual(restored.text, source, "CRLF round-trip failed for \(command)")
        }
    }

    func testOrderedListPreservesFencedCodeAndCreatesAnEmptyItem() throws {
        let source = "first\n```swift\nprint(1)\n```\nlast\n"
        let numbered = MarkdownEditing.apply(
            .ordered, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(numbered.text, "1. first\n   ```swift\n   print(1)\n   ```\n2. last\n")

        let rendered = try AttributedString(markdown: numbered.text)
        let codeRun = try XCTUnwrap(rendered.runs.first {
            String(rendered[$0.range].characters).contains("print(1)")
        })
        let intent = try XCTUnwrap(codeRun.presentationIntent)
        XCTAssertTrue(intent.components.contains {
            if case .orderedList = $0.kind { return true }
            return false
        })
        XCTAssertTrue(intent.components.contains {
            if case .listItem = $0.kind { return true }
            return false
        })

        let unformatted = MarkdownEditing.apply(.ordered, to: numbered.text, selection: numbered.selection)
        XCTAssertEqual(unformatted.text, source)

        let empty = MarkdownEditing.apply(.ordered, to: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(empty.text, "1. ")
        XCTAssertEqual(empty.selection, NSRange(location: 0, length: 3))
    }

    @MainActor
    func testMindMapUndoTargetRestoresMarkdownAndSelectionAcrossUndoRedo() throws {
        var source = "# Plan\n- Before\n"
        var selectionID: Int? = 1
        let target = MindMapUndoTarget()
        var historyUpdates = 0
        let observation = target.objectWillChange.sink { historyUpdates += 1 }
        target.apply = { transaction in
            guard source == transaction.beforeSource else { return false }
            source = transaction.afterSource
            selectionID = transaction.afterSelectionID
            return true
        }
        let undoManager = UndoManager()
        let transaction = try XCTUnwrap(LeafspanMindMapEditTransaction(
            beforeSource: "# Plan\n- Before\n",
            afterSource: "# Plan\n- After\n",
            beforeSelectionID: 1,
            afterSelectionID: 2,
            action: .rename
        ))

        source = transaction.afterSource
        selectionID = transaction.afterSelectionID
        target.registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: "Rename Mind Map Node"
        )
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertTrue(target.canUndo)
        let updatesBeforeUndo = historyUpdates

        target.undo()
        XCTAssertEqual(source, transaction.beforeSource)
        XCTAssertEqual(selectionID, transaction.beforeSelectionID)
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertTrue(target.canRedo)
        XCTAssertGreaterThan(historyUpdates, updatesBeforeUndo)
        let updatesBeforeRedo = historyUpdates

        target.redo()
        XCTAssertEqual(source, transaction.afterSource)
        XCTAssertEqual(selectionID, transaction.afterSelectionID)
        XCTAssertGreaterThan(historyUpdates, updatesBeforeRedo)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testMindMapUndoTargetRejectsStaleSourceWithoutOverwritingIt() throws {
        var source = "# Plan\n- Before\n"
        let target = MindMapUndoTarget()
        target.apply = { transaction in
            guard source == transaction.beforeSource else { return false }
            source = transaction.afterSource
            return true
        }
        let undoManager = UndoManager()
        let transaction = try XCTUnwrap(LeafspanMindMapEditTransaction(
            beforeSource: "# Plan\n- Before\n",
            afterSource: "# Plan\n- After\n",
            beforeSelectionID: 1,
            afterSelectionID: 1,
            action: .rename
        ))
        target.registerUndo(
            for: transaction,
            undoManager: undoManager,
            actionName: "Rename Mind Map Node"
        )

        source = "# Plan\n- External edit\n"
        undoManager.undo()
        XCTAssertEqual(source, "# Plan\n- External edit\n")
        XCTAssertFalse(undoManager.canRedo)
    }

    @MainActor
    func testDeferredEditorUndoResetPreservesNewUserEdit() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [], backing: .buffered, defer: true
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        textView.allowsUndo = true
        window.contentView = textView
        window.makeFirstResponder(textView)
        textView.string = "Draft"
        textView.undoManager?.removeAllActions()

        // The reset was scheduled for "Draft", but the user typed before it ran.
        XCTAssertTrue(MarkdownNativeCommand.insertText(" updated", at: 5, in: textView))
        let undo = try XCTUnwrap(textView.undoManager)
        XCTAssertTrue(undo.canUndo)
        XCTAssertFalse(MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
            in: textView, expectedText: "Draft", currentText: textView.string,
            expectedRevision: 8, currentRevision: 9
        ))
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(textView.string, "Draft")

        // Even if SwiftUI has not yet published a new revision, native text wins.
        XCTAssertTrue(MarkdownNativeCommand.insertText("!", at: 5, in: textView))
        XCTAssertFalse(MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
            in: textView, expectedText: "Draft", currentText: "Draft",
            expectedRevision: 8, currentRevision: 8
        ))
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(textView.string, "Draft")
    }

    @MainActor
    func testDeferredEditorUndoResetClearsOnlyUnchangedBaseline() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [], backing: .buffered, defer: true
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        textView.allowsUndo = true
        window.contentView = textView
        window.makeFirstResponder(textView)
        textView.string = "Previous"
        textView.undoManager?.removeAllActions()
        XCTAssertTrue(MarkdownNativeCommand.insertText(" note", at: 8, in: textView))
        let undo = try XCTUnwrap(textView.undoManager)
        XCTAssertTrue(undo.canUndo)

        // The new note was mounted unchanged; the old undo action must not survive.
        XCTAssertTrue(MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
            in: textView, expectedText: "Previous note", currentText: "Previous note",
            expectedRevision: 20, currentRevision: 20
        ))
        XCTAssertFalse(undo.canUndo)
    }

    @MainActor
    func testDeferredEditorUndoResetPreservesSeparateMindMapHistory() throws {
        let mapUndoManager = UndoManager()
        let mapProbe = MarkdownUndoProbe()
        mapUndoManager.registerUndo(withTarget: mapProbe) { target in
            target.didUndo = true
        }

        var resolvedTextView: NSTextView?
        let root = TextEditor(text: .constant("Same draft"))
            .background {
                EditorTextViewProbe { textView, _ in
                    resolvedTextView = textView
                }
                .frame(width: 0, height: 0)
            }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [], backing: .buffered, defer: true
        )
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        let textView = try XCTUnwrap(resolvedTextView)
        let editorUndoManager = try XCTUnwrap(textView.undoManager)
        let windowUndoManager = try XCTUnwrap(window.undoManager)
        editorUndoManager.registerUndo(withTarget: textView) { _ in }
        XCTAssertTrue(textView.undoManager === windowUndoManager)
        XCTAssertTrue(editorUndoManager.canUndo)
        XCTAssertTrue(mapUndoManager.canUndo)

        XCTAssertTrue(MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
            in: textView, expectedText: "Same draft", currentText: "Same draft",
            expectedRevision: 21, currentRevision: 21
        ))
        XCTAssertFalse(editorUndoManager.canUndo, "A new document must not inherit the previous Markdown undo history.")
        XCTAssertTrue(mapUndoManager.canUndo, "Editor baseline resets must not erase map history.")
        mapUndoManager.undo()
        XCTAssertTrue(mapProbe.didUndo)
    }

    @MainActor
    func testOrderedListNativeCommandUsesOneStepAppKitUndo() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [],
            backing: .buffered,
            defer: true
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        textView.allowsUndo = true
        window.contentView = textView
        window.makeFirstResponder(textView)
        let source = "first\nsecond"
        textView.string = source
        textView.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
        textView.undoManager?.removeAllActions()

        XCTAssertTrue(MarkdownNativeCommand.perform("ordered", in: textView))
        XCTAssertEqual(textView.string, "1. first\n2. second")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: (textView.string as NSString).length))
        let undoManager = try XCTUnwrap(textView.undoManager)
        XCTAssertTrue(undoManager.canUndo)
        undoManager.undo()
        XCTAssertEqual(textView.string, source)
    }
}


extension MarkdownEditingTests {
    func testCodeBlockInsertsAnEmptyFenceAndLeavesCaretInside() {
        let source = "Heading\n"
        let result = MarkdownEditing.apply(
            .codeBlock, to: source, selection: NSRange(location: (source as NSString).length, length: 0)
        )
        let fence = "```"

        XCTAssertEqual(result.text, "Heading\n\n\(fence)\n\n\(fence)")
        XCTAssertEqual(result.selection, NSRange(location: 13, length: 0))
    }

    func testCodeBlockAndTableInsertionsPreserveCRLFLineEndings() {
        let source = "Before\r\nAfter"
        let cursor = NSRange(location: ("Before" as NSString).length, length: 0)

        let codeBlock = MarkdownEditing.apply(.codeBlock, to: source, selection: cursor)
        XCTAssertEqual(codeBlock.text, "Before\r\n\r\n```\r\n\r\n```\r\n\r\nAfter")

        let table = MarkdownEditing.apply(.table, to: source, selection: cursor)
        XCTAssertEqual(
            table.text,
            "Before\r\n\r\n| Column 1 | Column 2 |\r\n| --- | --- |\r\n| Cell | Cell |\r\n\r\nAfter"
        )
        XCTAssertEqual(
            (table.text as NSString).substring(with: table.selection),
            "Column 1"
        )

        // If the selection is the entire document, neither surrounding slice
        // contains a newline. The replaced content still owns the line-ending style.
        let selectedSource = "First\r\nSecond"
        let fullSelection = NSRange(location: 0, length: (selectedSource as NSString).length)
        let selectedCode = MarkdownEditing.apply(.codeBlock, to: selectedSource, selection: fullSelection)
        XCTAssertEqual(
            (selectedCode.text as NSString).substring(with: selectedCode.selection),
            selectedSource
        )
        XCTAssertEqual(selectedCode.text, "```\r\nFirst\r\nSecond\r\n```")

        let selectedTable = MarkdownEditing.apply(.table, to: selectedSource, selection: fullSelection)
        XCTAssertEqual(
            selectedTable.text,
            "| Column 1 | Column 2 |\r\n| --- | --- |\r\n| Cell | Cell |"
        )
    }

    func testCodeBlockWrapsUnicodeSelectionAndChoosesFenceLongerThanEmbeddedBackticks() {
        let embeddedFence = "```"
        let selected = "let marker = \"\(embeddedFence)\"\nprint(\"你好 😀\")"
        let source = "Before \(selected) after"
        let range = (source as NSString).range(of: selected)
        let fence = "````"

        let result = MarkdownEditing.apply(.codeBlock, to: source, selection: range)
        let expected = "Before \n\n\(fence)\n\(selected)\n\(fence)\n\n after"
        XCTAssertEqual(result.text, expected)
        XCTAssertEqual(
            (result.text as NSString).substring(with: result.selection),
            selected
        )
        XCTAssertEqual(result.selection.location, range.location + 2 + fence.utf16.count + 1)
        XCTAssertEqual(result.selection.length, (selected as NSString).length)
    }

    @MainActor
    func testCodeBlockNativeCommandUsesOneStepAppKitUndo() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [],
            backing: .buffered,
            defer: true
        )
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 240))
        textView.allowsUndo = true
        window.contentView = textView
        window.makeFirstResponder(textView)
        let source = "let value = 1"
        textView.string = source
        textView.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
        textView.undoManager?.removeAllActions()
        let fence = "```"

        XCTAssertTrue(MarkdownNativeCommand.perform("codeBlock", in: textView))
        XCTAssertEqual(textView.string, "\(fence)\nlet value = 1\n\(fence)")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 4, length: (source as NSString).length))
        let undoManager = try XCTUnwrap(textView.undoManager)
        XCTAssertTrue(undoManager.canUndo)
        undoManager.undo()
        XCTAssertEqual(textView.string, source)
    }
}


extension MarkdownEditingTests {
    func testBulletListCommandRecognizesTabSeparatedCommonMarkMarkers() {
        let source = "-\tfirst\n\t+\tsecond\n"
        let result = MarkdownEditing.apply(
            .bullet, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "first\n\tsecond\n")
    }

    func testOrderedListCommandRecognizesTabSeparatedCommonMarkMarkers() {
        let source = "1)\tfirst\n\t2.\tsecond\n"
        let result = MarkdownEditing.apply(
            .ordered, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
        )
        XCTAssertEqual(result.text, "first\n\tsecond\n")
    }

    func testOrderedListCommandRejectsNonASCIIOrOverlongCommonMarkMarkers() {
        let invalidMarkers = [
            "١. not an ordered marker\n",
            "1234567890. too many digits\n"
        ]
        for source in invalidMarkers {
            let result = MarkdownEditing.apply(
                .ordered, to: source, selection: NSRange(location: 0, length: (source as NSString).length)
            )
            XCTAssertEqual(result.text, "1. \(source)")
        }
    }
}


extension MarkdownEditingTests {
    func testTaskListCommandsRecognizeTabAndRepeatedSpaceSeparators() {
        let source = "- [ ]\tRead the paper\n- [x]   Complete the outline\n- [X]\t  Review\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)

        let toggledOff = MarkdownEditing.apply(.task, to: source, selection: selection)
        XCTAssertEqual(toggledOff.text, "Read the paper\nComplete the outline\nReview\n")

        let bullets = MarkdownEditing.apply(.bullet, to: source, selection: selection)
        XCTAssertEqual(bullets.text, "- Read the paper\n- Complete the outline\n- Review\n")

        let ordered = MarkdownEditing.apply(.ordered, to: source, selection: selection)
        XCTAssertEqual(ordered.text, "1. Read the paper\n2. Complete the outline\n3. Review\n")

        let mixed = "- [ ]\tRead the paper\n- [x]   Complete the outline\nPlain line\n"
        let mixedSelection = NSRange(location: 0, length: (mixed as NSString).length)
        let tasks = MarkdownEditing.apply(.task, to: mixed, selection: mixedSelection)
        XCTAssertEqual(tasks.text, "- [ ] Read the paper\n- [x] Complete the outline\n- [ ] Plain line\n")
    }
}


extension MarkdownEditingTests {
    func testOrderedListConversionRestartsNumberingWithinEachParent() {
        let source = "- First\n  - Child A\n- Second\n  - Child B\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let result = MarkdownEditing.apply(.ordered, to: source, selection: selection)

        XCTAssertEqual(result.text, "1. First\n   1. Child A\n2. Second\n   1. Child B\n")
        XCTAssertEqual(MindMapOutline.nodes(in: result.text).map(\.depth), [0, 1, 0, 1])
    }

    func testOrderedListConversionAccountsForDoubleDigitParentMarkerWidths() {
        let sourceLines = (1...10).map { "- Topic \($0)" }
            + ["  - Child A", "    - Grandchild", "  - Child B", "- Topic 11", "  - Child C"]
        let source = sourceLines.joined(separator: "\n") + "\n"
        let selection = NSRange(location: 0, length: (source as NSString).length)
        let result = MarkdownEditing.apply(.ordered, to: source, selection: selection)
        let expectedLines = (1...10).map { "\($0). Topic \($0)" }
            + ["    1. Child A", "       1. Grandchild", "    2. Child B", "11. Topic 11", "    1. Child C"]

        XCTAssertEqual(result.text, expectedLines.joined(separator: "\n") + "\n")
        XCTAssertEqual(
            MindMapOutline.nodes(in: result.text).map(\.depth),
            Array(repeating: 0, count: 10) + [1, 2, 1, 0, 1]
        )
    }
}
