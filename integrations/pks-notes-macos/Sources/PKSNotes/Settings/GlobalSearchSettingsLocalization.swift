import Foundation
import LeafspanShared

/// Trilingual EN/ZH/JA copy helpers for the macOS Global Search settings tab and attachment preview.
enum GlobalSearchSettingsCopy {
    static func enableShortcut(_ l: AppLanguage) -> String {
        l.localized(en: "Enable global search shortcut", zh: "启用全局搜索快捷键", ja: "グローバル検索ショートカットを有効にする")
    }
    static func shortcutLabel(_ l: AppLanguage) -> String {
        l.localized(en: "Shortcut", zh: "快捷键", ja: "ショートカット")
    }
    static func recordingHint(_ l: AppLanguage) -> String {
        l.localized(en: "Press at least two modifiers and a key; press Esc to cancel.", zh: "同时按下至少两个修饰键和一个按键；按 Esc 取消", ja: "2つ以上の修飾キーと1つのキーを同時に押してください（Esc でキャンセル）")
    }
    static func globalSearchSubtitle(_ l: AppLanguage) -> String {
        l.localized(en: "Search active workspace notes, PDFs, files, and apps from anywhere.", zh: "随时搜索工作区笔记正文、PDF、文件与本机应用。", ja: "アクティブなワークスペースのノート本文・PDF・ファイル・アプリをどこからでも検索できます。")
    }
    static func openGlobalSearch(_ l: AppLanguage) -> String {
        l.localized(en: "Open Global Search", zh: "打开全局搜索", ja: "グローバル検索を開く")
    }
    static func globalSearchHeader(_ l: AppLanguage) -> String {
        l.localized(en: "Global Search", zh: "全局搜索", ja: "グローバル検索")
    }
    static func activeWorkspaceTitle(_ l: AppLanguage) -> String {
        l.localized(en: "Active Workspace (Always Free)", zh: "当前工作区（始终免费）", ja: "現在のワークスペース（常に無料）")
    }
    static func activeWorkspaceSubtitle(_ l: AppLanguage) -> String {
        l.localized(en: "Instant local search across Markdown content, PDFs, and filenames — no setup required.", zh: "自动本地检索 Markdown 正文、PDF 与文件名，无需额外索引配置。", ja: "Markdown 本文・PDF・ファイル名をローカルで即時検索します（設定不要）。")
    }
    static func searchScopeHeader(_ l: AppLanguage) -> String {
        l.localized(en: "Search Scope & Additional Libraries", zh: "搜索范围与扩展资料库", ja: "検索範囲と追加ライブラリ")
    }
    static func exclusionPlaceholder(_ l: AppLanguage) -> String {
        l.localized(en: "e.g. Archive/, drafts/, *.tmp", zh: "例如：Archive/、drafts/、*.tmp", ja: "例: Archive/, drafts/, *.tmp")
    }
    static func addRule(_ l: AppLanguage) -> String {
        l.localized(en: "Add", zh: "添加规则", ja: "追加")
    }
    static func noExclusionRules(_ l: AppLanguage) -> String {
        l.localized(en: "No global exclusion rules. Rules in .leafspanignore are still applied automatically.", zh: "未设置全局排除规则。根目录中的 .leafspanignore 规则仍会自动生效。", ja: "グローバル除外ルールはありません。.leafspanignore のルールは引き続き自動適用されます。")
    }
    static func removeExclusionRule(_ l: AppLanguage) -> String {
        l.localized(en: "Remove Exclusion Rule", zh: "移除排除规则", ja: "除外ルールを削除")
    }
    static func exclusionRulesNote(_ l: AppLanguage) -> String {
        l.localized(en: "Supports folder names, relative paths, and globs (merged with .leafspanignore). Applies to additional libraries on next refresh.", zh: "支持文件夹名、相对路径和通配符（与 .leafspanignore 叠加）。额外资料库在下次刷新时生效。", ja: "フォルダ名・相対パス・グロブに対応（.leafspanignore と併用）。追加ライブラリには次回更新時に適用されます。")
    }
    static func excludedFoldersHeader(_ l: AppLanguage) -> String {
        l.localized(en: "Excluded Folders & Patterns", zh: "排除文件夹与规则", ja: "除外フォルダとルール")
    }
    static func proMultiFolderTitle(_ l: AppLanguage) -> String {
        l.localized(en: "Multi-Folder Full-Text Search", zh: "扩展多目录离线全文搜索", ja: "マルチフォルダ全文検索")
    }
    static func proMultiFolderBody(_ l: AppLanguage) -> String {
        l.localized(en: "Add extra local folders to Leafspan's instant offline full-text & PDF index with one-time Pro.", zh: "一次买断 Pro，可将任意额外本地文件夹纳入离线全文与 PDF 索引。", ja: "買い切り Pro で、任意のローカルフォルダをオフラインの全文・PDF インデックスに追加できます。")
    }
    static func addFolder(_ l: AppLanguage) -> String {
        l.localized(en: "Add Folder…", zh: "添加文件夹…", ja: "フォルダを追加…")
    }
    static func searchAdditionalFolders(_ l: AppLanguage) -> String {
        l.localized(en: "Search additional library folders", zh: "搜索额外资料库文件夹", ja: "追加ライブラリフォルダを検索")
    }
    static func indexAdditionalPDFText(_ l: AppLanguage) -> String {
        l.localized(en: "Index PDF text in additional libraries", zh: "索引额外资料库中的 PDF 正文", ja: "追加ライブラリ内の PDF 本文をインデックス")
    }
    static func indexAdditionalPDFNote(_ l: AppLanguage) -> String {
        l.localized(en: "Extracts embedded PDF text locally (no uploads, no OCR). Applies on next refresh.", zh: "离线提取 PDF 内嵌文本（不上传、不执行 OCR），下次刷新时生效。", ja: "PDF 内のテキストをローカルで抽出します（送信なし・OCR なし）。次回更新時に適用されます。")
    }
    static func noAdditionalFolders(_ l: AppLanguage) -> String {
        l.localized(en: "No additional library folders added yet.", zh: "尚未添加额外资料库文件夹。", ja: "追加ライブラリフォルダはまだありません。")
    }
    static func refreshAll(_ l: AppLanguage) -> String {
        l.localized(en: "Refresh All", zh: "全部刷新", ja: "すべて更新")
    }
    static func indexSize(_ sizeText: String, language l: AppLanguage) -> String {
        l.localized(en: "Index \(sizeText)", zh: "索引 \(sizeText)", ja: "インデックス \(sizeText)")
    }
    static func refreshIndex(_ l: AppLanguage) -> String {
        l.localized(en: "Refresh Index", zh: "刷新索引", ja: "インデックスを更新")
    }
    static func removeLibrary(_ l: AppLanguage) -> String {
        l.localized(en: "Remove Library", zh: "移除资料库", ja: "ライブラリを削除")
    }
    static func maintenanceTitle(_ l: AppLanguage) -> String {
        l.localized(en: "Index Health, Storage & Attachments", zh: "索引维护、缓存与附件巡检", ja: "インデックス状態・ストレージ・添付ファイル")
    }
    static func advancedHeader(_ l: AppLanguage) -> String {
        l.localized(en: "Advanced", zh: "高级维护", ja: "詳細メンテナンス")
    }
    static func automaticMaintenance(_ l: AppLanguage) -> String {
        l.localized(en: "Automatic maintenance", zh: "自动维护（默认开启）", ja: "自動メンテナンス")
    }
    static func originalDocuments(_ l: AppLanguage) -> String {
        l.localized(en: "Original Documents (Never Deleted)", zh: "原始文档（不纳入清理）", ja: "元のドキュメント（削除対象外）")
    }
    static func reclaimableDerivedData(_ l: AppLanguage) -> String {
        l.localized(en: "Reclaimable Derived Data", zh: "可清理派生数据", ja: "削除可能な派生データ")
    }
    static func storageBreakdown(index: String, caches: String, history: String, temp: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Index \(index) · Caches \(caches) · History/Trash \(history) · Temp \(temp)",
            zh: "索引 \(index) · 缓存 \(caches) · 历史/回收站 \(history) · 临时 \(temp)",
            ja: "インデックス \(index) · キャッシュ \(caches) · 履歴/ゴミ箱 \(history) · 一時ファイル \(temp)"
        )
    }
    static func neverRun(_ l: AppLanguage) -> String {
        l.localized(en: "Never", zh: "尚未执行", ja: "未実行")
    }
    static func maintenanceSummaryLine(lastRun: String, deferred: Int, integrity: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Last run: \(lastRun) · Deferred: \(deferred) · Integrity: \(integrity)",
            zh: "上次维护：\(lastRun) · 待下载：\(deferred) · 完整性：\(integrity)",
            ja: "最終実行: \(lastRun) · 保留中: \(deferred) · 整合性: \(integrity)"
        )
    }
    static func lastError(_ err: String, language l: AppLanguage) -> String {
        l.localized(en: "Last error: \(err)", zh: "最近错误：\(err)", ja: "最近のエラー: \(err)")
    }
    static func clearCaches(_ l: AppLanguage) -> String {
        l.localized(en: "Clear Caches", zh: "清理缓存", ja: "キャッシュを消去")
    }
    static func optimizeIndex(_ l: AppLanguage) -> String {
        l.localized(en: "Optimize Index", zh: "优化索引", ja: "インデックスを最適化")
    }
    static func checkIntegrity(_ l: AppLanguage) -> String {
        l.localized(en: "Check Integrity", zh: "完整性检查", ja: "整合性をチェック")
    }
    static func rebuildIndex(_ l: AppLanguage) -> String {
        l.localized(en: "Rebuild Index", zh: "重建索引", ja: "インデックスを再構築")
    }
    static func checkOrphanedAttachments(_ l: AppLanguage) -> String {
        l.localized(en: "Check Orphaned Attachments", zh: "检查孤立附件", ja: "孤立した添付ファイルを確認")
    }
    static func exportLocalDiagnostics(_ l: AppLanguage) -> String {
        l.localized(en: "Export Local Diagnostics", zh: "导出本地诊断", ja: "ローカル診断を書き出す")
    }
    static func diagnosticsPrivacyNote(_ l: AppLanguage) -> String {
        l.localized(en: "Diagnostics stay on your Mac; no document content or paths are ever uploaded.", zh: "诊断仅保留在本地，不上传任何文档正文或个人路径。", ja: "診断データは Mac 内にのみ保存され、本文やパスが送信されることはありません。")
    }
    static func preview(_ l: AppLanguage) -> String {
        l.localized(en: "Preview", zh: "预览", ja: "プレビュー")
    }
    static func moveToTrash(_ l: AppLanguage) -> String {
        l.localized(en: "Move to Trash", zh: "移入回收站", ja: "ゴミ箱に移動")
    }
    static func moreOrphanedCount(_ count: Int, language l: AppLanguage) -> String {
        l.localized(en: "and \(count) more…", zh: "另有 \(count) 个未显示…", ja: "他 \(count) 件…")
    }
    static func recycleBinHeader(_ l: AppLanguage) -> String {
        l.localized(en: "Attachment Recycle Bin (Recoverable)", zh: "附件回收站（可恢复）", ja: "添付ファイルのゴミ箱（復元可能）")
    }
    static func restore(_ l: AppLanguage) -> String {
        l.localized(en: "Restore", zh: "恢复", ja: "復元")
    }
    static func pressKeys(_ l: AppLanguage) -> String {
        l.localized(en: "Press keys…", zh: "按下快捷键…", ja: "キーを入力…")
    }
    static func customShortcut(_ l: AppLanguage) -> String {
        l.localized(en: "Custom…", zh: "自定义…", ja: "カスタム…")
    }
    static func presetInUse(_ label: String, language l: AppLanguage) -> String {
        l.localized(
            en: "\(label) is in use by another app; previous shortcut kept.",
            zh: "\(label) 已被其他应用占用，原快捷键已保留",
            ja: "\(label) は他のアプリで使用中のため、以前のショートカットを保持しました。"
        )
    }
    static func reclaimableBadge(_ sizeText: String, language l: AppLanguage) -> String {
        l.localized(en: "\(sizeText) reclaimable", zh: "可清理 \(sizeText)", ja: "\(sizeText) 削除可能")
    }
    static func integrityLabel(_ status: LeafspanIntegrityStatus, language l: AppLanguage) -> String {
        switch status {
        case .healthy: l.localized(en: "Healthy", zh: "正常", ja: "正常")
        case .corrupt: l.localized(en: "Corrupt", zh: "异常", ja: "破損")
        case .unavailable: l.localized(en: "Unavailable", zh: "不可用", ja: "利用不可")
        case .unknown: l.localized(en: "Auto", zh: "自动维护", ja: "自動")
        }
    }
    static func openPanelAddPrompt(_ l: AppLanguage) -> String {
        l.localized(en: "Add", zh: "添加", ja: "追加")
    }
    static func requireTwoModifiersHint(_ l: AppLanguage) -> String {
        l.localized(en: "Use at least two modifiers to avoid system shortcuts.", zh: "请使用至少两个修饰键，避免与系统快捷键冲突", ja: "システムショートカットとの競合を避けるため、2つ以上の修飾キーを含めてください。")
    }
    static func shortcutUnavailableHint(_ l: AppLanguage) -> String {
        l.localized(en: "Shortcut unavailable; previous shortcut retained.", zh: "快捷键被占用，原快捷键已保留", ja: "このショートカットは使用できないため、以前の設定を保持しました。")
    }
    static func storedInCloudTitle(_ l: AppLanguage) -> String {
        l.localized(en: "Stored in iCloud", zh: "此附件仅在 iCloud 中", ja: "iCloud に保存されています")
    }
    static func storedInCloudBody(_ l: AppLanguage) -> String {
        l.localized(en: "Not downloaded locally. Download it in Finder to preview.", zh: "尚未下载到本地，请在 Finder 中下载后再预览。", ja: "まだローカルにダウンロードされていません。Finder でダウンロードしてからプレビューしてください。")
    }
    static func revealInFinder(_ l: AppLanguage) -> String {
        l.localized(en: "Reveal in Finder", zh: "在 Finder 中显示", ja: "Finder で表示")
    }
    static func close(_ l: AppLanguage) -> String {
        l.localized(en: "Close", zh: "关闭", ja: "閉じる")
    }
}

/// Trilingual EN/ZH/JA status and feedback copy for `EmbeddedPKSLibrarySettingsModel`.
enum EmbeddedLibraryStatusCopy {
    static func addedButIndexingFailed(_ l: AppLanguage) -> String {
        l.localized(
            en: "Library added, but indexing failed. Use Refresh to retry.",
            zh: "已添加资料库，但索引失败。请点击刷新重试。",
            ja: "ライブラリを追加しましたが、インデックス作成に失敗しました。「更新」から再試行してください。"
        )
    }
    static func overlapsWorkspace(_ l: AppLanguage) -> String {
        l.localized(
            en: "This folder overlaps the active workspace and does not need a duplicate index.",
            zh: "此文件夹与当前工作区重叠，无需重复建立索引",
            ja: "このフォルダは現在のワークスペースと重複しているため、重複インデックスは不要です。"
        )
    }
    static func unableToAddFolder(_ l: AppLanguage) -> String {
        l.localized(en: "Unable to add library folder.", zh: "无法添加资料库文件夹", ja: "ライブラリフォルダを追加できませんでした。")
    }
    static func operationInProgress(_ l: AppLanguage) -> String {
        l.localized(en: "Library operation in progress. Try again when it finishes.", zh: "资料库正在处理，请完成后重试。", ja: "ライブラリを処理中です。完了後に再試行してください。")
    }
    static func datalessPlaceholder(_ l: AppLanguage) -> String {
        l.localized(
            en: "Library folder is not downloaded. Download it in Finder, then refresh.",
            zh: "资料库文件夹尚未下载。请先在 Finder 中下载，再刷新索引。",
            ja: "ライブラリフォルダがダウンロードされていません。Finder でダウンロードしてから更新してください。"
        )
    }
    static func refreshFailed(_ l: AppLanguage) -> String {
        l.localized(
            en: "Index refresh failed. Check folder access and try again.",
            zh: "索引刷新失败，请检查文件夹权限后重试。",
            ja: "インデックスの更新に失敗しました。フォルダのアクセス権を確認して再試行してください。"
        )
    }
    static func partialRefreshFailed(_ l: AppLanguage) -> String {
        l.localized(en: "Some library indexes could not be refreshed.", zh: "部分资料库索引刷新失败", ja: "一部のライブラリインデックスを更新できませんでした。")
    }
    static func removedAndCleared(_ l: AppLanguage) -> String {
        l.localized(en: "Library folder removed and its index cleared.", zh: "已移除资料库并清理索引", ja: "ライブラリフォルダを削除し、インデックスを消去しました。")
    }
    static func unableToRemoveFolder(_ l: AppLanguage) -> String {
        l.localized(en: "Unable to remove library folder.", zh: "无法移除资料库文件夹", ja: "ライブラリフォルダを削除できませんでした。")
    }
    static func indexOptimized(_ sizeText: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Index optimized (derived index \(sizeText)).",
            zh: "索引优化完成（派生索引 \(sizeText)）",
            ja: "インデックスを最適化しました（派生インデックス \(sizeText)）。"
        )
    }
    static func unableToOptimizeIndex(_ l: AppLanguage) -> String {
        l.localized(en: "Unable to optimize index.", zh: "索引优化失败", ja: "インデックスを最適化できませんでした。")
    }
    static func clearedCaches(_ sizeText: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Cleared rebuildable caches and temporary files (\(sizeText) freed; original documents untouched).",
            zh: "已清理可重建缓存与临时文件（释放 \(sizeText)，原始文档未改动）",
            ja: "再構築可能なキャッシュと一時ファイルを消去しました（\(sizeText) 解放・元のドキュメントはそのまま）。"
        )
    }
    static func rebuildCompleted(_ l: AppLanguage) -> String {
        l.localized(en: "Index rebuild completed.", zh: "索引重建完成", ja: "インデックスの再構築が完了しました。")
    }
    static func unableToRebuildIndex(_ l: AppLanguage) -> String {
        l.localized(en: "Unable to rebuild index.", zh: "索引重建失败", ja: "インデックスを再構築できませんでした。")
    }
    static func integrityPassed(_ l: AppLanguage) -> String {
        l.localized(en: "Index integrity check passed.", zh: "索引完整性检查通过", ja: "インデックスの整合性チェックに合格しました。")
    }
    static func integrityCorrupt(_ l: AppLanguage) -> String {
        l.localized(
            en: "Index integrity issue detected. Use Rebuild Index to repair.",
            zh: "检测到索引异常，建议执行“重建索引”。",
            ja: "インデックスの異常を検出しました。「インデックスを再構築」を実行してください。"
        )
    }
    static func integrityUnavailable(_ l: AppLanguage) -> String {
        l.localized(en: "Unable to complete integrity check.", zh: "无法完成完整性检查", ja: "整合性チェックを完了できませんでした。")
    }
    static func addLocalFolderFirst(_ l: AppLanguage) -> String {
        l.localized(
            en: "Add at least one local library folder first.",
            zh: "请先添加至少一个本地资料库文件夹。",
            ja: "先にローカルのライブラリフォルダを1つ以上追加してください。"
        )
    }
    static func movedToRecycleBin(_ relativePath: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Moved \(relativePath) to the attachment recycle bin (recoverable).",
            zh: "已将 \(relativePath) 移入附件回收站，可随时恢复。",
            ja: "\(relativePath) を添付ファイルのゴミ箱に移動しました（復元可能）。"
        )
    }
    static func restoredFromRecycleBin(_ relativePath: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Restored attachment from recycle bin: \(relativePath)",
            zh: "已从回收站恢复附件：\(relativePath)",
            ja: "ゴミ箱から添付ファイルを復元しました: \(relativePath)"
        )
    }
    static func sourceNoLongerRegistered(_ l: AppLanguage) -> String {
        l.localized(
            en: "This library folder is no longer registered. Run the audit again.",
            zh: "该资料库文件夹已移除，请重新执行附件巡检。",
            ja: "このライブラリフォルダは登録されていません。監査をやり直してください。"
        )
    }
    static func diagnosticsExported(_ fileName: String, language l: AppLanguage) -> String {
        l.localized(
            en: "Exported local diagnostics to \(fileName).",
            zh: "已导出本地诊断信息：\(fileName)",
            ja: "ローカル診断情報を書き出しました: \(fileName)"
        )
    }
    static func diagnosticsExportFailed(_ l: AppLanguage) -> String {
        l.localized(
            en: "Unable to export local diagnostics.",
            zh: "导出本地诊断信息失败。",
            ja: "ローカル診断情報を書き出せませんでした。"
        )
    }
    static func corruptIndexQuarantined(_ l: AppLanguage) -> String {
        l.localized(
            en: "Corrupt local index was quarantined and reset for rebuild.",
            zh: "检测到本地索引损坏，已隔离旧索引并准备重建。",
            ja: "破損したローカルインデックスを隔離し、再構築用にリセットしました。"
        )
    }
    static func summaryMessage(_ summary: EmbeddedPKSLibraryIndexSummary, language l: AppLanguage) -> String {
        let deferred = summary.deferredFiles > 0 ? summary.deferredFiles : nil
        switch l.resolved {
        case .simplifiedChinese:
            let cloud = deferred.map { " · 云端待下载 \($0)" } ?? ""
            return "已扫描 \(summary.scannedFiles) 个文件 · 正文索引 \(summary.indexedContentFiles) · 仅元数据 \(summary.metadataOnlyFiles)\(cloud) · 清理 \(summary.deletedDocuments)"
        case .japanese:
            let cloud = deferred.map { " · クラウド未ダウンロード \($0)" } ?? ""
            return "\(summary.scannedFiles) 件をスキャン · 本文 \(summary.indexedContentFiles) · メタデータのみ \(summary.metadataOnlyFiles)\(cloud) · 削除 \(summary.deletedDocuments)"
        case .english, .system:
            let cloud = deferred.map { " · \($0) cloud-only files deferred" } ?? ""
            return "Scanned \(summary.scannedFiles) files · \(summary.indexedContentFiles) content indexed · \(summary.metadataOnlyFiles) metadata only\(cloud) · \(summary.deletedDocuments) removed"
        }
    }
}
