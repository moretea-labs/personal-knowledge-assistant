import AppKit
import Carbon
import Combine
import LeafspanShared
import SwiftUI

@MainActor
final class LiveCursorVoiceStream {
    enum CursorCommitOutcome: Equatable {
        case committedStream
        case insertedFallback
        case failedNoCursor
    }

    private weak var textView: NSTextView?
    private var anchorLocation: Int?
    private var currentInsertedLength: Int = 0
    private var replacedOriginalText: String = ""

    init(textView: NSTextView?) {
        self.textView = textView
    }

    static func isUsableTextView(_ textView: NSTextView?) -> Bool {
        guard let tv = textView else { return false }
        return tv.isEditable && !tv.isFieldEditor && tv.window != nil && !tv.hasMarkedText()
    }

    var isAvailable: Bool {
        guard let tv = textView else { return false }
        return tv.isEditable && !tv.isFieldEditor && tv.window != nil
    }

    func updateLiveText(_ text: String) -> Bool {
        guard let tv = textView, Self.isUsableTextView(tv) else {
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
        defer { resetAnchor() }
        guard let tv = textView, let start = anchorLocation,
              tv.isEditable, !tv.isFieldEditor, tv.window != nil else {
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
    }

    func resetAnchor() {
        anchorLocation = nil
        currentInsertedLength = 0
        replacedOriginalText = ""
    }

    func commit() {
        resetAnchor()
    }

    static func commitCursorCapture(
        text: String,
        didStreamToCursor: inout Bool,
        stream: LiveCursorVoiceStream,
        insertFallback: (String) -> Bool
    ) -> CursorCommitOutcome {
        if didStreamToCursor {
            if stream.updateLiveText(text) {
                stream.commit()
                didStreamToCursor = false
                return .committedStream
            }
            stream.resetAnchor()
            didStreamToCursor = false
        }
        if insertFallback(text) {
            return .insertedFallback
        }
        return .failedNoCursor
    }
}

/// Floating non-activating NSPanel for macOS Voice Flash Capture.
/// Allows the user to dictate and save directly to Short Notes
/// or the active cursor in real time without switching away from their current window.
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

    /// Merges selected tags, any unsubmitted tag draft, and inline `#tag` tokens from the body
    /// using `LeafspanShortNoteParser` and `LeafspanFrontmatterTagEditor`.
    enum TagHelper {
        static func parseDraft(_ raw: String) -> [String] {
            LeafspanQuickCaptureTagHelper.parseDraft(raw)
        }

        static func canonicalTag(_ tag: String, suggestedTags: [String]) -> String {
            LeafspanQuickCaptureTagHelper.canonicalTag(tag, suggestedTags: suggestedTags)
        }

        static func contains(_ tag: String, in selected: [String]) -> Bool {
            LeafspanQuickCaptureTagHelper.contains(tag, in: selected)
        }

        static func toggle(_ tag: String, in selected: inout [String], suggestedTags: [String]) {
            if let index = selected.firstIndex(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                selected.remove(at: index)
            } else {
                selected.append(canonicalTag(tag, suggestedTags: suggestedTags))
                selected = LeafspanFrontmatterTagEditor.normalizedTags(selected)
            }
        }

        static func insertDraft(_ raw: String, into selected: inout [String], suggestedTags: [String]) {
            let canonicalized = parseDraft(raw).map { canonicalTag($0, suggestedTags: suggestedTags) }
            guard !canonicalized.isEmpty else { return }
            selected = LeafspanFrontmatterTagEditor.normalizedTags(selected + canonicalized)
        }

        static func mergedTags(
            selected: [String],
            pendingDraft: String,
            bodyText: String,
            suggestedTags: [String]
        ) -> [String] {
            LeafspanQuickCaptureTagHelper.mergedTags(
                selected: selected,
                pendingDraft: pendingDraft,
                bodyText: bodyText,
                suggestedTags: suggestedTags
            )
        }

        static func displayTags(selected: [String], suggestedTags: [String], limit: Int = 16) -> [String] {
            let normalizedSelected = selected.map { canonicalTag($0, suggestedTags: suggestedTags) }
            let combined = LeafspanFrontmatterTagEditor.normalizedTags(normalizedSelected + suggestedTags)
            if combined.count <= limit { return combined }
            let selectedCount = LeafspanFrontmatterTagEditor.normalizedTags(normalizedSelected).count
            return Array(combined.prefix(max(limit, selectedCount)))
        }
    }

    static func noActiveCursorMessage(language: AppLanguage) -> String {
        language.localized(
            en: "No active Markdown editor cursor.",
            zh: "当前没有激活的 Markdown 编辑器光标。",
            ja: "アクティブな Markdown エディタのカーソルがありません。"
        )
    }

    static func toggle(
        workspaceRootProvider: @escaping () -> URL?,
        workspaceRootUpdates: AnyPublisher<URL?, Never> = Empty().eraseToAnyPublisher(),
        language: AppLanguage,
        theme: NotesTheme,
        initialMode: QuickCaptureMode = .voice,
        onInsertAtCursor: @escaping (String, NSTextView?) -> Bool,
        onSaveClipboard: @escaping () async -> ClipboardQuickCaptureResult,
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
            workspaceRootProvider: workspaceRootProvider,
            workspaceRootUpdates: workspaceRootUpdates,
            language: language,
            theme: theme,
            initialMode: initialMode,
            liveCursorStream: liveCursorStream,
            onRegisterKeyHandlers: { spaceHandler, escapeHandler, revertHandler in
                onSpaceTogglePause = spaceHandler
                onEscapeClose = escapeHandler
                onBeforeDismissRevert = revertHandler
            },
            onInsertAtCursor: { [weak capturedTargetTextView] spoken in
                onInsertAtCursor(spoken, capturedTargetTextView)
            },
            onSaveClipboard: onSaveClipboard,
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
        hosting.sizingOptions = .preferredContentSize
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 326),
            styleMask: [.titled, .closable, .nonactivatingPanel, .hudWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = language.text("Quick Capture")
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
        // Keep focus off the HUD TextEditor in voice mode so Space immediately pauses/resumes listening.
        if initialMode == .voice {
            newPanel.makeFirstResponder(nil)
        }
        installKeyMonitor()
    }

    private static func installKeyMonitor() {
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
    @ObservedObject private var hotKeyRegistrar = VoiceGlobalHotKeyRegistrar.shared
    let workspaceRootProvider: () -> URL?
    let workspaceRootUpdates: AnyPublisher<URL?, Never>
    let language: AppLanguage
    let theme: NotesTheme
    let liveCursorStream: LiveCursorVoiceStream
    let onRegisterKeyHandlers: (_ onSpace: @escaping () -> Void, _ onEscape: @escaping () -> Void, _ onRevert: @escaping () -> Void) -> Void
    let onInsertAtCursor: (String) -> Bool
    let onSaveClipboard: () async -> ClipboardQuickCaptureResult
    let onSaved: (URL?) -> Void
    let onClose: () -> Void

    @State private var activeWorkspaceRoot: URL?
    @State private var captureMode: QuickCaptureMode
    @State private var draftText = ""
    @State private var destination: LeafspanVoiceCaptureDestination
    @State private var hadInitialCursorTarget: Bool
    @State private var didStreamToCursor = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var suggestedTags: [String] = []
    @State private var selectedTags: [String] = []
    @State private var customTagDraft = ""
    @State private var hotKeyRetryAttempt = 0
    @State private var hotKeyRetryFeedback: VoiceHotKeyRetryFeedback?

    init(
        voiceEngine: LeafspanVoiceCaptureEngine,
        workspaceRootProvider: @escaping () -> URL?,
        workspaceRootUpdates: AnyPublisher<URL?, Never> = Empty().eraseToAnyPublisher(),
        language: AppLanguage,
        theme: NotesTheme,
        initialMode: QuickCaptureMode = .voice,
        liveCursorStream: LiveCursorVoiceStream,
        onRegisterKeyHandlers: @escaping (_ onSpace: @escaping () -> Void, _ onEscape: @escaping () -> Void, _ onRevert: @escaping () -> Void) -> Void,
        onInsertAtCursor: @escaping (String) -> Bool,
        onSaveClipboard: @escaping () async -> ClipboardQuickCaptureResult,
        onSaved: @escaping (URL?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.voiceEngine = voiceEngine
        self.workspaceRootProvider = workspaceRootProvider
        self.workspaceRootUpdates = workspaceRootUpdates
        self.language = language
        self.theme = theme
        self.liveCursorStream = liveCursorStream
        self.onRegisterKeyHandlers = onRegisterKeyHandlers
        self.onInsertAtCursor = onInsertAtCursor
        self.onSaveClipboard = onSaveClipboard
        self.onSaved = onSaved
        self.onClose = onClose
        let initialRoot = workspaceRootProvider()
        let hasCursor = liveCursorStream.isAvailable
        _activeWorkspaceRoot = State(initialValue: initialRoot)
        _captureMode = State(initialValue: initialMode)
        _hadInitialCursorTarget = State(initialValue: hasCursor)
        _destination = State(initialValue: initialMode == .voice && hasCursor ? .cursorInsert : .shortNote)
    }

    private var displayTags: [String] {
        VoiceQuickCapturePanelPresenter.TagHelper.displayTags(
            selected: selectedTags,
            suggestedTags: suggestedTags
        )
    }

    private var canSave: Bool {
        !isSaving
            && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (destination == .cursorInsert || activeWorkspaceRoot != nil)
    }

    private var statusBadgeTitle: String {
        if voiceEngine.isRecording {
            return language.localized(
                en: "Listening · Space to Pause",
                zh: "监听中 · 空格暂停",
                ja: "録音中 · Spaceで一時停止"
            )
        } else if voiceEngine.isPaused {
            return language.localized(
                en: "Paused · Space to Resume",
                zh: "已暂停 · 空格继续",
                ja: "一時停止中 · Spaceで再開"
            )
        } else {
            return language.localized(
                en: "Start Listening",
                zh: "开始监听",
                ja: "録音開始"
            )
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
                Picker("", selection: $captureMode) {
                    Label(language.text("Text"), systemImage: "square.and.pencil").tag(QuickCaptureMode.text)
                    Label(language.text("Voice"), systemImage: "mic.fill").tag(QuickCaptureMode.voice)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                .onChange(of: captureMode) { _, nextMode in
                    errorMessage = nil
                    if nextMode == .text {
                        voiceEngine.stopRecording()
                    } else {
                        Task {
                            await voiceEngine.startRecording(existingText: draftText) { updated in
                                applyLiveTranscript(updated)
                            }
                        }
                    }
                }
                Spacer()
                Button {
                    saveClipboardFromHUD()
                } label: {
                    Label(language.text("Save Clipboard as Short Note"), systemImage: "doc.on.clipboard")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(activeWorkspaceRoot == nil || isSaving)
                .accessibilityIdentifier("leafspan.voiceCapture.saveClipboard")
            }

            HStack(spacing: 8) {
                if captureMode == .voice {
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
                } else {
                    Text(language.text("Type a quick note…"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("", selection: $destination) {
                    if hadInitialCursorTarget || liveCursorStream.isAvailable {
                        Text(language.localized(en: "At Cursor", zh: "当前光标", ja: "カーソル位置"))
                            .tag(LeafspanVoiceCaptureDestination.cursorInsert)
                    }
                    Text(language.localized(en: "Short Note", zh: "短笔记", ja: "ショートノート"))
                        .tag(LeafspanVoiceCaptureDestination.shortNote)
                }
                .labelsHidden()
                .frame(width: 112)
            }

            TextEditor(text: $draftText)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 112)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                .onChange(of: draftText) { _, newValue in
                    if destination == .cursorInsert, liveCursorStream.isAvailable {
                        didStreamToCursor = liveCursorStream.updateLiveText(newValue)
                    }
                }

            if destination != .cursorInsert && activeWorkspaceRoot != nil {
                shortNoteTagBar
            }

            if case .error(let msg) = voiceEngine.state {
                Text(msg).font(.caption).foregroundStyle(.red)
            } else if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            } else if activeWorkspaceRoot == nil, destination != .cursorInsert {
                Text(VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: language))
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(
                    destination == .cursorInsert && liveCursorStream.isAvailable
                        ? language.localized(
                            en: "Live-streaming to cursor · Space Pause/Resume · ⌘↩ Done",
                            zh: "实时写入当前光标 · 空格暂停/继续 · ⌘↩ 完成",
                            ja: "カーソルへリアルタイム入力 · Spaceで一時停止/再開 · ⌘↩ 完了"
                        )
                        : language.localized(
                            en: "Live-streaming · Supports #tags · Space Pause/Resume · ⌘↩ Save",
                            zh: "实时写入 · 支持 #标签 · 空格暂停/继续 · ⌘↩ 保存",
                            ja: "リアルタイム入力 · #タグ対応 · Spaceで一時停止/再開 · ⌘↩ 保存"
                        )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            VoiceHotKeyStatusBanner(
                registrationState: hotKeyRegistrar.registrationState,
                retryFeedback: hotKeyRetryFeedback,
                language: language,
                onRetry: {
                    hotKeyRetryAttempt += 1
                    let nextState = hotKeyRegistrar.retryInstall()
                    hotKeyRetryFeedback = VoiceGlobalHotKeyRegistrar.retryFeedback(
                        for: nextState,
                        attempt: hotKeyRetryAttempt,
                        language: language
                    )
                }
            )

            HStack {
                Button(language.localized(en: "Cancel (Esc)", zh: "取消 (Esc)", ja: "キャンセル (Esc)")) {
                    cancelAndClose()
                }
                Spacer()
                Button(
                    destination == .cursorInsert && didStreamToCursor
                        ? language.localized(en: "Done (⌘↩)", zh: "完成 (⌘↩)", ja: "完了 (⌘↩)")
                        : language.localized(en: "Save & Close", zh: "写入并关闭", ja: "保存して閉じる")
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
            errorMessage = nil
            if next != .cursorInsert && didStreamToCursor {
                liveCursorStream.revertIfNeeded()
                didStreamToCursor = false
            } else if next == .cursorInsert && !draftText.isEmpty && liveCursorStream.isAvailable {
                didStreamToCursor = liveCursorStream.updateLiveText(draftText)
            }
        }
        .onReceive(workspaceRootUpdates) { nextRoot in
            activeWorkspaceRoot = nextRoot
            if nextRoot != nil {
                errorMessage = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            let liveRoot = workspaceRootProvider()
            if !LeafspanWorkspacePathUtilities.isSamePath(liveRoot, activeWorkspaceRoot) {
                activeWorkspaceRoot = liveRoot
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
        }
        .task {
            guard captureMode == .voice else { return }
            await voiceEngine.startRecording(existingText: draftText) { updated in
                applyLiveTranscript(updated)
            }
        }
        .task(id: activeWorkspaceRoot?.resolvingSymlinksInPath().standardizedFileURL.path ?? "") {
            guard let root = activeWorkspaceRoot else {
                suggestedTags = []
                return
            }
            let loaded = await Task.detached(priority: .utility) {
                LeafspanTagIndex.build(root: root).tags.map(\.name)
            }.value
            guard !Task.isCancelled else { return }
            suggestedTags = loaded
        }
        .onDisappear {
            voiceEngine.stopRecording()
        }
    }

    private var shortNoteTagBar: some View {
        HStack(spacing: 6) {
            TextField(language.localized(en: "Add #tag…", zh: "添加 #标签…", ja: "#タグを追加…"), text: $customTagDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(width: 96)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .onSubmit {
                    commitCustomTagDraft()
                }
                .accessibilityIdentifier("leafspan.voiceCapture.tagInput")

            if !displayTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(displayTags, id: \.self) { tag in
                            let active = VoiceQuickCapturePanelPresenter.TagHelper.contains(tag, in: selectedTags)
                            Button {
                                VoiceQuickCapturePanelPresenter.TagHelper.toggle(
                                    tag,
                                    in: &selectedTags,
                                    suggestedTags: suggestedTags
                                )
                            } label: {
                                Text("#\(tag)")
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color.white : Color.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(active ? theme.brandAccent : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .accessibilityRemoveTraits(active ? [] : .isSelected)
                        }
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func commitCustomTagDraft() {
        let parsed = VoiceQuickCapturePanelPresenter.TagHelper.parseDraft(customTagDraft)
        guard !parsed.isEmpty else { return }
        VoiceQuickCapturePanelPresenter.TagHelper.insertDraft(
            customTagDraft,
            into: &selectedTags,
            suggestedTags: suggestedTags
        )
        customTagDraft = ""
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

    private func saveClipboardFromHUD() {
        guard !isSaving else { return }
        activeWorkspaceRoot = workspaceRootProvider()
        isSaving = true
        errorMessage = nil
        Task {
            let outcome = await onSaveClipboard()
            isSaving = false
            activeWorkspaceRoot = workspaceRootProvider()
            switch outcome {
            case .saved(let url):
                voiceEngine.stopRecording()
                if didStreamToCursor {
                    liveCursorStream.revertIfNeeded()
                    didStreamToCursor = false
                }
                onSaved(url)
            case .emptyClipboard:
                NSSound.beep()
                errorMessage = VoiceQuickCapturePanelPresenter.clipboardEmptyNotice(language: language)
            case .workspaceRequired:
                errorMessage = VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: language)
            case .failed(let message):
                errorMessage = message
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
        guard !isSaving else { return }
        errorMessage = nil
        voiceEngine.stopRecording()
        let cleaned = LeafspanVoiceCaptureFormatting.normalizeTranscript(draftText)
        guard !cleaned.isEmpty else { return }

        switch destination {
        case .cursorInsert:
            let outcome = LiveCursorVoiceStream.commitCursorCapture(
                text: cleaned,
                didStreamToCursor: &didStreamToCursor,
                stream: liveCursorStream,
                insertFallback: onInsertAtCursor
            )
            switch outcome {
            case .committedStream, .insertedFallback:
                onSaved(nil)
            case .failedNoCursor:
                errorMessage = VoiceQuickCapturePanelPresenter.noActiveCursorMessage(language: language)
            }

        case .shortNote, .documentSummary:
            let liveRoot = workspaceRootProvider()
            activeWorkspaceRoot = liveRoot
            guard let root = liveRoot else {
                errorMessage = VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: language)
                return
            }
            isSaving = true
            let finalTags = VoiceQuickCapturePanelPresenter.TagHelper.mergedTags(
                selected: selectedTags,
                pendingDraft: customTagDraft,
                bodyText: cleaned,
                suggestedTags: suggestedTags
            )
            let noteSource = captureMode == .voice ? "voice-mac" : "quick-note-mac"
            Task {
                do {
                    let url = try await Task.detached(priority: .userInitiated) {
                        try LeafspanShortNoteStore.createShortNote(
                            body: cleaned,
                            tags: finalTags,
                            source: noteSource,
                            workspaceRoot: root
                        )
                    }.value
                    isSaving = false
                    onSaved(url)
                } catch {
                    isSaving = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
