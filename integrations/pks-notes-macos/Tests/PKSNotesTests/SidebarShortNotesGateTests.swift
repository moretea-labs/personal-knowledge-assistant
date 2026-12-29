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
}
