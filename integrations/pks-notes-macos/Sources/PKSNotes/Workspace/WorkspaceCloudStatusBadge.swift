import AppKit
import Foundation
import LeafspanShared
import OSLog
import SwiftUI

private let cloudStatusLogger = Logger(subsystem: "com.moretea.pks.notes", category: "cloud-status")

/// Observes the active macOS document's cloud/File Provider state via
/// `LeafspanCloudFileInspector` and live `NSFilePresenter` notifications.
@MainActor
final class WorkspaceCloudStatusObserver: ObservableObject {
    @Published private(set) var status: LeafspanCloudFileStatus = .local
    @Published private(set) var hasRemoteChange = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastDownloadError: String?

    private var observedURL: URL?
    private var presenter: LeafspanDocumentFilePresenter?
    private var inspectTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private static let presenterDebounceDelay: Duration = .milliseconds(180)

    deinit {
        presenter?.stop()
        inspectTask?.cancel()
        debounceTask?.cancel()
    }

    func observe(_ url: URL?) {
        let normalized = url?.standardizedFileURL
        guard normalized != observedURL else { return }
        observedURL = normalized
        if hasRemoteChange { hasRemoteChange = false }
        if lastDownloadError != nil { lastDownloadError = nil }
        presenter?.stop()
        presenter = nil
        inspectTask?.cancel()
        debounceTask?.cancel()
        debounceTask = nil

        guard let target = normalized else {
            if status != .local { status = .local }
            if isRefreshing { isRefreshing = false }
            return
        }

        inspectTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.status(for: target)
            }.value
            guard !Task.isCancelled, let self, self.observedURL == target else { return }
            let resolved = Self.resolveStatus(detected: detected, lastDownloadError: self.lastDownloadError)
            if case .metadataOnly = detected {
                // Keep lastDownloadError until resolved or explicitly cleared.
            } else if self.lastDownloadError != nil {
                self.lastDownloadError = nil
            }
            if self.status != resolved {
                self.status = resolved
            }

            if detected != .local {
                let filePresenter = LeafspanDocumentFilePresenter(url: target) { [weak self] event in
                    Task { @MainActor [weak self] in
                        guard let self, self.observedURL == target else { return }
                        switch event {
                        case .didChange:
                            if !self.hasRemoteChange { self.hasRemoteChange = true }
                            self.scheduleDebouncedRefresh(for: target)
                        case .didGainConflictVersion, .didLoseConflictVersion, .didResolveConflictVersion:
                            self.scheduleDebouncedRefresh(for: target)
                        case .didMove(_, let newURL):
                            self.observedURL = newURL
                            self.scheduleDebouncedRefresh(for: newURL)
                        case .willDelete:
                            self.debounceTask?.cancel()
                            self.debounceTask = nil
                            if self.status != .permissionRevoked {
                                self.status = .permissionRevoked
                            }
                        }
                    }
                }
                self.presenter = filePresenter
                filePresenter.start()
            }
        }
    }

    func refreshNow() {
        guard let target = observedURL else { return }
        if hasRemoteChange { hasRemoteChange = false }
        if lastDownloadError != nil { lastDownloadError = nil }
        debounceTask?.cancel()
        debounceTask = nil
        refreshStatus(for: target)
    }

    func requestDownload() {
        guard let target = observedURL else { return }
        if lastDownloadError != nil { lastDownloadError = nil }
        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            let downloadTarget = (!fm.fileExists(atPath: target.path)
                && LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fm))
                ? LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: target)
                : target
            var triggerError: String?
            do {
                try fm.startDownloadingUbiquitousItem(at: downloadTarget)
            } catch {
                triggerError = error.localizedDescription
                cloudStatusLogger.error("startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            let capturedError = triggerError
            await MainActor.run { [weak self] in
                guard let self, self.observedURL == target else { return }
                if let capturedError {
                    self.lastDownloadError = capturedError
                    self.status = .downloadFailed(message: capturedError)
                } else {
                    self.refreshStatus(for: target)
                }
            }
        }
        debounceTask?.cancel()
        debounceTask = nil
    }

    private func scheduleDebouncedRefresh(for url: URL) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.presenterDebounceDelay)
            guard !Task.isCancelled, let self, self.observedURL == url else { return }
            self.debounceTask = nil
            self.refreshStatus(for: url)
        }
    }

    static func resolveStatus(
        detected: LeafspanCloudFileStatus,
        lastDownloadError: String?
    ) -> LeafspanCloudFileStatus {
        if case .metadataOnly = detected, let lastDownloadError, !lastDownloadError.isEmpty {
            return .downloadFailed(message: lastDownloadError)
        }
        return detected
    }

    private func refreshStatus(for url: URL) {
        inspectTask?.cancel()
        if !isRefreshing { isRefreshing = true }
        inspectTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.status(for: url)
            }.value
            guard !Task.isCancelled, let self, self.observedURL == url else { return }
            let resolved = Self.resolveStatus(detected: detected, lastDownloadError: self.lastDownloadError)
            if case .metadataOnly = detected {
                // Keep lastDownloadError while the file remains a cloud placeholder.
            } else if self.lastDownloadError != nil {
                self.lastDownloadError = nil
            }
            if self.status != resolved {
                self.status = resolved
            }
            if self.isRefreshing {
                self.isRefreshing = false
            }
        }
    }
}

/// Interactive toolbar status button for cloud-backed documents. Stays invisible
/// for local APFS files so the titlebar remains uncluttered.
struct WorkspaceCloudStatusBadgeView: View {
    let url: URL?
    let language: AppLanguage

    @StateObject private var observer = WorkspaceCloudStatusObserver()
    @State private var showingPopover = false

    var body: some View {
        Group {
            if let badge = descriptor(for: observer.status) {
                LeafspanHoverContainer { isHovered in
                    Button {
                        showingPopover.toggle()
                    } label: {
                        LeafspanIcon(systemName: badge.symbol, size: NotesGeometry.symbolSize, strokeWidth: 1.5)
                            .foregroundStyle(showingPopover || isHovered ? badge.color : badge.color.opacity(0.9))
                            .modifier(LeafspanChromeIconLabel(
                                hovered: isHovered,
                                active: showingPopover,
                                target: NotesGeometry.toolbarTarget,
                                cornerRadius: LeafspanRawTokens.Radius.control
                            ))
                    }
                    .buttonStyle(.plain)
                }
                .help(badge.tooltip)
                .accessibilityLabel(badge.tooltip)
                .accessibilityIdentifier("pks-cloud-status-badge")
                .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
                    cloudPopoverContent(badge: badge)
                }
            } else {
                Color.clear
            }
        }
        .onAppear { observer.observe(url) }
        .onChange(of: url) { _, newURL in
            showingPopover = false
            observer.observe(newURL)
        }
    }

    @ViewBuilder
    private func cloudPopoverContent(badge: BadgeDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: badge.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(badge.color)
                Text(badge.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }

            Text(badge.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let url {
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Text(abbreviatedPath(url.deletingLastPathComponent().path))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                if badge.canDownload {
                    Button(language.localized(en: "Download", zh: "下载到本地", ja: "ローカルにダウンロード")) {
                        observer.requestDownload()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }

                Button(language.localized(en: "Refresh", zh: "刷新状态", ja: "更新")) {
                    observer.refreshNow()
                }
                .controlSize(.small)
                .disabled(observer.isRefreshing)

                if let url {
                    Button(language.localized(en: "Show in Finder", zh: "在访达显示", ja: "Finder で表示")) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        showingPopover = false
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private struct BadgeDescriptor {
        let symbol: String
        let color: Color
        let title: String
        let detail: String
        let tooltip: String
        let canDownload: Bool
    }

    private func makeBadge(
        symbol: String,
        color: Color,
        title: (en: String, zh: String, ja: String),
        detail: (en: String, zh: String, ja: String),
        tooltip: (en: String, zh: String, ja: String),
        canDownload: Bool,
        overrideDetail: String? = nil
    ) -> BadgeDescriptor {
        BadgeDescriptor(
            symbol: symbol,
            color: color,
            title: language.localized(en: title.en, zh: title.zh, ja: title.ja),
            detail: overrideDetail ?? language.localized(en: detail.en, zh: detail.zh, ja: detail.ja),
            tooltip: language.localized(en: tooltip.en, zh: tooltip.zh, ja: tooltip.ja),
            canDownload: canDownload
        )
    }

    private func descriptor(for status: LeafspanCloudFileStatus) -> BadgeDescriptor? {
        switch status {
        case .local:
            return nil
        case .downloaded:
            if observer.hasRemoteChange {
                return makeBadge(
                    symbol: "icloud.and.arrow.down",
                    color: .accentColor,
                    title: ("Cloud update detected", "检测到云端更新", "クラウド更新を検出"),
                    detail: ("This file is in a cloud-synced folder and the provider reported remote changes.", "当前文件位于云盘同步目录，系统报告远端内容有变更。点击下方可刷新状态或触发下载。", "このファイルはクラウド同期フォルダ内にあり、リモートの変更が報告されています。"),
                    tooltip: ("Cloud update detected (click for details)", "检测到云端更新（点击查看详情）", "クラウド更新を検出（クリックして詳細表示）"),
                    canDownload: true
                )
            }
            return makeBadge(
                symbol: "icloud",
                color: .secondary,
                title: ("Cloud synced", "云盘已同步", "クラウド同期済み"),
                detail: ("This file is stored locally and kept in sync by your cloud provider.", "当前文件已缓存在本地，由 iCloud / 云盘自动保持同步。", "このファイルはローカルに保存され、クラウドプロバイダによって自動同期されます。"),
                tooltip: ("Cloud synced (click for details)", "云盘已同步（点击查看详情）", "クラウド同期済み（クリックして詳細表示）"),
                canDownload: false
            )
        case .metadataOnly:
            return makeBadge(
                symbol: "icloud.and.arrow.down",
                color: .orange,
                title: ("Cloud placeholder", "云端占位文件", "クラウド未ダウンロード"),
                detail: ("File content is not yet downloaded locally. Opening it waits for the cloud provider.", "文件内容尚未下载到本地磁盘，打开或切换时可能需要等待云盘下载。", "ファイル内容はまだローカルにダウンロードされていません。開くにはダウンロード完了が必要です。"),
                tooltip: ("Cloud placeholder (click for details)", "云端占位文件（点击查看详情）", "クラウド未ダウンロード（クリックして詳細表示）"),
                canDownload: true
            )
        case .downloading:
            return makeBadge(
                symbol: "arrow.triangle.2.circlepath.icloud",
                color: .accentColor,
                title: ("Downloading from cloud…", "正在从云端下载…", "クラウドからダウンロード中…"),
                detail: ("The system is downloading this file from the cloud.", "系统正在从云端拉取最新内容，下载完成后将自动刷新。", "クラウドから最新の内容をダウンロードしています。完了すると自動更新されます。"),
                tooltip: ("Downloading from cloud… (click for details)", "正在从云端下载…（点击查看详情）", "クラウドからダウンロード中…（クリックして詳細表示）"),
                canDownload: false
            )
        case .downloadFailed(let message):
            return makeBadge(
                symbol: "exclamationmark.icloud.fill",
                color: .red,
                title: ("Cloud download failed", "云端下载失败", "クラウドダウンロード失敗"),
                detail: ("Could not download this file from the cloud. Check your connection and retry.", "未能从云端下载该文件，请检查网络后重试。", "クラウドからダウンロードできませんでした。接続を確認して再試行してください。"),
                tooltip: ("Cloud download failed (click to retry)", "云端下载失败（点击重试）", "クラウドダウンロード失敗（クリックして再試行）"),
                canDownload: true,
                overrideDetail: message.isEmpty ? nil : message
            )
        case .conflict(let count):
            return makeBadge(
                symbol: "exclamationmark.icloud",
                color: .red,
                title: ("\(count) cloud conflict(s)", "检测到 \(count) 个云端冲突", "クラウド競合 \(count) 件"),
                detail: ("Multiple cloud conflict versions exist. Review them in Finder before editing.", "云端存在多个冲突版本，建议在访达中核对并合并后再继续编辑。", "複数の競合バージョンがあります。編集する前に Finder で確認して統合してください。"),
                tooltip: ("\(count) cloud conflict(s) (click for details)", "检测到 \(count) 个云端冲突版本（点击查看详情）", "クラウド競合 \(count) 件（クリックして詳細表示）"),
                canDownload: false
            )
        case .permissionRevoked:
            return makeBadge(
                symbol: "lock.icloud",
                color: .red,
                title: ("Cloud folder permission needed", "云盘目录权限失效", "クラウドフォルダの権限が必要"),
                detail: ("Leafspan can no longer access this cloud folder. Re-select the vault to restore access.", "Leafspan 暂时无法访问该云盘目录，请重新选择笔记库目录以恢复读写。", "このクラウドフォルダにアクセスできません。フォルダを再選択してアクセス権を復元してください。"),
                tooltip: ("Cloud folder permission needed (click for details)", "云盘目录访问权限失效（点击查看详情）", "クラウドフォルダの権限が必要（クリックして詳細表示）"),
                canDownload: false
            )
        case .providerSyncUnknown:
            return makeBadge(
                symbol: "externaldrive.badge.icloud",
                color: .secondary,
                title: ("Third-party cloud sync", "第三方云盘同步中", "サードパーティクラウド同期"),
                detail: ("Saved locally and managed in the background by a third-party cloud provider.", "文件已保存在本地，同步状态由第三方云盘客户端后台管理。", "ローカルに保存されており、サードパーティ製クラウドアプリがバックグラウンドで同期を管理しています。"),
                tooltip: ("Saved locally (third-party cloud sync)", "已本地保存（由第三方云盘后台同步，点击查看）", "ローカル保存済み（サードパーティ同期）"),
                canDownload: false
            )
        }
    }
}

/// Context-menu helpers for proactively downloading cloud-only files or folders locally.
@MainActor
enum WorkspaceCloudDownloadActions {
    enum FolderCloudDownloadPlan: Equatable, Sendable {
        case hidden
        case knownCount(Int)
        case atLeastCount(Int)
        case unscanned
    }

    nonisolated static func folderCloudDownloadPlan(
        of folder: URL,
        in items: [NoteItem],
        isCloudBacked: () -> Bool
    ) -> FolderCloudDownloadPlan {
        let target = folder.standardizedFileURL.path
        func find(_ list: [NoteItem]) -> NoteItem? {
            for item in list {
                let p = item.url.standardizedFileURL.path
                if p == target { return item }
                let prefix = p.hasSuffix("/") ? p : p + "/"
                if target.hasPrefix(prefix), let children = item.children, let found = find(children) {
                    return found
                }
            }
            return nil
        }
        guard let node = find(items), node.isFolder else { return .hidden }
        var cloudOnlyCount = 0
        var hasUnloadedSubfolders = false

        func inspectFolder(_ folderNode: NoteItem) {
            let children = folderNode.children ?? []
            if folderNode.knownHasChildren && children.isEmpty {
                hasUnloadedSubfolders = true
                return
            }
            for item in children {
                if item.isFolder {
                    inspectFolder(item)
                } else if item.isCloudOnly {
                    cloudOnlyCount += 1
                }
            }
        }

        inspectFolder(node)
        if cloudOnlyCount > 0 {
            return hasUnloadedSubfolders ? .atLeastCount(cloudOnlyCount) : .knownCount(cloudOnlyCount)
        }
        if hasUnloadedSubfolders && isCloudBacked() {
            return .unscanned
        }
        return .hidden
    }

    nonisolated static func folderMenuTitle(
        for plan: FolderCloudDownloadPlan,
        language: AppLanguage
    ) -> String? {
        switch plan {
        case .hidden:
            return nil
        case .knownCount(let count):
            return language.localized(en: "Download Folder Locally (\(count))", zh: "下载此文件夹到本地 (\(count))", ja: "このフォルダをローカルにダウンロード (\(count))")
        case .atLeastCount(let count):
            return language.localized(en: "Download Folder Locally (\(count)+)", zh: "下载此文件夹到本地 (\(count)+)", ja: "このフォルダをローカルにダウンロード (\(count)+)")
        case .unscanned:
            return language.localized(en: "Download Folder Locally", zh: "下载此文件夹到本地", ja: "このフォルダをローカルにダウンロード")
        }
    }

    nonisolated static func countCloudOnlyDescendants(of folder: URL, in items: [NoteItem]) -> Int {
        switch folderCloudDownloadPlan(of: folder, in: items, isCloudBacked: { false }) {
        case .knownCount(let count), .atLeastCount(let count):
            return count
        case .hidden, .unscanned:
            return 0
        }
    }

    static func downloadFile(_ url: URL, model: NotesModel, language: AppLanguage) {
        let name = url.deletingPathExtension().lastPathComponent
        model.message = language.localized(en: "Downloading from cloud: \(name)…", zh: "正在从云端下载：\(name)…", ja: "クラウドからダウンロード中：\(name)…")
        Task { [weak model] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(url, timeout: .seconds(30))
                }.value
                model?.markFilesDownloaded([url])
                model?.message = language.localized(en: "Downloaded locally: \(name)", zh: "已下载到本地：\(name)", ja: "ローカルにダウンロード済み：\(name)")
            } catch {
                model?.message = language.localized(en: "Cloud download failed: \(name)", zh: "云端下载失败：\(name)", ja: "クラウドダウンロード失敗：\(name)")
            }
        }
    }

    static func downloadFolder(_ folder: URL, model: NotesModel, language: AppLanguage) {
        let folderName = folder.lastPathComponent
        model.message = language.localized(en: "Scanning cloud files: \(folderName)…", zh: "正在扫描云端文件：\(folderName)…", ja: "クラウドファイルをスキャン中：\(folderName)…")
        let onBatchDownloaded: @MainActor @Sendable ([URL]) -> Void = { [weak model] batch in
            model?.markFilesDownloaded(batch)
        }
        Task { [weak model] in
            let pending: [URL] = await Task.detached(priority: .utility) {
                var found: [URL] = []
                WorkspaceFiles.visitFlatFiles(in: folder) { fileURL in
                    if WorkspaceFiles.isDataless(fileURL) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL) {
                        found.append(fileURL)
                    }
                }
                return found
            }.value
            guard !pending.isEmpty else {
                model?.message = language.localized(en: "Folder already local: \(folderName)", zh: "文件夹已全部在本地：\(folderName)", ja: "フォルダはすべてローカルに保存済み：\(folderName)")
                return
            }
            let totalCount = pending.count
            model?.message = language.localized(
                en: "Downloading \(totalCount) cloud file(s) from \(folderName)…",
                zh: "正在从云端下载 \(totalCount) 个文件（\(folderName)）…",
                ja: "\(folderName) から \(totalCount) 個のクラウドファイルをダウンロード中…"
            )
            let result = await Task.detached(priority: .utility) { () -> (completedCount: Int, remainingCount: Int, failedCount: Int) in
                let fm = FileManager.default
                var failedCount = 0
                for fileURL in pending {
                    let downloadTarget = (!fm.fileExists(atPath: fileURL.path)
                        && LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL, fileManager: fm))
                        ? LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: fileURL)
                        : fileURL
                    do {
                        try fm.startDownloadingUbiquitousItem(at: downloadTarget)
                    } catch {
                        failedCount += 1
                        cloudStatusLogger.error("Batch startDownloadingUbiquitousItem failed for \(downloadTarget.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .seconds(45))
                var remaining = pending
                var completedCount = 0
                while !remaining.isEmpty && clock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(250))
                    var newlyDone: [URL] = []
                    remaining = remaining.filter { fileURL in
                        if !WorkspaceFiles.isDataless(fileURL) && !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: fileURL) {
                            newlyDone.append(fileURL)
                            return false
                        }
                        return true
                    }
                    if !newlyDone.isEmpty {
                        completedCount += newlyDone.count
                        await onBatchDownloaded(newlyDone)
                    }
                }
                return (completedCount, remaining.count, failedCount)
            }.value
            if result.remainingCount == 0 && result.failedCount == 0 {
                model?.message = language.localized(
                    en: "Downloaded \(result.completedCount) file(s) locally (\(folderName))",
                    zh: "已下载 \(result.completedCount) 个文件到本地（\(folderName)）",
                    ja: "\(result.completedCount) 個のファイルをローカルにダウンロード済み（\(folderName)）"
                )
            } else if result.failedCount > 0 {
                model?.message = language.localized(
                    en: "Downloaded \(result.completedCount)/\(totalCount); \(result.failedCount) failed to start downloading",
                    zh: "已完成 \(result.completedCount)/\(totalCount) 个文件，\(result.failedCount) 个触发下载失败，请检查网络或重试",
                    ja: "\(result.completedCount)/\(totalCount) 完了、\(result.failedCount) 件のダウンロード開始に失敗しました"
                )
            } else {
                model?.message = language.localized(
                    en: "Downloaded \(result.completedCount)/\(totalCount); remaining files continue in background",
                    zh: "已完成 \(result.completedCount)/\(totalCount) 个文件，其余仍在后台下载",
                    ja: "\(result.completedCount)/\(totalCount) 完了、残りはバックグラウンドで継続中"
                )
            }
        }
    }
}

struct WorkspaceCloudFolderDownloadMenuItem: View {
    let url: URL
    @ObservedObject var model: NotesModel
    let language: AppLanguage

    var body: some View {
        let plan = WorkspaceCloudDownloadActions.folderCloudDownloadPlan(
            of: url,
            in: model.files,
            isCloudBacked: { LeafspanCloudFileInspector.isCloudBackedURL(url) }
        )
        if let title = WorkspaceCloudDownloadActions.folderMenuTitle(for: plan, language: language) {
            Button(title, systemImage: "icloud.and.arrow.down") {
                WorkspaceCloudDownloadActions.downloadFolder(url, model: model, language: language)
            }
            .accessibilityIdentifier("pks-download-folder-\(url.lastPathComponent)")
        }
    }
}

struct WorkspaceCloudFileDownloadMenuItem: View {
    let url: URL
    let isCloudOnly: Bool
    @ObservedObject var model: NotesModel
    let language: AppLanguage

    var body: some View {
        if isCloudOnly {
            Button(
                language.localized(en: "Download Locally", zh: "下载到本地", ja: "ローカルにダウンロード"),
                systemImage: "icloud.and.arrow.down"
            ) {
                WorkspaceCloudDownloadActions.downloadFile(url, model: model, language: language)
            }
            .accessibilityIdentifier("pks-download-note-\(url.deletingPathExtension().lastPathComponent)")
        }
    }
}
