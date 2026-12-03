import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import MarkdownUI

private struct LeafspanMindMapCommandFocusKey: FocusedValueKey {
    typealias Value = Bool
}

private extension FocusedValues {
    var leafspanMindMapCommandActive: Bool? {
        get { self[LeafspanMindMapCommandFocusKey.self] }
        set { self[LeafspanMindMapCommandFocusKey.self] = newValue }
    }
}

private struct LeafspanPrimaryNoteCommand: View {
    @FocusedValue(\.leafspanMindMapCommandActive) private var mindMapActive
    let language: AppLanguage
    let canToggleEditPreview: Bool

    var body: some View {
        let routesToMindMap = mindMapActive == true
        Button(language.text(routesToMindMap ? "Toggle task completion" : "Toggle Edit / Preview")) {
            NotificationCenter.default.post(name: NotesMenuEvent.toggleEdit, object: nil)
        }
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!routesToMindMap && !canToggleEditPreview)
    }
}

@MainActor
final class PKSNotesAppDelegate: NSObject, NSApplicationDelegate {
    weak var notesModel: NotesModel?
    private var markdownKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        GlobalSearchController.shared.install()
        markdownKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let command = MarkdownShortcut.command(for: event),
                  MarkdownNativeCommand.perform(command) else { return event }
            return nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let markdownKeyMonitor {
            NSEvent.removeMonitor(markdownKeyMonitor)
            self.markdownKeyMonitor = nil
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = notesModel else { return .terminateNow }
        return model.confirmClosingNote() ? .terminateNow : .terminateCancel
    }
}

@main
struct PKSNotesApp: App {
    @NSApplicationDelegateAdaptor(PKSNotesAppDelegate.self) private var appDelegate
    @StateObject private var model = NotesModel()
    @StateObject private var purchases = ProPurchases()
    @AppStorage(AppAppearance.defaultsKey) private var appearanceID = AppAppearance.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var languageID = AppLanguage.system.rawValue
    @AppStorage("LeafspanShowMarkdownToolbar") private var showMarkdownToolbar = true

    private var appearance: AppAppearance { AppAppearance.restored(appearanceID) }
    private var language: AppLanguage { AppLanguage.restored(languageID) }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    var body: some Scene {
        WindowGroup {
            NotesWindow()
                .environmentObject(model)
                .environmentObject(purchases)
                .environment(\.notesLanguage, language)
                .environment(\.locale, language.locale)
                .preferredColorScheme(appearance.colorScheme)
                .task { await purchases.start() }
                .onAppear { appDelegate.notesModel = model }
                .frame(minWidth: 920, minHeight: 620)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1220, height: 780)

        Settings {
            PKSNotesSettingsView()
                .environmentObject(purchases)
                .environment(\.notesLanguage, language)
                .environment(\.locale, language.locale)
                .preferredColorScheme(appearance.colorScheme)
        }
        .commands {
            // Notes, folders and workspace selection are native File-menu operations.
            CommandGroup(replacing: .newItem) {
                Button(language.text("New Note")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newNote, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
                Button(language.text("New Folder…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newFolder, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button(language.text("New Mind Map")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.newMindMap, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                Menu(language.text("Import Mind Map")) {
                    Button(language.text("Import XMind File…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importXMind, object: nil)
                    }
                    Button(language.text("Import MindNode Package…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importMindNode, object: nil)
                    }
                    Button(language.text("Import OPML from MindNode…")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.importOPML, object: nil)
                    }
                }
            }
            // The selected workspace is the document boundary; Cmd+O adds a workspace.
            CommandGroup(after: .newItem) {
                Divider()
                Button(language.text("Add Workspace…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.openWorkspace, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button(language.text(model.isAnonymousDraft ? "Save As…" : "Save Markdown")) {
                    model.save()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!model.hasActiveMarkdownDocument || model.externalBody != nil)
            }
            // PKS Notes edits plain Markdown. Remove AppKit rich-text formatting
            // equivalents (notably Cmd+B/Cmd+I) so one shortcut has one authority.
            CommandGroup(replacing: .textFormatting) {}

            // This is an app-wide presentation preference, so keep it in the
            // native View menu instead of the active document's More Actions.
            CommandGroup(after: .toolbar) {
                Toggle(language.text("Markdown Toolbar"), isOn: $showMarkdownToolbar)
            }

            CommandGroup(replacing: .pasteboard) {
                Button(language.text("Cut")) { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                    .keyboardShortcut("x", modifiers: .command)
                Button(language.text("Copy")) { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                    .keyboardShortcut("c", modifiers: .command)
                Button(language.text("Paste")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.paste, object: nil)
                }
                .keyboardShortcut("v", modifiers: .command)
                // Replacing the pasteboard group also removes the system Select All item.
                // Route to the first responder so search, Quick Open, rename and editor
                // text inputs retain native selection behavior (without changing focus).
                Button(language.text("Select All")) {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("a", modifiers: .command)
            }
            CommandMenu("Markdown") {
                Group {
                    Button(language.text("Bold")) {
                        if !MarkdownNativeCommand.perform("bold") {
                            NotificationCenter.default.post(name: .pksMindMapBold, object: nil)
                        }
                    }
                    .keyboardShortcut("b", modifiers: .command)
                    Button(language.text("Italic")) {
                        if !MarkdownNativeCommand.perform("italic") {
                            NotificationCenter.default.post(name: .pksMindMapItalic, object: nil)
                        }
                    }
                    .keyboardShortcut("i", modifiers: .command)
                    Button(language.text("Inline Code")) { MarkdownNativeCommand.perform("code") }
                        .keyboardShortcut("e", modifiers: .command)
                    Button(language.text("Code Block")) { MarkdownNativeCommand.perform("codeBlock") }
                    Button(language.text("Link")) { MarkdownNativeCommand.perform("link") }
                        .keyboardShortcut("k", modifiers: .command)
                    Button(language.text("Insert PDF Citation at Cursor")) {
                        NotificationCenter.default.post(name: NotesMenuEvent.insertPDFCitationAtCursor, object: nil)
                    }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(model.previewPDF == nil || model.selected == nil || model.externalBody != nil)
                    Divider()
                    Button(language.text("Heading 1")) { MarkdownNativeCommand.perform("h1") }
                        .keyboardShortcut("1", modifiers: [.command, .shift])
                    Button(language.text("Heading 2")) { MarkdownNativeCommand.perform("h2") }
                        .keyboardShortcut("2", modifiers: [.command, .shift])
                    Button(language.text("Heading 3")) { MarkdownNativeCommand.perform("h3") }
                        .keyboardShortcut("3", modifiers: [.command, .shift])
                    Divider()
                    Button(language.text("Bullet List")) { MarkdownNativeCommand.perform("bullet") }
                        .keyboardShortcut("8", modifiers: [.command, .shift])
                    Button(language.text("Numbered List")) { MarkdownNativeCommand.perform("ordered") }
                        .keyboardShortcut("7", modifiers: [.command, .shift])
                    Button(language.text("Task")) { MarkdownNativeCommand.perform("task") }
                        .keyboardShortcut("9", modifiers: [.command, .shift])
                    Button(language.text("Quote")) { MarkdownNativeCommand.perform("quote") }
                    Button(language.text("Insert Table")) { MarkdownNativeCommand.perform("table") }
                }
                .disabled(
                    !model.hasActiveMarkdownDocument
                        || model.externalBody != nil
                        || model.previewImage != nil
                        || model.isTransientExternalDocument
                )
            }
            CommandMenu("Leafspan") {
                Button(language.text("Quick Open…")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.quickOpen, object: nil)
                }
                .keyboardShortcut("p", modifiers: .command)
                Button(language.resolved == .simplifiedChinese ? "全局搜索…" : "Global Search…") {
                    GlobalSearchController.shared.present()
                }
                Divider()
                Button(language.text("Reveal Current File")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.revealCurrentFile, object: nil)
                }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(0xF704)!)), modifiers: .option)
                .disabled(
                    model.isTransientExternalDocument
                        || (model.selected == nil
                            && model.previewPDF == nil
                            && model.previewImage == nil
                            && model.previewSource?.localFileURL == nil)
                )
                Button(language.text("Copy File Name")) {
                    post(NotesMenuEvent.copyFileName)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model.transientExternalURL == nil
                          && model.selected == nil && model.previewPDF == nil
                          && model.previewImage == nil
                          && model.previewSource?.localFileURL == nil)
                Button(language.text("Copy Absolute Path")) {
                    post(NotesMenuEvent.copyAbsolutePath)
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model.transientExternalURL == nil
                          && model.selected == nil && model.previewPDF == nil
                          && model.previewImage == nil
                          && model.previewSource?.localFileURL == nil)
                Divider()
                Button(language.text("Rename Note")) {
                    post(NotesMenuEvent.renameNote)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.externalBody != nil || (model.selected == nil && !model.isAnonymousDraft))
                LeafspanPrimaryNoteCommand(
                    language: language,
                    canToggleEditPreview: model.hasActiveMarkdownDocument
                        && model.externalBody == nil
                        && model.previewPDF == nil
                        && model.previewImage == nil
                        && !model.isTransientExternalDocument
                )
                Button(language.text("Mind Map")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.toggleMindMap, object: nil)
                }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(
                    !model.hasActiveMarkdownDocument
                        || model.externalBody != nil
                        || model.previewImage != nil
                        || model.isTransientExternalDocument
                )
                Divider()
                Button(language.text("Find in Current File")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.findCurrentFile, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(
                    !(model.previewPDF != nil
                      || model.transientExternalURL?.pathExtension.lowercased() == "pdf"
                      || (model.hasActiveMarkdownDocument
                          && model.externalBody == nil
                          && !model.isTransientExternalDocument))
                )
                Button(language.text("Search Workspace")) {
                    NotificationCenter.default.post(name: NotesMenuEvent.search, object: nil)
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }
        }
    }
}

private struct PKSNotesSettingsView: View {
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @State private var showingPro = false
    @State private var showingGlobalSearch = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                settingsPaneButton(
                    title: language.text("Appearance"),
                    symbol: "textformat.size",
                    selected: !showingPro && !showingGlobalSearch
                ) {
                    showingPro = false
                    showingGlobalSearch = false
                }
                settingsPaneButton(
                    title: language.text("Pro"),
                    symbol: "checkmark.seal",
                    selected: showingPro
                ) {
                    showingPro = true
                    showingGlobalSearch = false
                }
                settingsPaneButton(
                    title: language.resolved == .simplifiedChinese ? "搜索" : "Search",
                    symbol: "magnifyingglass",
                    selected: showingGlobalSearch
                ) {
                    showingGlobalSearch = true
                    showingPro = false
                }
            }
            .frame(width: 350)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Divider()

            Group {
                if showingGlobalSearch {
                    GlobalSearchSettingsView()
                } else if showingPro {
                    ProSettingsView()
                        .environmentObject(purchases)
                } else {
                    NotesAppearanceSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 470, height: 700)
    }

    private func settingsPaneButton(
        title: String,
        symbol: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.accentColor.opacity(0.14) : .clear,
                    in: RoundedRectangle(cornerRadius: 7)
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(selected ? "pks-settings-selected-pane" : "pks-settings-other-pane")
    }
}

/// Local geometry authority for the native toolbar and folder/file tree.
enum NotesGeometry {
    static let disclosureWidth: CGFloat = 16
    static let treeIconWidth: CGFloat = 20
    static let treeTextGap: CGFloat = 8
    static let treeIndent: CGFloat = 16
    static let treeRowHeight: CGFloat = 32
    static let sidebarInset: CGFloat = 14
    static let symbolSize: CGFloat = 14
    static let treeSymbolSize: CGFloat = 16
    static let toolbarTarget: CGFloat = 28
    static let railSymbolSize: CGFloat = 19.5
    static let railSymbolIdleOpacity: Double = 0.72
    static let railSymbolHoverOpacity: Double = 0.88

    /// SF Symbols have different visual mass at the same point size. Apply
    /// small optical corrections without enclosing every glyph in a badge.
    static func railSymbolOpticalSize(_ symbol: String) -> CGFloat {
        switch symbol {
        case "doc.text": railSymbolSize - 1.0
        case "star": railSymbolSize - 1.5
        case "clock", "folder", "folder.badge.plus": railSymbolSize - 0.5
        default: railSymbolSize
        }
    }

    static func treeSymbolOpticalSize(_ symbol: String) -> CGFloat {
        switch symbol {
        case "folder", "doc.richtext": treeSymbolSize - 0.5
        case "point.3.connected.trianglepath.dotted": treeSymbolSize - 1.0
        default: treeSymbolSize
        }
    }

    static func railSymbolTint(selected: Bool, hovered: Bool) -> Color {
        Color.primary.opacity(
            selected ? 1.0 : hovered ? railSymbolHoverOpacity : railSymbolIdleOpacity
        )
    }

    static let documentInset: CGFloat = 32
    static let markdownFormattingToolbarHeight: CGFloat = 32
    static let markdownFormattingToolbarTarget: CGFloat = 30
    static let markdownFormattingSymbolSize: CGFloat = 16
    static let markdownSectionVerticalInset: CGFloat = 4
    static let markdownLineFragmentPadding: CGFloat = 0
    static let selectionCorner: CGFloat = 9

    static func configureMarkdownEditorTextView(_ textView: NSTextView) {
        textView.textContainerInset = NSSize(width: 0, height: markdownSectionVerticalInset)
        textView.textContainer?.lineFragmentPadding = markdownLineFragmentPadding
    }

    static func editorContentTopInset(showingFormattingToolbar: Bool) -> CGFloat {
        showingFormattingToolbar
            ? documentInset - markdownFormattingToolbarHeight
            : documentInset
    }
    static let workspacePanelRadius: CGFloat = 14
    static let workspacePanelInset: CGFloat = 9
    static let workspacePanelGap: CGFloat = 9
    // Keep the Outline/Backlinks side pane usable at the default 1220pt
    // window width; study/PDF layouts retain their larger dedicated thresholds.
    static let auxiliaryPanelWidth: CGFloat = 280
    static let auxiliaryPanelHeaderHeight: CGFloat = 40
    static let standardMainMinimumWidth: CGFloat = 520
    // Share the native window surface with the PDF reader's toolbar. Keep
    // document canvases theme-driven; only the study controls use app chrome.
    static let toolbarSurfaceColor = NSColor.windowBackgroundColor
    static let workbenchColor = Color(nsColor: .windowBackgroundColor)

    static func studySplitThreshold(showingMindMap: Bool) -> CGFloat {
        showingMindMap ? 940 : 820
    }

    static func fitsInlineAuxiliary(availableWidth: CGFloat, minimumMainWidth: CGFloat) -> Bool {
        availableWidth >= minimumMainWidth + auxiliaryPanelWidth
            + workspacePanelInset * 2 + workspacePanelGap
    }

    static func workspaceTitle(_ root: URL?, language: AppLanguage) -> String {
        guard let root else { return language.text("Choose Workspace…") }
        let name = root.lastPathComponent
        return name == "com~apple~CloudDocs" ? language.text("iCloud Drive") : name
    }
}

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
        let normalizedCitation = citation.replacingOccurrences(of: "\r\n", with: "\n")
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

enum NotesMenuEvent {
    static let quickOpen = Notification.Name("PKSNotesMenuQuickOpen")
    static let newNote = Notification.Name("PKSNotesMenuNewNote")
    static let newFolder = Notification.Name("PKSNotesMenuNewFolder")
    static let newMindMap = Notification.Name("PKSNotesMenuNewMindMap")
    static let importXMind = Notification.Name("PKSNotesMenuImportXMind")
    static let importMindNode = Notification.Name("PKSNotesMenuImportMindNode")
    static let importOPML = Notification.Name("PKSNotesMenuImportOPML")
    static let openWorkspace = Notification.Name("PKSNotesMenuOpenWorkspace")
    static let renameNote = Notification.Name("PKSNotesMenuRenameNote")
    static let copyFileName = Notification.Name("PKSNotesMenuCopyFileName")
    static let copyAbsolutePath = Notification.Name("PKSNotesMenuCopyAbsolutePath")
    static let findCurrentFile = Notification.Name("PKSNotesFindCurrentFile")
    static let search = Notification.Name("PKSNotesMenuSearch")
    static let toggleEdit = Notification.Name("PKSNotesToggleEditPreview")
    static let toggleMindMap = Notification.Name("PKSNotesToggleMindMap")
    static let paste = Notification.Name("PKSNotesPaste")
    static let revealCurrentFile = Notification.Name("PKSNotesRevealCurrentFile")
    static let insertPDFCitationAtCursor = Notification.Name("PKSNotesInsertPDFCitationAtCursor")
}

private enum SidebarTab: String, CaseIterable {
    case notes = "Notes"
    case recent = "Recent"
    case favorites = "Favorites"
    case search = "Search"
}

enum ReadingMode: String, CaseIterable {
    case edit = "Edit"
    case split = "Split"
    case read = "Read"

    var symbol: String {
        switch self {
        case .edit: "square.and.pencil"
        case .split: "rectangle.split.2x1"
        case .read: "book"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .edit: "1"
        case .split: "2"
        case .read: "3"
        }
    }
}

private struct OutlineWarmupKey: Hashable {
    let identity: String
    let revision: UInt64
    let enabled: Bool
}

private struct RelationshipWarmupKey: Hashable {
    let identity: String
    let revision: UInt64
    let enabled: Bool
}

struct MarkdownEditorRevealRequest: Equatable {
    enum Target: Equatable {
        case line(Int)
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
        case .end:
            return NSRange(location: (source as NSString).length, length: 0)
        }
    }
}

private struct PDFCaptureRequest: Equatable {
    let id = UUID()
    let pdf: URL
    let page: Int
    let selectedText: String?
    let anchor: PDFSourceAnchor?
    let selectionWasUnanchored: Bool
}

private struct MarkdownToolbarCommandButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    let title: String
    let symbol: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: NotesGeometry.markdownFormattingSymbolSize, weight: .medium))
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(
                    width: NotesGeometry.markdownFormattingToolbarTarget,
                    height: NotesGeometry.markdownFormattingToolbarTarget
                )
                .background(
                    isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                        : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

private enum RelationshipLinkKind: Equatable, Sendable {
    case currentDocument
    case leafspanNote
    case leafspanPDF
    case workspaceFile
    case web(host: String)
    case unavailable

    var symbol: String {
        switch self {
        case .currentDocument: "number"
        case .leafspanNote: "doc.text"
        case .leafspanPDF: "doc.richtext"
        case .workspaceFile: "doc"
        case .web: "arrow.up.right"
        case .unavailable: "exclamationmark.circle"
        }
    }

    func label(language: AppLanguage) -> String {
        switch self {
        case .currentDocument: language.text("This document")
        case .leafspanNote: language.text("Leafspan note")
        case .leafspanPDF: language.text("Leafspan PDF")
        case .workspaceFile: language.text("Workspace file")
        case .web(let host): host.isEmpty ? language.text("Web page") : host
        case .unavailable: language.text("Target not found")
        }
    }

    func interactionHint(language: AppLanguage) -> String {
        switch self {
        case .currentDocument:
            language.text("Jump within this document")
        case .leafspanNote, .leafspanPDF, .workspaceFile:
            language.text("Open in Leafspan")
        case .web:
            language.text("Open in browser")
        case .unavailable:
            language.text("Repair link")
        }
    }

    func hoverActionTitle(language: AppLanguage) -> String? {
        self == .unavailable ? language.text("Repair") : nil
    }
}

private struct RelationshipLinkPresentation: Equatable, Sendable {
    let link: MindMapLink
    let kind: RelationshipLinkKind

    func detail(language: AppLanguage) -> String {
        "\(kind.label(language: language)) · \(link.target)"
    }
}

private struct RelationshipRowButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    let title: String
    let detail: String
    let symbol: String
    let hoverActionTitle: String?
    let interactionHint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if isHovered, let hoverActionTitle {
                    Text(hoverActionTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                isHovered
                    ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                    : .clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
        .pointingHandCursor()
        .help(interactionHint ?? detail)
        .accessibilityHint(interactionHint ?? "")
    }
}

struct NotesWindow: View {
    @EnvironmentObject private var model: NotesModel
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var readingModeNamespace
    @State private var mode: ReadingMode = .read
    @StateObject private var editorPositionTracker = MarkdownEditorPositionTracker()
    @State private var showingMindMap = false
    @State private var showingMindMapSourcePane = false
    @State private var mindMapSelectionLine: Int?
    @State private var pendingMarkdownReveal: MarkdownEditorRevealRequest?
    @State private var modeBeforeMindMap: ReadingMode = .read
    @AppStorage("PKSNotesReadingTheme") private var themeID = NotesTheme.system.rawValue
    @AppStorage("PKSNotesFontAdjustment") private var fontAdjustment = 0.0
    @AppStorage("PKSNotesLineAdjustment") private var lineAdjustment = 0.0
    @AppStorage("PKSNotesWidthAdjustment") private var widthAdjustment = 0.0
    @State private var previewCache: MarkdownPreviewSnapshot?
    @State private var outlineHeadings: [MarkdownOutlineHeading] = []
    @State private var outgoingLinkPresentations: [RelationshipLinkPresentation] = []
    @State private var visibleTreeRows: [NoteTreePresentation.Row] = []
    @State private var quickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = []
    @State private var quickOpenMatches: [NoteItem] = []
    @State private var showingQuickOpen = false
    @State private var showingBacklinks = false
    @State private var showingOutline = false
    @AppStorage("LeafspanAuxiliaryListPresentation") private var auxiliaryListPresentation = "pane"
    @AppStorage("LeafspanShowMarkdownToolbar") private var showMarkdownToolbar = true
    @State private var showingProUpsell = false
    @State private var quickOpenQuery = ""
    @State private var quickOpenIndex = 0
    @State private var quickOpenHoveredID: String?
    @State private var quickOpenFallbackRescanRequested = false
    @State private var pdfCaptureRequest: PDFCaptureRequest?
    @State private var pdfCaptureCommentary = ""
    @State private var pdfCaptureTask: Task<Void, Never>?
    @State private var loadedPDFDocument: PDFDocument?
    @State private var loadedPDFLoadFailure: PDFDocumentLoadFailure?
    @State private var loadedPDFURL: URL?
    @State private var loadedPDFIsDownloading = false
    @State private var compactStudyShowsStudyPane = false
    @StateObject private var pdfReaderController = PDFReaderController()
    @State private var mindMapLinkNodeID: Int?
    @State private var linkRepairRequest: (source: URL, target: String, revision: UInt64)?
    @State private var mindMapLinkSectionMode = false
    @State private var mindMapSectionTarget: URL?
    @State private var mindMapSectionHeadings: [MarkdownOutlineHeading] = []
    @State private var loadingMindMapSectionHeadings = false
    @State private var documentFileDropTargeted = false

    private var localQuickOpenPriorityURLs: [URL] {
        var urls: [URL] = []
        if let selected = model.selected { urls.append(selected) }
        urls.append(contentsOf: model.recentNotes)
        urls.append(contentsOf: model.favoriteNotes.prefix(32))
        return urls
    }

    private func localQuickOpenEntries(_ files: [NoteItem]) -> [NoteTreePresentation.QuickOpenEntry] {
        NoteTreePresentation.quickOpenEntries(
            files,
            prioritizedFiles: localQuickOpenPriorityURLs
        )
    }

    private var pdfCapturePreviewText: String? {
        guard let text = pdfCaptureRequest?.selectedText?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private var theme: NotesTheme { NotesTheme.restored(themeID) }

    private var mindMapToggleBinding: Binding<Bool> {
        Binding(
            get: { showingMindMap },
            set: { requested in
                guard requested else {
                    setMindMapVisible(false)
                    return
                }
                if ProAccess.allows(.mindMap, unlocked: purchases.unlocked) {
                    setMindMapVisible(true)
                } else {
                    showingProUpsell = true
                }
            }
        )
    }
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var sidebarTab: SidebarTab = .notes
    @State private var hoveredRailTab: SidebarTab?
    @State private var pendingEditorFocus: URL?
    @State private var pendingBacklinkNote: URL?
    @State private var pendingBacklinkLine: Int?
    @State private var pendingBacklinkStamp: WorkspaceFileStamp?
    @State private var pendingMindMapOpen: URL?
    @State private var activeAnonymousMindMapID: UUID?
    @State private var renameCandidate: URL?
    @State private var renameValue = ""
    @State private var showingRename = false
    @State private var newFolderParent: URL?
    @State private var newFolderValue = ""
    @State private var showingNewFolder = false
    @State private var showingVaultManager = false
    @State private var showingWorkspaceSwitcher = false
    @State private var draftToDiscard: UUID?
    @State private var hoveredSavedDraftID: UUID?
    @State private var documentTitleDraftID: UUID?
    @State private var documentTitleDraft = ""
    @State private var editingDocumentTitle = false
    @State private var hoveringDocumentTitle = false
    @State private var hoveringDocumentTitleCopy = false
    @State private var copiedDocumentTitle = false
    @State private var hoveringDocumentPath = false
    @State private var copiedDocumentPath = false
    @State private var hoveringMindMapToggle = false
    @State private var hoveringOutlineButton = false
    @State private var hoveringRelationshipsButton = false
    @State private var hoveringMoreActions = false
    @State private var hoveredReadingMode: ReadingMode?
    @State private var hoveringSidebarQuickOpen = false
    @State private var hoveringNewItemMenu = false
    @State private var hoveringFormatMenu = false
    @State private var hoveringInsertMenu = false
    @State private var hoveringStudyModeToggle = false
    @State private var hoveringStudyNoteOnly = false
    @State private var cancellingDocumentTitleEdit = false
    @State private var folderTrashCandidate: URL?
    @State private var confirmingFolderTrash = false
    @State private var expandedFolderPaths: Set<String> = []
    @State private var treeCursorPath: String?
    @StateObject private var treeScrollTracking = TreeScrollTracking()
    @State private var pendingTreeScrollRestorePath: String?
    @State private var fileDropTargetPath: String?
    @State private var hoveredTreeRowPath: String?
    @State private var hoveredSavedNotePath: String?
    @State private var hoveredOutlineHeadingID: Int?
    @State private var hoveredSearchHitID: String?
    @State private var keyboardSearchResultID: String?
    @State private var hoveredWorkspaceSelector = false
    @State private var treeRevealRequest: String?
    @FocusState private var searchFieldFocused: Bool
    @FocusState private var treeFocused: Bool
    @FocusState private var quickOpenFocused: Bool
    @FocusState private var pdfCaptureCommentaryFocused: Bool
    @FocusState private var editorFocused: Bool
    @FocusState private var documentTitleFocused: Bool

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            GeometryReader { geometry in
                let minimumMainWidth = model.previewPDF != nil && model.selected != nil
                    && model.externalBody == nil
                    ? NotesGeometry.studySplitThreshold(showingMindMap: showingMindMap)
                    : NotesGeometry.standardMainMinimumWidth
                let inlineAuxiliary = auxiliaryListPresentation != "sheet"
                    && NotesGeometry.fitsInlineAuxiliary(
                        availableWidth: geometry.size.width, minimumMainWidth: minimumMainWidth
                    )

                HStack(spacing: NotesGeometry.workspacePanelGap) {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(
                            cornerRadius: NotesGeometry.workspacePanelRadius,
                            style: .continuous
                        ))
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: NotesGeometry.workspacePanelRadius,
                                style: .continuous
                            )
                            .strokeBorder(
                                Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                                lineWidth: 0.5
                            )
                            .allowsHitTesting(false)
                        }

                    if model.externalBody == nil
                        && inlineAuxiliary && (showingOutline || showingBacklinks) {
                        auxiliaryListPanel
                            .frame(width: NotesGeometry.auxiliaryPanelWidth)
                            .clipShape(RoundedRectangle(
                                cornerRadius: NotesGeometry.workspacePanelRadius,
                                style: .continuous
                            ))
                            .overlay {
                                RoundedRectangle(
                                    cornerRadius: NotesGeometry.workspacePanelRadius,
                                    style: .continuous
                                )
                                .strokeBorder(
                                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                                    lineWidth: 0.5
                                )
                                .allowsHitTesting(false)
                            }
                    }
                }
                .padding(NotesGeometry.workspacePanelInset)
                .background(NotesGeometry.workbenchColor)
                .sheet(isPresented: Binding(
                    get: {
                        model.externalBody == nil
                            && (auxiliaryListPresentation == "sheet" || !inlineAuxiliary)
                            && (showingOutline || showingBacklinks)
                    },
                    set: { if !$0 { showingOutline = false; showingBacklinks = false } }
                )) {
                    auxiliaryListPanel.frame(width: 550, height: 610)
                }
            }
        }
        .background(WindowCloseGuard(model: model).frame(width: 0, height: 0))
        .focusedSceneValue(\.leafspanMindMapCommandActive, showingMindMap)
        .toolbarBackground(NotesGeometry.workbenchColor, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 3) {
                    DocumentHistoryControls(
                        history: model.navigationHistory, loading: model.loadingNote,
                        onBack: { model.navigateBack() }, onForward: { model.navigateForward() }
                    )
                    documentTitleToolbar
                }.buttonStyle(.plain)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                // These actions belong to the Markdown surface. PDF and map
                // panes already expose their own navigation and editing tools.
                if model.hasActiveMarkdownDocument && model.externalBody == nil
                    && model.previewPDF == nil
                    && model.previewImage == nil
                    && !model.isTransientExternalDocument
                    && !showingMindMap {
                    readingModePicker()
                        .accessibilityElement(children: .contain)
                        .frame(width: 112, height: 35)
                }

                if model.hasActiveMarkdownDocument && model.externalBody == nil
                    && model.previewImage == nil
                    && !model.isTransientExternalDocument {
                    Button {
                        mindMapToggleBinding.wrappedValue.toggle()
                    } label: {
                        toolbarSymbol("point.3.connected.trianglepath.dotted")
                            .foregroundStyle(
                                showingMindMap || hoveringMindMapToggle
                                    ? Color.primary : Color.secondary
                            )
                            .background(
                                showingMindMap
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                    : (hoveringMindMapToggle
                                       ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                       : .clear),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringMindMapToggle = $0 }
                    .help(language.text("Mind Map"))
                    .accessibilityLabel(language.text("Mind Map"))
                    .accessibilityValue(language.text(showingMindMap ? "On" : "Off"))
                    .accessibilityIdentifier("pks-mind-map-toggle")
                }

                if model.hasActiveMarkdownDocument && model.externalBody == nil
                    && model.previewPDF == nil
                    && model.previewImage == nil
                    && !model.isTransientExternalDocument
                    && !showingMindMap {
                    Button {
                        showingOutline.toggle()
                        if showingOutline { showingBacklinks = false }
                    } label: {
                        toolbarSymbol("list.bullet.indent")
                            .foregroundStyle(
                                showingOutline || hoveringOutlineButton
                                    ? Color.primary : Color.secondary
                            )
                            .background(
                                showingOutline
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                    : (hoveringOutlineButton
                                       ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                       : .clear),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringOutlineButton = $0 }
                    .frame(width: 28, height: 28)
                    .disabled(outlineHeadings.isEmpty)
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .help(language.text("Document Outline"))
                    .accessibilityLabel(language.text("Document Outline"))
                    .accessibilityValue(language.text(showingOutline ? "On" : "Off"))
                    .accessibilityAddTraits(showingOutline ? .isSelected : [])
                    .accessibilityIdentifier("pks-outline-menu")
                }

                if ((model.hasActiveMarkdownDocument
                        && model.previewImage == nil
                        && !model.isTransientExternalDocument)
                    || model.previewPDF != nil)
                    && model.externalBody == nil {
                    Button {
                        toggleRelationships()
                    } label: {
                        toolbarSymbol("link")
                            .foregroundStyle(
                                showingBacklinks || hoveringRelationshipsButton
                                    ? Color.primary : Color.secondary
                            )
                            .background(
                                showingBacklinks
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                    : (hoveringRelationshipsButton
                                       ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                       : .clear),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringRelationshipsButton = $0 }
                    .frame(width: 28, height: 28)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .help(language.text("Links and related notes"))
                    .accessibilityLabel(language.text("Links and related notes"))
                    .accessibilityValue(language.text(showingBacklinks ? "On" : "Off"))
                    .accessibilityAddTraits(showingBacklinks ? .isSelected : [])
                    .accessibilityIdentifier("pks-relationships-menu")
                }

                toolbarProgressIndicator

                Menu {
                    if model.isAnonymousDraft && model.externalBody == nil {
                        Button(language.text("Save As…"), systemImage: "square.and.arrow.down") { _ = model.saveAs() }
                        Button(language.text("Discard Draft…"), systemImage: "trash", role: .destructive) {
                            draftToDiscard = model.anonymousDraftID
                        }
                        Divider()
                    }

                    if let file = activeDocumentFileURL {
                        Section {
                            fileActions(
                                file,
                                includesOpenInLeafspanAction: false,
                                knownIsFolder: false
                            )
                        }
                    } else if let link = model.previewSource?.webURL {
                        Section {
                            Button(language.text("Open Source in Browser"), systemImage: "globe") {
                                model.openSourceLink(link)
                            }
                            Button(language.text("Copy Source Link"), systemImage: "link") {
                                model.copySource(link.absoluteString)
                            }
                        }
                    } else {
                        Section {
                            Button(language.text("Add Workspace…"), systemImage: "folder.badge.plus") {
                                model.chooseWorkspace()
                            }
                            Button(language.text("Quick Open…"), systemImage: "magnifyingglass") {
                                openQuickPicker()
                            }
                            Button(language.text("Search Workspace"), systemImage: "magnifyingglass") {
                                focusKnowledgeSearch()
                            }
                        }
                    }

                    if !ProAccess.allows(.mindMap, unlocked: purchases.unlocked) {
                        Section {
                            Button(language.text("Unlock Pro…"), systemImage: "checkmark.seal") {
                                showingProUpsell = true
                            }
                        }
                    }
                } label: {
                    toolbarSymbol("ellipsis.circle")
                        .foregroundStyle(hoveringMoreActions ? Color.primary : Color.secondary)
                        .background(
                            hoveringMoreActions
                                ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .onHover { hoveringMoreActions = $0 }
                .frame(width: 28, height: 28)
                .help(language.text("More Actions"))
                .accessibilityLabel(language.text("More Actions"))
                .accessibilityIdentifier("pks-file-actions-menu")
            }
        }
        .sheet(isPresented: $showingProUpsell) {
            ProSettingsView()
                .environmentObject(purchases)
        }
        .onChange(of: purchases.unlocked) { _, unlocked in
            if !unlocked {
                showingMindMap = false
                showingBacklinks = false
            }
        }
        .onChange(of: documentTitleFocused) { _, focused in
            guard !focused else { return }
            if cancellingDocumentTitleEdit {
                cancellingDocumentTitleEdit = false
            } else {
                commitDocumentTitleEditing()
            }
        }
        .onChange(of: showingMindMap) { _, visible in
            if !visible { showingMindMapSourcePane = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.quickOpen)) { _ in
            openQuickPicker()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newNote)) { _ in
            beginNewNote()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newFolder)) { _ in
            beginNewFolderInPreferredLocation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.newMindMap)) { _ in
            beginNewMindMap()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importXMind)) { _ in
            importXMindIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importMindNode)) { _ in
            importMindNodeIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.importOPML)) { _ in
            importOPMLIntoWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.openWorkspace)) { _ in
            model.chooseWorkspace()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.renameNote)) { _ in
            guard model.externalBody == nil else { return }
            if model.isAnonymousDraft {
                beginDocumentTitleEditing()
            } else if let selected = model.selected {
                beginRename(selected)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.copyFileName)) { _ in
            copyCurrentFileName()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.copyAbsolutePath)) { _ in
            copyCurrentAbsolutePath()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.revealCurrentFile)) { notification in
            revealCurrentFile(notification.object as? URL)
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.findCurrentFile)) { _ in
            findInCurrentFile()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.search)) { _ in
            focusKnowledgeSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.toggleEdit)) { _ in
            if showingMindMap {
                NotificationCenter.default.post(name: .pksMindMapToggleTask, object: nil)
            } else {
                toggleEditPreview()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.toggleMindMap)) { _ in
            mindMapToggleBinding.wrappedValue.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.paste)) { _ in
            handlePaste()
        }
        .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.insertPDFCitationAtCursor)) { _ in
            insertPDFCitationAtCursor()
        }
        .task(id: "\(activePDFFileURL?.standardizedFileURL.path ?? "")#\(model.previewPDFReloadSequence)") {
            guard let requestedURL = activePDFFileURL?.standardizedFileURL else {
                loadedPDFDocument = nil
                loadedPDFLoadFailure = nil
                loadedPDFURL = nil
                loadedPDFIsDownloading = false
                return
            }
            let generation = model.previewPDFReloadSequence
            loadedPDFDocument = nil
            loadedPDFLoadFailure = nil
            loadedPDFURL = nil
            loadedPDFIsDownloading = WorkspaceFiles.isDataless(requestedURL)
            let result = await PDFDocumentLoading.load(requestedURL)
            guard !Task.isCancelled,
                  activePDFFileURL?.standardizedFileURL == requestedURL,
                  model.previewPDFReloadSequence == generation else { return }
            loadedPDFIsDownloading = false
            switch result {
            case .success(let document):
                loadedPDFDocument = document
            case .failure(let failure):
                loadedPDFLoadFailure = failure
            }
            loadedPDFURL = requestedURL
        }
        .task(id: OutlineWarmupKey(
            identity: model.selected?.path ?? "",
            revision: model.draftRevision,
            enabled: model.selected != nil && model.externalBody == nil && model.previewPDF == nil
        )) {
            guard model.externalBody == nil, model.previewPDF == nil,
                  let identity = model.selected?.path else {
                outlineHeadings = []
                return
            }
            let input = model.draft
            let revision = model.draftRevision
            // Keep typing responsive. Large notes make a full heading pass
            // measurably expensive, so require a longer idle window before doing
            // this derived outline work.
            let delay = markdownDerivedWorkDelay(forUTF8Bytes: input.utf8.count)
            do { try await Task.sleep(for: delay) }
            catch { return }
            let scanner = Task.detached(priority: .utility) {
                MarkdownOutline.headings(in: input)
            }
            defer { scanner.cancel() }
            let headings = await scanner.value
            guard !Task.isCancelled, model.selected?.path == identity,
                  model.draftRevision == revision else { return }
            outlineHeadings = headings
        }
        .task(id: RelationshipWarmupKey(
            identity: showingBacklinks && model.previewPDF == nil ? (model.selected?.path ?? "") : "",
            revision: showingBacklinks && model.previewPDF == nil ? model.draftRevision : 0,
            enabled: showingBacklinks && model.previewPDF == nil && model.selected != nil
        )) {
            guard showingBacklinks, model.previewPDF == nil, model.externalBody == nil,
                  let sourceNote = model.selected,
                  let root = model.root else {
                outgoingLinkPresentations = []
                return
            }
            let identity = sourceNote.path
            let input = model.draft
            let revision = model.draftRevision
            do {
                try await Task.sleep(
                    for: markdownDerivedWorkDelay(forUTF8Bytes: input.utf8.count)
                )
            } catch { return }
            guard !Task.isCancelled else { return }
            let scanner = Task.detached(priority: .utility) {
                let links = MindMapOutline.knowledgeLinks(in: input)
                guard !links.isEmpty else {
                    return [RelationshipLinkPresentation]()
                }

                let markdownFiles = WorkspaceFiles.flatFiles(in: root)
                    .filter(\.isMarkdown)
                    .map { $0.url.standardizedFileURL }
                let candidates = WorkspaceLinkCandidateIndex(markdownFiles: markdownFiles)
                let normalizedSource = sourceNote.standardizedFileURL.resolvingSymlinksInPath()

                let presentations = links.map { link -> RelationshipLinkPresentation in
                    let target = link.target.trimmingCharacters(in: .whitespacesAndNewlines)
                    if target.hasPrefix("#") {
                        return RelationshipLinkPresentation(link: link, kind: .currentDocument)
                    }
                    if let url = URL(string: target),
                       ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                        return RelationshipLinkPresentation(
                            link: link,
                            kind: .web(host: url.host ?? "")
                        )
                    }
                    guard let resolved = WorkspaceFiles.resolveLinkedTarget(
                        target,
                        from: sourceNote,
                        in: root,
                        candidates: candidates.markdownFiles,
                        candidateBasenames: candidates.byBasename
                    ) else {
                        return RelationshipLinkPresentation(link: link, kind: .unavailable)
                    }
                    let normalized = resolved.standardizedFileURL.resolvingSymlinksInPath()
                    if normalized == normalizedSource {
                        return RelationshipLinkPresentation(link: link, kind: .currentDocument)
                    }
                    switch normalized.pathExtension.lowercased() {
                    case "md", "markdown":
                        return RelationshipLinkPresentation(link: link, kind: .leafspanNote)
                    case "pdf":
                        return RelationshipLinkPresentation(link: link, kind: .leafspanPDF)
                    default:
                        return RelationshipLinkPresentation(link: link, kind: .workspaceFile)
                    }
                }
                return presentations
            }
            defer { scanner.cancel() }
            let presentations = await scanner.value
            guard !Task.isCancelled, showingBacklinks, model.previewPDF == nil,
                  model.selected?.path == identity, model.draftRevision == revision else { return }
            outgoingLinkPresentations = presentations
        }
        .onReceive(model.$files) { files in
            visibleTreeRows = NoteTreePresentation.visibleRows(files, expandedPaths: expandedFolderPaths)
            if showingQuickOpen, !model.globalFileIndexReady {
                // Folding/sorting the local tree is useful only while Quick Open is
                // visible. Directory expansion and file mutations should not pay this
                // derived-work cost in the background.
                quickOpenEntries = localQuickOpenEntries(files)
                rebuildQuickOpenMatches(preserveSelection: quickOpenIndex > 0)
            }
        }
        .onReceive(model.$globalQuickOpenEntries) { entries in
            guard showingQuickOpen else { return }
            if model.globalFileIndexReady {
                quickOpenEntries = entries
            } else {
                // A local filesystem mutation invalidates only the full-vault
                // projection. Keep an open picker useful immediately from the loaded tree.
                quickOpenEntries = localQuickOpenEntries(model.files)
            }
            rebuildQuickOpenMatches(preserveSelection: quickOpenIndex > 0)
        }
        .onChange(of: quickOpenQuery) { _, _ in
            guard showingQuickOpen else { return }
            // A new query is a new result set: start from its best match instead
            // of preserving a lower selection from the previous query.
            rebuildQuickOpenMatches(preserveSelection: false)
            requestGlobalQuickOpenIndexIfNeeded()
        }
        .onChange(of: model.indexingFiles) { _, indexing in
            if !indexing { requestGlobalQuickOpenIndexIfNeeded() }
        }
        .onAppear {
            model.registerActiveWorkspaceIfNeeded()
            if model.hasActiveMarkdownDocument {
                mode = DocumentReadingModeStore.mode(for: model.documentIdentity)
                if mode != .read {
                    scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
                }
            }
            guard let root = model.root else { return }
            let expanded = NoteNavigationStore.expandedFolders(in: root)
            expandedFolderPaths = expanded
            pendingTreeScrollRestorePath = NoteNavigationStore.treeScrollAnchor(in: root)?.path
            if let anchor = pendingTreeScrollRestorePath,
               visibleTreeRows.contains(where: { $0.id == anchor }) {
                treeScrollTracking.restore(anchor)
                pendingTreeScrollRestorePath = nil
            }
            if !expanded.isEmpty { model.loadExpandedFolders(expanded) }
        }
        .onDisappear {
            editorPositionTracker.detach()
        }
        .onChange(of: expandedFolderPaths) { _, expanded in
            visibleTreeRows = NoteTreePresentation.visibleRows(model.files, expandedPaths: expanded)
            model.loadExpandedFolders(expanded)
            if let root = model.root {
                NoteNavigationStore.setExpandedFolders(expanded, in: root)
            }
        }
        .onChange(of: model.root) { oldRoot, newRoot in
            if let oldRoot {
                if let path = treeScrollTracking.currentPath {
                    NoteNavigationStore.setTreeScrollAnchor(URL(fileURLWithPath: path), in: oldRoot)
                }
                NoteNavigationStore.setExpandedFolders(expandedFolderPaths, in: oldRoot)
            }
            let restoredAnchor = newRoot.flatMap {
                NoteNavigationStore.treeScrollAnchor(in: $0)?.path
            }
            treeScrollTracking.restore(nil)
            pendingTreeScrollRestorePath = restoredAnchor
            expandedFolderPaths = newRoot.map {
                NoteNavigationStore.expandedFolders(in: $0)
            } ?? []
            treeCursorPath = nil
            treeRevealRequest = nil
            previewCache = nil
            if !expandedFolderPaths.isEmpty {
                model.loadExpandedFolders(expandedFolderPaths)
            }
        }
        .onChange(of: model.previewPDF) { _, pdf in
            if showingBacklinks {
                // The selected Markdown note can remain unchanged while the
                // PDF target changes. Keep an open Linked Notes panel bound to
                // the document currently shown in the study workspace.
                model.loadRelationships()
            }
            guard pdf != nil else { return }
            showingMindMapSourcePane = false
            showingOutline = false
            outlineHeadings = []
            // An explicit PDF page/selection link must reveal the PDF even
            // when the note/map pane was the last compact surface.
            compactStudyShowsStudyPane = showingMindMap && model.previewPDFPage == nil
        }
        .onChange(of: model.previewPDFNavigationSequence) { _, _ in
            if model.previewPDF != nil {
                // A link to the already-open PDF does not change previewPDF,
                // but it must still make the requested source visible.
                compactStudyShowsStudyPane = false
            }
        }
        .onChange(of: model.draftRevision) { _, _ in
            refreshPDFBacklinksIfSaved()
        }
        .onChange(of: model.isDirty) { wasDirty, isDirty in
            guard wasDirty, !isDirty else { return }
            refreshPDFBacklinksIfSaved()
        }
        .onChange(of: model.loadingNote) { _, loading in
            if !loading, mode != .read {
                resetNativeEditorUndoBaseline()
                scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
            }
        }
        .onChange(of: model.documentIdentity) { _, newIdentity in
            editorPositionTracker.detach()
            hoveringMindMapToggle = false
            hoveringOutlineButton = false
            hoveringRelationshipsButton = false
            hoveringMoreActions = false
            hoveredReadingMode = nil
            guard model.hasActiveMarkdownDocument else { return }
            scheduleEditorPositionTracking(expectedIdentity: newIdentity)
        }
        .onChange(of: model.selected) { oldNote, note in
            showingMindMapSourcePane = false
            mindMapSelectionLine = nil
            let openAsMap = note != nil && note == pendingMindMapOpen
            let promotedDraftID = model.lastPromotedAnonymousDraftID
            let promotedAnonymousMap = oldNote == nil
                && note != nil
                && activeAnonymousMindMapID != nil
                && promotedDraftID == activeAnonymousMindMapID
            if openAsMap {
                showingMindMap = ProAccess.allows(.mindMap, unlocked: purchases.unlocked)
            } else if promotedAnonymousMap {
                showingMindMap = true
                activeAnonymousMindMapID = nil
            } else if note != nil || !model.isAnonymousDraft {
                showingMindMap = false
                activeAnonymousMindMapID = nil
            }
            if openAsMap {
                pendingMindMapOpen = nil
                if let note {
                    modeBeforeMindMap = DocumentReadingModeStore.mode(for: note.path)
                }
                mode = .read
                if model.previewPDF != nil {
                    compactStudyShowsStudyPane = true
                }
            }
            showingBacklinks = false
            showingOutline = false
            outgoingLinkPresentations = []
            outlineHeadings = []
            if let note, let root = model.root {
                let ancestors = NoteTreePresentation.ancestorPaths(for: note, in: root)
                expandedFolderPaths.formUnion(ancestors)
                model.prioritizeExpandedPath(
                    ancestors,
                    toward: note.deletingLastPathComponent()
                )
                treeCursorPath = note.path
            }
            if note == pendingBacklinkNote,
               let line = pendingBacklinkLine,
               let expectedStamp = pendingBacklinkStamp {
                pendingBacklinkNote = nil
                pendingBacklinkLine = nil
                pendingBacklinkStamp = nil
                guard let note,
                      WorkspaceFiles.fileStamp(note) == expectedStamp else {
                    model.message = language.text("Link target not available in this workspace.")
                    return
                }
                revealMarkdownLineIndex(line)
            } else if note == pendingEditorFocus, note != nil {
                pendingEditorFocus = nil
                setReadingMode(.edit)
                Task { @MainActor in
                    await Task.yield()
                    editorFocused = true
                    applyPendingMarkdownReveal()
                }
            } else if let note, !openAsMap {
                // Reading mode is lightweight per-document UI state. A note that
                // has never opted into Edit/Split still opens in Read by default.
                mode = DocumentReadingModeStore.mode(for: note.path)
                if mode != .read {
                    scheduleEditorPositionTracking(expectedIdentity: note.path)
                }
            }
        }
        .onChange(of: model.anonymousDraftID) { oldID, newID in
            guard let activeID = activeAnonymousMindMapID,
                  oldID == activeID,
                  newID != activeID else { return }
            if newID != nil {
                activeAnonymousMindMapID = nil
                showingMindMap = false
            } else {
                Task { @MainActor in
                    await Task.yield()
                    guard activeAnonymousMindMapID == activeID,
                          model.selected == nil else { return }
                    activeAnonymousMindMapID = nil
                    showingMindMap = false
                }
            }
        }
        .sheet(isPresented: $showingQuickOpen) {
            quickOpenSheet
        }
        .interactiveDismissDisabled(pdfCaptureTask != nil)
        .alert(language.text("Discard Draft?"), isPresented: Binding(
            get: { draftToDiscard != nil }, set: { if !$0 { draftToDiscard = nil } }
        )) {
            Button(language.text("Discard Draft"), role: .destructive) {
                if let id = draftToDiscard { _ = model.discardSavedDraft(id) }
                draftToDiscard = nil
            }
            Button(language.text("Cancel"), role: .cancel) { draftToDiscard = nil }
        } message: {
            Text(language.text("This unsaved draft will be removed. Saved Markdown files are unchanged."))
        }
        .sheet(isPresented: $showingNewFolder) {
            FileNamePrompt(
                title: language.text("New Folder"), symbol: "folder.badge.plus",
                location: newFolderParent?.path ?? language.text("Workspace"),
                fieldLabel: language.text("Folder Name"), actionTitle: language.text("Create"),
                fieldIdentifier: "pks-new-folder-field", name: $newFolderValue,
                onCommit: { createNewFolderFromPrompt(); showingNewFolder = false },
                onCancel: { showingNewFolder = false; newFolderParent = nil; newFolderValue = "" }
            ).environment(\.notesLanguage, language)
        }
        .sheet(isPresented: $showingRename) {
            FileNamePrompt(
                title: language.text("Rename"), symbol: "pencil",
                location: renameCandidate?.path ?? "",
                fieldLabel: language.text("Name"), actionTitle: language.text("Rename"),
                fieldIdentifier: "pks-rename-field", name: $renameValue,
                onCommit: { commitRenamePrompt(); showingRename = false },
                onCancel: { showingRename = false; renameCandidate = nil }
            ).environment(\.notesLanguage, language)
        }
        .alert(language.text("Move Folder to Trash?"), isPresented: $confirmingFolderTrash) {
            Button(language.text("Move to Trash"), role: .destructive) {
                if let folder = folderTrashCandidate { _ = model.moveToTrash(folder) }
                folderTrashCandidate = nil
            }
            .disabled(model.fileOperationInProgress != nil)
            Button(language.text("Cancel"), role: .cancel) { folderTrashCandidate = nil }
        } message: {
            Text(language.text("The folder and all of its contents will move to the macOS Trash, where they can be restored."))
        }
    }

    private var activeDocumentFileURL: URL? {
        model.transientExternalURL
            ?? model.previewImage
            ?? model.previewPDF
            ?? model.selected
            ?? model.previewSource?.localFileURL
    }

    private var activePDFFileURL: URL? {
        if let transient = model.transientExternalURL,
           transient.pathExtension.lowercased() == "pdf" {
            return transient
        }
        return model.previewPDF
    }

    private var hasActiveDocumentTitle: Bool {
        model.hasActiveMarkdownDocument || model.previewPDF != nil || model.previewImage != nil
            || model.previewSource != nil || model.externalBody != nil
    }

    private var localizedDocumentTitle: String {
        model.isAnonymousDraft && model.displayTitle == "Untitled"
            ? language.text("Untitled")
            : model.displayTitle
    }

    private var toolbarDocumentFileName: String {
        activeDocumentFileURL?.lastPathComponent ?? localizedDocumentTitle
    }

    private var toolbarProgressIndicator: some View {
        ZStack {
            if model.loadingNote, let requested = model.requestedNote {
                ProgressView()
                    .controlSize(.small)
                    .help("\(language.text("Opening note…")) \(requested.deletingPathExtension().lastPathComponent)")
                    .accessibilityLabel(language.text("Opening note…"))
                    .accessibilityIdentifier("pks-note-open-progress")
            } else if let path = model.fileOperationInProgress {
                ProgressView()
                    .controlSize(.small)
                    .help("\(language.text("Updating files…")) \(path.lastPathComponent)")
                    .accessibilityLabel(language.text("Updating files…"))
                    .accessibilityIdentifier("pks-path-change-progress")
            } else if model.autoSavePending && model.hasActiveMarkdownDocument {
                ProgressView()
                    .controlSize(.small)
                    .help(language.text("Saving Markdown automatically…"))
                    .accessibilityIdentifier("pks-autosave-progress")
            } else {
                Color.clear
            }
        }
        // Reserve the progress slot even when idle so toolbar controls never reflow.
        .frame(width: 18, height: 18)
    }

    private func readingModePicker() -> some View {
        HStack(spacing: 2) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                let selected = showingMindMap ? choice == .split && showingMindMapSourcePane : mode == choice
                Button {
                    switchReadingMode(to: choice)
                } label: {
                    Image(systemName: choice.symbol)
                        .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 29)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09))
                                .matchedGeometryEffect(id: "reading-mode", in: readingModeNamespace)
                        } else if hoveredReadingMode == choice {
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering {
                        hoveredReadingMode = choice
                    } else if hoveredReadingMode == choice {
                        hoveredReadingMode = nil
                    }
                }
                .keyboardShortcut(choice.shortcut, modifiers: .command)
                .help(showingMindMap && choice == .split ? language.text("Show Markdown Beside Map") : "\(language.text(choice.rawValue)) Markdown")
                .accessibilityLabel(language.text(choice.rawValue))
                .accessibilityAddTraits((showingMindMap ? choice == .split && showingMindMapSourcePane : mode == choice) ? .isSelected : [])
                .accessibilityIdentifier("pks-mode-\(choice.rawValue.lowercased())")
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035))
        )
        .overlay {
            Capsule()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private var documentTitleToolbar: some View {
        HStack(spacing: 6) {
            if model.isAnonymousDraft, model.previewPDF == nil, model.externalBody == nil {
                if editingDocumentTitle, documentTitleDraftID == model.anonymousDraftID {
                    TextField(language.text("Note Name"), text: $documentTitleDraft)
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .focused($documentTitleFocused)
                        .onSubmit { commitDocumentTitleEditing() }
                        .onExitCommand { cancelDocumentTitleEditing() }
                        .accessibilityIdentifier("pks-document-title-field")
                } else {
                    Text(localizedDocumentTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { beginDocumentTitleEditing() }
                        .accessibilityAction(named: Text(language.text("Rename Note"))) {
                            beginDocumentTitleEditing()
                        }
                        .accessibilityLabel("\(localizedDocumentTitle), \(language.text("Draft"))")
                        .accessibilityIdentifier("pks-document-title-control")
                        .help(language.text("Double-click to rename"))
                }
                Text(language.text("Draft"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .help(language.text("Not saved as a file yet. Press ⌘S to save."))
            } else if hasActiveDocumentTitle {
                VStack(alignment: .leading, spacing: 0) {
                    Text(toolbarDocumentFileName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .truncationMode(.middle)
                        .accessibilityLabel(toolbarDocumentFileName)
                        .accessibilityIdentifier("pks-document-title-control")

                    if !showingMindMap, let path = documentPathPresentation {
                        HStack(spacing: 4) {
                            Text(path.breadcrumb)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(path.fullPath)
                                .accessibilityLabel(path.breadcrumb)
                                .accessibilityIdentifier("pks-document-path-toolbar")

                            Button {
                                copyCurrentAbsolutePath()
                                copiedDocumentPath = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(1200))
                                    copiedDocumentPath = false
                                }
                            } label: {
                                Image(systemName: copiedDocumentPath ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .frame(width: 18, height: 18)
                                    .background(
                                        hoveringDocumentPath
                                            ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                                            : .clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(copiedDocumentPath || hoveringDocumentPath ? .primary : .secondary)
                            .opacity(hoveringDocumentPath && !editingDocumentTitle
                                     && activeDocumentFileURL != nil ? 1 : 0)
                            .allowsHitTesting(hoveringDocumentPath && !editingDocumentTitle
                                              && activeDocumentFileURL != nil)
                            .help(language.text("Copy Absolute Path"))
                            .accessibilityRepresentation {
                                Button(language.text("Copy Absolute Path")) {
                                    copyCurrentAbsolutePath()
                                }
                                .accessibilityIdentifier("pks-document-path-copy")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onHover { hoveringDocumentPath = $0 }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(activeDocumentFileURL?.standardizedFileURL.path ?? toolbarDocumentFileName)

                if model.isTransientExternalDocument {
                    Text(language.resolved == .simplifiedChinese ? "临时" : "Temporary")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .help(language.resolved == .simplifiedChinese
                              ? "仅本次打开，不会加入工作区或在下次启动恢复。"
                              : "Open for this session only. It is not added to the Workspace or restored next launch.")

                    Button {
                        model.closeTransientExternalDocument()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(language.resolved == .simplifiedChinese ? "关闭临时文件" : "Close Temporary File")
                    .accessibilityLabel(language.resolved == .simplifiedChinese ? "关闭临时文件" : "Close Temporary File")
                    .accessibilityIdentifier("pks-close-transient-document")
                }
            } else {
                Color.clear.frame(maxWidth: .infinity)
            }

            Button {
                copyCurrentFileName()
                copiedDocumentTitle = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1200))
                    copiedDocumentTitle = false
                }
            } label: {
                Image(systemName: copiedDocumentTitle ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 18, height: 18)
                    .background(
                        hoveringDocumentTitleCopy
                            ? Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.055)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveringDocumentTitleCopy = $0 }
            .frame(width: 20, height: 20)
            .foregroundStyle(copiedDocumentTitle || hoveringDocumentTitleCopy ? .primary : .secondary)
            .opacity(hoveringDocumentTitle && !editingDocumentTitle
                     && activeDocumentFileURL != nil ? 1 : 0)
            .allowsHitTesting(hoveringDocumentTitle && !editingDocumentTitle
                              && activeDocumentFileURL != nil)
            .help(language.text("Copy File Name"))
            .accessibilityRepresentation {
                Button(language.text("Copy File Name")) {
                    copyCurrentFileName()
                }
                .accessibilityIdentifier("pks-document-title-copy")
            }
        }
        // Keep a stable, generous title slot so normal long filenames remain
        // fully readable without pushing the primary document actions around.
        .frame(width: 360, alignment: .leading)
        .onHover { hoveringDocumentTitle = $0 }
        .accessibilityHidden(!hasActiveDocumentTitle)
    }

    private func copyCurrentFileName() {
        guard let value = activeDocumentFileURL?.lastPathComponent else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func copyCurrentAbsolutePath() {
        guard let url = activeDocumentFileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            WorkspacePathPresentation.canonicalAbsolutePath(for: url),
            forType: .string
        )
    }

    private func beginDocumentTitleEditing() {
        guard !model.loadingNote,
              model.fileOperationInProgress == nil,
              model.isAnonymousDraft,
              let draftID = model.anonymousDraftID else { return }
        documentTitleDraftID = draftID
        documentTitleDraft = model.displayTitle
        editingDocumentTitle = true
        Task { @MainActor in
            await Task.yield()
            documentTitleFocused = true
        }
    }

    private func commitDocumentTitleEditing() {
        guard editingDocumentTitle else { return }
        let draftID = documentTitleDraftID
        let name = documentTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingDocumentTitle = false
        documentTitleFocused = false
        documentTitleDraftID = nil
        guard let draftID,
              draftID == model.anonymousDraftID,
              !name.isEmpty,
              name != model.displayTitle else { return }
        _ = model.renameAnonymousDraft(draftID, to: name)
    }

    private func cancelDocumentTitleEditing() {
        guard editingDocumentTitle else { return }
        cancellingDocumentTitleEdit = true
        editingDocumentTitle = false
        documentTitleFocused = false
        documentTitleDraftID = nil
        Task { @MainActor in
            await Task.yield()
            cancellingDocumentTitleEdit = false
        }
    }

    private func toolbarSymbol(
        _ name: String,
        size: CGFloat = NotesGeometry.symbolSize,
        target: CGFloat = NotesGeometry.toolbarTarget
    ) -> some View {
        Image(systemName: name)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size, weight: .medium))
            .frame(width: target, height: target)
            .contentShape(Rectangle())
    }

    private func markdownDerivedWorkDelay(forUTF8Bytes bytes: Int) -> Duration {
        bytes >= 5_000_000 ? .milliseconds(1_200)
            : bytes >= 1_000_000 ? .milliseconds(700)
            : bytes >= 250_000 ? .milliseconds(320)
            : .milliseconds(140)
    }

    private func currentEditorVisibleUTF16Offset() -> Int? {
        guard let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return nil }
        let visible = textView.visibleRect
        return textView.characterIndexForInsertion(
            at: NSPoint(x: textView.textContainerOrigin.x + 1, y: visible.minY + 24)
        )
    }

    private func setReadingMode(_ choice: ReadingMode, identity: String? = nil) {
        let targetIdentity = identity ?? model.documentIdentity
        if mode == .edit,
           choice != .edit,
           targetIdentity == model.documentIdentity,
           let offset = currentEditorVisibleUTF16Offset(),
           let section = MarkdownOutline.previewSectionID(
               containingUTF16Offset: offset,
               in: model.draft
           ) {
            model.navigationHistory.readingSections[targetIdentity] = section
        }
        if choice == .read {
            editorPositionTracker.detach()
        }
        mode = choice
        DocumentReadingModeStore.set(choice, for: targetIdentity)
        if choice != .read {
            scheduleEditorPositionTracking(expectedIdentity: targetIdentity)
        }
    }

    private func scheduleEditorPositionTracking(expectedIdentity: String) {
        guard !expectedIdentity.isEmpty else { return }
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled,
                  mode != .read,
                  model.hasActiveMarkdownDocument,
                  model.externalBody == nil,
                  model.documentIdentity == expectedIdentity,
                  !model.loadingNote,
                  let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }
            NotesGeometry.configureMarkdownEditorTextView(textView)
            editorPositionTracker.attach(to: textView, identity: expectedIdentity)
        }
    }

    private func switchReadingMode(to choice: ReadingMode) {
        guard model.hasActiveMarkdownDocument, model.previewPDF == nil, model.externalBody == nil else { return }
        if showingMindMap {
            if choice == .split {
                toggleMindMapSourcePane()
                return
            }
            setMindMapVisible(false)
        }

        let previousMode = mode
        let preserveEditorFocus = editorFocused && previousMode != .read && choice != .read
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            setReadingMode(choice)
        }

        if choice == .edit {
            if model.isAnonymousDraft {
                focusEditorAtEnd()
            } else {
                Task { @MainActor in
                    await Task.yield()
                    editorFocused = true
                }
            }
        } else if preserveEditorFocus {
            Task { @MainActor in
                await Task.yield()
                guard mode == choice, model.hasActiveMarkdownDocument else { return }
                editorFocused = true
            }
        }
    }

    private func toggleEditPreview() {
        guard model.hasActiveMarkdownDocument,
              model.previewPDF == nil,
              model.previewImage == nil,
              !model.isTransientExternalDocument,
              model.externalBody == nil else { return }
        switchReadingMode(to: mode == .edit ? .read : .edit)
    }

    private func focusEditorAtEnd() {
        Task { @MainActor in
            await Task.yield()
            editorFocused = true
            await Task.yield()
            guard let textView = MarkdownNativeCommand.activeTextView() else { return }
            let insertion = NSRange(location: textView.string.utf16.count, length: 0)
            textView.setSelectedRange(insertion)
            textView.scrollRangeToVisible(insertion)
        }
    }

    private func beginNewFolderInPreferredLocation() {
        if model.root == nil {
            model.chooseWorkspace()
        }
        guard let parent = preferredCreationFolder else { return }
        beginNewFolder(in: parent)
    }

    private func createNewFolderFromPrompt() {
        guard let parent = newFolderParent,
              let created = model.newFolder(named: newFolderValue, in: parent) else { return }
        if parent != model.root?.standardizedFileURL {
            expandedFolderPaths.insert(parent.path)
            model.loadExpandedFolder(parent)
        }
        treeCursorPath = created.path
        newFolderParent = nil
        newFolderValue = ""
    }

    private func commitRenamePrompt() {
        let item = renameCandidate
        let value = renameValue
        renameCandidate = nil
        guard let item else { return }
        Task { @MainActor in
            _ = await model.renameItem(item, to: value)
        }
    }

    private func beginNewFolder(in parent: URL) {
        guard let root = model.root else { return }
        let folder = parent.standardizedFileURL
        guard folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root) else { return }
        newFolderParent = folder
        newFolderValue = ""
        showingNewFolder = true
    }

    private func beginRename(_ item: URL) {
        guard model.canManage(item) else { return }
        renameCandidate = item
        renameValue = item.hasDirectoryPath || (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            ? item.lastPathComponent : item.deletingPathExtension().lastPathComponent
        showingRename = true
    }

    private func requestMoveToTrash(_ item: URL) {
        guard model.canManage(item) else { return }
        let isFolder = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        if isFolder {
            folderTrashCandidate = item
            confirmingFolderTrash = true
        } else {
            _ = model.moveToTrash(item)
        }
    }

    private func focusKnowledgeSearch() {
        columnVisibility = .all
        sidebarTab = .search
        searchFieldFocused = true
    }

    private func clearKnowledgeSearch(keepingFocus: Bool = true) {
        keyboardSearchResultID = nil
        model.query = ""
        model.search()
        searchFieldFocused = keepingFocus
    }

    private func exitKnowledgeSearchField() {
        if !model.query.isEmpty {
            clearKnowledgeSearch(keepingFocus: false)
        } else {
            searchFieldFocused = false
        }
        if sidebarTab == .search {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                sidebarTab = .notes
            }
        }
    }

    private func openSearchResult(_ hit: SearchHit) {
        keyboardSearchResultID = nil
        searchFieldFocused = false
        model.openResult(hit)
    }

    private func moveSearchResultSelection(by delta: Int) {
        let groups = model.groupedHits
        guard !groups.isEmpty else {
            keyboardSearchResultID = nil
            return
        }

        let current = keyboardSearchResultID.flatMap { id in
            groups.firstIndex(where: { $0.id == id })
        }
        let next: Int
        if let current {
            next = min(max(0, current + delta), groups.count - 1)
        } else {
            next = delta < 0 ? groups.count - 1 : 0
        }

        keyboardSearchResultID = groups[next].id
        if let file = groups[next].primary.localFileURL {
            model.prefetchFile(file)
        }
    }

    @discardableResult
    private func openKeyboardSearchResult() -> Bool {
        guard let id = keyboardSearchResultID,
              let group = model.groupedHits.first(where: { $0.id == id }) else {
            return false
        }
        keyboardSearchResultID = nil
        openSearchResult(group.primary)
        return true
    }

    private func findInCurrentFile() {
        // PDF owns its own native PDFKit match navigator and handles this event.
        if activePDFFileURL != nil { return }
        guard !model.isTransientExternalDocument,
              model.hasActiveMarkdownDocument,
              model.externalBody == nil else { return }
        if showingMindMap { showingMindMap = false }
        if mode == .read { setReadingMode(.edit) }
        Task { @MainActor in
            editorFocused = true
            // A mode change may mount TextEditor on the next render pass.
            await Task.yield()
            let window = NSApp.keyWindow ?? NSApp.mainWindow
            if let textView = markdownTextView(in: window?.contentView) {
                textView.usesFindBar = true
                window?.makeFirstResponder(textView)
                let action = NSMenuItem()
                action.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
                textView.performFindPanelAction(action)
            }
        }
    }

    private var currentWorkspaceFile: URL? {
        guard let root = model.root,
              let file = activeDocumentFileURL,
              WorkspaceFiles.contains(file, in: root) else { return nil }
        return file
    }

    private var documentPathPresentation: WorkspacePathPresentation? {
        if let file = model.transientExternalURL {
            let parent = file.deletingLastPathComponent().standardizedFileURL
            let sourceName = parent.lastPathComponent.isEmpty ? parent.path : parent.lastPathComponent
            let temporary = language.resolved == .simplifiedChinese ? "临时" : "Temporary"
            return WorkspacePathPresentation.make(
                file: file,
                in: parent,
                workspaceName: "\(temporary) · \(sourceName)"
            )
        }
        guard let root = model.root,
              let file = activeDocumentFileURL else { return nil }
        return WorkspacePathPresentation.make(
            file: file,
            in: root,
            workspaceName: NotesGeometry.workspaceTitle(root, language: language)
        )
    }

    /// New items follow the folder the user has focused in the file tree.
    /// Outside the Notes tab, use the current document's parent, then the vault root.
    private var preferredCreationFolder: URL? {
        guard let root = model.root else { return nil }
        if sidebarTab == .notes,
           let cursorPath = treeCursorPath,
           let row = visibleTreeRows.first(where: { $0.id == cursorPath }),
           row.item.isFolder {
            let folder = row.item.url.standardizedFileURL
            if folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root) {
                return folder
            }
        }
        if let file = currentWorkspaceFile {
            let parent = file.deletingLastPathComponent().standardizedFileURL
            if parent == root.standardizedFileURL || WorkspaceFiles.contains(parent, in: root) {
                return parent
            }
        }
        return root.standardizedFileURL
    }

    private func revealCurrentFile(_ requestedFile: URL? = nil) {
        if requestedFile == nil, model.isTransientExternalDocument { return }
        guard let file = requestedFile ?? currentWorkspaceFile,
              let root = model.root,
              WorkspaceFiles.contains(file, in: root) else { return }
        let target = file.standardizedFileURL
        columnVisibility = .all
        sidebarTab = .notes
        let ancestors = NoteTreePresentation.ancestorPaths(for: target, in: root)
        expandedFolderPaths.formUnion(ancestors)
        model.prioritizeExpandedPath(
            ancestors,
            toward: target.deletingLastPathComponent()
        )
        treeCursorPath = target.path
        treeFocused = true
        Task { @MainActor in
            await Task.yield()
            treeRevealRequest = target.path
        }
    }

    private func importAsEditableMindMap(_ url: URL) {
        guard let root = model.root, WorkspaceFiles.contains(url, in: root) else { return }
        let ext = url.pathExtension.lowercased()
        guard ["mindnode", "xmind"].contains(ext) else { return }
        do {
            let markdown: String
            let images: [MindNodePackage.ImportedImage]
            let pdfs: [MindNodePackage.ImportedPDF]
            if ext == "mindnode" {
                let imported = try MindNodePackage.importDocument(from: url)
                markdown = imported.markdown
                images = imported.images
                pdfs = imported.pdfs
            } else {
                let imported = try XMindPackage.importDocument(from: url)
                markdown = imported.markdown
                images = imported.images
                pdfs = []
            }
            let sourceName = url.deletingPathExtension().lastPathComponent
            guard let created = model.newNote(
                named: sourceName, in: url.deletingLastPathComponent(),
                initialContent: markdown, importedImages: images, importedPDFs: pdfs
            ) else { return }
            pendingMindMapOpen = created
            model.message = language.text("Imported editable content and supported attachments without altering the original map. Unsupported native formatting and connections remain in the source.")
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func beginNewNote(in folder: URL? = nil) {
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return }
        }
        let destination = folder ?? preferredCreationFolder ?? model.root
        guard model.beginAnonymousDraft(in: destination) else { return }
        sidebarTab = .notes
        showingMindMap = false
        activeAnonymousMindMapID = nil
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        setReadingMode(.edit)
        Task { @MainActor in
            await Task.yield()
            editorFocused = true
            await Task.yield()
            if let textView = MarkdownNativeCommand.activeTextView() {
                let insertion = NSRange(location: textView.string.utf16.count, length: 0)
                textView.setSelectedRange(insertion)
                textView.scrollRangeToVisible(insertion)
            }
        }
    }

    private func beginNewMindMap(in folder: URL? = nil) {
        guard ProAccess.allows(.mindMap, unlocked: purchases.unlocked) else {
            showingProUpsell = true
            return
        }
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return }
        }
        let destination = folder ?? preferredCreationFolder ?? model.root
        guard model.beginAnonymousDraft(
            in: destination,
            initialContent: MindMapOutline.createMap()
        ) else { return }

        sidebarTab = .notes
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        activeAnonymousMindMapID = model.anonymousDraftID
        showingMindMapSourcePane = false
        showingBacklinks = false
        showingOutline = false
        mindMapSelectionLine = MindMapOutline.nodes(in: model.draft).first?.id
        modeBeforeMindMap = .read
        mode = .read
        showingMindMap = true
    }

    private func mindMapImportDestination() -> URL? {
        guard ProAccess.allows(.mindMap, unlocked: purchases.unlocked) else {
            showingProUpsell = true
            return nil
        }
        if model.root == nil {
            model.chooseWorkspace()
            guard model.root != nil else { return nil }
        }
        return preferredCreationFolder ?? model.root
    }

    private func finishMindMapImport(
        markdown: String,
        name: String,
        images: [MindNodePackage.ImportedImage] = [],
        pdfs: [MindNodePackage.ImportedPDF] = []
    ) -> Bool {
        guard let destination = mindMapImportDestination(),
              model.newNote(
                named: name,
                in: destination,
                initialContent: markdown,
                importedImages: images,
                importedPDFs: pdfs
              ) != nil else { return false }

        sidebarTab = .notes
        pendingEditorFocus = nil
        pendingMindMapOpen = nil
        activeAnonymousMindMapID = nil
        showingMindMapSourcePane = false
        showingBacklinks = false
        showingOutline = false
        mindMapSelectionLine = MindMapOutline.nodes(in: model.draft).first?.id
        compactStudyShowsStudyPane = true
        modeBeforeMindMap = .read
        mode = .read
        showingMindMap = true
        return true
    }

    private func withMindMapImportSourceAccess<T>(
        to url: URL,
        perform operation: () throws -> T
    ) rethrows -> T {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try operation()
    }

    private func importXMindIntoWorkspace() {
        guard mindMapImportDestination() != nil else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import XMind File")
        panel.message = language.text(
            "Import XMind topics, notes, labels, marker IDs, web links, relationship descriptions and embedded PNG, JPEG and TIFF images into an editable Markdown map. Images are copied into the new note; styles, task behavior and connection geometry are not converted. The original .xmind file remains unchanged."
        )
        panel.allowedContentTypes = [UTType(filenameExtension: "xmind") ?? .zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try withMindMapImportSourceAccess(to: url) {
                try XMindPackage.importDocument(from: url)
            }
            if finishMindMapImport(
                markdown: imported.markdown,
                name: url.deletingPathExtension().lastPathComponent,
                images: imported.images
            ) {
                model.message = language.text(
                    "XMind topics, notes, labels, marker IDs, web links, relationship descriptions and embedded PNG, JPEG and TIFF images imported. Styles, task behavior and connection geometry remain in the original file."
                )
            }
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func importMindNodeIntoWorkspace() {
        guard mindMapImportDestination() != nil else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import MindNode Document")
        panel.message = language.text(
            "Select a MindNode Next package or a MindNode Classic package or single-file document. Node titles, notes and supported PNG images or PDF attachments become editable Markdown; the source stays unchanged."
        )
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try withMindMapImportSourceAccess(to: url) {
                try MindNodePackage.importDocument(from: url)
            }
            if finishMindMapImport(
                markdown: imported.markdown,
                name: url.deletingPathExtension().lastPathComponent,
                images: imported.images,
                pdfs: imported.pdfs
            ) {
                model.message = language.text(
                    "MindNode topics, notes and supported PDF attachments imported. Images and PDFs are copied into the new note; original layout, styling, tasks and cross-connections remain in the source."
                )
            }
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func importOPMLIntoWorkspace() {
        guard mindMapImportDestination() != nil else { return }
        let panel = NSOpenPanel()
        panel.title = language.text("Import Mind Map from OPML")
        panel.allowedContentTypes = [UTType(filenameExtension: "opml") ?? .xml]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try withMindMapImportSourceAccess(to: url) {
                try Data(contentsOf: url)
            }
            let markdown = try MindMapInterchange.importOPML(data)
            _ = finishMindMapImport(
                markdown: markdown,
                name: url.deletingPathExtension().lastPathComponent
            )
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func rebuildQuickOpenMatches(preserveSelection: Bool = true) {
        let selectedID = preserveSelection && quickOpenMatches.indices.contains(quickOpenIndex)
            ? quickOpenMatches[quickOpenIndex].id
            : nil
        let matches = NoteTreePresentation.quickOpen(quickOpenEntries, query: quickOpenQuery)
        if pdfCaptureRequest != nil || mindMapLinkNodeID != nil || linkRepairRequest != nil {
            quickOpenMatches = matches.filter { item in
                guard !item.isFolder else { return false }
                if linkRepairRequest != nil {
                    return item.isMarkdown || item.isPDF
                }
                guard item.isMarkdown else { return false }
                if mindMapLinkNodeID != nil, let selected = model.selected,
                   item.url.standardizedFileURL == selected.standardizedFileURL {
                    return false
                }
                return true
            }
        } else {
            quickOpenMatches = matches
        }
        if !preserveSelection {
            quickOpenIndex = 0
        } else if let selectedID,
                  let preservedIndex = quickOpenMatches.firstIndex(where: { $0.id == selectedID }) {
            quickOpenIndex = preservedIndex
        } else {
            quickOpenIndex = quickOpenMatches.isEmpty
                ? 0
                : min(quickOpenIndex, quickOpenMatches.count - 1)
        }
        if quickOpenMatches.indices.contains(quickOpenIndex) {
            model.prefetchFile(quickOpenMatches[quickOpenIndex].url)
        }
    }

    private func requestGlobalQuickOpenIndexIfNeeded() {
        guard showingQuickOpen,
              !quickOpenQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !model.indexingFiles else { return }

        if !model.globalFileIndexReady {
            model.prepareGlobalFileIndex()
            return
        }

        // Keep the cached full-vault index fast for normal searches. A zero-result
        // query is the only signal that an external/iCloud mutation may have made
        // the snapshot stale, and each picker session gets at most one fallback scan.
        guard quickOpenMatches.isEmpty, !quickOpenFallbackRescanRequested else { return }
        quickOpenFallbackRescanRequested = true
        model.refreshGlobalFileIndex()
    }

    private func prepareQuickOpenPresentation() {
        quickOpenFallbackRescanRequested = false
        quickOpenEntries = model.globalFileIndexReady
            ? model.globalQuickOpenEntries
            : localQuickOpenEntries(model.files)
        // A fresh picker always starts at the best-ranked result. Keeping the
        // previous session's first item by identity can move selection down after
        // the index projection changes, which also auto-scrolls the list downward.
        rebuildQuickOpenMatches(preserveSelection: false)
        // Opening the picker itself must not recurse through a large/iCloud vault.
        // Current/recent/local entries are ready immediately; the complete utility
        // scan begins only after a non-empty query expresses full-library intent.
        showingQuickOpen = true
    }

    private func resetMindMapLinkState() {
        mindMapLinkNodeID = nil
        mindMapLinkSectionMode = false
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
    }

    private func openQuickPicker() {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        resetMindMapLinkState()
        quickOpenQuery = ""
        quickOpenIndex = 0
        quickOpenHoveredID = nil
        prepareQuickOpenPresentation()
    }

    private func beginMindMapLink(nodeID: Int, section: Bool = false) {
        guard model.selected != nil else {
            if model.isAnonymousDraft {
                model.message = language.text("Save the mind map before using note links or source navigation.")
            }
            return
        }
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        mindMapLinkNodeID = nodeID
        mindMapLinkSectionMode = section
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
        quickOpenQuery = ""
        quickOpenIndex = 0
        quickOpenHoveredID = nil
        prepareQuickOpenPresentation()
    }

    private func beginPDFCapture(
        pdf: URL,
        page: Int,
        selectedText: String?,
        anchor: PDFSourceAnchor?
    ) {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        linkRepairRequest = nil
        resetMindMapLinkState()
        let normalizedSelectedText = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectionWasUnanchored: Bool
        if let normalizedSelectedText, !normalizedSelectedText.isEmpty {
            selectionWasUnanchored = anchor.map {
                $0.page == page && $0.matches(text: normalizedSelectedText)
            } != true
        } else {
            selectionWasUnanchored = false
        }
        pdfCaptureRequest = PDFCaptureRequest(
            pdf: pdf,
            page: page,
            selectedText: normalizedSelectedText,
            anchor: selectionWasUnanchored ? nil : anchor,
            selectionWasUnanchored: selectionWasUnanchored
        )
        pdfCaptureCommentary = ""
        quickOpenQuery = ""
        quickOpenIndex = 0
        quickOpenHoveredID = nil
        prepareQuickOpenPresentation()
    }

    private func beginLinkRepair(_ target: String) {
        guard let source = model.selected, model.externalBody == nil,
              model.previewPDF == nil else {
            if model.isAnonymousDraft {
                model.message = language.text("Save the mind map before using note links or source navigation.")
            }
            return
        }
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        showingBacklinks = false
        resetMindMapLinkState()
        pdfCaptureRequest = nil
        model.message = nil
        linkRepairRequest = (source, target, model.draftRevision)
        // Prior filename only seeds search. The user selects the new authority.
        let path = String(target.split(separator: "#", maxSplits: 1).first ?? "")
        let decoded = path.removingPercentEncoding ?? path
        quickOpenQuery = URL(fileURLWithPath: decoded).deletingPathExtension().lastPathComponent
        quickOpenIndex = 0
        quickOpenHoveredID = nil
        prepareQuickOpenPresentation()
    }

    private func closeQuickPicker() {
        pdfCaptureTask?.cancel()
        pdfCaptureTask = nil
        showingQuickOpen = false
        linkRepairRequest = nil
        quickOpenMatches = []
        quickOpenHoveredID = nil
        quickOpenFallbackRescanRequested = false
        pdfCaptureRequest = nil
        pdfCaptureCommentary = ""
        resetMindMapLinkState()
    }

    private func savePDFCapture(to studyNote: URL) {
        guard pdfCaptureTask == nil, let capture = pdfCaptureRequest else { return }
        let commentary = pdfCaptureCommentary
        pdfCaptureTask = Task { @MainActor in
            let saved = await model.appendPDFReference(
                pdf: capture.pdf,
                page: capture.page,
                commentary: commentary,
                selectedText: capture.selectedText,
                anchor: capture.anchor,
                to: studyNote
            )
            // A cancelled picker or a newer capture must not let this task
            // clear the newer task or navigate after its request was replaced.
            guard pdfCaptureRequest?.id == capture.id else { return }
            pdfCaptureTask = nil
            guard !Task.isCancelled, saved else { return }

            closeQuickPicker()
            showingMindMap = false
            showingMindMapSourcePane = false
            // In narrow windows, show the citation in the note immediately.
            compactStudyShowsStudyPane = true
            pendingMarkdownReveal = MarkdownEditorRevealRequest(
                note: studyNote.standardizedFileURL,
                target: .end,
                keepsMindMapVisible: false
            )
            pendingEditorFocus = studyNote
            model.openStudyNote(studyNote)
            if model.selected == studyNote {
                pendingEditorFocus = nil
                setReadingMode(.edit, identity: studyNote.path)
                Task { @MainActor in
                    await Task.yield()
                    applyPendingMarkdownReveal()
                }
            }
        }
    }

    private func refreshPDFBacklinksIfSaved() {
        // Direct PDF capture saves synchronously; editor changes refresh only
        // after autosave. Never rescan the workspace for each keystroke.
        guard showingBacklinks, model.previewPDF != nil,
              !model.loadingNote, !model.isDirty else { return }
        model.loadRelationships()
    }

    private func openBacklinkLocation(
        _ backlink: NoteBacklink,
        location: NoteBacklinkLocation
    ) {
        let source = backlink.source.standardizedFileURL
        guard WorkspaceFiles.fileStamp(source) == backlink.sourceStamp,
              !(model.selected?.standardizedFileURL == source && model.isDirty) else {
            model.message = language.text("Link target not available in this directory.")
            return
        }

        showingBacklinks = false
        pendingBacklinkNote = source
        pendingBacklinkLine = location.lineIndex
        pendingBacklinkStamp = backlink.sourceStamp
        if model.previewPDF != nil {
            model.openStudyNote(source)
        } else {
            model.openFile(source)
        }

        if model.selected?.standardizedFileURL != source, !model.loadingNote {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
            return
        }

        if model.selected?.standardizedFileURL == source, !model.loadingNote {
            pendingBacklinkNote = nil
            pendingBacklinkLine = nil
            pendingBacklinkStamp = nil
            guard WorkspaceFiles.fileStamp(source) == backlink.sourceStamp else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            revealMarkdownLineIndex(location.lineIndex)
        }
    }

    private func openQuickMatch(_ item: NoteItem) {
        // The cached full-vault index can outlive an external/iCloud rename.
        // Do not dismiss Quick Open or navigate to a vanished path; refresh
        // its one existing index, at most once per picker session.
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            if !quickOpenFallbackRescanRequested && !model.indexingFiles {
                quickOpenFallbackRescanRequested = true
                model.refreshGlobalFileIndex()
            }
            return
        }
        if let request = linkRepairRequest {
            // Never mutate a different document or a draft that changed while
            // the picker was open. Repair is a source-scoped user action.
            guard model.selected?.standardizedFileURL == request.source.standardizedFileURL,
                  model.draftRevision == request.revision,
                  !model.loadingNote else {
                closeQuickPicker()
                model.message = language.text("Note changed while choosing a replacement. Try again.")
                return
            }
            guard let root = model.root,
                  let canonicalTarget = WorkspaceFiles.canonicalLinkTarget(for: item.url, in: root)
            else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            let oldPath = String(request.target.split(
                separator: "#",
                maxSplits: 1,
                omittingEmptySubsequences: false
            ).first ?? "")
            let oldFragment = request.target.firstIndex(of: "#").map {
                String(request.target[$0...])
            } ?? ""
            let preservePDFFRagment = item.isPDF
                && URL(fileURLWithPath: oldPath).pathExtension.lowercased() == "pdf"
                && PDFPageReference.page(
                    from: URL(string: request.target) ?? URL(fileURLWithPath: request.target)
                ) != nil
            let newTarget = canonicalTarget + (preservePDFFRagment ? oldFragment : "")
            guard let updated = MindMapOutline.retargetLinks(
                    in: model.draft, from: request.target, to: newTarget
                  ) else {
                model.message = language.text("Link target not available in this directory.")
                return
            }
            model.draft = updated
            closeQuickPicker()
            model.message = nil
            return
        }
        if let nodeID = mindMapLinkNodeID {
            if mindMapLinkSectionMode {
                prepareMindMapSectionTarget(nodeID: nodeID, target: item.url)
            } else {
                connectMindMapNode(nodeID, to: item.url)
            }
            return
        }
        if pdfCaptureRequest != nil {
            savePDFCapture(to: item.url)
            return
        }
        closeQuickPicker()
        model.openFile(item.url)
    }

    private func connectMindMapNode(_ nodeID: Int, to target: URL, heading: String? = nil) {
        guard let root = model.root,
              let selected = model.selected,
              target.standardizedFileURL != selected.standardizedFileURL
        else {
            model.message = AppLanguage.current.text("Link target not available in this directory.")
            return
        }

        let wikiTarget: String?
        if let heading {
            wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root, heading: heading)
        } else {
            wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root)
        }
        let noteName = target.deletingPathExtension().lastPathComponent
        let label = heading.map { "\(noteName) · \($0)" } ?? noteName
        guard let wikiTarget,
              let updated = MindMapOutline.appendWikiLink(
                in: model.draft,
                nodeID: nodeID,
                target: wikiTarget,
                label: label
              )
        else {
            model.message = AppLanguage.current.text("Link target not available in this directory.")
            return
        }

        model.draft = updated
        mindMapSelectionLine = nodeID
        closeQuickPicker()
        model.message = nil
    }

    private func createLinkedNoteFromMindMap(nodeID: Int) {
        guard let root = model.root,
              let sourceNote = model.selected?.standardizedFileURL,
              sourceNote.pathExtension.lowercased() == "md"
                || sourceNote.pathExtension.lowercased() == "markdown"
        else {
            model.message = language.text(model.isAnonymousDraft
                ? "Save the mind map before using note links or source navigation."
                : "Could not create a linked note from this node.")
            return
        }

        if model.isDirty {
            model.save()
            guard !model.isDirty else { return }
        }

        guard let node = MindMapOutline.nodes(in: model.draft).first(where: { $0.id == nodeID }) else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }
        let title = MindMapOutline.presentation(for: node.title).title
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = sourceNote.deletingLastPathComponent()
        guard !title.isEmpty,
              let filename = WorkspaceFiles.nextAvailableNoteName(basedOn: title, in: folder)
        else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }

        let target = folder.appendingPathComponent(filename).standardizedFileURL
        guard let wikiTarget = WorkspaceFiles.canonicalWikiTarget(for: target, in: root),
              let updated = MindMapOutline.appendWikiLink(
                in: model.draft,
                nodeID: nodeID,
                target: wikiTarget,
                label: title
              )
        else {
            model.message = language.text("Could not create a linked note from this node.")
            return
        }

        let linkedNoteContent = "# \(title)\n\n"
        guard let created = model.newNote(
            named: filename,
            in: folder,
            initialContent: linkedNoteContent,
            activateAfterCreation: false
        ) else { return }

        let sourceBeforeLink = model.draft
        model.draft = updated
        model.save()
        mindMapSelectionLine = nodeID
        guard !model.isDirty else {
            let rolledBack = model.rollbackNewNoteIfUnchanged(
                created,
                expectedContent: linkedNoteContent
            )
            model.draft = sourceBeforeLink
            model.message = rolledBack
                ? language.text("Could not save the link, so the new note was not kept.")
                : language.text("Could not save the link. The new note changed before rollback; review both notes.")
            return
        }
        model.message = "\(language.text("Created linked note")): \(created.deletingPathExtension().lastPathComponent)"
    }

    private func prepareMindMapSectionTarget(nodeID: Int, target: URL) {
        guard let root = model.root else { return }
        let expectedTarget = target.standardizedFileURL
        mindMapSectionTarget = expectedTarget
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = true
        quickOpenFocused = false

        Task { @MainActor in
            let headings = await Task.detached(priority: .userInitiated) {
                WorkspaceFiles.linkableMarkdownHeadings(at: expectedTarget, in: root)
            }.value
            guard mindMapLinkNodeID == nodeID,
                  mindMapLinkSectionMode,
                  mindMapSectionTarget?.standardizedFileURL == expectedTarget else { return }

            loadingMindMapSectionHeadings = false
            guard let headings else {
                model.message = language.text("Could not read headings from this note.")
                return
            }
            model.message = nil
            mindMapSectionHeadings = headings
        }
    }

    private func backToMindMapLinkTargetPicker() {
        mindMapSectionTarget = nil
        mindMapSectionHeadings = []
        loadingMindMapSectionHeadings = false
        quickOpenQuery = ""
        quickOpenIndex = 0
        rebuildQuickOpenMatches()
        Task { @MainActor in
            await Task.yield()
            quickOpenFocused = true
        }
    }

    private func createNoteFromPDFCapture() {
        guard pdfCaptureTask == nil,
              let capture = pdfCaptureRequest,
              let created = model.createNoteFromPDFCapture(
                pdf: capture.pdf, page: capture.page,
                commentary: pdfCaptureCommentary,
                selectedText: capture.selectedText, anchor: capture.anchor
              ) else { return }

        closeQuickPicker()
        showingMindMap = false
        showingMindMapSourcePane = false
        compactStudyShowsStudyPane = true
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: created.standardizedFileURL,
            target: .end,
            keepsMindMapVisible: false
        )
        pendingEditorFocus = created
        setReadingMode(.edit, identity: created.path)
    }

    @ViewBuilder
    private var quickOpenSheet: some View {
        if let target = mindMapSectionTarget, let nodeID = mindMapLinkNodeID {
            mindMapSectionPicker(nodeID: nodeID, target: target)
        } else {
            quickOpenFilePicker
        }
    }

    private var quickOpenFilePicker: some View {
        let matches = quickOpenMatches
        let selectedPreview = pdfCapturePreviewText
        let linkingMindMapNode = mindMapLinkNodeID != nil
        let markdownOnly = pdfCaptureRequest != nil || linkingMindMapNode
        let taskTitle = linkRepairRequest != nil
            ? "Choose replacement file"
            : (linkingMindMapNode
               ? (mindMapLinkSectionMode ? "Link selected node to section" : "Link selected node to note")
               : (pdfCaptureRequest != nil ? "Add PDF page to note" : "Quick Open…"))
        let taskSymbol = linkRepairRequest != nil
            ? "link"
            : (linkingMindMapNode
               ? "link.badge.plus"
               : (pdfCaptureRequest != nil ? "note.text.badge.plus" : "magnifyingglass"))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(language.text(taskTitle), systemImage: taskSymbol)
                    .font(.headline)
                if let capture = pdfCaptureRequest {
                    Text("· \(capture.page)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Text(NotesGeometry.workspaceTitle(model.root, language: language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, pdfCaptureRequest == nil ? 4 : 0)

            if pdfCaptureRequest != nil {
                HStack(spacing: 10) {
                    if pdfCaptureTask != nil {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(language.text("Saving"))
                            .accessibilityIdentifier("pks-pdf-capture-saving")
                    }
                    Spacer()
                    if let studyNote = model.selected, model.externalBody == nil {
                        Button(language.text("Add to Study Note")) {
                            savePDFCapture(to: studyNote)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help(studyNote.deletingPathExtension().lastPathComponent)
                        .disabled(pdfCaptureTask != nil)
                        .accessibilityIdentifier("pks-pdf-capture-current-note")
                    }
                    Button(language.text("New note from this page")) {
                        createNoteFromPDFCapture()
                    }
                    .buttonStyle(.borderless)
                    .disabled(pdfCaptureTask != nil)
                    .accessibilityIdentifier("pks-pdf-capture-new-note")
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, selectedPreview == nil ? 8 : 6)

                if let selectedPreview {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "quote.opening")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                        Text(selectedPreview)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(language.text("Selected PDF text"))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }

                if pdfCaptureRequest?.selectionWasUnanchored == true {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(language.text(AppLanguage.pdfPageOnlySelectionWarningKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("pks-pdf-capture-selection-warning")
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }

                TextField(
                    language.text("Your note…"),
                    text: $pdfCaptureCommentary,
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
                .lineLimit(2...4)
                .focused($pdfCaptureCommentaryFocused)
                .accessibilityLabel(language.text("Your note"))
                .accessibilityIdentifier("pks-pdf-capture-commentary")
                .disabled(pdfCaptureTask != nil)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
                    .frame(width: NotesGeometry.treeIconWidth)
                    .foregroundStyle(.secondary)
                TextField(
                    language.text(markdownOnly ? "Search Markdown notes…" : "Search files…"),
                    text: $quickOpenQuery
                )
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($quickOpenFocused)
                    .onSubmit {
                        guard !matches.isEmpty else { return }
                        openQuickMatch(matches[min(quickOpenIndex, matches.count - 1)])
                    }
                    .onKeyPress(.downArrow) {
                        quickOpenIndex = min(quickOpenIndex + 1, max(0, matches.count - 1))
                        if matches.indices.contains(quickOpenIndex) {
                            model.prefetchFile(matches[quickOpenIndex].url)
                        }
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        quickOpenIndex = max(0, quickOpenIndex - 1)
                        if matches.indices.contains(quickOpenIndex) {
                            model.prefetchFile(matches[quickOpenIndex].url)
                        }
                        return .handled
                    }
                    .accessibilityIdentifier("pks-quick-open-input")
                Button {
                    closeQuickPicker()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                .help(language.text("Cancel (Esc)"))
                .disabled(pdfCaptureTask != nil)
                .accessibilityIdentifier("pks-quick-open-cancel")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            Divider()
                .opacity(0.45)
                .padding(.horizontal, 20)
            if matches.isEmpty {
                VStack(spacing: 10) {
                    if model.indexingFiles {
                        ProgressView()
                            .controlSize(.small)
                        Text(language.text("Scanning files…"))
                    } else {
                        Text(language.text(
                            linkingMindMapNode
                                ? (quickOpenQuery.isEmpty
                                   ? (mindMapLinkSectionMode
                                      ? "Choose a Markdown note to link a section."
                                      : "Choose a Markdown note to link this node.")
                                   : "No Markdown notes match your search.")
                                : (pdfCaptureRequest != nil
                                   ? (quickOpenQuery.isEmpty
                                      ? "Choose a Markdown note for this PDF page."
                                      : "No Markdown notes match your search.")
                                   : (linkRepairRequest != nil
                                      ? (quickOpenQuery.isEmpty
                                         ? "Choose a replacement Markdown or PDF file."
                                         : "No Markdown or PDF files match your search.")
                                      : (quickOpenQuery.isEmpty
                                         ? "Type a name to find a note in the current workspace."
                                         : "No files match your search.")))
                        ))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches.indices, id: \.self) { i in
                                let item = matches[i]
                                Button {
                                    openQuickMatch(item)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: item.iconName)
                                            .font(.system(size: NotesGeometry.symbolSize))
                                            .foregroundStyle(.secondary)
                                            .frame(width: NotesGeometry.treeIconWidth)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.name)
                                                .font(.system(
                                                    size: 14,
                                                    weight: i == quickOpenIndex ? .semibold : .regular
                                                ))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(NoteTreePresentation.quickOpenFolder(for: item.url, in: model.root))
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .help(NoteTreePresentation.quickOpenFolder(for: item.url, in: model.root))
                                        }
                                        Spacer()
                                        if i == quickOpenIndex {
                                            Image(systemName: "return")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        i == quickOpenIndex
                                            ? theme.linkColor.opacity(0.12)
                                            : (quickOpenHoveredID == item.id
                                               ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                               : .clear),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(pdfCaptureTask != nil)
                                .onHover { hovering in
                                    if hovering {
                                        quickOpenHoveredID = item.id
                                        model.prefetchFile(item.url)
                                    } else if quickOpenHoveredID == item.id {
                                        quickOpenHoveredID = nil
                                    }
                                }
                                .id(i)
                                .accessibilityIdentifier("pks-quick-open-\(item.id)")
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: quickOpenQuery) { _, _ in
                        guard !matches.isEmpty else { return }
                        // Query changes should reveal the best-ranked result at the
                        // top. Keyboard navigation below still recenters deliberately.
                        proxy.scrollTo(0, anchor: .top)
                    }
                    .onChange(of: quickOpenIndex) { _, index in
                        guard matches.indices.contains(index) else { return }
                        if index == 0 {
                            proxy.scrollTo(index, anchor: .top)
                        } else {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                proxy.scrollTo(index, anchor: .center)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)
            HStack(spacing: 12) {
                Text("↑↓ " + language.text("Select"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("↩ " + language.text("Open"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("Esc " + language.text("Cancel"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if !matches.isEmpty {
                    Text("\(matches.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 28)
        }
        .frame(
            width: 560,
            height: min(
                620,
                470
                    + (pdfCaptureRequest == nil ? 0 : (selectedPreview == nil ? 104 : 148))
                    + (linkingMindMapNode ? 44 : 0)
            )
        )
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: matches.isEmpty)
        .onChange(of: quickOpenQuery) { _, _ in
            quickOpenIndex = 0
            quickOpenHoveredID = nil
        }
        .onAppear {
            if pdfCaptureRequest != nil {
                pdfCaptureCommentaryFocused = true
            } else {
                quickOpenFocused = true
            }
        }
    }

    private func mindMapSectionPicker(nodeID: Int, target: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    backToMindMapLinkTargetPicker()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .help(language.text("Back"))

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("Link Section"))
                        .font(.subheadline.weight(.semibold))
                    Text(target.deletingPathExtension().lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    closeQuickPicker()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: NotesGeometry.toolbarTarget, height: NotesGeometry.toolbarTarget)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.45)

            if loadingMindMapSectionHeadings {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(language.text("Reading headings…"))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if mindMapSectionHeadings.isEmpty {
                VStack(spacing: 12) {
                    Text(language.text("This note has no unique headings to link."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(language.text("Link Whole Note Instead")) {
                        connectMindMapNode(nodeID, to: target)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(mindMapSectionHeadings) { heading in
                            Button {
                                connectMindMapNode(nodeID, to: target, heading: heading.title)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "number")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: NotesGeometry.treeIconWidth)
                                    Text(heading.title)
                                        .font(.system(size: 14))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("H\(heading.level)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.leading, CGFloat(max(0, heading.level - 1)) * 10)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("pks-mind-map-section-\(heading.id)")
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(
            width: 560,
            height: min(560, max(230, CGFloat(max(1, mindMapSectionHeadings.count)) * 44 + 92))
        )
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func fileTreeRow(_ row: NoteTreePresentation.Row) -> some View {
                        let isSelected = model.selected == row.item.url
                            || model.previewPDF == row.item.url
                            || model.previewImage == row.item.url
                        return Group {
                            if !row.item.isFolder {
                                fileTreeDocumentRow(row, isSelected: isSelected)
                            } else {
                                HStack(spacing: 0) {
                            // Both folders and documents reserve the same disclosure column.
                            if row.item.isFolder {
                                Button {
                                    treeCursorPath = row.id
                                    treeFocused = true
                                    toggleFolder(row.item.url)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .rotationEffect(.degrees(expandedFolderPaths.contains(row.item.id) ? 90 : 0))
                                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: expandedFolderPaths.contains(row.item.id))
                                        .frame(width: NotesGeometry.disclosureWidth,
                                               height: NotesGeometry.treeRowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(language.text(expandedFolderPaths.contains(row.item.id)
                                      ? "Collapse folder" : "Expand folder"))
                                .accessibilityLabel(
                                    language.text(expandedFolderPaths.contains(row.item.id) ? "Collapse" : "Expand")
                                    + " " + row.item.name
                                )
                            } else {
                                Color.clear.frame(width: NotesGeometry.disclosureWidth,
                                                  height: NotesGeometry.treeRowHeight)
                            }

                            if model.fileOperationInProgress?.standardizedFileURL == row.item.url.standardizedFileURL {
                                ProgressView()
                                    .controlSize(.mini)
                                    .frame(width: NotesGeometry.treeIconWidth,
                                           height: NotesGeometry.treeRowHeight)
                                    .accessibilityLabel(language.text("Updating files…"))
                            } else if model.loadingNote && model.requestedNote?.standardizedFileURL == row.item.url.standardizedFileURL {
                                ProgressView()
                                    .controlSize(.mini)
                                    .frame(width: NotesGeometry.treeIconWidth,
                                           height: NotesGeometry.treeRowHeight)
                                    .accessibilityLabel(language.text("Opening note…"))
                            } else {
                                Group {
                                    if row.item.isFolder {
                                        Image(systemName: row.item.iconName)
                                            .font(.system(
                                                size: NotesGeometry.treeSymbolOpticalSize(row.item.iconName),
                                                weight: .medium
                                            ))
                                            .symbolRenderingMode(.monochrome)
                                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    } else {
                                        Image(systemName: row.item.iconName)
                                            .font(.system(
                                                size: NotesGeometry.treeSymbolOpticalSize(row.item.iconName),
                                                weight: .medium
                                            ))
                                            .symbolRenderingMode(.monochrome)
                                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                            .draggable(row.item.url)
                                            }
                                }
                                .frame(width: NotesGeometry.treeIconWidth,
                                       height: NotesGeometry.treeRowHeight)
                            }

                            if row.item.isFolder {
                                Text(row.item.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineLimit(1)
                                    .frame(height: NotesGeometry.treeRowHeight)
                                    .padding(.leading, NotesGeometry.treeTextGap)
                                    .contentShape(Rectangle())
                                    .draggable(row.item.url)
                                    .dropDestination(for: URL.self) { urls, _ in
                                        guard model.fileOperationInProgress == nil,
                                              let source = urls.first?.standardizedFileURL,
                                              model.canManage(source),
                                              source != row.item.url else { return false }
                                        Task { @MainActor in
                                            let moved = await model.moveItem(source, to: row.item.url)
                                            if moved != nil {
                                                expandedFolderPaths.insert(row.item.url.path)
                                            }
                                            fileDropTargetPath = nil
                                        }
                                        return true
                                    } isTargeted: { targeted in
                                        fileDropTargetPath = targeted ? row.id : nil
                                    }
                                    .onTapGesture(count: 2) {
                                        treeCursorPath = row.id
                                        treeFocused = true
                                        toggleFolder(row.item.url)
                                    }
                                    .simultaneousGesture(TapGesture(count: 1).onEnded {
                                        treeCursorPath = row.id
                                        treeFocused = true
                                    })
                                    .help(language.text("Double-click to expand or collapse"))
                                    .accessibilityHint(language.text("Activate to expand or collapse"))
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityValue(language.text(
                                        expandedFolderPaths.contains(row.item.url.path) ? "Expanded" : "Collapsed"
                                    ))
                                    .accessibilityAction(.default) {
                                        toggleFolder(row.item.url)
                                    }
                                Button {
                                        beginNewNote(in: row.item.url)
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22, height: 22)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.trailing, 4)
                                    .help(language.text("New Note Here"))
                                    .accessibilityLabel(language.text("New Note Here"))
                                    .opacity(
                                        hoveredTreeRowPath == row.id
                                            || (treeFocused && treeCursorPath == row.id) ? 1 : 0
                                    )
                                    .allowsHitTesting(
                                        hoveredTreeRowPath == row.id
                                            || (treeFocused && treeCursorPath == row.id)
                                    )
                            } else {
                                Button {
                                    treeCursorPath = row.id
                                    model.openFile(row.item.url)
                                } label: {
                                    Text(row.item.name)
                                        .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .lineLimit(1)
                                        .frame(height: NotesGeometry.treeRowHeight)
                                        .padding(.leading, NotesGeometry.treeTextGap)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("pks-note-\(row.item.name)")
                            }
                        }
                        }
                    }
                        .padding(.leading, CGFloat(row.depth) * NotesGeometry.treeIndent)
                        .background(
                            isSelected
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.11)
                                : fileDropTargetPath == row.id
                                    ? theme.linkColor.opacity(0.12)
                                    : treeFocused && treeCursorPath == row.id
                                        ? Color.accentColor.opacity(0.075)
                                        : hoveredTreeRowPath == row.id
                                            ? Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035)
                                            : .clear,
                            in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                        )
                        .overlay {
                            if row.item.isFolder && fileDropTargetPath == row.id {
                                RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                                    .stroke(theme.linkColor.opacity(0.75), lineWidth: 1.5)
                                    .allowsHitTesting(false)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            if hovering {
                                hoveredTreeRowPath = row.id
                            } else if hoveredTreeRowPath == row.id {
                                hoveredTreeRowPath = nil
                            }
                        }
                        .pointingHandCursor()
                        .contextMenu {
                            fileActions(
                                row.item.url,
                                knownIsFolder: row.item.isFolder,
                                knownCanManage: true
                            )
                        }
                        .help(row.item.url.path)
                        .id(row.id)
                        .accessibilityIdentifier(row.item.isFolder ? "pks-folder-\(row.item.name)" : row.item.id)
    }

    private func fileTreeDocumentRow(_ row: NoteTreePresentation.Row, isSelected: Bool) -> some View {
        Button {
            treeCursorPath = row.id
            treeFocused = true
            model.openFile(row.item.url)
        } label: {
            HStack(spacing: 0) {
                Color.clear.frame(width: NotesGeometry.disclosureWidth,
                                  height: NotesGeometry.treeRowHeight)
                if model.fileOperationInProgress?.standardizedFileURL == row.item.url.standardizedFileURL {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: NotesGeometry.treeIconWidth,
                               height: NotesGeometry.treeRowHeight)
                        .accessibilityLabel(language.text("Updating files…"))
                } else if model.loadingNote && model.requestedNote?.standardizedFileURL == row.item.url.standardizedFileURL {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: NotesGeometry.treeIconWidth,
                               height: NotesGeometry.treeRowHeight)
                        .accessibilityLabel(language.text("Opening note…"))
                } else {
                    Image(systemName: row.item.iconName)
                        .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(width: NotesGeometry.treeIconWidth,
                               height: NotesGeometry.treeRowHeight)
                }
                Text(row.item.name)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .frame(height: NotesGeometry.treeRowHeight)
                    .padding(.leading, NotesGeometry.treeTextGap)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(row.item.url)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("pks-note-\(row.item.name)")
    }

    @ViewBuilder
    private var searchResultRows: some View {
                if !model.hits.isEmpty {
                    Section(language.text("Search results")) {
                        ForEach(model.groupedHits) { group in
                            let hit = group.primary
                            let additionalHits = Array(group.hits.dropFirst())
                            let isSelected = hit.localFileURL?.standardizedFileURL
                                == model.selected?.standardizedFileURL
                            let isKeyboardSelected = searchFieldFocused
                                && keyboardSearchResultID == group.id
                            VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 6) {
                                Button {
                                    openSearchResult(hit)
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            Image(systemName: hit.localFileURL != nil ? "doc.text" :
                                                  hit.webURL != nil ? "globe" : "doc.richtext")
                                                .font(.system(size: NotesGeometry.symbolSize))
                                                .frame(width: NotesGeometry.treeIconWidth)
                                                .foregroundStyle(.secondary)
                                            highlighted(hit.title, query: model.query)
                                                .font(.system(size: 12, weight: .medium))
                                                .lineLimit(2)
                                        }
                                        Text(language.text(hit.sourceLabel) + " · " + hit.sourceLocation)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let heading = hit.headingPath, !heading.isEmpty {
                                            Text(heading)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        if let snippet = hit.snippet, !snippet.isEmpty {
                                            highlighted(snippet.replacingOccurrences(of: "\n", with: " "), query: model.query)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(
                                        isSelected
                                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.11)
                                            : (isKeyboardSelected
                                               ? Color.accentColor.opacity(colorScheme == .dark ? 0.11 : 0.065)
                                               : (hoveredSearchHitID == hit.id
                                                  ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                                  : .clear)),
                                        in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(
                                    isSelected || isKeyboardSelected ? .isSelected : []
                                )
                                .accessibilityIdentifier("pks-result-\(hit.documentId)")

                                Menu {
                                    resultActions(hit)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: NotesGeometry.symbolSize))
                                        .frame(width: NotesGeometry.toolbarTarget)
                                        .foregroundStyle(.secondary)
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .frame(width: NotesGeometry.toolbarTarget)
                                .opacity(hoveredSearchHitID == hit.id ? 1 : 0)
                                .allowsHitTesting(hoveredSearchHitID == hit.id)
                                .help(language.text("Source actions"))
                                .accessibilityLabel(language.text("Source actions"))
                            }
                            .onHover { hovering in
                                if hovering {
                                    hoveredSearchHitID = hit.id
                                } else if hoveredSearchHitID == hit.id {
                                    hoveredSearchHitID = nil
                                }
                            }
                            .pointingHandCursor()
                            if !additionalHits.isEmpty {
                                DisclosureGroup(
                                    "\(additionalHits.count) " + language.text(
                                        additionalHits.count == 1 ? "more match" : "more matches"
                                    )
                                ) {
                                    ForEach(Array(additionalHits.enumerated()), id: \.offset) { index, match in
                                        Button {
                                            openSearchResult(match)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(match.headingPath?.isEmpty == false
                                                     ? match.headingPath! : language.text("Match") + " \(index + 2)")
                                                    .font(.caption)
                                                    .fontWeight(.medium)
                                                    .lineLimit(1)
                                                if let snippet = match.snippet, !snippet.isEmpty {
                                                    highlighted(snippet.replacingOccurrences(of: "\n", with: " "),
                                                                query: model.query)
                                                        .font(.caption2)
                                                        .lineLimit(2)
                                                }
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.vertical, 4)
                                        .pointingHandCursor()
                                        .accessibilityIdentifier("pks-match-\(match.id)")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 22)
                            }
                            }
                            .contextMenu { resultActions(hit) }
                            .help(hit.uri)
                            .id(group.id)
                        }
                    }
                } else if model.searching {
                    Text(language.text("Searching…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if model.searchFailed {
                    Text(language.text("Library search unavailable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(language.text("Enter a name or words from a note."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(language.text("No matching files or notes."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
    }

    // The icon rail and file/search surface share one continuous native material;
    // selection is expressed on each control rather than a floating rail container.
    private var workspaceSelector: some View {
        Button {
            searchFieldFocused = false
            showingWorkspaceSwitcher.toggle()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: model.root == nil ? "folder.badge.plus" : "folder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hoveredWorkspaceSelector ? Color.primary : Color.secondary)
                Text(NotesGeometry.workspaceTitle(model.root, language: language))
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.25)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredWorkspaceSelector = $0 }
        .popover(isPresented: $showingWorkspaceSwitcher, arrowEdge: .bottom) {
            WorkspaceSwitcher(
                vaults: model.registeredVaults,
                currentPath: model.root?.resolvingSymlinksInPath().path,
                onOpen: { vault in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        sidebarTab = .notes
                    }
                    if vault.path == model.root?.resolvingSymlinksInPath().path {
                        return true
                    }
                    return model.openRegisteredVault(vault)
                },
                onAdd: {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        sidebarTab = .notes
                    }
                    model.chooseWorkspace()
                },
                onManage: { showingVaultManager = true },
                onReveal: { if let root = model.root { model.revealInFinder(root) } },
                onRefresh: { model.refresh() }
            )
            .environment(\.notesLanguage, language)
        }
        .help("\(language.text("Workspace")): \(NotesGeometry.workspaceTitle(model.root, language: language))")
        .accessibilityLabel("\(language.text("Workspace")): \(NotesGeometry.workspaceTitle(model.root, language: language))")
        .accessibilityIdentifier("pks-workspace-selector")
    }

    private var sidebar: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                VStack(spacing: 5) {
                    railButton(.notes, symbol: "doc.text", title: language.text("Notes"))
                    railButton(.recent, symbol: "clock", title: language.text("Recent"))
                    railButton(.favorites, symbol: "star", title: language.text("Favorites"))
                }
                .padding(.horizontal, 5)
                // Align the first navigation control with the adjacent 48pt title row.
                .padding(.top, 8)
                .padding(.bottom, 7)

                Spacer(minLength: 12)
                Button(action: openQuickPicker) {
                    sidebarRailIcon("folder", hovered: hoveringSidebarQuickOpen)
                }
                .buttonStyle(.plain)
                .onHover { hoveringSidebarQuickOpen = $0 }
                .help(language.text("Quick Open a file in the current workspace") + " (⌘P)")
                .accessibilityLabel(language.text("Quick Open a file in the current workspace"))
                .accessibilityIdentifier("pks-sidebar-quick-open")
                .padding(.bottom, 12)
            }
            .frame(width: 54)
            .frame(maxHeight: .infinity)

            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                .frame(width: 0.5)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    if sidebarTab == .notes {
                        workspaceSelector
                    } else {
                        Text(language.text(sidebarTab == .recent ? "Recent" :
                                           sidebarTab == .favorites ? "Favorites" : "Search"))
                            .font(.system(size: 15, weight: .semibold))
                            .tracking(-0.25)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Menu {
                        Button(language.text("New Note"), systemImage: "square.and.pencil") {
                            beginNewNote()
                        }
                        Button(language.text("New Folder…"), systemImage: "folder.badge.plus") {
                            beginNewFolderInPreferredLocation()
                        }
                        Divider()
                        Button(language.text("New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted") {
                            beginNewMindMap()
                        }
                        Menu(language.text("Import Mind Map"), systemImage: "square.and.arrow.down") {
                            Button(language.text("Import XMind File…")) {
                                importXMindIntoWorkspace()
                            }
                            Button(language.text("Import MindNode Package…")) {
                                importMindNodeIntoWorkspace()
                            }
                            Button(language.text("Import OPML from MindNode…")) {
                                importOPMLIntoWorkspace()
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(hoveringNewItemMenu ? Color.primary : Color.secondary)
                            .frame(width: 28, height: 28)
                            .background(
                                hoveringNewItemMenu
                                    ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                    : .clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    // Reserve the creation target before the flexible workspace title
                    // receives its width. Otherwise long names collapse the + menu.
                    .frame(width: 28, height: 28)
                    .fixedSize()
                    .layoutPriority(2)
                    .onHover { hoveringNewItemMenu = $0 }
                    .help(language.text("Create"))
                    .accessibilityLabel(language.text("Create"))
                    .accessibilityIdentifier("pks-new-item-menu")
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 48)
                .sheet(isPresented: $showingVaultManager) {
                    VaultManagerView(
                        vaults: model.registeredVaults,
                        currentPath: model.root?.standardizedFileURL.path,
                        onOpen: { model.openRegisteredVault($0) },
                        onForget: { model.forgetRegisteredVault($0) }
                    )
                }

                HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                TextField(language.text("Search notes and files…"), text: $model.query)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .focused($searchFieldFocused)
                    .accessibilityIdentifier("pks-search-input")
                    .onSubmit {
                        sidebarTab = .search
                        if !openKeyboardSearchResult() {
                            keyboardSearchResultID = nil
                            model.search()
                        }
                    }
                    .onKeyPress(.downArrow) {
                        guard sidebarTab == .search, !model.groupedHits.isEmpty else {
                            return .ignored
                        }
                        moveSearchResultSelection(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard sidebarTab == .search, !model.groupedHits.isEmpty else {
                            return .ignored
                        }
                        moveSearchResultSelection(by: -1)
                        return .handled
                    }
                    .onChange(of: model.query) { _, _ in
                        keyboardSearchResultID = nil
                    }
                    .onExitCommand {
                        exitKnowledgeSearchField()
                    }
                if !model.query.isEmpty {
                    Button {
                        clearKnowledgeSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("Clear search"))
                    .accessibilityIdentifier("pks-search-clear")
                } else if model.searching {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("⌘⇧F")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 33)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        searchFieldFocused
                            ? Color.accentColor.opacity(0.45)
                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                        lineWidth: searchFieldFocused ? 1 : 0.5
                    )
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 12)
            .padding(.top, 5)
            .padding(.bottom, 9)

            if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(model.searchStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 22)
                    .frame(height: 31)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                    if sidebarTab == .notes && !model.savedDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("Drafts"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                            ForEach(model.savedDrafts) { savedDraft in
                                HStack(spacing: 2) {
                                    Button {
                                        searchFieldFocused = false
                                        guard model.openAnonymousDraft(savedDraft.id) else { return }
                                        showingMindMap = false
                                        setReadingMode(.edit)
                                        focusEditorAtEnd()
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "doc.text")
                                                .foregroundStyle(.secondary)
                                            Text(savedDraft.title == "Untitled"
                                                 ? language.text("Untitled")
                                                 : savedDraft.title)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text(savedDraft.modifiedAt, style: .relative)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                        .font(.system(size: 12))
                                        .padding(.leading, 10)
                                        .padding(.vertical, 7)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityIdentifier("pks-saved-draft-" + savedDraft.id.uuidString)

                                    Button {
                                        draftToDiscard = savedDraft.id
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 26, height: 26)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .opacity(hoveredSavedDraftID == savedDraft.id ? 1 : 0)
                                    .allowsHitTesting(hoveredSavedDraftID == savedDraft.id)
                                    .help(language.text("Discard Draft…"))
                                    .accessibilityLabel(language.text("Discard Draft…"))
                                    .accessibilityIdentifier("pks-discard-draft-" + savedDraft.id.uuidString)
                                }
                                .padding(.trailing, 5)
                                .background(
                                    hoveredSavedDraftID == savedDraft.id
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04)
                                        : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .onHover { hovering in
                                    hoveredSavedDraftID = hovering ? savedDraft.id
                                        : (hoveredSavedDraftID == savedDraft.id ? nil : hoveredSavedDraftID)
                                }
                                .pointingHandCursor()
                                .contextMenu {
                                    Button(language.text("Discard Draft…"), systemImage: "trash", role: .destructive) {
                                        draftToDiscard = savedDraft.id
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    switch sidebarTab {
                    case .search:
                        searchResultRows
                    case .recent:
                        savedNoteRows(model.recentNotes, emptyMessage: language.text("No recent notes yet."))
                    case .favorites:
                        savedNoteRows(model.favoriteNotes, emptyMessage: language.text("No favorite notes yet."))
                    case .notes:
                        Group {
                            if model.loadingFiles {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(language.text("Loading local Markdown…"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            ForEach(visibleTreeRows) { row in
                                fileTreeRow(row)
                            }
                        }
                    }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 16)
                }
                .trackTreeScroll(treeScrollTracking)
                .onDisappear {
                    guard let root = model.root, let path = treeScrollTracking.currentPath else { return }
                    NoteNavigationStore.setTreeScrollAnchor(URL(fileURLWithPath: path), in: root)
                }
                .onChange(of: keyboardSearchResultID) { _, id in
                    guard sidebarTab == .search, let id else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: treeRevealRequest) { _, path in
                    guard let path else { return }
                    revealTreeRowIfAvailable(path, using: proxy)
                }
                .onChange(of: visibleTreeRows.map(\.id)) { _, ids in
                    if let pending = pendingTreeScrollRestorePath, ids.contains(pending) {
                        treeScrollTracking.restore(pending)
                        pendingTreeScrollRestorePath = nil
                    }
                    guard let path = treeRevealRequest else { return }
                    revealTreeRowIfAvailable(path, using: proxy)
                }
                .onChange(of: treeCursorPath) { _, path in
                    guard let pending = treeRevealRequest, pending != path else { return }
                    treeRevealRequest = nil
                }
                .focusable(sidebarTab == .notes)
                // The row highlight already conveys keyboard focus. Avoid
                // a second large blue rectangle around the entire file tree.
                .focusEffectDisabled()
                .focused($treeFocused)
                .onMoveCommand { direction in
                    guard sidebarTab == .notes else { return }
                    let mapped: NoteTreePresentation.Direction
                    switch direction {
                    case .up: mapped = .up
                    case .down: mapped = .down
                    case .left: mapped = .left
                    case .right: mapped = .right
                    default: return
                    }
                    let rows = visibleTreeRows
                    if let next = NoteTreePresentation.navigate(mapped, rows: rows,
                                                               focusedPath: treeCursorPath ?? model.selected?.path,
                                                               expandedPaths: expandedFolderPaths) {
                        treeCursorPath = next.path
                        expandedFolderPaths = next.expanded
                        if let item = rows.first(where: { $0.id == next.path })?.item,
                           item.isMarkdown || item.isPDF {
                            model.prefetchFile(item.url)
                        }
                        // Scroll after folder expansion yields its visible rows.
                        Task { @MainActor in
                            await Task.yield()
                            treeRevealRequest = next.path
                        }
                    }
                }
                .onKeyPress(keys: [.delete]) { key in
                    guard sidebarTab == .notes, treeFocused, key.modifiers.contains(.command),
                          let item = visibleTreeRows.first(where: { $0.id == treeCursorPath })?.item
                    else { return .ignored }
                    requestMoveToTrash(item.url)
                    return .handled
                }
                .onKeyPress(.return) {
                    guard sidebarTab == .notes, treeFocused else { return .ignored }
                    let rows = visibleTreeRows
                    guard let item = rows.first(where: { $0.id == treeCursorPath })?.item else {
                        return .ignored
                    }
                    if item.isFolder { toggleFolder(item.url) }
                    else { model.openFile(item.url) }
                    return .handled
                }
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(NotesGeometry.workbenchColor)
    }

    private func sidebarRailIcon(_ symbol: String, selected: Bool = false, hovered: Bool) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: NotesGeometry.railSymbolOpticalSize(symbol), weight: .medium))
            .foregroundStyle(NotesGeometry.railSymbolTint(selected: selected, hovered: hovered))
            .frame(width: 36, height: 36)
            .background(
                selected
                    ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.085)
                    : (hovered ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05) : .clear),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .contentShape(Rectangle())
    }

    private func railButton(_ tab: SidebarTab, symbol: String, title: String) -> some View {
        let selected = sidebarTab == tab
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { sidebarTab = tab }
            if tab == .search {
                searchFieldFocused = true
            } else {
                keyboardSearchResultID = nil
                if !model.query.isEmpty {
                    model.query = ""
                    model.search()
                }
                if searchFieldFocused {
                    searchFieldFocused = false
                }
            }
        } label: {
            sidebarRailIcon(symbol, selected: selected, hovered: hoveredRailTab == tab)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredRailTab = tab
            } else if hoveredRailTab == tab {
                hoveredRailTab = nil
            }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier("pks-sidebar-\(tab.rawValue.lowercased())")
    }

    private func revealTreeRowIfAvailable(_ path: String, using proxy: ScrollViewProxy) {
        guard visibleTreeRows.contains(where: { $0.id == path }) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            proxy.scrollTo(path, anchor: .center)
        }
        treeRevealRequest = nil
    }

    private func toggleFolder(_ url: URL) {
        if expandedFolderPaths.insert(url.path).inserted {
            model.loadExpandedFolder(url)
        } else {
            expandedFolderPaths.remove(url.path)
            // Keep keyboard focus visible when collapsing a parent folder.
            if let focused = treeCursorPath, focused.hasPrefix(url.path + "/") {
                treeCursorPath = url.path
            }
        }
    }

    private func highlighted(_ value: String, query: String) -> Text {
        MatchHighlighter.pieces(in: value, query: query).reduce(Text("")) { result, piece in
            result + (piece.matched
                      ? Text(piece.text).bold().foregroundColor(.accentColor)
                      : Text(piece.text))
        }
    }

    @ViewBuilder
    private func fileActions(
        _ url: URL,
        includesOpenInLeafspanAction: Bool = true,
        knownIsFolder: Bool? = nil,
        knownCanManage: Bool? = nil
    ) -> some View {
        let isFolder = knownIsFolder
            ?? ((try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                && !WorkspaceFiles.isOpaqueDocumentPackage(url))
        // Menu rendering runs as part of SwiftUI view updates. Keep presentation
        // eligibility lexical and cheap; every mutating action revalidates with
        // NotesModel.canManage immediately before touching the filesystem.
        let canManage = knownCanManage ?? canPresentManageActions(for: url)

        if isFolder {
            Button(language.text("New Note Here"), systemImage: "square.and.pencil") {
                beginNewNote(in: url)
            }
            Button(language.text("New Folder…"), systemImage: "folder.badge.plus") {
                beginNewFolder(in: url)
            }
            Divider()
            Button(language.text("Show in Finder"), systemImage: "folder") {
                model.revealInFinder(url)
            }
            if canManage {
                Divider()
                Button(language.text("Rename…"), systemImage: "pencil") {
                    beginRename(url)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(language.text("Move to Folder…"), systemImage: "folder.badge.gearshape") {
                    chooseDestination(for: url, copying: false)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(language.text("Copy to Folder…"), systemImage: "doc.on.doc") {
                    chooseDestination(for: url, copying: true)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(role: .destructive) {
                    requestMoveToTrash(url)
                } label: {
                    Label(language.text("Move to Trash"), systemImage: "trash")
                }
                .disabled(model.fileOperationInProgress != nil)
            }
        } else {
            if ["mindnode", "xmind"].contains(url.pathExtension.lowercased()) {
                Button(language.text("Import as Editable Mind Map"),
                       systemImage: "point.3.connected.trianglepath.dotted") {
                    importAsEditableMindMap(url)
                }
                Divider()
            }
            if WorkspaceFiles.opensInsideLeafspan(url) {
                if includesOpenInLeafspanAction {
                    Button(language.text("Open in Leafspan"), systemImage: "doc.text.magnifyingglass") {
                        model.openTransientFile(url)
                    }
                }
            } else {
                Button(language.text("Open with Default App"), systemImage: "arrow.up.right.square") {
                    model.openInDefaultApp(url)
                }
            }
            Button(language.text("Show in Finder"), systemImage: "folder") {
                model.revealInFinder(url)
            }
            Button(language.text("Copy Absolute Path"), systemImage: "doc.on.doc") {
                model.copySource(WorkspacePathPresentation.canonicalAbsolutePath(for: url))
            }
            if model.selected == url, model.isDirty {
                Button(language.text("Save Draft Copy"), systemImage: "doc.badge.plus") {
                    model.saveDraftCopy()
                }
                .accessibilityIdentifier("pks-save-draft-copy")
            }
            if let root = model.root,
               ["md", "markdown"].contains(url.pathExtension.lowercased()),
               WorkspaceFiles.contains(url, in: root) {
                Button(
                    language.text(model.favoriteNotes.contains(url.standardizedFileURL)
                        ? "Remove from Favorites" : "Add to Favorites"),
                    systemImage: model.favoriteNotes.contains(url.standardizedFileURL) ? "star.slash" : "star"
                ) {
                    model.toggleFavorite(url)
                }
            }
            if canManage {
                Divider()
                Button(language.text("Rename…"), systemImage: "pencil") {
                    beginRename(url)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(language.text("Move to Folder…"), systemImage: "folder.badge.gearshape") {
                    chooseDestination(for: url, copying: false)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(language.text("Copy to Folder…"), systemImage: "doc.on.doc") {
                    chooseDestination(for: url, copying: true)
                }
                .disabled(model.fileOperationInProgress != nil)
                Button(role: .destructive) {
                    requestMoveToTrash(url)
                } label: {
                    Label(language.text("Move to Trash"), systemImage: "trash")
                }
                .disabled(model.fileOperationInProgress != nil)
            }
        }
    }

    private func canPresentManageActions(for item: URL) -> Bool {
        guard let root = model.root else { return false }
        let rootPath = root.standardizedFileURL.path
        let path = item.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix)
    }

    @ViewBuilder
    private func resultActions(_ hit: SearchHit) -> some View {
        if let file = hit.localFileURL {
            // SearchHit is a document/chunk result. Local sources resolve to files,
            // never directory navigation rows, so avoid synchronous metadata I/O.
            fileActions(file, knownIsFolder: false)
        } else if let link = hit.webURL {
            Button(language.text("Open Source in Browser"), systemImage: "globe") {
                model.openSourceLink(link)
            }
            Button(language.text("Copy Source Link"), systemImage: "link") {
                model.copySource(link.absoluteString)
            }
        } else {
            Button(language.text("Copy Source Identifier"), systemImage: "doc.on.doc") {
                model.copySource(hit.uri)
            }
        }
    }

    private func chooseDestination(for item: URL, copying: Bool) {
        guard model.fileOperationInProgress == nil else {
            model.message = language.text("Another file operation is still in progress.")
            return
        }
        guard let root = model.root else { return }
        let panel = NSOpenPanel()
        panel.title = language.text(copying ? "Copy to Folder" : "Move to Folder")
        panel.message = language.text("Choose a destination inside the current workspace.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = item.deletingLastPathComponent()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard WorkspaceFiles.contains(folder, in: root) || folder.standardizedFileURL == root.standardizedFileURL else {
            model.message = language.text("Choose a destination inside the current workspace.")
            return
        }
        Task { @MainActor in
            if copying {
                _ = await model.copyItem(item, to: folder)
            } else {
                _ = await model.moveItem(item, to: folder)
            }
        }
    }

    private func markdownTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView,
           textView.isEditable, !textView.isFieldEditor {
            return textView
        }
        for subview in view.subviews {
            if let match = markdownTextView(in: subview) { return match }
        }
        return nil
    }

    @MainActor
    private func openDroppedDocumentFiles(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let dropped = urls.first?.standardizedFileURL else {
            model.message = language.resolved == .simplifiedChinese
                ? "一次只能拖入一个文件。"
                : "Drop one file at a time."
            return false
        }
        guard !model.loadingNote, model.fileOperationInProgress == nil else {
            model.message = language.resolved == .simplifiedChinese
                ? "当前文件操作完成后再打开拖入的文件。"
                : "Finish the current file operation before opening a dropped file."
            return false
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dropped.path, isDirectory: &isDirectory) else {
            model.message = language.resolved == .simplifiedChinese
                ? "拖入的文件已不存在。"
                : "The dropped file is no longer available."
            return false
        }
        guard !isDirectory.boolValue else {
            model.message = language.resolved == .simplifiedChinese
                ? "这里不能打开文件夹；请拖入 Markdown、PDF 或图片文件。"
                : "Folders cannot be opened here. Drop a Markdown, PDF, or image file."
            return false
        }
        guard WorkspaceFiles.opensInsideLeafspan(dropped) else {
            model.message = language.resolved == .simplifiedChinese
                ? "此文件类型需由默认 App 打开；请使用文件右键菜单。"
                : "This file type opens with its default app; use the file context menu instead."
            return false
        }
        // Outside-Workspace files are session-only overlays. They do not replace
        // or persist the current Workspace document, so an existing draft can stay put.
        model.openTransientFile(dropped)
        return true
    }

    @MainActor
    private func handleMarkdownDrop(_ providers: [NSItemProvider]) -> Bool {
        let dropScreenPoint = NSEvent.mouseLocation
        let typeIdentifier = PDFCitationPasteboard.type.rawValue
        let citationProvider = providers.first {
            $0.hasItemConformingToTypeIdentifier(typeIdentifier)
        }
        let fileProvider = citationProvider == nil
            ? providers.first { $0.canLoadObject(ofClass: NSURL.self) } : nil
        guard citationProvider != nil || fileProvider != nil,
              let note = model.selected,
              model.externalBody == nil,
              !model.loadingNote,
              let window = PDFCitationDropTarget.window(
                at: dropScreenPoint,
                in: NSApp.orderedWindows
              ),
              let textView = PDFCitationDropTarget.editableTextView(
                at: dropScreenPoint,
                in: window
              ),
              let target = PDFCitationDropTarget(
                screenPoint: dropScreenPoint,
                note: note,
                draftRevision: model.draftRevision,
                textView: textView
              ) else { return false }

        // Snapshot editor, note revision and insertion caret before asynchronous
        // provider loading. Never insert into a different note or stale draft.
        if let citationProvider {
            citationProvider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                guard let citation = PDFCitationPasteboard.markdown(from: item) else {
                    Task { @MainActor in
                        model.message = language.text(
                            "Could not read the PDF citation. Try dragging the selection again."
                        )
                    }
                    return
                }
                Task { @MainActor in
                    let canEdit = model.externalBody == nil
                        && !model.loadingNote
                        && !showingMindMap
                        && mode != .read
                    guard canEdit else {
                        model.message = language.text(
                            "Return to the Markdown editor in Edit mode to insert the PDF citation."
                        )
                        return
                    }
                    guard target.insert(
                        citation, currentNote: model.selected,
                        currentDraftRevision: model.draftRevision, canEdit: true
                    ) else {
                        model.message = language.text(
                            "The note or editor changed before the citation was inserted. Drag the PDF selection again."
                        )
                        return
                    }
                }
            }
        } else if let fileProvider {
            fileProvider.loadObject(ofClass: NSURL.self) { item, _ in
                guard let file = item as? URL else {
                    Task { @MainActor in
                        model.message = language.text(
                            "Could not read the dropped file. Try dropping it again."
                        )
                    }
                    return
                }
                Task { @MainActor in
                    guard let root = model.root,
                          let link = WorkspaceFiles.markdownLinkForDrop(for: file, in: root) else {
                        model.message = language.text("Link target not available in this workspace.")
                        return
                    }
                    let canEdit = model.externalBody == nil
                        && !model.loadingNote
                        && !showingMindMap
                        && mode != .read
                    guard canEdit else {
                        model.message = language.text(
                            "Return to the Markdown editor in Edit mode to insert the file link."
                        )
                        return
                    }
                    guard target.insert(
                        link, currentNote: model.selected,
                        currentDraftRevision: model.draftRevision, canEdit: true,
                        asFileLink: true
                    ) else {
                        model.message = language.text(
                            "The note or editor changed before the file link was inserted. Drop the file again."
                        )
                        return
                    }
                }
            }
        }
        return true
    }

    /// A newly mounted/reloaded TextEditor must not inherit undo operations
    /// recorded while its visible string represented another draft/view state.
    private func resetNativeEditorUndoBaseline() {
        // Capture the current document before waiting for SwiftUI to mount NSTextView.
        // A fast first edit or note switch invalidates the pending undo reset.
        guard let note = model.selected, !model.loadingNote else { return }
        let revision = model.draftRevision
        let text = model.draft
        Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, model.selected == note, !model.loadingNote,
                  let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }
            NotesGeometry.configureMarkdownEditorTextView(textView)
            MarkdownNativeCommand.resetUndoBaselineIfUnchanged(
                in: textView, expectedText: text, currentText: model.draft,
                expectedRevision: revision, currentRevision: model.draftRevision
            )
        }
    }

    private func insertPDFCitationAtCursor() {
        guard let pdf = model.previewPDF, let root = model.root,
              model.selected != nil, model.externalBody == nil, !model.loadingNote,
              !showingMindMap, mode == .edit,
              loadedPDFURL?.standardizedFileURL == pdf.standardizedFileURL else {
            model.message = language.text("Open the study note in Edit mode first.")
            return
        }
        guard let textView = MarkdownNativeCommand.activeTextView(),
              textView.string == model.draft,
              let citation = pdfReaderController.selectedCitationForDrag(pdf: pdf, root: root) else {
            model.message = language.text("Select PDF text and place the note cursor without selecting text.")
            return
        }
        guard PDFCitationDropTarget.insertAtCaret(citation, in: textView) else {
            model.message = language.text("Select PDF text and place the note cursor without selecting text.")
            return
        }
    }

    private func handlePaste() {
        guard model.selected != nil,
              model.externalBody == nil,
              let textView = MarkdownNativeCommand.activeTextView() else {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }

        let pasteboard = NSPasteboard.general
        let hasImage = pasteboard.data(forType: .png) != nil
            || pasteboard.data(forType: .tiff) != nil
            || NSImage(pasteboard: pasteboard) != nil
        guard hasImage else {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            return
        }
        insertClipboardImage(into: textView)
    }

    private func pasteImageFromClipboard() {
        guard model.selected != nil,
              model.externalBody == nil,
              let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }

        let pasteboard = NSPasteboard.general
        let hasImage = pasteboard.data(forType: .png) != nil
            || pasteboard.data(forType: .tiff) != nil
            || NSImage(pasteboard: pasteboard) != nil
        guard hasImage else {
            model.message = language.text("Copy an image to the clipboard first.")
            return
        }
        insertClipboardImage(into: textView)
    }

    private func chooseImageFile() {
        guard model.selected != nil,
              model.externalBody == nil,
              let window = NSApp.keyWindow,
              let textView = markdownTextView(in: window.contentView),
              !textView.hasMarkedText() else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = language.text("Insert")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let markdown = model.importImage(from: url) else {
            model.message = language.text("Could not import the selected image into this notes workspace.")
            return
        }
        window.makeFirstResponder(textView)
        editorFocused = true
        _ = MarkdownNativeCommand.replaceSelection(markdown, in: textView)
    }

    private func insertClipboardImage(into textView: NSTextView) {
        // Image insertion is also a Markdown mutation; leave active IME composition intact.
        guard !textView.hasMarkedText() else { return }
        guard let markdown = model.importClipboardImage() else {
            model.message = language.text("Could not save the pasted image inside this notes workspace.")
            return
        }
        textView.window?.makeFirstResponder(textView)
        editorFocused = true
        _ = MarkdownNativeCommand.replaceSelection(markdown, in: textView)
    }

    private func jumpToOutlineHeading(_ heading: MarkdownOutlineHeading) {
        guard let targetNote = model.selected?.standardizedFileURL,
              MarkdownOutline.currentUTF16Offset(for: heading, in: model.draft) != nil else {
            showingOutline = false
            outlineHeadings = []
            return
        }

        // Outline navigation is a locator, not a mode switch. Read scrolls the
        // preview, Edit moves the native text cursor, and Split synchronizes both.
        if mode == .read || mode == .split {
            model.requestMarkdownHeadingNavigation(heading)
        }
        guard mode == .edit || mode == .split else { return }

        // Resolve the owning document window before the sheet dismisses. After
        // dismissal, keyWindow/mainWindow can point at another Leafspan window.
        let documentWindow = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow ?? NSApp.mainWindow
        Task { @MainActor in
            editorFocused = true
            // In Split the editor is already mounted; in Edit it may have just
            // replaced the preview after another navigation action.
            try? await Task.sleep(for: .milliseconds(40))
            guard model.selected?.standardizedFileURL == targetNote,
                  !model.loadingNote, model.externalBody == nil,
                  mode == .edit || mode == .split,
                  let documentWindow,
                  documentWindow.isVisible,
                  let textView = markdownTextView(in: documentWindow.contentView),
                  let location = MarkdownOutline.currentUTF16Offset(
                    for: heading, in: textView.string
                  ) else {
                // Keep the current outline available for retry. A transient
                // responder/window lookup failure must not disable navigation.
                showingOutline = false
                return
            }
            documentWindow.makeFirstResponder(textView)
            let range = NSRange(
                location: min(max(0, location), (textView.string as NSString).length),
                length: 0
            )
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        }
    }

    @ViewBuilder
    private func savedNoteRows(_ notes: [URL], emptyMessage: String) -> some View {
        if notes.isEmpty {
            Text(emptyMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
        } else {
            ForEach(notes, id: \.path) { note in
                Button {
                    searchFieldFocused = false
                    model.openFile(note)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: model.favoriteNotes.contains(note.standardizedFileURL) ? "star.fill" : "doc.text")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 12.5, weight: model.selected == note ? .semibold : .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(NoteTreePresentation.quickOpenFolder(for: note, in: model.root))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(model.selected == note
                                ? Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.075)
                                : (hoveredSavedNotePath == note.path
                                   ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                   : .clear),
                                in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.selected == note ? .isSelected : [])
                .onHover { hovering in
                    if hovering {
                        hoveredSavedNotePath = note.path
                        model.prefetchFile(note)
                    } else if hoveredSavedNotePath == note.path {
                        hoveredSavedNotePath = nil
                    }
                }
                .pointingHandCursor()
                .contextMenu {
                    fileActions(
                        note,
                        knownIsFolder: false,
                        knownCanManage: true
                    )
                }
                .accessibilityIdentifier("pks-saved-note-\(note.lastPathComponent)")
            }
        }
    }

    @ViewBuilder
    private func relationshipSectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 5)
    }

    @ViewBuilder
    private func relationshipEmpty(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
    }

    @ViewBuilder
    private func relationshipButton(
        title: String,
        detail: String,
        symbol: String,
        hoverActionTitle: String? = nil,
        interactionHint: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        RelationshipRowButton(
            title: title,
            detail: detail,
            symbol: symbol,
            hoverActionTitle: hoverActionTitle,
            interactionHint: interactionHint,
            action: action
        )
    }


    private var relationshipsPanel: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if model.previewPDF == nil && !outlineHeadings.isEmpty {
                        auxiliaryInspectorSwitcher
                    } else {
                        Text(language.text("Relationships")).font(.headline)
                    }
                    Spacer()
                    if model.loadingBacklinks || model.loadingRelated {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        showingBacklinks = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(language.text("Close"))
                }
                .padding(.horizontal, 14)
                .frame(height: NotesGeometry.auxiliaryPanelHeaderHeight)

                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                    .frame(height: 0.5)
                    .padding(.bottom, 4)

                Label(model.title, systemImage: "doc.text")
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                if model.previewPDF == nil {
                    relationshipSectionTitle(language.text("Links from this note"))
                    if outgoingLinkPresentations.isEmpty {
                        relationshipEmpty(language.text("No links from this note."))
                    } else {
                        ForEach(Array(outgoingLinkPresentations.enumerated()), id: \.offset) { _, presentation in
                            let link = presentation.link
                            relationshipButton(
                                title: MindMapOutline.displayMarkdownLinkLabel(link.label),
                                detail: presentation.detail(language: language),
                                symbol: presentation.kind.symbol,
                                hoverActionTitle: presentation.kind.hoverActionTitle(language: language),
                                interactionHint: presentation.kind.interactionHint(language: language)
                            ) {
                                if presentation.kind == .unavailable {
                                    beginLinkRepair(link.target)
                                } else {
                                    showingBacklinks = false
                                    _ = model.openKnowledgeLink(
                                        link.target,
                                        onUnresolved: { beginLinkRepair(link.target) }
                                    )
                                }
                            }
                            .contextMenu {
                                Button(language.text("Change link target…")) {
                                    beginLinkRepair(link.target)
                                }
                            }
                        }
                    }
                    Color.clear.frame(height: 10)
                }

                relationshipSectionTitle(language.text(model.previewPDF == nil
                                                      ? "Notes linking here"
                                                      : "Linked Notes"))
                if model.loadingBacklinks {
                    relationshipEmpty(language.text(model.previewPDF == nil
                                                    ? "Finding notes that link here…"
                                                    : "Finding notes linked to this PDF…"))
                } else if model.backlinks.isEmpty {
                    relationshipEmpty(language.text(model.backlinkSkippedCloudFiles > 0
                                                    ? "No local backlinks found yet."
                                                    : (model.previewPDF == nil
                                                        ? "No backlinks in this workspace."
                                                        : "No notes link to this PDF yet.")))
                } else {
                    ForEach(model.backlinks) { backlink in
                        ForEach(backlink.locations) { location in
                            let lineLabel = location.count > 1
                                ? "L\(location.lineIndex + 1) · \(location.count) \(language.text("references"))"
                                : "L\(location.lineIndex + 1)"
                            let detail = location.context.isEmpty
                                ? lineLabel
                                : "\(lineLabel) · \(location.context)"
                            relationshipButton(
                                title: backlink.title,
                                detail: detail,
                                symbol: "arrow.turn.up.left",
                                interactionHint: language.text("Open in Leafspan")
                            ) {
                                openBacklinkLocation(backlink, location: location)
                            }
                        }
                    }
                }
                if model.backlinkSkippedCloudFiles > 0 {
                    relationshipEmpty(String(
                        format: language.text("Cloud-only notes skipped: %d"),
                        model.backlinkSkippedCloudFiles
                    ))
                    Button(language.text("Check up to 6 more cloud notes")) {
                        model.loadMoreCloudBacklinks()
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.loadingBacklinks)
                    .help(language.text("Download a small batch only when requested."))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }

                if model.previewPDF == nil {
                    Divider()
                        .opacity(0.42)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                    relationshipSectionTitle(language.text("Suggested by content"))
                    Text(language.text("Suggestions based on content; not direct links."))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 4)
                    if model.loadingRelated {
                        relationshipEmpty(language.text("Finding related knowledge…"))
                    } else if let error = model.relatedError {
                        relationshipEmpty(language.text(error))
                    } else if model.relatedHits.isEmpty {
                        relationshipEmpty(language.text("No related results."))
                    } else {
                        ForEach(model.relatedHits) { hit in
                            let source = language.text(hit.sourceLabel)
                            let snippet = hit.snippet?.trimmingCharacters(in: .whitespacesAndNewlines)
                            relationshipButton(
                                title: hit.title,
                                detail: snippet.flatMap { $0.isEmpty ? nil : "\(source) · \($0)" }
                                    ?? source,
                                symbol: hit.webURL == nil ? "doc.text.magnifyingglass" : "globe",
                                interactionHint: language.text(
                                    hit.webURL == nil ? "Open in Leafspan" : "Open in browser"
                                )
                            ) {
                                showingBacklinks = false
                                model.openResult(hit)
                        }
                    }
                }
            }
        }
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("pks-relationships-scroll")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var auxiliaryInspectorSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                showingOutline = true
                showingBacklinks = false
            } label: {
                Text(language.text("Outline"))
                    .font(.system(size: 11.5, weight: showingOutline ? .semibold : .medium))
                    .foregroundStyle(showingOutline ? .primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        showingOutline
                            ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(model.previewPDF != nil || outlineHeadings.isEmpty)

            Button {
                if ProAccess.allows(.relationships, unlocked: purchases.unlocked) {
                    showingOutline = false
                    showingBacklinks = true
                    model.loadRelationships()
                } else {
                    showingProUpsell = true
                }
            } label: {
                Text(language.text("Links"))
                    .font(.system(size: 11.5, weight: showingBacklinks ? .semibold : .medium))
                    .foregroundStyle(showingBacklinks ? .primary : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        showingBacklinks
                            ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(2)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private var auxiliaryListPanel: some View {
        Group {
            if showingOutline {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        auxiliaryInspectorSwitcher
                        Spacer()
                        Button {
                            showingOutline = false
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(language.text("Close"))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: NotesGeometry.auxiliaryPanelHeaderHeight)

                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(outlineHeadings) { heading in
                                let indent = CGFloat(max(0, min(heading.level - 1, 4))) * 12
                                Button {
                                    jumpToOutlineHeading(heading)
                                    if auxiliaryListPresentation == "sheet" { showingOutline = false }
                                } label: {
                                    Text(heading.title)
                                        .font(.system(
                                            size: heading.level == 1 ? 13 : 12.5,
                                            weight: heading.level == 1 ? .semibold : (heading.level == 2 ? .medium : .regular)
                                        ))
                                        .foregroundStyle(heading.level <= 2 ? .primary : .secondary)
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.leading, 12 + indent)
                                        .padding(.trailing, 12)
                                        .padding(.vertical, heading.level == 1 ? 8 : 6)
                                        .background(
                                            hoveredOutlineHeadingID == heading.id
                                                ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                                : .clear,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    if hovering {
                                        hoveredOutlineHeadingID = heading.id
                                    } else if hoveredOutlineHeadingID == heading.id {
                                        hoveredOutlineHeadingID = nil
                                    }
                                }
                                .accessibilityIdentifier("pks-outline-heading-\(heading.id)")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .padding(.bottom, 18)
                    }
                    .accessibilityIdentifier("pks-outline-list")
                }
            } else if showingBacklinks {
                relationshipsPanel
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .accessibilityIdentifier("pks-auxiliary-list-panel")
    }

    private var welcomeRecentColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(language.text("Recent"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 10)

            if model.recentNotes.isEmpty {
                Button {
                    beginNewNote()
                } label: {
                    Label(language.text("New Note"), systemImage: "square.and.pencil")
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            } else {
                ForEach(Array(model.recentNotes.prefix(6)), id: \.path) { note in
                    Button {
                        searchFieldFocused = false
                        model.openFile(note)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.deletingPathExtension().lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(NoteTreePresentation.quickOpenFolder(for: note, in: model.root))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    .accessibilityIdentifier("pks-welcome-recent-\(note.lastPathComponent)")
                }
            }
        }
    }

    private var welcomeSecondaryColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !model.favoriteNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text("Favorites"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(Array(model.favoriteNotes.prefix(5)), id: \.path) { note in
                        Button {
                            searchFieldFocused = false
                            model.openFile(note)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(note.deletingPathExtension().lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                    }
                }
            }

            if !model.savedDrafts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text("Drafts"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(Array(model.savedDrafts.prefix(4))) { draft in
                        Button {
                            searchFieldFocused = false
                            guard model.openAnonymousDraft(draft.id) else { return }
                            showingMindMap = false
                            setReadingMode(.edit)
                            focusEditorAtEnd()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(draft.title == "Untitled" ? language.text("Untitled") : draft.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        .contextMenu {
                            Button(language.text("Discard Draft…"), systemImage: "trash", role: .destructive) {
                                draftToDiscard = draft.id
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(language.text("Shortcuts"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 2)
                welcomeShortcutRow("⌘P", label: language.text("Quick Open…"))
                welcomeShortcutRow("⇧⌘F", label: language.text("Search"))
                welcomeShortcutRow("⌘↩", label: language.text("Toggle Edit / Preview"))
                welcomeShortcutRow("⇧⌘O", label: language.text("Document Outline"))
            }
            .padding(12)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.025),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
    }

    private func welcomeShortcutRow(_ shortcut: String, label: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(shortcut)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if model.loadingNote && model.selected == nil && !model.isAnonymousDraft
                && model.previewPDF == nil && model.previewImage == nil
                && model.externalBody == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(language.text("Opening note…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.selected == nil && !model.isAnonymousDraft
                && model.previewPDF == nil && model.previewImage == nil
                && model.externalBody == nil {
                // Responsive reading desk: two columns when space allows, single column when narrow.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("Leafspan")
                            .font(.system(size: 38, weight: .regular, design: .serif))
                            .tracking(-1.0)
                            .foregroundStyle(.primary)
                        if let root = model.root {
                            Text(NotesGeometry.workspaceTitle(root, language: language))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                                    in: Capsule()
                                )
                        }
                    }
                    .padding(.bottom, 20)

                    if model.root == nil {
                        Text(language.text("Open a notes folder"))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 16)
                        Button(language.text("Choose Workspace…")) { model.chooseWorkspace() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                beginNewNote()
                            } label: {
                                Label(language.text("New Note"), systemImage: "square.and.pencil")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)

                            Button {
                                beginNewMindMap()
                            } label: {
                                Label(language.text("New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)

                            Button {
                                openQuickPicker()
                            } label: {
                                Label(language.text("Quick Open…"), systemImage: "folder")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(.primary)
                        .padding(.bottom, 28)

                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 36) {
                                welcomeRecentColumn
                                    .frame(minWidth: 320, maxWidth: .infinity, alignment: .leading)
                                welcomeSecondaryColumn
                                    .frame(width: 236, alignment: .leading)
                            }
                            .frame(minWidth: 600)

                            VStack(alignment: .leading, spacing: 24) {
                                welcomeRecentColumn
                                welcomeSecondaryColumn
                            }
                        }
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 44)
                .padding(.top, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                reader
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let message = model.message {
                HStack(spacing: 9) {
                    Image(systemName: "info.circle")
                    Text(message).font(.caption).lineLimit(2)
                    Spacer()
                    if model.isDirty {
                        if model.isAnonymousDraft {
                            Button(language.text("Save As…")) {
                                _ = model.saveAs()
                            }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("pks-save-anonymous-draft")
                        } else {
                            Button(language.text("Save Draft Copy")) { model.saveDraftCopy() }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("pks-recover-draft")
                        }
                    }
                    Button(language.text("Dismiss")) { model.message = nil }
                        .buttonStyle(.borderless)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)
                }
            }
        }
        .background(theme.canvas)
        .dropDestination(for: URL.self) { urls, _ in
            openDroppedDocumentFiles(urls)
        } isTargeted: { targeted in
            documentFileDropTargeted = targeted
        }
        .overlay(alignment: .top) {
            if documentFileDropTargeted {
                Label(
                    language.resolved == .simplifiedChinese
                        ? (model.isDirty ? "请先保存当前笔记" : "在 Leafspan 中打开")
                        : (model.isDirty ? "Save the current note first" : "Open in Leafspan"),
                    systemImage: model.isDirty ? "exclamationmark.circle" : "arrow.down.doc"
                )
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 10)
                .allowsHitTesting(false)
                .accessibilityIdentifier("pks-document-file-drop-indicator")
            }
        }
        .overlay(alignment: .topTrailing) {
            if let opening = model.openingNoteName, model.selected != nil {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("\(language.text("Opening note…")) \(opening)")
                        .font(.caption)
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(.regularMaterial, in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
                .accessibilityIdentifier("pks-opening-note-indicator")
            }
        }
        .navigationTitle("")
    }

    @ViewBuilder
    private var reader: some View {
        if let transient = model.transientExternalURL {
            if WorkspaceFiles.isSupportedImage(transient) {
                ImageReaderView(url: transient, language: language)
            } else if transient.pathExtension.lowercased() == "pdf" {
                pdfReader(transient)
            } else {
                renderedNote
            }
        } else if let image = model.previewImage {
            ImageReaderView(url: image, language: language)
        } else if let url = model.previewPDF {
            if let note = model.selected, model.externalBody == nil {
                // Never squeeze a PDF into a thin third column beside the sidebar.
                // Small windows show one full-width surface; larger windows provide
                // a balanced, user-resizable PDF + note workspace.
                GeometryReader { geometry in
                    let splitThreshold = NotesGeometry.studySplitThreshold(showingMindMap: showingMindMap)
                    let secondaryMinimumWidth: CGFloat = showingMindMap ? 460 : 340
                    if geometry.size.width >= splitThreshold {
                        HSplitView {
                            pdfReader(url)
                                .accessibilityIdentifier("pks-pdf-pane")
                                .frame(
                                minWidth: 420,
                                idealWidth: geometry.size.width * (showingMindMap ? 0.50 : 0.55)
                            )
                            studyNotePane(note)
                                .frame(
                                    minWidth: secondaryMinimumWidth,
                                    idealWidth: geometry.size.width * (showingMindMap ? 0.50 : 0.45)
                                )
                        }
                    } else {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Picker("", selection: $compactStudyShowsStudyPane) {
                                    Text("PDF").tag(false)
                                    Text(language.text(showingMindMap ? "Mind Map" : "Study Note")).tag(true)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 224)
                                .accessibilityIdentifier("pks-study-compact-picker")
                                Spacer(minLength: 0)
                                Text(compactStudyShowsStudyPane
                                     ? note.deletingPathExtension().lastPathComponent
                                     : url.lastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(compactStudyShowsStudyPane ? note.path : url.path)
                                if compactStudyShowsStudyPane {
                                    if model.autoSavePending {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .accessibilityLabel(language.text("Save"))
                                    }
                                    studyNoteHeaderActions
                                }
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 42)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.025))

                            if compactStudyShowsStudyPane {
                                studyNotePane(note, showsHeader: false)
                            } else {
                                pdfReader(url)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("pks-study-workspace")
            } else {
                pdfReader(url)
            }
        } else if showingMindMap
                    && ProAccess.allows(.mindMap, unlocked: purchases.unlocked)
                    && model.hasActiveMarkdownDocument && model.externalBody == nil {
            if showingMindMapSourcePane {
                HSplitView {
                    mindMapPane
                        .frame(minWidth: 320, idealWidth: 500)
                    mindMapSourcePane
                        .frame(minWidth: 300, idealWidth: 420)
                }
                .accessibilityIdentifier("pks-mind-map-source-workspace")
            } else {
                mindMapPane
                    .accessibilityIdentifier("pks-mind-map-workspace")
            }
        } else if model.externalBody != nil || mode == .read {
            renderedNote
        } else if mode == .edit {
            editor
        } else {
            HSplitView {
                editor
                    .frame(minWidth: 270)
                    .background(theme.canvas)
                    .accessibilityIdentifier("pks-markdown-edit-pane")

                renderedNote
                    .frame(minWidth: 270)
                    .background(theme.canvas)
                    .accessibilityIdentifier("pks-markdown-read-pane")
            }
        }
    }

    private var mindMapPane: some View {
        mindMapCanvas
            .background(theme.canvas)
            .accessibilityIdentifier("pks-mind-map-pane")
    }

    private var mindMapSourcePane: some View {
        editor
            .background(theme.canvas)
            .accessibilityIdentifier("pks-mind-map-source-pane")
    }

    private var mindMapCanvas: some View {
        let sourceIdentity = model.documentIdentity
        return MindMapCanvas(
            source: $model.draft,
            selectedID: $mindMapSelectionLine,
            revision: model.draftRevision,
            validateSource: { expectedRevision, expectedSource in
                model.documentIdentity == sourceIdentity
                    && model.hasActiveMarkdownDocument
                    && model.draftRevision == expectedRevision
                    && model.draft == expectedSource
                    && !model.loadingNote
                    && model.externalBody == nil
            },
            hidesNodeDetails: showingMindMapSourcePane,
            sourcePaneVisible: showingMindMapSourcePane,
            toggleSourcePane: toggleMindMapSourcePane,
            pathBreadcrumb: documentPathPresentation?.breadcrumb,
            pathFullPath: documentPathPresentation?.fullPath,
            activeMarkdownTextView: { markdownTextView(in: NSApp.keyWindow?.contentView) },
            openLink: { target in
                _ = model.openKnowledgeLink(
                    target,
                    onUnresolved: { beginLinkRepair(target) }
                )
            },
            linkForDroppedFile: { file in
                guard let root = model.root else { return nil }
                return WorkspaceFiles.markdownLinkForDrop(for: file, in: root)
            },
            connectNote: { nodeID in beginMindMapLink(nodeID: nodeID) },
            connectSection: { nodeID in beginMindMapLink(nodeID: nodeID, section: true) },
            createLinkedNote: { nodeID in createLinkedNoteFromMindMap(nodeID: nodeID) },
            revealSource: { line in
                if model.isAnonymousDraft {
                    model.message = language.text("Save the mind map before using note links or source navigation.")
                } else {
                    revealMarkdownLine(line)
                }
            }
        )
        .id(model.documentIdentity)
    }

    private func pdfReader(_ url: URL) -> some View {
        NativePDFPreview(
            url: url,
            root: model.transientExternalURL?.standardizedFileURL == url.standardizedFileURL
                ? nil : model.root,
            document: loadedPDFURL?.standardizedFileURL == url.standardizedFileURL
                ? loadedPDFDocument : nil,
            attemptedURL: loadedPDFURL,
            loadFailure: loadedPDFURL?.standardizedFileURL == url.standardizedFileURL
                ? loadedPDFLoadFailure : nil,
            isDownloading: loadedPDFIsDownloading,
            controller: pdfReaderController,
            requestedPage: model.transientExternalURL?.standardizedFileURL == url.standardizedFileURL
                ? nil : model.previewPDFPage,
            requestedAnchor: model.transientExternalURL?.standardizedFileURL == url.standardizedFileURL
                ? nil : model.previewPDFAnchor,
            navigationSequence: model.previewPDFNavigationSequence,
            onAddPageToNote: { page, selectedText, anchor in
                beginPDFCapture(
                    pdf: url,
                    page: page,
                    selectedText: selectedText,
                    anchor: anchor
                )
            },
            onQuoteToCurrentNote: PDFStudyNoteTarget.resolve(
                note: model.selected, pdf: url, root: model.root, externalBody: model.externalBody
            ).map { note in
                { page, selectedText, anchor in
                    guard PDFStudyNoteTarget.resolve(
                        note: model.selected, pdf: url, root: model.root, externalBody: model.externalBody
                    )?.standardizedFileURL == note.standardizedFileURL else { return }
                    let targetNode = showingMindMap ? mindMapSelectionLine : nil
                    Task { @MainActor in
                        let saved = await model.appendPDFReference(
                            pdf: url, page: page, selectedText: selectedText,
                            anchor: anchor, to: note, mindMapNodeID: targetNode
                        )
                        guard saved, model.selected?.standardizedFileURL == note.standardizedFileURL else { return }
                        compactStudyShowsStudyPane = true
                        if targetNode != nil {
                            // The citation is already visible on the selected map
                            // node. Keep the study/map surface rather than switching
                            // to the Markdown editor and losing spatial context.
                            return
                        }
                        pendingMarkdownReveal = MarkdownEditorRevealRequest(
                            note: note.standardizedFileURL,
                            target: .end,
                            keepsMindMapVisible: false
                        )
                        showingMindMap = false
                        compactStudyShowsStudyPane = true
                        setReadingMode(.edit, identity: note.path)
                        Task { @MainActor in
                            await Task.yield()
                            applyPendingMarkdownReveal()
                        }
                    }
                }
            },
            onReload: { model.reloadPreviewPDF() }
        )
        .id(model.previewPDFReloadSequence)
    }

    @ViewBuilder
    private var studyNoteHeaderActions: some View {
        if !showingMindMap {
            Button {
                setReadingMode(mode == .read ? .edit : .read)
                if mode == .edit {
                    Task { @MainActor in editorFocused = true }
                }
            } label: {
                toolbarSymbol(mode == .read ? "square.and.pencil" : "book")
                    .foregroundStyle(hoveringStudyModeToggle ? Color.primary : Color.secondary)
                    .background(
                        hoveringStudyModeToggle
                            ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hoveringStudyModeToggle = $0 }
            .help(language.text(mode == .read ? "Edit" : "Read"))
            .accessibilityLabel(language.text(mode == .read ? "Edit" : "Read"))
            .accessibilityIdentifier("pks-study-note-mode-toggle")
        }

        Button {
            showingMindMap = false
            model.closePDFPreview()
            setReadingMode(.edit)
            Task { @MainActor in editorFocused = true }
        } label: {
            toolbarSymbol("arrow.up.right.square")
                .foregroundStyle(hoveringStudyNoteOnly ? Color.primary : Color.secondary)
                .background(
                    hoveringStudyNoteOnly
                        ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                        : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { hoveringStudyNoteOnly = $0 }
        .help(language.text("Open note only"))
        .accessibilityLabel(language.text("Open note only"))
        .accessibilityIdentifier("pks-study-note-only")
    }

    private func studyNotePane(_ note: URL, showsHeader: Bool = true) -> some View {
        VStack(spacing: 0) {
            if showsHeader {
                HStack(spacing: 8) {
                    Image(systemName: showingMindMap ? "point.3.connected.trianglepath.dotted" : "note.text")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(note.deletingPathExtension().lastPathComponent)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(note.path)
                        .accessibilityLabel(note.deletingPathExtension().lastPathComponent)
                    Spacer(minLength: 8)
                    if model.autoSavePending {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityLabel(language.text("Save"))
                    }
                    studyNoteHeaderActions
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color(nsColor: NotesGeometry.toolbarSurfaceColor))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                        .frame(height: 0.5)
                }
            }
            // The note and map are two views of the same canonical Markdown draft.
            // Preserve the normal read/edit mode whenever the map is not visible.
            if showingMindMap {
                mindMapCanvas
            } else if mode == .read {
                renderedNote
            } else {
                editor
            }
        }
        .background(theme.canvas)
        .accessibilityIdentifier("pks-study-note-pane")
    }

    private var editor: some View {
        GeometryReader { geometry in
            let horizontalInset: CGFloat = geometry.size.width < 560
                ? 20
                : NotesGeometry.documentInset
            VStack(spacing: 0) {
                if showMarkdownToolbar {
                    markdownFormattingToolbar
                }
                TextEditor(text: $model.draft)
                    .focused($editorFocused)
                    .font(.system(size: theme.typography.bodySize + fontAdjustment,
                                  design: theme.typography.design))
                    .lineSpacing(CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9))
                    .foregroundColor(theme.ink)
                    .tint(theme.linkColor)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: theme.typography.pageWidth + widthAdjustment)
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, NotesGeometry.editorContentTopInset(
                        showingFormattingToolbar: showMarkdownToolbar
                    ))
                    .padding(.bottom, NotesGeometry.documentInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.canvas)
                    // Only the blank 20pt page gutter toggles back to Preview.
                    // Double-clicking actual NSTextView text must still select a word.
                    .overlay(alignment: .leading) {
                        Color.clear
                            .frame(width: 20)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { switchReadingMode(to: .read) }
                            .help(language.text("Double-click the margin to preview (⌘Return)"))
                    }
                    // The old draft remains intact until an off-main file load succeeds.
                    .disabled(model.loadingNote)
                    .onDrop(
                        of: [
                            UTType(exportedAs: PDFCitationPasteboard.type.rawValue, conformingTo: .plainText),
                            .url, .fileURL
                        ],
                        isTargeted: nil
                    ) { providers, _ in
                        handleMarkdownDrop(providers)
                    }
                    .accessibilityIdentifier("pks-markdown-editor")
                    .overlay(alignment: .trailing) {
                        // Split has one rail, on its preview side.
                        if mode == .edit, !model.loadingNote {
                            let headings = MarkdownOutline.scrollHeadings(from: outlineHeadings)
                            if !headings.isEmpty {
                                MarkdownEditorScrollOutline(
                                    headings: headings,
                                    activity: editorPositionTracker.outlineActivity,
                                    ink: theme.ink,
                                    onSelect: jumpToOutlineHeading
                                )
                            }
                        }
                    }
                    .onAppear {
                        resetNativeEditorUndoBaseline()
                        scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
                        Task { @MainActor in
                            await Task.yield()
                            applyPendingMarkdownReveal()
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas)
        }
        .onChange(of: model.draftRevision) { _, _ in
            guard pendingMarkdownReveal != nil else { return }
            Task { @MainActor in
                await Task.yield()
                applyPendingMarkdownReveal()
            }
        }
    }

    @ViewBuilder
    private var pdfCitationInsertMenuSection: some View {
        if let pdf = model.previewPDF {
            Divider()
            Button(language.text("Insert PDF Citation at Cursor"), systemImage: "text.quote") {
                NotificationCenter.default.post(name: NotesMenuEvent.insertPDFCitationAtCursor, object: nil)
            }
            .disabled(model.loadingNote || loadedPDFURL?.standardizedFileURL != pdf.standardizedFileURL)
            .accessibilityIdentifier("pks-markdown-insert-pdf-citation")
        }
    }

    private var markdownFormattingToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                markdownCommandButton(
                    "bold", title: "Bold", symbol: "bold",
                    identifier: "pks-markdown-format-bold"
                )
                markdownCommandButton(
                    "italic", title: "Italic", symbol: "italic",
                    identifier: "pks-markdown-format-italic"
                )
                markdownCommandButton(
                    "code", title: "Inline Code", symbol: "chevron.left.forwardslash.chevron.right",
                    identifier: "pks-markdown-format-code"
                )
                markdownCommandButton(
                    "link", title: "Link", symbol: "link",
                    identifier: "pks-markdown-format-link"
                )

                Divider()
                    .frame(height: 14)
                    .padding(.horizontal, 4)

                markdownCommandButton(
                    "bullet", title: "Bullet List", symbol: "list.bullet",
                    identifier: "pks-markdown-format-bullet"
                )
                markdownCommandButton(
                    "task", title: "Task", symbol: "checklist",
                    identifier: "pks-markdown-format-task"
                )
                markdownCommandButton(
                    "quote", title: "Quote", symbol: "text.quote",
                    identifier: "pks-markdown-format-quote"
                )

                Divider()
                    .frame(height: 14)
                    .padding(.horizontal, 4)

                markdownFormatMenu
                markdownInsertMenu
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                markdownCommandButton(
                    "bold", title: "Bold", symbol: "bold",
                    identifier: "pks-markdown-format-bold"
                )
                markdownCommandButton(
                    "italic", title: "Italic", symbol: "italic",
                    identifier: "pks-markdown-format-italic"
                )
                markdownFormatMenu
                markdownInsertMenu
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        .controlSize(.small)
        .padding(.horizontal, NotesGeometry.documentInset)
        .frame(height: NotesGeometry.markdownFormattingToolbarHeight)
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)
        }
        .accessibilityIdentifier("pks-markdown-formatting-toolbar")
    }

    private var markdownFormatMenu: some View {
        Menu {
            Section(language.text("Heading")) {
                Button(language.text("Heading 1")) { applyMarkdownFormatting("h1") }
                Button(language.text("Heading 2")) { applyMarkdownFormatting("h2") }
                Button(language.text("Heading 3")) { applyMarkdownFormatting("h3") }
            }
            Section(language.text("List")) {
                Button(language.text("Bullet List")) { applyMarkdownFormatting("bullet") }
                Button(language.text("Numbered List")) { applyMarkdownFormatting("ordered") }
                Button(language.text("Task")) { applyMarkdownFormatting("task") }
            }
            Divider()
            Button(language.text("Quote")) { applyMarkdownFormatting("quote") }
            Button(language.text("Link")) { applyMarkdownFormatting("link") }
            Button(language.text("Inline Code")) { applyMarkdownFormatting("code") }
            Button(language.text("Code Block")) { applyMarkdownFormatting("codeBlock") }
        } label: {
            HStack(spacing: 4) {
                toolbarSymbol(
                    "textformat",
                    size: NotesGeometry.markdownFormattingSymbolSize,
                    target: NotesGeometry.markdownFormattingToolbarTarget
                )
                Text(language.text("Format"))
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(hoveringFormatMenu ? Color.primary : Color.secondary)
            .padding(.trailing, 6)
            .background(
                hoveringFormatMenu
                    ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                    : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hoveringFormatMenu = $0 }
        .help(language.text("Format"))
        .accessibilityLabel(language.text("Format"))
        .accessibilityIdentifier("pks-markdown-format-compact")
    }

    private var markdownInsertMenu: some View {
        Menu {
            Button(language.text("Insert Table"), systemImage: "tablecells") {
                applyMarkdownFormatting("table")
            }
            Button(language.text("Choose Image…"), systemImage: "photo.on.rectangle") {
                chooseImageFile()
            }
            Button(language.text("Paste Image from Clipboard"), systemImage: "photo") {
                pasteImageFromClipboard()
            }
            pdfCitationInsertMenuSection
        } label: {
            toolbarSymbol(
                "plus",
                size: NotesGeometry.markdownFormattingSymbolSize,
                target: NotesGeometry.markdownFormattingToolbarTarget
            )
            .foregroundStyle(hoveringInsertMenu ? Color.primary : Color.secondary)
            .background(
                hoveringInsertMenu
                    ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                    : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hoveringInsertMenu = $0 }
        .help(language.text("Insert"))
        .accessibilityLabel(language.text("Insert"))
        .accessibilityIdentifier("pks-markdown-format-insert")
    }

    private func markdownCommandButton(
        _ command: String,
        title: String,
        symbol: String,
        identifier: String
    ) -> some View {
        MarkdownToolbarCommandButton(
            title: language.text(title),
            symbol: symbol,
            identifier: identifier
        ) {
            applyMarkdownFormatting(command)
        }
    }

    private func applyMarkdownFormatting(_ command: String) {
        guard let textView = markdownTextView(in: NSApp.keyWindow?.contentView) else { return }
        NSApp.keyWindow?.makeFirstResponder(textView)
        editorFocused = true
        _ = MarkdownNativeCommand.perform(command, in: textView)
    }

    private func toggleMindMapSourcePane() {
        showingMindMapSourcePane.toggle()
        // Keep temporary map presentation out of the per-document reading preference.
        mode = showingMindMapSourcePane ? .edit : modeBeforeMindMap
        if showingMindMapSourcePane {
            scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
        }
    }

    private func toggleRelationships() {
        guard ProAccess.allows(.relationships, unlocked: purchases.unlocked) else {
            showingProUpsell = true
            return
        }
        showingBacklinks.toggle()
        if showingBacklinks { showingOutline = false; model.loadRelationships() }
    }

    private func setMindMapVisible(_ visible: Bool) {
        guard visible != showingMindMap else { return }
        if visible {
            modeBeforeMindMap = mode
            if model.isAnonymousDraft {
                activeAnonymousMindMapID = model.anonymousDraftID
            }
            showingMindMapSourcePane = false
            if let textView = MarkdownNativeCommand.activeTextView()
                ?? markdownTextView(in: NSApp.keyWindow?.contentView) {
                mindMapSelectionLine = MindMapOutline.nodeID(
                    atUTF16Offset: textView.selectedRange().location,
                    in: model.draft
                )
            } else if mindMapSelectionLine == nil {
                mindMapSelectionLine = MindMapOutline.nodes(in: model.draft).first?.id
            }
            showingMindMap = true
            if model.previewPDF != nil {
                compactStudyShowsStudyPane = true
            }
        } else {
            // Closing the map from the toolbar is a presentation toggle, not a
            // request to jump into Markdown source. Restore exactly the mode that
            // was visible before entering the map; explicit node/source actions
            // own line navigation and editor reveals.
            let restoredMode = modeBeforeMindMap
            showingMindMap = false
            showingMindMapSourcePane = false
            activeAnonymousMindMapID = nil
            pendingMarkdownReveal = nil
            mode = restoredMode
            if restoredMode != .read {
                scheduleEditorPositionTracking(expectedIdentity: model.documentIdentity)
            }
            if model.isAnonymousDraft, restoredMode == .edit {
                focusEditorAtEnd()
            }
        }
    }

    private func revealMarkdownLine(_ line: Int) {
        guard MindMapOutline.sourceLineRange(in: model.draft, nodeID: line) != nil else { return }
        revealMarkdownLineIndex(
            line,
            keepMindMapVisible: showingMindMap && model.previewPDF == nil
        )
    }

    private func revealMarkdownLineIndex(_ line: Int, keepMindMapVisible: Bool = false) {
        guard let note = model.selected,
              let range = MarkdownOutline.lineRange(in: model.draft, lineIndex: line) else {
            model.message = language.text("Link target not available in this directory.")
            return
        }
        mindMapSelectionLine = MindMapOutline.nodeID(atUTF16Offset: range.location, in: model.draft)
        pendingMarkdownReveal = MarkdownEditorRevealRequest(
            note: note.standardizedFileURL,
            target: .line(line),
            keepsMindMapVisible: keepMindMapVisible
        )
        if keepMindMapVisible {
            showingMindMapSourcePane = true
        } else {
            showingMindMap = false
            showingMindMapSourcePane = false
            if model.previewPDF != nil {
                // A PDF backlink targets this Markdown line, not the PDF pane.
                compactStudyShowsStudyPane = true
            }
        }
        setReadingMode(.edit)
        Task { @MainActor in
            await Task.yield()
            applyPendingMarkdownReveal()
        }
    }

    @MainActor
    private func applyPendingMarkdownReveal() {
        guard let request = pendingMarkdownReveal else { return }
        guard !model.loadingNote else { return }
        guard let selectedNote = model.selected,
              selectedNote.standardizedFileURL == request.note.standardizedFileURL else {
            pendingMarkdownReveal = nil
            return
        }
        let presentationIsCurrent = request.keepsMindMapVisible
            ? showingMindMap && showingMindMapSourcePane
            : !showingMindMap && mode == .edit
        guard presentationIsCurrent else {
            pendingMarkdownReveal = nil
            return
        }
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let textView = markdownTextView(in: window.contentView),
              textView.window === window,
              textView.string == model.draft else { return }
        guard let range = request.selectionRange(
            in: textView.string,
            selectedNote: selectedNote,
            selectedNodeLine: request.keepsMindMapVisible ? mindMapSelectionLine : nil
        ) else {
            pendingMarkdownReveal = nil
            return
        }
        pendingMarkdownReveal = nil
        editorFocused = true
        window.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }


    private var renderedNote: some View {
        MarkdownPreviewPane(source: model.body, revision: model.bodyRevision,
                            live: mode == .split,
                            identity: model.documentIdentity,
                            theme: theme,
                            fontAdjustment: fontAdjustment,
                            lineAdjustment: lineAdjustment,
                            widthAdjustment: widthAdjustment,
                            onRepairLink: { beginLinkRepair($0) },
                            onDoubleClick: {
                                if mode == .read, model.hasActiveMarkdownDocument, model.externalBody == nil {
                                    switchReadingMode(to: .edit)
                                }
                            },
                            cache: $previewCache)
            // A different note must never briefly display another file's parsed document.
            .id(model.documentIdentity)
    }

}
