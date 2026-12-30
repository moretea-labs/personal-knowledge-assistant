import Carbon
import LeafspanShared
import XCTest
@testable import PKSNotes

final class SidebarShortNotesGateTests: XCTestCase {
    func testMutationGatePreventsDoubleSubmitForInlineSaveMergeMigrationAndPerItemActions() {
        var gate = SidebarShortNotesMutationGate()

        XCTAssertTrue(gate.beginInlineSave())
        XCTAssertFalse(gate.beginInlineSave(), "Concurrent inline short-note saves must be blocked.")
        gate.endInlineSave()
        XCTAssertTrue(gate.beginInlineSave())
        gate.endInlineSave()

        XCTAssertTrue(gate.beginMerge())
        XCTAssertFalse(gate.beginMerge(), "Concurrent merge-to-long-note taps must not duplicate merged files.")
        gate.endMerge()

        XCTAssertTrue(gate.beginLegacyMigration())
        XCTAssertFalse(gate.beginLegacyMigration())
        gate.endLegacyMigration()

        let noteA = URL(fileURLWithPath: "/tmp/vault/Short Notes/2026-12-26-a.md")
        let noteADot = URL(fileURLWithPath: "/tmp/vault/Short Notes/./2026-12-26-a.md")
        let noteB = URL(fileURLWithPath: "/tmp/vault/Short Notes/2026-12-26-b.md")
        XCTAssertTrue(gate.beginItemMutation(noteA))
        XCTAssertFalse(gate.beginItemMutation(noteADot), "Equivalent standardized URL must be blocked while in flight.")
        XCTAssertTrue(gate.beginItemMutation(noteB), "Different short-note URL remains allowed.")
        gate.endItemMutation(noteADot)
        XCTAssertTrue(gate.beginItemMutation(noteA))
        gate.endItemMutation(noteA)
        gate.endItemMutation(noteB)
    }

    func testSidebarShortNotesFilterSupportsPinnedVoiceCaseInsensitiveTagsAndMergeReset() {
        let now = Date()
        let entry1 = LeafspanShortNoteStore.Entry(
            url: URL(fileURLWithPath: "/tmp/vault/Short Notes/1.md"),
            note: LeafspanShortNote(
                id: "Short Notes/1.md",
                relativePath: "Short Notes/1.md",
                title: "Pinned Voice",
                body: "Pinned Voice",
                previewText: "Pinned Voice",
                tags: ["Work", "idea"],
                isPinned: true,
                createdAt: now,
                modifiedAt: now,
                source: "voice-macos"
            )
        )
        let entry2 = LeafspanShortNoteStore.Entry(
            url: URL(fileURLWithPath: "/tmp/vault/Short Notes/2.md"),
            note: LeafspanShortNote(
                id: "Short Notes/2.md",
                relativePath: "Short Notes/2.md",
                title: "Regular",
                body: "Regular",
                previewText: "Regular",
                tags: ["work"],
                isPinned: false,
                createdAt: now,
                modifiedAt: now,
                source: "macos"
            )
        )
        let entries = [entry1, entry2]

        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .all).count, 2)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .pinned).count, 1)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .voice).count, 1)
        XCTAssertEqual(SidebarShortNotesFilter.filter(entries, by: .tag("WORK")).count, 2)

        XCTAssertFalse(SidebarShortNotesFilter.canEnterMerge(itemCount: 0))
        XCTAssertFalse(SidebarShortNotesFilter.canEnterMerge(itemCount: 1))
        XCTAssertTrue(SidebarShortNotesFilter.canEnterMerge(itemCount: 2))

        // Entering merge mode from a filter with < 2 matches resets to .all
        XCTAssertEqual(
            SidebarShortNotesFilter.filterForEnteringMerge(current: .pinned, entries: entries),
            .all
        )
        XCTAssertEqual(
            SidebarShortNotesFilter.filterForEnteringMerge(current: .tag("work"), entries: entries),
            .tag("work")
        )

        // Reconciling drops stale filters
        XCTAssertEqual(SidebarShortNotesFilter.reconciled(.voice, for: [entry2]), .all)
        XCTAssertEqual(SidebarShortNotesFilter.reconciled(.tag("WORK"), for: [entry2]), .tag("WORK"))
    }

    @MainActor
    func testCloudDownloadFeedbackMessageCoversErrorsRequestedAndEmptyInAllLanguages() {
        let errorResult = LeafspanCloudDownloadResult(
            requestedCount: 0,
            failedItems: [LeafspanCloudDownloadFailure(url: URL(fileURLWithPath: "/tmp/a.md"), message: "Offline")]
        )
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: errorResult, language: .english),
            "Offline"
        )

        let requested = LeafspanCloudDownloadResult(requestedCount: 3)
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: requested, language: .english),
            "Requested iCloud download for 3 short notes."
        )
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: requested, language: .simplifiedChinese),
            "已请求从 iCloud 下载 3 条短笔记。"
        )
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: requested, language: .japanese),
            "3 件のショートノートの iCloud ダウンロードをリクエストしました。"
        )

        let empty = LeafspanCloudDownloadResult(requestedCount: 0)
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: empty, language: .english),
            "No downloadable iCloud placeholders found."
        )
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: empty, language: .simplifiedChinese),
            "未发现可下载的 iCloud 占位文件。"
        )
        XCTAssertEqual(
            SidebarShortNotesView.cloudDownloadFeedbackMessage(for: empty, language: .japanese),
            "ダウンロード可能な iCloud プレースホルダが見つかりません。"
        )
    }

    @MainActor
    func testClipboardQuickCaptureEmptyAndWorkspaceNoticesSupportAllLanguages() throws {
        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: .english),
            "Open a workspace in Leafspan first to save to Short Note."
        )
        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: .simplifiedChinese),
            "请先在 Leafspan 中打开一个工作区，才能保存到短笔记。"
        )
        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.workspaceRequiredMessage(language: .japanese),
            "ショートノートに保存するには、先に Leafspan でワークスペースを開いてください。"
        )

        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.clipboardEmptyNotice(language: .english),
            "Clipboard is empty."
        )
        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.clipboardEmptyNotice(language: .simplifiedChinese),
            "剪贴板为空。"
        )
        XCTAssertEqual(
            VoiceQuickCapturePanelPresenter.clipboardEmptyNotice(language: .japanese),
            "クリップボードが空です。"
        )

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardEmptyNotice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let model = NotesModel()
        VoiceQuickCapturePanelPresenter.saveClipboardShortNote(
            rawText: "   \n\t ",
            root: root,
            model: model,
            language: .japanese
        )
        XCTAssertEqual(model.message, "クリップボードが空です。")
    }

    @MainActor
    func testRelativeDateAndCoordinatorErrorsSupportEnglishChineseAndJapanese() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let fiveMinutesAgo = now.addingTimeInterval(-300)

        let en = SidebarShortNotesView.formattedRelativeDate(fiveMinutesAgo, language: .english, relativeTo: now)
        let zh = SidebarShortNotesView.formattedRelativeDate(fiveMinutesAgo, language: .simplifiedChinese, relativeTo: now)
        let ja = SidebarShortNotesView.formattedRelativeDate(fiveMinutesAgo, language: .japanese, relativeTo: now)
        XCTAssertFalse(en.isEmpty)
        XCTAssertFalse(zh.isEmpty)
        XCTAssertFalse(ja.isEmpty)
        XCTAssertNotEqual(ja, en)
        XCTAssertNotEqual(ja, zh)

        XCTAssertEqual(
            WorkspaceShortNoteError.saveRequired.localizedDescription(for: .english),
            "Save or resolve changes to the current note before continuing."
        )
        XCTAssertEqual(
            WorkspaceShortNoteError.saveRequired.localizedDescription(for: .simplifiedChinese),
            "请先保存或处理当前笔记的未保存更改，再执行此操作。"
        )
        XCTAssertEqual(
            WorkspaceShortNoteError.saveRequired.localizedDescription(for: .japanese),
            "続行する前に現在のノートの変更を保存または解決してください。"
        )
        XCTAssertEqual(
            WorkspaceShortNoteError.cannotManage.localizedDescription(for: .japanese),
            "この操作はアクティブなワークスペース内のショートノートに対してのみ利用できます。"
        )
    }

    @MainActor
    func testVoiceGlobalHotKeyRegistrationStateMappingAndTrilingualCopy() {
        XCTAssertEqual(
            VoiceGlobalHotKeyRegistrar.resolveRegistrationState(handlerStatus: noErr, hotKeyStatus: noErr),
            .registered
        )
        XCTAssertTrue(VoiceGlobalHotKeyRegistrationState.registered.isRegistered)
        XCTAssertFalse(VoiceGlobalHotKeyRegistrationState.registered.hasConflictOrFailure)

        let conflictState = VoiceGlobalHotKeyRegistrar.resolveRegistrationState(
            handlerStatus: noErr,
            hotKeyStatus: OSStatus(eventHotKeyExistsErr)
        )
        XCTAssertEqual(conflictState, .conflict(OSStatus(eventHotKeyExistsErr)))
        XCTAssertFalse(conflictState.isRegistered)
        XCTAssertTrue(conflictState.hasConflictOrFailure)

        let handlerFailed = VoiceGlobalHotKeyRegistrar.resolveRegistrationState(handlerStatus: -50, hotKeyStatus: noErr)
        XCTAssertEqual(handlerFailed, .failed(-50))
        XCTAssertTrue(handlerFailed.hasConflictOrFailure)

        let hotKeyFailed = VoiceGlobalHotKeyRegistrar.resolveRegistrationState(handlerStatus: noErr, hotKeyStatus: -9870)
        XCTAssertEqual(hotKeyFailed, .failed(-9870))

        XCTAssertEqual(
            VoiceGlobalHotKeyRegistrar.menuBarVoiceTitle(for: .registered, language: .english),
            "Voice Flash Capture (⌃⌥Space)"
        )
        XCTAssertEqual(
            VoiceGlobalHotKeyRegistrar.menuBarVoiceTitle(for: conflictState, language: .english),
            "Voice Flash Capture"
        )
        XCTAssertEqual(
            VoiceGlobalHotKeyRegistrar.menuBarVoiceTitle(for: conflictState, language: .simplifiedChinese),
            "打开悬浮语音闪记"
        )
        XCTAssertEqual(
            VoiceGlobalHotKeyRegistrar.menuBarVoiceTitle(for: conflictState, language: .japanese),
            "音声フラッシュキャプチャ"
        )

        XCTAssertNil(VoiceGlobalHotKeyRegistrar.conflictNotice(for: .registered, language: .english))
        XCTAssertNil(VoiceGlobalHotKeyRegistrar.shortConflictSummary(for: .unregistered, language: .english))

        for lang in [AppLanguage.english, .simplifiedChinese, .japanese] {
            XCTAssertNotNil(VoiceGlobalHotKeyRegistrar.conflictNotice(for: conflictState, language: lang))
            XCTAssertNotNil(VoiceGlobalHotKeyRegistrar.conflictNotice(for: hotKeyFailed, language: lang))
            XCTAssertNotNil(VoiceGlobalHotKeyRegistrar.shortConflictSummary(for: conflictState, language: lang))
            XCTAssertNotNil(VoiceGlobalHotKeyRegistrar.shortConflictSummary(for: hotKeyFailed, language: lang))
            XCTAssertFalse(VoiceGlobalHotKeyRegistrar.sidebarTooltip(for: conflictState, language: lang).isEmpty)
            XCTAssertFalse(VoiceGlobalHotKeyRegistrar.retryButtonLabel(language: lang).isEmpty)
            XCTAssertFalse(VoiceGlobalHotKeyRegistrar.retryMenuItemLabel(language: lang).isEmpty)
        }
    }

    @MainActor
    func testSaveClipboardShortNoteResultCoversWorkspaceRequiredEmptyAndSuccess() async throws {
        let model = NotesModel()
        let missingWorkspace = await VoiceQuickCapturePanelPresenter.saveClipboardShortNoteResult(
            rawText: "Clipped idea",
            root: nil,
            model: model,
            language: .english
        )
        XCTAssertEqual(missingWorkspace, .workspaceRequired)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardResult-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let emptyOutcome = await VoiceQuickCapturePanelPresenter.saveClipboardShortNoteResult(
            rawText: "  \n\t ",
            root: root,
            model: model,
            language: .english
        )
        XCTAssertEqual(emptyOutcome, .emptyClipboard)
        XCTAssertEqual(model.message, "Clipboard is empty.")

        let savedOutcome = await VoiceQuickCapturePanelPresenter.saveClipboardShortNoteResult(
            rawText: "https://leafspan.app/docs",
            root: root,
            model: model,
            language: .japanese
        )
        guard case .saved(let savedURL) = savedOutcome else {
            return XCTFail("Expected saved URL, got \(savedOutcome)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedURL.path))
        let content = try String(contentsOf: savedURL, encoding: .utf8)
        XCTAssertTrue(content.contains("source: clipboard-mac"))
        XCTAssertTrue(content.contains("[leafspan.app](https://leafspan.app/docs)"))
        XCTAssertEqual(model.message, "クリップボードの内容をショートノートに保存しました。")
    }

    @MainActor
    func testVoiceGlobalHotKeyRetryFeedbackReflectsAttemptsAndSuccessAcrossLanguages() {
        let conflict = VoiceGlobalHotKeyRegistrationState.conflict(OSStatus(eventHotKeyExistsErr))
        let failed = VoiceGlobalHotKeyRegistrationState.failed(-9870)

        XCTAssertNil(VoiceGlobalHotKeyRegistrar.retryFeedback(for: conflict, attempt: 0, language: .english))
        XCTAssertNil(VoiceGlobalHotKeyRegistrar.retryFeedback(for: .unregistered, attempt: 1, language: .english))

        for lang in [AppLanguage.english, .simplifiedChinese, .japanese] {
            let firstConflict = VoiceGlobalHotKeyRegistrar.retryFeedback(for: conflict, attempt: 1, language: lang)
            let secondConflict = VoiceGlobalHotKeyRegistrar.retryFeedback(for: conflict, attempt: 2, language: lang)
            XCTAssertEqual(firstConflict?.isSuccess, false)
            XCTAssertEqual(secondConflict?.isSuccess, false)
            XCTAssertEqual(secondConflict?.attempt, 2)
            XCTAssertNotEqual(firstConflict?.message, secondConflict?.message)

            let firstFailed = VoiceGlobalHotKeyRegistrar.retryFeedback(for: failed, attempt: 1, language: lang)
            let secondFailed = VoiceGlobalHotKeyRegistrar.retryFeedback(for: failed, attempt: 2, language: lang)
            XCTAssertEqual(firstFailed?.isSuccess, false)
            XCTAssertTrue(firstFailed?.message.contains("-9870") == true)
            XCTAssertNotEqual(firstFailed?.message, secondFailed?.message)

            let recovered = VoiceGlobalHotKeyRegistrar.retryFeedback(for: .registered, attempt: 3, language: lang)
            XCTAssertEqual(recovered?.isSuccess, true)
            XCTAssertTrue(recovered?.message.contains("⌃⌥Space") == true)
        }
    }

    @MainActor
    func testSaveClipboardShortNoteSkipsModelRefreshAndMessageWhenWorkspaceSwitchesMidSave() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardSwitchGuard-\(UUID().uuidString)", isDirectory: true)
        let rootA = base.appendingPathComponent("WorkspaceA", isDirectory: true)
        let rootB = base.appendingPathComponent("WorkspaceB", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let model = NotesModel()
        XCTAssertTrue(model.openWorkspace(rootA))
        model.message = "Existing workspace message"

        let outcome = await VoiceQuickCapturePanelPresenter.saveClipboardShortNoteResult(
            rawText: "Captured before switching",
            root: rootA,
            model: model,
            language: .english,
            persistShortNote: { body, tags, source, targetRoot in
                let savedURL = try LeafspanShortNoteStore.createShortNote(
                    body: body,
                    tags: tags,
                    source: source,
                    workspaceRoot: targetRoot
                )
                await MainActor.run {
                    _ = model.openWorkspace(rootB)
                    model.message = "Workspace B sentinel"
                }
                return savedURL
            }
        )

        guard case .saved(let savedURL) = outcome else {
            return XCTFail("Expected .saved, got \(outcome)")
        }
        XCTAssertTrue(LeafspanWorkspacePathUtilities.isDescendant(savedURL, ofFolder: rootA))
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedURL.path))
        XCTAssertEqual(model.root?.resolvingSymlinksInPath().standardizedFileURL, rootB.resolvingSymlinksInPath().standardizedFileURL)
        XCTAssertEqual(model.message, "Workspace B sentinel")
        XCTAssertFalse(
            VoiceQuickCapturePanelPresenter.shouldApplyClipboardSaveSideEffects(
                initialModelRoot: rootA,
                currentModelRoot: nil,
                savedRoot: rootA
            )
        )
        XCTAssertTrue(
            VoiceQuickCapturePanelPresenter.shouldApplyClipboardSaveSideEffects(
                initialModelRoot: rootA,
                currentModelRoot: rootA,
                savedRoot: rootA
            )
        )
    }

    func testSidebarShortNotesWorkspaceResultGuard() throws {
        let suffix = UUID().uuidString
        let rootA = URL(fileURLWithPath: "/private/tmp/leafspan-ws-a-\(suffix)", isDirectory: true)
        let rootASymlink = URL(fileURLWithPath: "/tmp/leafspan-ws-a-\(suffix)", isDirectory: true)
        let rootB = URL(fileURLWithPath: "/private/tmp/leafspan-ws-b-\(suffix)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }

        XCTAssertTrue(SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: rootA, currentRoot: rootA))
        XCTAssertTrue(SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: rootA, currentRoot: rootASymlink))
        XCTAssertFalse(SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: rootA, currentRoot: rootB))
        XCTAssertFalse(SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: rootA, currentRoot: nil))
    }

    func testProtectedShortNoteFilteringHandlesExactAncestorAndICloudPlaceholders() {
        let now = Date()
        let makeEntry: (String) -> LeafspanShortNoteStore.Entry = { relPath in
            LeafspanShortNoteStore.Entry(
                url: URL(fileURLWithPath: "/tmp/vault/\(relPath)"),
                note: LeafspanShortNote(
                    id: relPath,
                    relativePath: relPath,
                    title: relPath,
                    body: relPath,
                    previewText: relPath,
                    tags: [],
                    isPinned: false,
                    createdAt: now,
                    modifiedAt: now,
                    source: "macos"
                )
            )
        }
        let entries = [
            makeEntry("Short Notes/public.md"),
            makeEntry("Short Notes/secret.md"),
            makeEntry("Short Notes/.secret.md.icloud"),
            makeEntry("Short Notes/Private/diary.md")
        ]
        let protected: Set<String> = ["Short Notes/secret.md", "Short Notes/Private"]
        let visible = LeafspanShortNoteStore.unprotectedEntries(entries, protectedFilePaths: protected)
        XCTAssertEqual(visible.map(\.note.relativePath), ["Short Notes/public.md"])
    }

    @MainActor
    func testMergeDefaultTitleAndCompletionMessageSupportAllLanguages() {
        XCTAssertEqual(SidebarShortNotesView.defaultMergeTitle(language: .english), "Short Notes Synthesis")
        XCTAssertEqual(SidebarShortNotesView.defaultMergeTitle(language: .simplifiedChinese), "短笔记汇编")
        XCTAssertEqual(SidebarShortNotesView.defaultMergeTitle(language: .japanese), "ショートノートまとめ")

        XCTAssertEqual(
            SidebarShortNotesView.mergeCompletionMessage(count: 3, removedOriginals: false, language: .english),
            "Merged 3 short notes into a long note (originals kept)."
        )
        XCTAssertEqual(
            SidebarShortNotesView.mergeCompletionMessage(count: 3, removedOriginals: true, language: .simplifiedChinese),
            "已将 3 条短笔记合并为长笔记（原短笔记已移至废纸篓）。"
        )
        XCTAssertEqual(
            SidebarShortNotesView.mergeCompletionMessage(count: 2, removedOriginals: true, language: .japanese),
            "2 件のショートノートを長いノートに統合しました（元のノートはゴミ箱に移動しました）。"
        )
    }
}
