import AppKit

enum MarkdownPasteIntent: Equatable {
    case plainText(String)
    case imageOnly
    case systemDefault
}

enum MarkdownPasteboardHelper {
    /// Classify clipboard intent for Markdown editing.
    ///
    /// Non-empty plain text strictly takes precedence over image payloads
    /// because rich-text applications (Word, Pages, Keynote, Excel, WeChat,
    /// Feishu/Lark, browsers, PDF viewers) routinely place both `.string` and
    /// `.tiff`/`.png`/PDF representations on `NSPasteboard`. Image paste only
    /// activates when no non-empty plain text is present.
    static func classify(_ pasteboard: NSPasteboard = .general) -> MarkdownPasteIntent {
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            return .plainText(text)
        }
        if hasImagePayload(pasteboard) {
            return .imageOnly
        }
        return .systemDefault
    }

    static func hasImagePayload(_ pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.data(forType: .png) != nil
            || pasteboard.data(forType: .tiff) != nil
            || NSImage(pasteboard: pasteboard) != nil
    }

    /// Paste plain text directly into an editable Markdown `NSTextView` when
    /// active (optionally wrapping selected text with pasted web URLs), falling
    /// back to AppKit's responder chain so sheets, popovers, Quick Open,
    /// Settings, and field editors never drop `⌘V`.
    @MainActor
    static func performPlainTextPaste(
        _ text: String,
        into textView: NSTextView? = nil,
        smartURLWrapping: Bool = true
    ) {
        if let textView = textView ?? MarkdownNativeCommand.activeTextView() {
            let handled = smartURLWrapping
                ? MarkdownNativeCommand.smartPaste(text, in: textView)
                : MarkdownNativeCommand.replaceSelection(text, in: textView)
            if handled { return }
        }
        if NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil) {
            return
        }
        _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
    }

    /// Explicit `Edit > Paste as Plain Text (⌘⇧V)` entry point.
    @MainActor
    static func performPlainTextMenuPaste(pasteboard: NSPasteboard = .general) {
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            performPlainTextPaste(text, smartURLWrapping: false)
            return
        }
        if NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil) {
            return
        }
        _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
    }

    static func pasteAsPlainTextTitle(language: AppLanguage) -> String {
        language.localized(
            en: "Paste as Plain Text",
            zh: "粘贴为纯文本",
            ja: "プレーンテキストとしてペースト"
        )
    }

    static func emptyDocumentPlaceholderText(language: AppLanguage) -> String {
        language.localized(
            en: "Title or start writing…",
            zh: "输入标题或正文，键入 # 可设标题…",
            ja: "タイトルを入力するか書き始める（# で見出し）…"
        )
    }

    static func headingStubPlaceholderText(language: AppLanguage) -> String {
        language.localized(
            en: "Note title…",
            zh: "输入笔记标题…",
            ja: "ノートのタイトル…"
        )
    }

    static func copyCodeBlockAccessibilityLabel(language: AppLanguage) -> String {
        language.localized(en: "Copy code block", zh: "复制代码块", ja: "コードブロックをコピー")
    }

    /// Global `Edit > Paste (⌘V)` entry point.
    ///
    /// Routes image-only clipboards in an editable Markdown editor to
    /// `NotesMenuEvent.paste` so the active document window imports the image
    /// asset, while pasting text or non-editor targets immediately through the
    /// responder chain regardless of `NotesWindow.controlActiveState`.
    @MainActor
    static func performMenuPaste(
        pasteboard: NSPasteboard = .general,
        postImagePasteNotification: () -> Void = {
            NotificationCenter.default.post(name: NotesMenuEvent.paste, object: nil)
        }
    ) {
        switch classify(pasteboard) {
        case .plainText(let text):
            performPlainTextPaste(text, smartURLWrapping: true)
        case .imageOnly:
            if MarkdownNativeCommand.activeTextView() != nil {
                postImagePasteNotification()
            } else {
                _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            }
        case .systemDefault:
            _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        }
    }
}
