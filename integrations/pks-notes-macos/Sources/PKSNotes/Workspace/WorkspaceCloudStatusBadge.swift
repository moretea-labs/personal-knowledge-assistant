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
                Button {
                    showingPopover.toggle()
                } label: {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(badge.color)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
        let zh = language.resolved == .simplifiedChinese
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
                    Button(zh ? "下载到本地" : "Download") {
                        observer.requestDownload()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }

                Button(zh ? "刷新状态" : "Refresh") {
                    observer.refreshNow()
                }
                .controlSize(.small)
                .disabled(observer.isRefreshing)

                if let url {
                    Button(zh ? "在访达显示" : "Show in Finder") {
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

    private func descriptor(for status: LeafspanCloudFileStatus) -> BadgeDescriptor? {
        let zh = language.resolved == .simplifiedChinese
        switch status {
        case .local:
            return nil
        case .downloaded:
            if observer.hasRemoteChange {
                return BadgeDescriptor(
                    symbol: "icloud.and.arrow.down",
                    color: .accentColor,
                    title: zh ? "检测到云端更新" : "Cloud update detected",
                    detail: zh
                        ? "当前文件位于云盘同步目录，系统报告远端内容有变更。点击下方可刷新状态或触发下载。"
                        : "This file is in a cloud-synced folder and the provider reported remote changes.",
                    tooltip: zh ? "检测到云端更新（点击查看详情）" : "Cloud update detected (click for details)",
                    canDownload: true
                )
            }
            return BadgeDescriptor(
                symbol: "icloud",
                color: .secondary,
                title: zh ? "云盘已同步" : "Cloud synced",
                detail: zh
                    ? "当前文件已缓存在本地，由 iCloud / 云盘自动保持同步。"
                    : "This file is stored locally and kept in sync by your cloud provider.",
                tooltip: zh ? "云盘已同步（点击查看详情）" : "Cloud synced (click for details)",
                canDownload: false
            )
        case .metadataOnly:
            return BadgeDescriptor(
                symbol: "icloud.and.arrow.down",
                color: .orange,
                title: zh ? "云端占位文件" : "Cloud placeholder",
                detail: zh
                    ? "文件内容尚未下载到本地磁盘，打开或切换时可能需要等待云盘下载。"
                    : "File content is not yet downloaded locally. Opening it waits for the cloud provider.",
                tooltip: zh ? "云端占位文件（点击查看详情）" : "Cloud placeholder (click for details)",
                canDownload: true
            )
        case .downloading:
            return BadgeDescriptor(
                symbol: "arrow.triangle.2.circlepath.icloud",
                color: .accentColor,
                title: zh ? "正在从云端下载…" : "Downloading from cloud…",
                detail: zh
                    ? "系统正在从云端拉取最新内容，下载完成后将自动刷新。"
                    : "The system is downloading this file from the cloud.",
                tooltip: zh ? "正在从云端下载…（点击查看详情）" : "Downloading from cloud… (click for details)",
                canDownload: false
            )
        case .downloadFailed(let message):
            return BadgeDescriptor(
                symbol: "exclamationmark.icloud.fill",
                color: .red,
                title: zh ? "云端下载失败" : "Cloud download failed",
                detail: message.isEmpty
                    ? (zh ? "未能从云端下载该文件，请检查网络后重试。" : "Could not download this file from the cloud. Check your connection and retry.")
                    : message,
                tooltip: zh ? "云端下载失败（点击重试）" : "Cloud download failed (click to retry)",
                canDownload: true
            )
        case .conflict(let count):
            return BadgeDescriptor(
                symbol: "exclamationmark.icloud",
                color: .red,
                title: zh ? "检测到 \(count) 个云端冲突" : "\(count) cloud conflict(s)",
                detail: zh
                    ? "云端存在多个冲突版本，建议在访达中核对并合并后再继续编辑。"
                    : "Multiple cloud conflict versions exist. Review them in Finder before editing.",
                tooltip: zh ? "检测到 \(count) 个云端冲突版本（点击查看详情）" : "\(count) cloud conflict(s) (click for details)",
                canDownload: false
            )
        case .permissionRevoked:
            return BadgeDescriptor(
                symbol: "lock.icloud",
                color: .red,
                title: zh ? "云盘目录权限失效" : "Cloud folder permission needed",
                detail: zh
                    ? "Leafspan 暂时无法访问该云盘目录，请重新选择笔记库目录以恢复读写。"
                    : "Leafspan can no longer access this cloud folder. Re-select the vault to restore access.",
                tooltip: zh ? "云盘目录访问权限失效（点击查看详情）" : "Cloud folder permission needed (click for details)",
                canDownload: false
            )
        case .providerSyncUnknown:
            return BadgeDescriptor(
                symbol: "externaldrive.badge.icloud",
                color: .secondary,
                title: zh ? "第三方云盘同步中" : "Third-party cloud sync",
                detail: zh
                    ? "文件已保存在本地，同步状态由第三方云盘客户端后台管理。"
                    : "Saved locally and managed in the background by a third-party cloud provider.",
                tooltip: zh ? "已本地保存（由第三方云盘后台同步，点击查看）" : "Saved locally (third-party cloud sync)",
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
        let zh = language.resolved == .simplifiedChinese
        switch plan {
        case .hidden:
            return nil
        case .knownCount(let count):
            return zh ? "下载此文件夹到本地 (\(count))" : "Download Folder Locally (\(count))"
        case .atLeastCount(let count):
            return zh ? "下载此文件夹到本地 (\(count)+)" : "Download Folder Locally (\(count)+)"
        case .unscanned:
            return zh ? "下载此文件夹到本地" : "Download Folder Locally"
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
        let zh = language.resolved == .simplifiedChinese
        let name = url.deletingPathExtension().lastPathComponent
        model.message = zh ? "正在从云端下载：\(name)…" : "Downloading from cloud: \(name)…"
        Task { [weak model] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(url, timeout: .seconds(30))
                }.value
                model?.markFilesDownloaded([url])
                model?.message = zh ? "已下载到本地：\(name)" : "Downloaded locally: \(name)"
            } catch {
                model?.message = zh ? "云端下载失败：\(name)" : "Cloud download failed: \(name)"
            }
        }
    }

    static func downloadFolder(_ folder: URL, model: NotesModel, language: AppLanguage) {
        let zh = language.resolved == .simplifiedChinese
        let folderName = folder.lastPathComponent
        model.message = zh ? "正在扫描云端文件：\(folderName)…" : "Scanning cloud files: \(folderName)…"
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
                model?.message = zh ? "文件夹已全部在本地：\(folderName)" : "Folder already local: \(folderName)"
                return
            }
            let totalCount = pending.count
            model?.message = zh
                ? "正在从云端下载 \(totalCount) 个文件（\(folderName)）…"
                : "Downloading \(totalCount) cloud file(s) from \(folderName)…"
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
                model?.message = zh
                    ? "已下载 \(result.completedCount) 个文件到本地（\(folderName)）"
                    : "Downloaded \(result.completedCount) file(s) locally (\(folderName))"
            } else if result.failedCount > 0 {
                model?.message = zh
                    ? "已完成 \(result.completedCount)/\(totalCount) 个文件，\(result.failedCount) 个触发下载失败，请检查网络或重试"
                    : "Downloaded \(result.completedCount)/\(totalCount); \(result.failedCount) failed to start downloading"
            } else {
                model?.message = zh
                    ? "已完成 \(result.completedCount)/\(totalCount) 个文件，其余仍在后台下载"
                    : "Downloaded \(result.completedCount)/\(totalCount); remaining files continue in background"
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
                language.resolved == .simplifiedChinese ? "下载到本地" : "Download Locally",
                systemImage: "icloud.and.arrow.down"
            ) {
                WorkspaceCloudDownloadActions.downloadFile(url, model: model, language: language)
            }
            .accessibilityIdentifier("pks-download-note-\(url.deletingPathExtension().lastPathComponent)")
        }
    }
}
