import AppKit
import Carbon
import LeafspanShared
import SwiftUI

/// System-wide global hotkey (`⌃⌥Space`) for macOS Voice Flash Capture.
/// Works even when Leafspan is in the background so users can dictate without switching apps.
@MainActor
final class VoiceGlobalHotKeyRegistrar {
    static let shared = VoiceGlobalHotKeyRegistrar()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let hotKeyID = EventHotKeyID(signature: OSType(0x4C535643), id: 1) // 'LSVC'

    func install() {
        guard hotKeyRef == nil else { return }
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
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, &eventHandlerRef)
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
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
    }
}

/// Floating non-activating NSPanel for macOS Voice Flash Capture.
/// Allows the user to dictate and save directly to Today's Daily Note,
/// Short Notes, or active cursor without switching away from their current window.
@MainActor
enum VoiceQuickCapturePanelPresenter {
    private static var panel: NSPanel?
    private static var activeEngine: LeafspanVoiceCaptureEngine?
    private static var lastToggleTimestamp: TimeInterval = 0

    static func dismiss() {
        activeEngine?.stopRecording()
        activeEngine = nil
        panel?.orderOut(nil)
        panel?.contentViewController = nil
        panel = nil
    }

    static func toggle(
        workspaceRootProvider: @escaping () -> URL?,
        language: AppLanguage,
        theme: NotesTheme,
        onInsertAtCursor: @escaping (String, NSTextView?) -> Bool,
        onSavedNote: @escaping (URL?) -> Void
    ) {
        // Deduplicate multi-window notification broadcasts within 150ms.
        let now = Date().timeIntervalSinceReferenceDate
        if now - lastToggleTimestamp < 0.15 {
            return
        }
        lastToggleTimestamp = now

        if let existing = panel, existing.isVisible {
            dismiss()
            return
        }

        // Capture the active Markdown editor BEFORE making the floating panel key.
        let capturedTargetTextView = MarkdownNativeCommand.activeTextView()
            ?? (NSApp.mainWindow?.firstResponder as? NSTextView)
        let engine = LeafspanVoiceCaptureEngine()
        activeEngine = engine

        let content = VoiceQuickCaptureHUDView(
            voiceEngine: engine,
            workspaceRoot: workspaceRootProvider(),
            language: language,
            theme: theme,
            onInsertAtCursor: { [weak capturedTargetTextView] spoken in
                onInsertAtCursor(spoken, capturedTargetTextView)
            },
            onSaved: { url in
                onSavedNote(url)
                dismiss()
            },
            onClose: {
                dismiss()
            }
        )

        let hosting = NSHostingController(rootView: content)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 270),
            styleMask: [.titled, .closable, .nonactivatingPanel, .hudWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = language.resolved == .simplifiedChinese ? "语音闪记" : "Voice Flash Capture"
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isReleasedWhenClosed = false
        newPanel.contentViewController = hosting
        newPanel.center()
        panel = newPanel
        newPanel.makeKeyAndOrderFront(nil)
    }
}

struct VoiceQuickCaptureHUDView: View {
    @ObservedObject var voiceEngine: LeafspanVoiceCaptureEngine
    let workspaceRoot: URL?
    let language: AppLanguage
    let theme: NotesTheme
    let onInsertAtCursor: (String) -> Bool
    let onSaved: (URL?) -> Void
    let onClose: () -> Void

    @State private var draftText = ""
    @State private var destination: LeafspanVoiceCaptureDestination = .dailyNote
    @State private var errorMessage: String?

    private var isChinese: Bool { language.resolved == .simplifiedChinese }
    private var canSave: Bool { !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    voiceEngine.toggleRecording(existingText: draftText) { updated in
                        draftText = updated
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: voiceEngine.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text(
                            voiceEngine.isRecording
                                ? (isChinese ? "停止录音" : "Stop")
                                : (isChinese ? "开始语音识别" : "Start Dictation")
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(voiceEngine.isRecording ? Color.white : theme.brandAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(voiceEngine.isRecording ? Color.red : theme.brandAccent.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)

                if voiceEngine.isRecording {
                    ProgressView(value: Double(voiceEngine.audioLevel))
                        .progressViewStyle(.linear)
                        .tint(.red)
                        .frame(width: 72)
                }

                Spacer()

                Picker("", selection: $destination) {
                    Text(isChinese ? "每日笔记" : "Daily Note").tag(LeafspanVoiceCaptureDestination.dailyNote)
                    Text(isChinese ? "短笔记" : "Short Note").tag(LeafspanVoiceCaptureDestination.shortNote)
                    Text(isChinese ? "当前光标" : "At Cursor").tag(LeafspanVoiceCaptureDestination.cursorInsert)
                }
                .labelsHidden()
                .frame(width: 120)
            }

            TextEditor(text: $draftText)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))

            if case .error(let msg) = voiceEngine.state {
                Text(msg).font(.caption).foregroundStyle(.red)
            } else if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Button(isChinese ? "取消" : "Cancel") {
                    voiceEngine.stopRecording()
                    onClose()
                }
                Spacer()
                Button(isChinese ? "写入并关闭" : "Save & Close") {
                    saveCapture()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(14)
        .frame(width: 420)
        .onAppear {
            Task {
                await voiceEngine.startRecording(existingText: draftText) { updated in
                    draftText = updated
                }
            }
        }
        .onDisappear {
            voiceEngine.stopRecording()
        }
    }

    private func saveCapture() {
        voiceEngine.stopRecording()
        let cleaned = LeafspanVoiceCaptureFormatting.normalizeTranscript(draftText)
        guard !cleaned.isEmpty else { return }

        switch destination {
        case .cursorInsert:
            if onInsertAtCursor(cleaned) {
                onSaved(nil)
            } else {
                errorMessage = isChinese ? "当前没有激活的 Markdown 编辑器光标。" : "No active Markdown editor cursor."
            }

        case .shortNote:
            guard let root = workspaceRoot else {
                errorMessage = isChinese ? "请先打开一个工作区。" : "Open a workspace first."
                return
            }
            do {
                let url = try LeafspanShortNoteStore.createShortNote(
                    body: cleaned,
                    tags: [],
                    source: "voice-mac",
                    workspaceRoot: root
                )
                onSaved(url)
            } catch {
                errorMessage = error.localizedDescription
            }

        case .dailyNote, .documentSummary:
            guard let root = workspaceRoot else {
                errorMessage = isChinese ? "请先打开一个工作区。" : "Open a workspace first."
                return
            }
            do {
                let result = try LeafspanDailyNotesStore.openOrCreateDailyNote(
                    in: root,
                    preferChinese: isChinese
                )
                let existingData = try LeafspanCoordinatedFileIO.coordinatedRead(from: result.url)
                let existing = String(decoding: existingData, as: UTF8.self)
                let entry = LeafspanVoiceCaptureFormatting.formatDailyNoteEntry(cleaned)
                let updated = LeafspanVoiceCaptureFormatting.appendTranscript(entry, to: existing) + "\n"
                try LeafspanCoordinatedFileIO.coordinatedWrite(Data(updated.utf8), to: result.url)
                onSaved(result.url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}


struct VoiceMenuBarExtraContent: View {
    let language: AppLanguage

    var body: some View {
        Button(language.resolved == .simplifiedChinese ? "打开悬浮语音闪记 (⌃⌥Space)" : "Voice Flash Capture (⌃⌥Space)") {
            NotificationCenter.default.post(name: NotesMenuEvent.voiceQuickCapture, object: nil)
        }
        Divider()
        Button(language.resolved == .simplifiedChinese ? "打开 Leafspan 主窗口" : "Show Leafspan") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
    }
}

extension VoiceQuickCapturePanelPresenter {
    static func toggle(model: NotesModel, language: AppLanguage, theme: NotesTheme) {
        toggle(
            workspaceRootProvider: { model.root },
            language: language,
            theme: theme,
            onInsertAtCursor: { spoken, capturedTextView in
                if let target = capturedTextView ?? (NSApp.mainWindow?.firstResponder as? NSTextView) {
                    return MarkdownNativeCommand.replaceSelection(spoken, in: target)
                }
                return false
            },
            onSavedNote: { savedURL in
                model.refresh()
                if let savedURL, let current = model.selected,
                   current.standardizedFileURL == savedURL.standardizedFileURL {
                    model.openFile(savedURL)
                }
            }
        )
    }
}
