import LeafspanShared
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum MarkdownShortcut {
    static func command(for event: NSEvent) -> String? {
        command(
            key: event.charactersIgnoringModifiers?.lowercased(),
            modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        )
    }

    static func command(key: String?, modifiers: NSEvent.ModifierFlags) -> String? {
        if modifiers == .command {
            switch key {
            case "b": return "bold"
            case "i": return "italic"
            case "e": return "code"
            case "k": return "link"
            default: return nil
            }
        }
        if modifiers == [.command, .shift] {
            switch key {
            case "1": return "h1"
            case "2": return "h2"
            case "3": return "h3"
            case "7": return "ordered"
            case "8": return "bullet"
            case "9": return "task"
            default: return nil
            }
        }
        return nil
    }
}

enum MarkdownNativeCommand {
    /// Reset old-document undo only while the editor still holds the same draft.
    /// A deferred reset must never erase undo for a user's first keystroke/IME edit.
    @discardableResult
    static func resetUndoBaselineIfUnchanged(
        in textView: NSTextView,
        expectedText: String,
        currentText: String,
        expectedRevision: UInt64,
        currentRevision: UInt64
    ) -> Bool {
        guard expectedRevision == currentRevision,
              currentText == expectedText,
              textView.string == expectedText,
              !textView.hasMarkedText() else { return false }
        // Markdown edits use the native window manager. Clear the old document's
        // native history as a whole; mind-map transactions use a separate manager.
        textView.undoManager?.removeAllActions()
        return true
    }

    static func activeTextView() -> NSTextView? {
        let responder = (NSApp.keyWindow ?? NSApp.mainWindow)?.firstResponder
        guard let textView = responder as? NSTextView,
              textView.isEditable, !textView.isFieldEditor else { return nil }
        return textView
    }

    @discardableResult
    static func insertText(_ value: String, at location: Int, in textView: NSTextView) -> Bool {
        guard textView.isEditable, !textView.isFieldEditor,
              !textView.hasMarkedText(), !value.isEmpty else { return false }
        let original = textView.string
        let length = (original as NSString).length
        let range = NSRange(location: min(max(location, 0), length), length: 0)
        let result = MarkdownEditing.insert(value, into: original, selection: range)
        apply(result, from: original, in: textView)
        return true
    }

    @discardableResult
    static func replaceSelection(_ value: String, in textView: NSTextView) -> Bool {
        guard textView.isEditable, !textView.isFieldEditor,
              !textView.hasMarkedText(), !value.isEmpty else { return false }
        let original = textView.string
        let result = MarkdownEditing.insert(value, into: original, selection: textView.selectedRange())
        apply(result, from: original, in: textView)
        return true
    }

    @discardableResult
    static func smartPaste(_ value: String, in textView: NSTextView) -> Bool {
        guard textView.isEditable, !textView.isFieldEditor,
              !textView.hasMarkedText(), !value.isEmpty else { return false }
        let original = textView.string
        let result = MarkdownSmartEditing.smartPaste(value, into: original, selection: textView.selectedRange())
        apply(result, from: original, in: textView)
        return true
    }

    @discardableResult
    static func handleSmartEditingKey(_ event: NSEvent) -> Bool {
        guard let textView = activeTextView(), !textView.hasMarkedText() else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let original = textView.string
        let selection = textView.selectedRange()

        // Return / Keypad Enter: auto-continue or exit Markdown lists & quotes.
        if (event.keyCode == 36 || event.keyCode == 76) && modifiers.isEmpty {
            guard let result = MarkdownSmartEditing.continueLineOnReturn(in: original, selection: selection) else {
                return false
            }
            apply(result, from: original, in: textView)
            return true
        }

        // Command+Return on a Markdown task line toggles `- [ ]` <-> `- [x]`.
        if (event.keyCode == 36 || event.keyCode == 76) && modifiers == .command {
            guard let result = MarkdownSmartEditing.toggleTaskCompletion(in: original, selection: selection) else {
                return false
            }
            apply(result, from: original, in: textView)
            return true
        }

        // Tab / Shift+Tab on Markdown list lines indents or outdents cleanly.
        if event.keyCode == 48 && (modifiers.isEmpty || modifiers == .shift) {
            guard let result = MarkdownSmartEditing.indentListLines(
                in: original,
                selection: selection,
                outdent: modifiers == .shift
            ) else {
                return false
            }
            apply(result, from: original, in: textView)
            return true
        }

        return false
    }

    @discardableResult
    static func insertAtCaret(_ value: String, in textView: NSTextView) -> Bool {
        guard textView.selectedRange().length == 0 else { return false }
        return insertText(value, at: textView.selectedRange().location, in: textView)
    }

    @discardableResult
    static func perform(_ value: String) -> Bool {
        perform(value, in: activeTextView())
    }

    @discardableResult
    static func perform(_ value: String, in textView: NSTextView?) -> Bool {
        guard let textView, textView.isEditable, !textView.isFieldEditor,
              !textView.hasMarkedText(),
              let command = editCommand(for: value) else { return false }
        let original = textView.string
        let result = MarkdownEditing.apply(command, to: original, selection: textView.selectedRange())
        apply(result, from: original, in: textView)
        return true
    }

    private static func apply(_ result: MarkdownEditResult, from original: String, in textView: NSTextView) {
        guard let replacement = MarkdownEditing.minimalChange(from: original, to: result.text) else { return }
        textView.insertText(replacement.text, replacementRange: replacement.range)
        textView.didChangeText()
        // Selection is part of the same native edit transaction. Deferring it
        // to the next main-queue turn lets a fast follow-up keystroke use the
        // insertion-end caret instead of replacing the formatted selection.
        textView.setSelectedRange(result.selection)
        textView.scrollRangeToVisible(result.selection)
    }

    private static func editCommand(for value: String) -> MarkdownEditCommand? {
        switch value {
        case "bold": .bold
        case "italic": .italic
        case "code": .inlineCode
        case "codeBlock": .codeBlock
        case "link": .link
        case "h1": .heading(1)
        case "h2": .heading(2)
        case "h3": .heading(3)
        case "bullet": .bullet
        case "task": .task
        case "ordered": .ordered
        case "quote": .quote
        case "table": .table
        default: nil
        }
    }
}

@MainActor
final class PDFCitationDropTarget {
    private weak var textView: NSTextView?
    private weak var window: NSWindow?
    private let note: URL
    private let draftRevision: UInt64
    private let originalText: String
    let insertionIndex: Int

    static func window(at screenPoint: NSPoint, in orderedWindows: [NSWindow]) -> NSWindow? {
        orderedWindows.first { $0.frame.contains(screenPoint) }
    }

    static func editableTextView(at screenPoint: NSPoint, in window: NSWindow) -> NSTextView? {
        guard let contentView = window.contentView else { return nil }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let contentPoint = contentView.convert(windowPoint, from: nil)
        var candidate = contentView.hitTest(contentPoint)
        while let view = candidate {
            let textView = (view as? NSTextView)
                ?? (view as? NSScrollView).flatMap {
                    editableTextView(in: $0.documentView, window: window)
                }
            if let textView,
               textView.isEditable, !textView.isFieldEditor,
               !textView.isHiddenOrHasHiddenAncestor,
               textView.window === window {
                if let scrollView = textView.enclosingScrollView,
                   !isInsideEditorViewport(windowPoint, scrollView: scrollView) {
                    return nil
                }
                // In a short Markdown note the native NSTextView can be
                // shorter than its enclosing scroll viewport. Accept drops
                // in that blank editor space without accepting other panes.
                return textView
            }
            candidate = view.superview
        }
        return nil
    }

    private static func isInsideEditorViewport(
        _ windowPoint: NSPoint, scrollView: NSScrollView
    ) -> Bool {
        let scrollPoint = scrollView.convert(windowPoint, from: nil)
        let scrollers = [scrollView.verticalScroller, scrollView.horizontalScroller].compactMap { $0 }
        guard !scrollers.contains(where: {
            !$0.isHidden && $0.frame.contains(scrollPoint)
        }) else { return false }
        let clipPoint = scrollView.contentView.convert(windowPoint, from: nil)
        return scrollView.contentView.bounds.contains(clipPoint)
    }

    private static func editableTextView(in view: NSView?, window: NSWindow) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView,
           textView.isEditable, !textView.isFieldEditor,
           !textView.isHiddenOrHasHiddenAncestor,
           textView.window === window {
            return textView
        }
        for child in view.subviews {
            if let textView = editableTextView(in: child, window: window) {
                return textView
            }
        }
        return nil
    }

    init?(screenPoint: NSPoint, note: URL, draftRevision: UInt64, textView: NSTextView) {
        guard textView.isEditable, !textView.isFieldEditor,
              let window = textView.window else { return nil }
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let textPoint = textView.convert(windowPoint, from: nil)
        let insertionIndex = textView.characterIndexForInsertion(at: textPoint)
        guard insertionIndex != NSNotFound,
              !MindMapOutline.isInsideCode(in: textView.string, at: insertionIndex) else { return nil }

        self.textView = textView
        self.window = window
        self.note = note
        self.draftRevision = draftRevision
        self.originalText = textView.string
        self.insertionIndex = insertionIndex
    }

    /// A drop on any structural node title attaches to that node's body rather than
    /// splitting its title at the pointer. Drops in ordinary body text keep the
    /// exact pointer-derived insertion offset.
    nonisolated static func citationInsertionOffset(in markdown: String, at offset: Int) -> Int {
        let source = markdown as NSString
        let safeOffset = min(max(0, offset), source.length)
        guard let nodeID = MindMapOutline.nodeID(atUTF16Offset: safeOffset, in: markdown) else {
            return safeOffset
        }
        let lineIndex = markdown.utf16.prefix(safeOffset).reduce(into: 0) { index, unit in
            if unit == 10 { index += 1 }
        }
        // List and heading titles are both structural node labels. Attach a
        // citation to their body rather than splitting the title at the pointer.
        guard nodeID == lineIndex else { return safeOffset }

        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        source.getLineStart(
            &lineStart,
            end: &lineEnd,
            contentsEnd: &contentsEnd,
            for: NSRange(location: safeOffset, length: 0)
        )
        return contentsEnd
    }

    nonisolated static func citationForInsertion(_ citation: String, in markdown: String, at offset: Int) -> String {
        let source = markdown as NSString
        let safeOffset = min(max(0, offset), source.length)
        // Adapt only the inserted PDFKit payload; the Markdown file stays untouched.
        let lineEnding = markdown.contains("\r\n") ? "\r\n" : "\n"
        let normalizedCitation = citation
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{0085}", with: "\n")
        let adaptedCitation = normalizedCitation.replacingOccurrences(of: "\n", with: lineEnding)
        guard let nodeID = MindMapOutline.nodeID(atUTF16Offset: safeOffset, in: markdown),
              MindMapOutline.isListNode(in: markdown, nodeID: nodeID) else {
            return adaptedCitation
        }

        let lines = markdown.components(separatedBy: "\n")
        let currentLineIndex = markdown.utf16.prefix(safeOffset).reduce(into: 0) { index, unit in
            if unit == 10 { index += 1 }
        }
        guard lines.indices.contains(nodeID), lines.indices.contains(currentLineIndex) else {
            return adaptedCitation
        }

        guard let continuationIndent = MindMapOutline.listContinuationIndent(
            in: markdown, nodeID: nodeID
        ) else { return adaptedCitation }
        let currentLine = lines[currentLineIndex]
        let currentLineIndent = currentLine.prefix(while: { $0 == " " }).count
        let blankContinuation = currentLineIndex > nodeID
            && currentLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && lines[(nodeID + 1)..<currentLineIndex].allSatisfy {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || $0.prefix(while: { $0 == " " }).count >= continuationIndent
            }
        // Only indent on the list item, an indented continuation, or a blank
        // line still bounded by that item's indented content. Root-level blocks
        // and unindented code remain outside the earlier list item.
        guard currentLineIndex == nodeID
                || currentLineIndent >= continuationIndent
                || blankContinuation else {
            return adaptedCitation
        }

        return normalizedCitation.components(separatedBy: "\n").map { line in
            line.isEmpty ? line : String(repeating: " ", count: continuationIndent) + line
        }.joined(separator: lineEnding)
    }

    /// Insert a PDF citation into the selected node's own Markdown body.
    /// The first following outline node bounds that body, so descendants and
    /// siblings remain separate and the existing Markdown writer stays canonical.
    nonisolated static func citationForNodeInsertion(
        _ citation: String, in markdown: String, nodeID: Int
    ) -> String? {
        MindMapOutline.appendBlockToNodeBody(citation, in: markdown, nodeID: nodeID)
    }

    /// The menu action uses the same structural-node placement as a PDF drag,
    /// without moving the editor's caret before the native undoable insertion.
    @discardableResult
    static func insertAtCaret(_ citation: String, in textView: NSTextView) -> Bool {
        let selection = textView.selectedRange()
        guard selection.length == 0,
              !MindMapOutline.isInsideCode(in: textView.string, at: selection.location) else {
            return false
        }
        let insertionIndex = citationInsertionOffset(in: textView.string, at: selection.location)
        let formatted = citationForInsertion(citation, in: textView.string, at: insertionIndex)
        return MarkdownNativeCommand.insertText(formatted, at: insertionIndex, in: textView)
    }

    @discardableResult
    func insert(
        _ citation: String,
        currentNote: URL?,
        currentDraftRevision: UInt64,
        canEdit: Bool,
        asFileLink: Bool = false
    ) -> Bool {
        guard canEdit,
              currentNote == note,
              currentDraftRevision == draftRevision,
              let textView,
              textView.string == originalText,
              let window,
              textView.window === window,
              window.makeFirstResponder(textView) else { return false }
        let targetIndex = Self.citationInsertionOffset(in: textView.string, at: insertionIndex)
        // Ordinary file drops insert at the pointer. A drop on a node title
        // becomes a body link rather than silently rewriting the heading.
        let linkOnTitle = asFileLink && targetIndex != insertionIndex
        let payload = linkOnTitle ? "\n\n\(citation)\n\n" : citation
        let formatted = asFileLink && !linkOnTitle
            ? payload : Self.citationForInsertion(payload, in: textView.string, at: targetIndex)
        return MarkdownNativeCommand.insertText(formatted, at: targetIndex, in: textView)
    }
}


struct MarkdownEditorRevealRequest: Equatable {
    enum Target: Equatable {
        case line(Int)
        case range(NSRange)
        case end
    }

    let note: URL
    let target: Target
    let keepsMindMapVisible: Bool

    func selectionRange(
        in source: String,
        selectedNote: URL?,
        selectedNodeLine: Int?
    ) -> NSRange? {
        guard let selectedNote,
              selectedNote.standardizedFileURL == note.standardizedFileURL else { return nil }
        switch target {
        case .line(let line):
            let targetLine = keepsMindMapVisible ? selectedNodeLine ?? line : line
            return MarkdownOutline.lineRange(in: source, lineIndex: targetLine)
        case .range(let requested):
            let maxLen = (source as NSString).length
            let loc = min(max(0, requested.location), maxLen)
            let len = min(max(0, requested.length), maxLen - loc)
            return NSRange(location: loc, length: len)
        case .end:
            return NSRange(location: (source as NSString).length, length: 0)
        }
    }

    func liveJumpRequest(
        in source: String,
        selectedNote: URL?,
        selectedNodeLine: Int?,
        documentIdentity: String? = nil,
        nextSequence: UInt64
    ) -> LiveMarkdownJumpRequest? {
        guard let range = selectionRange(
            in: source,
            selectedNote: selectedNote,
            selectedNodeLine: selectedNodeLine
        ) else { return nil }
        let standardizedNote = selectedNote?.standardizedFileURL
        return LiveMarkdownJumpRequest(
            utf16Offset: range.location,
            length: range.length,
            claimFocus: true,
            noteURL: standardizedNote,
            documentIdentity: documentIdentity ?? standardizedNote?.path,
            sequence: nextSequence
        )
    }
}

/// Resolves the exact UTF-16 range of a search hit inside a Markdown document so
/// opening a search result scrolls to and highlights the matched text.
enum MarkdownSearchMatchLocator {
    static func matchRange(
        in source: String,
        headingPath: String?,
        snippet: String?,
        query: String
    ) -> NSRange? {
        guard !source.isEmpty else { return nil }
        let nsSource = source as NSString
        let fullScope = NSRange(location: 0, length: nsSource.length)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippetAnchor = cleanedSnippetAnchor(from: snippet)
        let headingScope = headingUTF16Scope(for: headingPath, in: source, totalLength: nsSource.length)

        if let headingScope {
            if let hitRange = resolveWithinScope(
                headingScope,
                in: nsSource,
                snippetAnchor: snippetAnchor,
                term: term
            ) {
                return hitRange
            }
        }

        return resolveWithinScope(
            fullScope,
            in: nsSource,
            snippetAnchor: snippetAnchor,
            term: term
        )
    }

    private static func resolveWithinScope(
        _ scope: NSRange,
        in nsSource: NSString,
        snippetAnchor: String,
        term: String
    ) -> NSRange? {
        if !snippetAnchor.isEmpty,
           let snippetRange = findFirst(snippetAnchor, in: nsSource, scope: scope) {
            if !term.isEmpty {
                if let exactInSnippet = findFirst(term, in: nsSource, scope: snippetRange) {
                    return exactInSnippet
                }
                if let tokenInSnippet = firstMatchingToken(in: term, source: nsSource, scope: snippetRange) {
                    return tokenInSnippet
                }
            }
            return compactHighlightRange(for: snippetRange, in: nsSource)
        }

        if !term.isEmpty {
            if let exact = findFirst(term, in: nsSource, scope: scope) {
                return exact
            }
            if let token = firstMatchingToken(in: term, source: nsSource, scope: scope) {
                return token
            }
        }
        return nil
    }

    private static func firstMatchingToken(
        in term: String,
        source: NSString,
        scope: NSRange
    ) -> NSRange? {
        let tokens = term
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard tokens.count > 1 else { return nil }
        for token in tokens {
            if let found = findFirst(token, in: source, scope: scope) {
                return found
            }
        }
        return nil
    }

    private static func findFirst(
        _ needle: String,
        in nsSource: NSString,
        scope: NSRange
    ) -> NSRange? {
        guard !needle.isEmpty, scope.length > 0 else { return nil }
        let found = nsSource.range(
            of: needle,
            options: [.caseInsensitive, .diacriticInsensitive],
            range: scope
        )
        guard found.location != NSNotFound, found.length > 0 else { return nil }
        return found
    }

    private static func cleanedSnippetAnchor(from snippet: String?) -> String {
        guard let raw = snippet else { return "" }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("…") || cleaned.hasPrefix("...") {
            if cleaned.hasPrefix("…") {
                cleaned.removeFirst()
            } else {
                cleaned.removeFirst(3)
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while cleaned.hasSuffix("…") || cleaned.hasSuffix("...") {
            if cleaned.hasSuffix("…") {
                cleaned.removeLast()
            } else {
                cleaned.removeLast(3)
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned
    }

    private static func compactHighlightRange(for snippetRange: NSRange, in nsSource: NSString) -> NSRange {
        let text = nsSource.substring(with: snippetRange)
        let firstLine = text.unicodeScalars
            .split(omittingEmptySubsequences: true) { scalar in
                scalar == "\n" || scalar == "\r" || scalar == "\u{0085}" || scalar == "\u{2028}" || scalar == "\u{2029}"
            }
            .first
            .map(String.init) ?? text
        let trimmedLine = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLine.isEmpty,
           let lineRange = findFirst(trimmedLine, in: nsSource, scope: snippetRange) {
            return NSRange(location: lineRange.location, length: min(lineRange.length, 60))
        }
        return NSRange(location: snippetRange.location, length: min(snippetRange.length, 60))
    }

    private static func headingUTF16Scope(
        for headingPath: String?,
        in source: String,
        totalLength: Int
    ) -> NSRange? {
        guard let headingPath, !headingPath.isEmpty else { return nil }
        let target = headingPath.components(separatedBy: " > ").last?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !target.isEmpty else { return nil }
        let headings = LeafspanMarkdownParser.headings(in: source)
        guard !headings.isEmpty else { return nil }

        let matchedIndex = headings.firstIndex {
            $0.title.localizedCaseInsensitiveCompare(target) == .orderedSame
        } ?? headings.firstIndex {
            $0.title.localizedCaseInsensitiveContains(target)
        }
        guard let matchedIndex else { return nil }
        let start = min(max(0, headings[matchedIndex].utf16Offset), totalLength)
        let end = (matchedIndex + 1 < headings.count)
            ? min(max(start, headings[matchedIndex + 1].utf16Offset), totalLength)
            : totalLength
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }
}

