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

@MainActor
final class LiveCursorVoiceStream {
    private weak var textView: NSTextView?
    private var anchorLocation: Int?
    private var currentInsertedLength: Int = 0
    private var replacedOriginalText: String = ""

    init(textView: NSTextView?) {
        self.textView = textView
    }

    var isAvailable: Bool {
        guard let tv = textView else { return false }
        return tv.isEditable && !tv.isFieldEditor && tv.window != nil
    }

    func updateLiveText(_ text: String) -> Bool {
        guard let tv = textView, tv.isEditable, !tv.isFieldEditor, !tv.hasMarkedText() else {
            return false
        }
        let nsCurrent = tv.string as NSString
        if anchorLocation == nil {
            let sel = tv.selectedRange()
            let safeLoc = max(0, min(sel.location, nsCurrent.length))
            let safeLen = max(0, min(sel.length, nsCurrent.length - safeLoc))
            anchorLocation = safeLoc
            currentInsertedLength = safeLen
            replacedOriginalText = safeLen > 0 ? nsCurrent.substring(with: NSRange(location: safeLoc, length: safeLen)) : ""
        }
        guard let start = anchorLocation else { return false }
        let safeStart = max(0, min(start, nsCurrent.length))
        let safeLen = max(0, min(currentInsertedLength, nsCurrent.length - safeStart))
        let targetRange = NSRange(location: safeStart, length: safeLen)

        guard tv.shouldChangeText(in: targetRange, replacementString: text) else {
            return false
        }
        tv.textStorage?.replaceCharacters(in: targetRange, with: text)
        tv.didChangeText()
        let newLen = (text as NSString).length
        currentInsertedLength = newLen
        tv.setSelectedRange(NSRange(location: safeStart + newLen, length: 0))
        return true
    }

    func revertIfNeeded() {
        guard let tv = textView, let start = anchorLocation, tv.isEditable, !tv.isFieldEditor else {
            return
        }
        let nsCurrent = tv.string as NSString
        let safeStart = max(0, min(start, nsCurrent.length))
        let safeLen = max(0, min(currentInsertedLength, nsCurrent.length - safeStart))
        let targetRange = NSRange(location: safeStart, length: safeLen)
        if tv.shouldChangeText(in: targetRange, replacementString: replacedOriginalText) {
            tv.textStorage?.replaceCharacters(in: targetRange, with: replacedOriginalText)
            tv.didChangeText()
            tv.setSelectedRange(NSRange(location: safeStart, length: (replacedOriginalText as NSString).length))
        }
        anchorLocation = nil
        currentInsertedLength = 0
        replacedOriginalText = ""
    }

    func commit() {
        anchorLocation = nil
        currentInsertedLength = 0
        replacedOriginalText = ""
    }
}

/// Floating non-activating NSPanel for macOS Voice Flash Capture.
/// Allows the user to dictate and save directly to Today's Daily Note,
/// Short Notes, or active cursor in real time without switching away from their current window.
@MainActor
enum VoiceQuickCapturePanelPresenter {
    private static var panel: NSPanel?
    private static var activeEngine: LeafspanVoiceCaptureEngine?
    private static var keyMonitor: Any?
    private static var closeObserver: NSObjectProtocol?
    private static var onSpaceTogglePause: (() -> Void)?
    private static var onEscapeClose: (() -> Void)?
    private static var onBeforeDismissRevert: (() -> Void)?
    private static var lastToggleTimestamp: TimeInterval = 0

    static func dismiss() {
        let revertHandler = onBeforeDismissRevert
        onBeforeDismissRevert = nil
        revertHandler?()

        if let observer = closeObserver {
            NotificationCenter.default.removeObserver(observer)
            closeObserver = nil
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        onSpaceTogglePause = nil
        onEscapeClose = nil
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
        let liveCursorStream = LiveCursorVoiceStream(textView: capturedTargetTextView)
        let engine = LeafspanVoiceCaptureEngine()
        activeEngine = engine

        let content = VoiceQuickCaptureHUDView(
            voiceEngine: engine,
            workspaceRoot: workspaceRootProvider(),
            language: language,
            theme: theme,
            liveCursorStream: liveCursorStream,
            onRegisterKeyHandlers: { spaceHandler, escapeHandler, revertHandler in
                onSpaceTogglePause = spaceHandler
                onEscapeClose = escapeHandler
                onBeforeDismissRevert = revertHandler
            },
            onInsertAtCursor: { [weak capturedTargetTextView] spoken in
                onInsertAtCursor(spoken, capturedTargetTextView)
            },
            onSaved: { url in
                onBeforeDismissRevert = nil
                onSavedNote(url)
                dismiss()
            },
            onClose: {
                onBeforeDismissRevert = nil
                dismiss()
            }
        )

        let hosting = NSHostingController(rootView: content)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 286),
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
        let panelID = ObjectIdentifier(newPanel)
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: newPanel,
            queue: .main
        ) { _ in
            Task { @MainActor in
                if let active = panel, ObjectIdentifier(active) == panelID {
                    dismiss()
                }
            }
        }
        newPanel.makeKeyAndOrderFront(nil)
        // Keep focus off the HUD TextEditor initially so Space immediately pauses/resumes voice listening.
        newPanel.makeFirstResponder(nil)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let activePanel = panel, activePanel.isVisible, activePanel.isKeyWindow else {
                return event
            }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            // Space key (49) toggles Pause / Resume while listening, or while paused when not manually typing in TextEditor.
            if event.keyCode == UInt16(kVK_Space), modifiers.isEmpty {
                let isEditingHUDText = activePanel.firstResponder is NSTextView
                let isListening = activeEngine?.isRecording == true
                let isPaused = activeEngine?.isPaused == true
                if isListening || (isPaused && !isEditingHUDText) {
                    onSpaceTogglePause?()
                    return nil
                }
            }
            if event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                onEscapeClose?()
                return nil
            }
            return event
        }
    }
}

struct VoiceQuickCaptureHUDView: View {
    @ObservedObject var voiceEngine: LeafspanVoiceCaptureEngine
    let workspaceRoot: URL?
    let language: AppLanguage
    let theme: NotesTheme
    let liveCursorStream: LiveCursorVoiceStream
    let onRegisterKeyHandlers: (_ onSpace: @escaping () -> Void, _ onEscape: @escaping () -> Void, _ onRevert: @escaping () -> Void) -> Void
    let onInsertAtCursor: (String) -> Bool
    let onSaved: (URL?) -> Void
    let onClose: () -> Void

    @AppStorage("LeafspanShowDailyNotesSidebar") private var showDailyNotesSidebar = false
    @State private var draftText = ""
    @State private var destination: LeafspanVoiceCaptureDestination
    @State private var didStreamToCursor = false
    @State private var errorMessage: String?

    init(
        voiceEngine: LeafspanVoiceCaptureEngine,
        workspaceRoot: URL?,
        language: AppLanguage,
        theme: NotesTheme,
        liveCursorStream: LiveCursorVoiceStream,
        onRegisterKeyHandlers: @escaping (_ onSpace: @escaping () -> Void, _ onEscape: @escaping () -> Void, _ onRevert: @escaping () -> Void) -> Void,
        onInsertAtCursor: @escaping (String) -> Bool,
        onSaved: @escaping (URL?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.voiceEngine = voiceEngine
        self.workspaceRoot = workspaceRoot
        self.language = language
        self.theme = theme
        self.liveCursorStream = liveCursorStream
        self.onRegisterKeyHandlers = onRegisterKeyHandlers
        self.onInsertAtCursor = onInsertAtCursor
        self.onSaved = onSaved
        self.onClose = onClose
        _destination = State(initialValue: liveCursorStream.isAvailable ? .cursorInsert : .shortNote)
    }

    private var isChinese: Bool { language.resolved == .simplifiedChinese }
    private var canSave: Bool { !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var statusBadgeTitle: String {
        if voiceEngine.isRecording {
            return isChinese ? "监听中 · 空格暂停" : "Listening · Space to Pause"
        } else if voiceEngine.isPaused {
            return isChinese ? "已暂停 · 空格继续" : "Paused · Space to Resume"
        } else {
            return isChinese ? "开始监听" : "Start Listening"
        }
    }

    private var statusBadgeSymbol: String {
        if voiceEngine.isRecording {
            return "pause.circle.fill"
        } else if voiceEngine.isPaused {
            return "play.circle.fill"
        } else {
            return "mic.circle.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    togglePauseOrListen()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: statusBadgeSymbol)
                            .font(.system(size: 16, weight: .semibold))
                        Text(statusBadgeTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(voiceEngine.isRecording ? Color.white : (voiceEngine.isPaused ? Color.orange : theme.brandAccent))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(
                            voiceEngine.isRecording
                                ? Color.red
                                : (voiceEngine.isPaused ? Color.orange.opacity(0.16) : theme.brandAccent.opacity(0.14))
                        )
                    )
                }
                .buttonStyle(.plain)

                if voiceEngine.isRecording {
                    ProgressView(value: Double(voiceEngine.audioLevel))
                        .progressViewStyle(.linear)
                        .tint(.red)
                        .frame(width: 64)
                }

                Spacer()

                Picker("", selection: $destination) {
                    if liveCursorStream.isAvailable {
                        Text(isChinese ? "当前光标" : "At Cursor").tag(LeafspanVoiceCaptureDestination.cursorInsert)
                    }
                    Text(isChinese ? "短笔记" : "Short Note").tag(LeafspanVoiceCaptureDestination.shortNote)
                    if showDailyNotesSidebar {
                        Text(isChinese ? "每日笔记" : "Daily Note").tag(LeafspanVoiceCaptureDestination.dailyNote)
                    }
                }
                .labelsHidden()
                .frame(width: 112)
            }

            TextEditor(text: $draftText)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 120)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                .onChange(of: draftText) { _, newValue in
                    if destination == .cursorInsert, liveCursorStream.isAvailable {
                        didStreamToCursor = liveCursorStream.updateLiveText(newValue)
                    }
                }

            if case .error(let msg) = voiceEngine.state {
                Text(msg).font(.caption).foregroundStyle(.red)
            } else if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            } else {
                Text(
                    destination == .cursorInsert && liveCursorStream.isAvailable
                        ? (isChinese ? "实时写入当前光标 · 空格暂停/继续 · ⌘↩ 完成" : "Live-streaming to cursor · Space Pause/Resume · ⌘↩ Done")
                        : (isChinese ? "实时写入输入框 · 空格暂停/继续 · ⌘↩ 保存" : "Live-streaming to input · Space Pause/Resume · ⌘↩ Save")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack {
                Button(isChinese ? "取消 (Esc)" : "Cancel (Esc)") {
                    cancelAndClose()
                }
                Spacer()
                Button(
                    destination == .cursorInsert && didStreamToCursor
                        ? (isChinese ? "完成 (⌘↩)" : "Done (⌘↩)")
                        : (isChinese ? "写入并关闭" : "Save & Close")
                ) {
                    saveCapture()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSave)
            }
        }
        .padding(14)
        .frame(width: 440)
        .onChange(of: destination) { _, next in
            if next != .cursorInsert && didStreamToCursor {
                liveCursorStream.revertIfNeeded()
                didStreamToCursor = false
            } else if next == .cursorInsert && !draftText.isEmpty && liveCursorStream.isAvailable {
                didStreamToCursor = liveCursorStream.updateLiveText(draftText)
            }
        }
        .onAppear {
            onRegisterKeyHandlers(
                { togglePauseOrListen() },
                { cancelAndClose() },
                {
                    if didStreamToCursor {
                        liveCursorStream.revertIfNeeded()
                        didStreamToCursor = false
                    }
                }
            )
            Task {
                await voiceEngine.startRecording(existingText: draftText) { updated in
                    applyLiveTranscript(updated)
                }
            }
        }
        .onDisappear {
            voiceEngine.stopRecording()
        }
    }

    private func applyLiveTranscript(_ updated: String) {
        draftText = updated
    }

    private func togglePauseOrListen() {
        if voiceEngine.isRecording {
            voiceEngine.pauseRecording()
        } else {
            // Release TextEditor focus when resuming voice so Space reliably pauses again.
            NSApp.keyWindow?.makeFirstResponder(nil)
            voiceEngine.togglePause(currentText: draftText) { updated in
                applyLiveTranscript(updated)
            }
        }
    }

    private func cancelAndClose() {
        voiceEngine.stopRecording()
        if didStreamToCursor {
            liveCursorStream.revertIfNeeded()
            didStreamToCursor = false
        }
        onClose()
    }

    private func saveCapture() {
        voiceEngine.stopRecording()
        let cleaned = LeafspanVoiceCaptureFormatting.normalizeTranscript(draftText)
        guard !cleaned.isEmpty else { return }

        switch destination {
        case .cursorInsert:
            if didStreamToCursor {
                _ = liveCursorStream.updateLiveText(cleaned)
                liveCursorStream.commit()
                didStreamToCursor = false
                onSaved(nil)
            } else if onInsertAtCursor(cleaned) {
                onSaved(nil)
            } else {
                errorMessage = isChinese ? "当前没有激活的 Markdown 编辑器光标。" : "No active Markdown editor cursor."
            }

        case .shortNote:
            guard let root = workspaceRoot else {
                errorMessage = isChinese ? "请先打开一个工作区。" : "Open a workspace first."
                return
            }
            Task {
                do {
                    let url = try await Task.detached(priority: .userInitiated) {
                        try LeafspanShortNoteStore.createShortNote(
                            body: cleaned,
                            tags: [],
                            source: "voice-mac",
                            workspaceRoot: root
                        )
                    }.value
                    onSaved(url)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }

        case .dailyNote, .documentSummary:
            guard let root = workspaceRoot else {
                errorMessage = isChinese ? "请先打开一个工作区。" : "Open a workspace first."
                return
            }
            let preferChinese = isChinese
            Task {
                do {
                    let url = try await Task.detached(priority: .userInitiated) {
                        let result = try LeafspanDailyNotesStore.openOrCreateDailyNote(
                            in: root,
                            preferChinese: preferChinese
                        )
                        let existingData = try LeafspanCoordinatedFileIO.coordinatedRead(from: result.url)
                        let existing = String(decoding: existingData, as: UTF8.self)
                        let entry = LeafspanVoiceCaptureFormatting.formatDailyNoteEntry(cleaned)
                        let updated = LeafspanVoiceCaptureFormatting.appendTranscript(entry, to: existing) + "\n"
                        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(updated.utf8), to: result.url)
                        return result.url
                    }.value
                    onSaved(url)
                } catch {
                    errorMessage = error.localizedDescription
                }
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
                   current.standardizedFileURL == savedURL.standardizedFileURL,
                   !model.isDirty {
                    model.openFile(savedURL)
                }
            }
        )
    }
}
