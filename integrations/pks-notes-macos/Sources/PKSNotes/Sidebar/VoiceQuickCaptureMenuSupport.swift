import AppKit
import Carbon
import LeafspanShared
import SwiftUI

enum VoiceGlobalHotKeyRegistrationState: Equatable, Sendable {
    case unregistered
    case registered
    case conflict(OSStatus)
    case failed(OSStatus)

    var isRegistered: Bool {
        if case .registered = self { return true }
        return false
    }

    var hasConflictOrFailure: Bool {
        switch self {
        case .conflict, .failed:
            return true
        case .unregistered, .registered:
            return false
        }
    }
}

/// System-wide global hotkey (`⌃⌥Space`) for macOS Voice Flash Capture.
/// Works even when Leafspan is in the background so users can dictate without switching apps.
@MainActor
final class VoiceGlobalHotKeyRegistrar: ObservableObject {
    static let shared = VoiceGlobalHotKeyRegistrar()

    @Published private(set) var registrationState: VoiceGlobalHotKeyRegistrationState = .unregistered

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let hotKeyID = EventHotKeyID(signature: OSType(0x4C535643), id: 1) // 'LSVC'

    static func resolveRegistrationState(
        handlerStatus: OSStatus,
        hotKeyStatus: OSStatus
    ) -> VoiceGlobalHotKeyRegistrationState {
        guard handlerStatus == noErr else {
            return .failed(handlerStatus)
        }
        if hotKeyStatus == noErr {
            return .registered
        }
        if hotKeyStatus == OSStatus(eventHotKeyExistsErr) {
            return .conflict(hotKeyStatus)
        }
        return .failed(hotKeyStatus)
    }

    @discardableResult
    func install() -> VoiceGlobalHotKeyRegistrationState {
        if hotKeyRef != nil {
            registrationState = .registered
            return registrationState
        }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handler: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var pressedID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedID
            )
            guard err == noErr, pressedID.signature == OSType(0x4C535643), pressedID.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: NotesMenuEvent.voiceQuickCapture, object: nil)
            }
            return noErr
        }
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        guard handlerStatus == noErr else {
            if let eventHandlerRef {
                RemoveEventHandler(eventHandlerRef)
                self.eventHandlerRef = nil
            }
            registrationState = Self.resolveRegistrationState(
                handlerStatus: handlerStatus,
                hotKeyStatus: handlerStatus
            )
            return registrationState
        }

        let hotKeyStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        let resolved = Self.resolveRegistrationState(
            handlerStatus: handlerStatus,
            hotKeyStatus: hotKeyStatus
        )
        if !resolved.isRegistered {
            if let eventHandlerRef {
                RemoveEventHandler(eventHandlerRef)
                self.eventHandlerRef = nil
            }
            hotKeyRef = nil
        }
        registrationState = resolved
        return resolved
    }

    @discardableResult
    func retryInstall() -> VoiceGlobalHotKeyRegistrationState {
        uninstall()
        return install()
    }

    func uninstall() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        registrationState = .unregistered
    }
}

enum ClipboardQuickCaptureResult: Equatable, Sendable {
    case saved(URL)
    case emptyClipboard
    case workspaceRequired
    case failed(String)
}

extension VoiceGlobalHotKeyRegistrar {
    static func menuBarVoiceTitle(
        for state: VoiceGlobalHotKeyRegistrationState,
        language: AppLanguage
    ) -> String {
        switch state {
        case .registered:
            return language.text("Voice Flash Capture (⌃⌥Space)")
        case .unregistered, .conflict, .failed:
            return language.localized(
                en: "Voice Flash Capture",
                zh: "打开悬浮语音闪记",
                ja: "音声フラッシュキャプチャ"
            )
        }
    }

    static func shortConflictSummary(
        for state: VoiceGlobalHotKeyRegistrationState,
        language: AppLanguage
    ) -> String? {
        switch state {
        case .unregistered, .registered:
            return nil
        case .conflict:
            return language.localized(
                en: "Shortcut ⌃⌥Space is in use by another app",
                zh: "快捷键 ⌃⌥Space 已被其他应用占用",
                ja: "ショートカット ⌃⌥Space は他のアプリで使用中です"
            )
        case .failed(let status):
            return language.localized(
                en: "Global shortcut unavailable (code \(status))",
                zh: "全局快捷键不可用（错误码 \(status)）",
                ja: "グローバルショートカット利用不可（コード \(status)）"
            )
        }
    }

    static func conflictNotice(
        for state: VoiceGlobalHotKeyRegistrationState,
        language: AppLanguage
    ) -> String? {
        switch state {
        case .unregistered, .registered:
            return nil
        case .conflict:
            return language.localized(
                en: "Global shortcut ⌃⌥Space is already in use by another app or system shortcut. You can still capture from the Menu Bar or Sidebar.",
                zh: "全局快捷键 ⌃⌥Space 已被其他应用或系统快捷键占用，仍可通过菜单栏或侧边栏打开闪记。",
                ja: "グローバルショートカット ⌃⌥Space は他のアプリまたはシステムで使用中です。メニューバーやサイドバーから引き続き起動できます。"
            )
        case .failed(let status):
            return language.localized(
                en: "Global shortcut ⌃⌥Space could not be registered (code \(status)). You can still capture from the Menu Bar or Sidebar.",
                zh: "全局快捷键 ⌃⌥Space 注册失败（错误码 \(status)），仍可通过菜单栏或侧边栏打开闪记。",
                ja: "グローバルショートカット ⌃⌥Space を登録できませんでした（コード \(status)）。メニューバーやサイドバーから引き続き起動できます。"
            )
        }
    }

    static func sidebarTooltip(
        for state: VoiceGlobalHotKeyRegistrationState,
        language: AppLanguage
    ) -> String {
        switch state {
        case .registered, .unregistered:
            return language.localized(
                en: "Voice Quick Capture (⌃⌥Space)",
                zh: "语音闪记（⌃⌥Space）",
                ja: "音声クイックキャプチャ (⌃⌥Space)"
            )
        case .conflict:
            return language.localized(
                en: "Voice Quick Capture (⌃⌥Space is claimed by another shortcut)",
                zh: "语音闪记（⌃⌥Space 已被其他快捷键占用）",
                ja: "音声クイックキャプチャ（⌃⌥Space は別のショートカットと競合しています）"
            )
        case .failed:
            return language.localized(
                en: "Voice Quick Capture (global shortcut unavailable)",
                zh: "语音闪记（全局快捷键不可用）",
                ja: "音声クイックキャプチャ（グローバルショートカット利用不可）"
            )
        }
    }

    static func retryButtonLabel(language: AppLanguage) -> String {
        language.localized(
            en: "Retry",
            zh: "重试",
            ja: "再試行"
        )
    }

    static func retryMenuItemLabel(language: AppLanguage) -> String {
        language.localized(
            en: "Retry Global Shortcut (⌃⌥Space)",
            zh: "重试注册全局快捷键 (⌃⌥Space)",
            ja: "グローバルショートカットを再試行 (⌃⌥Space)"
        )
    }
}

struct VoiceMenuBarExtraContent: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var hotKeyRegistrar = VoiceGlobalHotKeyRegistrar.shared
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
            Label(
                VoiceGlobalHotKeyRegistrar.menuBarVoiceTitle(
                    for: hotKeyRegistrar.registrationState,
                    language: language
                ),
                systemImage: "mic.fill"
            )
        }

        if let conflictSummary = VoiceGlobalHotKeyRegistrar.shortConflictSummary(
            for: hotKeyRegistrar.registrationState,
            language: language
        ) {
            Text(conflictSummary)
            Button {
                _ = hotKeyRegistrar.retryInstall()
            } label: {
                Label(
                    VoiceGlobalHotKeyRegistrar.retryMenuItemLabel(language: language),
                    systemImage: "arrow.clockwise"
                )
            }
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
            onSaveClipboard: {
                await saveClipboardShortNoteResult(
                    rawText: NSPasteboard.general.string(forType: .string),
                    root: model.root,
                    model: model,
                    language: language
                )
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

    static func saveClipboardShortNote(
        model: NotesModel,
        language: AppLanguage,
        hasVisibleMainWindow: @MainActor () -> Bool = defaultHasVisibleMainWindow
    ) {
        guard let root = model.root else {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = language.text("Quick Capture")
            alert.informativeText = workspaceRequiredMessage(language: language)
            alert.runModal()
            return
        }
        let raw = NSPasteboard.general.string(forType: .string)
        let showsModalOnEmpty = !hasVisibleMainWindow()
        saveClipboardShortNote(
            rawText: raw,
            root: root,
            model: model,
            language: language,
            presentEmptyModalIfHidden: showsModalOnEmpty
        )
    }

    static func saveClipboardShortNote(
        rawText: String?,
        root: URL,
        model: NotesModel,
        language: AppLanguage,
        presentEmptyModalIfHidden: Bool = false
    ) {
        guard let clip = QuickCaptureClipboardHelper.formatClipboardMarkdown(rawText) else {
            NSSound.beep()
            let notice = clipboardEmptyNotice(language: language)
            model.message = notice
            if presentEmptyModalIfHidden {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = language.text("Quick Capture")
                alert.informativeText = notice
                alert.runModal()
            }
            return
        }
        Task {
            let outcome = await persistClipboardShortNote(clip, root: root, model: model, language: language)
            if case .failed(let message) = outcome {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = language.text("Quick Capture")
                alert.informativeText = message
                alert.runModal()
            }
        }
    }

    static func saveClipboardShortNoteResult(
        rawText: String?,
        root: URL?,
        model: NotesModel,
        language: AppLanguage
    ) async -> ClipboardQuickCaptureResult {
        guard let root else {
            return .workspaceRequired
        }
        guard let clip = QuickCaptureClipboardHelper.formatClipboardMarkdown(rawText) else {
            model.message = clipboardEmptyNotice(language: language)
            return .emptyClipboard
        }
        return await persistClipboardShortNote(clip, root: root, model: model, language: language)
    }

    private static func persistClipboardShortNote(
        _ clip: QuickCaptureClipboardHelper.FormattedClip,
        root: URL,
        model: NotesModel,
        language: AppLanguage
    ) async -> ClipboardQuickCaptureResult {
        do {
            let savedURL = try await Task.detached(priority: .userInitiated) {
                try LeafspanShortNoteStore.createShortNote(
                    body: clip.body,
                    tags: clip.tags,
                    source: "clipboard-mac",
                    workspaceRoot: root
                )
            }.value
            model.refresh()
            model.message = language.text("Saved clipboard to Short Notes.")
            return .saved(savedURL)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func defaultHasVisibleMainWindow() -> Bool {
        NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !$0.isMiniaturized }
    }
}
