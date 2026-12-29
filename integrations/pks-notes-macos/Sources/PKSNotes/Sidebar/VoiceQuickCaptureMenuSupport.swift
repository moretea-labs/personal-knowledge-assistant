import AppKit
import LeafspanShared
import SwiftUI

struct VoiceMenuBarExtraContent: View {
    @Environment(\.openWindow) private var openWindow
    let language: AppLanguage

    private var clipboardPreviewText: String? {
        QuickCaptureClipboardHelper.clipboardPreview(
            from: NSPasteboard.general.string(forType: .string),
            maxLength: 36
        )
    }

    var body: some View {
        Button {
            NotificationCenter.default.post(name: NotesMenuEvent.textQuickCapture, object: nil)
        } label: {
            Label(language.text("New Text Note"), systemImage: "square.and.pencil")
        }

        Button {
            NotificationCenter.default.post(name: NotesMenuEvent.clipboardQuickCapture, object: nil)
        } label: {
            if let preview = clipboardPreviewText {
                Label("\(language.text("Save Clipboard as Short Note")): “\(preview)”", systemImage: "doc.on.clipboard")
            } else {
                Label(language.text("Save Clipboard as Short Note"), systemImage: "doc.on.clipboard")
            }
        }

        Button {
            NotificationCenter.default.post(name: NotesMenuEvent.voiceQuickCapture, object: nil)
        } label: {
            Label(language.text("Voice Flash Capture (⌃⌥Space)"), systemImage: "mic.fill")
        }

        Divider()

        Button {
            if let delegate = NSApplication.shared.delegate as? PKSNotesAppDelegate {
                delegate.showMainWindow {
                    openWindow(id: LeafspanMainWindowID.main)
                }
            } else {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: LeafspanMainWindowID.main)
            }
        } label: {
            Label(language.text("Show Leafspan"), systemImage: "macwindow")
        }
    }
}

extension VoiceQuickCapturePanelPresenter {
    static func toggle(
        model: NotesModel,
        language: AppLanguage,
        theme: NotesTheme,
        initialMode: QuickCaptureMode = .voice
    ) {
        toggle(
            workspaceRootProvider: { model.root },
            language: language,
            theme: theme,
            initialMode: initialMode,
            onInsertAtCursor: { spoken, capturedTextView in
                if let target = capturedTextView ?? (NSApp.mainWindow?.firstResponder as? NSTextView) {
                    return MarkdownNativeCommand.replaceSelection(spoken, in: target)
                }
                return false
            },
            onSavedNote: { savedURL in
                model.refresh()
                if let savedURL, let current = model.selected,
                   current.standardizedFileURL == savedURL.standardizedFileURL,
                   !model.isDirty {
                    model.openFile(savedURL)
                }
            }
        )
    }

    static func workspaceRequiredMessage(language: AppLanguage) -> String {
        language.text("Open a workspace in Leafspan first to save to Short Note.")
    }

    static func clipboardEmptyNotice(language: AppLanguage) -> String {
        language.text("Clipboard is empty.")
    }

    static func saveClipboardShortNote(model: NotesModel, language: AppLanguage) {
        guard let root = model.root else {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = language.text("Quick Capture")
            alert.informativeText = workspaceRequiredMessage(language: language)
            alert.runModal()
            return
        }
        let raw = NSPasteboard.general.string(forType: .string)
        saveClipboardShortNote(rawText: raw, root: root, model: model, language: language)
    }

    static func saveClipboardShortNote(
        rawText: String?,
        root: URL,
        model: NotesModel,
        language: AppLanguage
    ) {
        guard let clip = QuickCaptureClipboardHelper.formatClipboardMarkdown(rawText) else {
            NSSound.beep()
            model.message = clipboardEmptyNotice(language: language)
            return
        }
        Task {
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try LeafspanShortNoteStore.createShortNote(
                        body: clip.body,
                        tags: clip.tags,
                        source: "clipboard-mac",
                        workspaceRoot: root
                    )
                }.value
                await MainActor.run {
                    model.refresh()
                    model.message = language.text("Saved clipboard to Short Notes.")
                }
            } catch {
                await MainActor.run {
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = language.text("Quick Capture")
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }
}
