import Foundation
import Combine
import LeafspanShared

@MainActor
final class EmbeddedPKSLibrarySettingsModel: ObservableObject {
    @Published private(set) var sources: [EmbeddedPKSLibrarySource] = []
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var workingSourceID: String?
    @Published private(set) var isRefreshingAll = false
    @Published private(set) var lastMaintenanceReport: EmbeddedPKSStorageMaintenance?
    @Published private(set) var lastExpiredPurgeResult: EmbeddedPKSExpiredIndexPurgeResult?
    @Published private(set) var indexDatabaseBytes: UInt64 = 0
    @Published private(set) var lastAttachmentAuditReport: LeafspanAttachmentAuditReport?
    @Published private(set) var isAuditingAttachments = false

    static let expiredPurgeCooldown: TimeInterval = 24 * 60 * 60

    // All settings windows share the same embedded index and source registry.
    // MainActor reentrancy across awaits must not permit refresh/remove overlap.
    private static var activeSourceOperations: Set<String> = []

    private let registry: EmbeddedPKSLibrarySourceRegistry
    private var core: EmbeddedPKSCore?
    private var indexer: EmbeddedPKSLibraryIndexer?
    private(set) var lastExpiredPurgeAt: Date?

    init(
        registry: EmbeddedPKSLibrarySourceRegistry = EmbeddedPKSLibrarySourceRegistry(),
        core: EmbeddedPKSCore? = nil
    ) {
        self.registry = registry
        self.core = core
        if let core {
            self.indexer = EmbeddedPKSLibraryIndexer(core: core)
        }
    }

    func reload() async {
        sources = await registry.sources()
    }

    @discardableResult
    func add(folder: URL, excludingWorkspace workspace: URL?) async -> Bool {
        statusMessage = nil
        statusIsError = false
        do {
            let source = try await registry.add(folder: folder, excludingWorkspace: workspace)
            sources = await registry.sources()
            do {
                _ = try await refresh(source)
            } catch {
                // Registration succeeded: keep the folder visible and preserve the
                // more specific refresh message (for example, a cloud-only root).
                if statusMessage == nil {
                    statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                        ? "已添加资料库，但索引失败。请点击刷新重试。"
                        : "Library added, but indexing failed. Use Refresh to retry."
                }
                statusIsError = true
            }
            return true
        } catch EmbeddedPKSLibraryError.overlapsWorkspace {
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "此文件夹与当前工作区重叠，无需重复建立索引"
                : "This folder overlaps the active workspace and does not need a duplicate index."
        } catch {
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "无法添加资料库文件夹"
                : "Unable to add library folder."
        }
        statusIsError = true
        return false
    }

    @discardableResult
    func refresh(_ source: EmbeddedPKSLibrarySource) async throws -> EmbeddedPKSLibraryIndexSummary {
        guard workingSourceID == nil, Self.activeSourceOperations.insert(source.id).inserted else {
            statusIsError = true
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "资料库正在处理，请完成后重试。"
                : "Library operation in progress. Try again when it finishes."
            throw EmbeddedPKSLibraryError.operationInProgress
        }
        defer { Self.activeSourceOperations.remove(source.id) }
        workingSourceID = source.id
        defer { workingSourceID = nil }
        guard await registry.sources().contains(where: { $0.id == source.id }) else {
            throw EmbeddedPKSLibraryError.folderUnavailable
        }
        do {
            let indexer = try ensureIndexer()
            let sourceID = source.id
            let registry = self.registry
            let summary = try await indexer.refresh(source, shouldContinue: {
                await registry.sources().contains { $0.id == sourceID }
            })
            if let maintenance = summary.maintenance {
                lastMaintenanceReport = maintenance
            }
            statusMessage = Self.summaryMessage(summary)
            statusIsError = false
            return summary
        } catch EmbeddedPKSLibraryError.datalessPlaceholder {
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "资料库文件夹尚未下载。请先在 Finder 中下载，再刷新索引。"
                : "Library folder is not downloaded. Download it in Finder, then refresh."
            statusIsError = true
            throw EmbeddedPKSLibraryError.datalessPlaceholder
        } catch {
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "索引刷新失败，请检查文件夹权限后重试。"
                : "Index refresh failed. Check folder access and try again."
            statusIsError = true
            throw error
        }
    }

    func refreshAll() async {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        statusMessage = nil
        statusIsError = false
        defer { isRefreshingAll = false }

        let current = await registry.sources()
        var totalScanned = 0
        var totalContent = 0
        var totalMetadata = 0
        var totalDeferred = 0
        var totalDeleted = 0
        do {
            for source in current {
                try Task.checkCancellation()
                let summary = try await refresh(source)
                totalScanned += summary.scannedFiles
                totalContent += summary.indexedContentFiles
                totalMetadata += summary.metadataOnlyFiles
                totalDeferred += summary.deferredFiles
                totalDeleted += summary.deletedDocuments
            }
            statusMessage = Self.summaryMessage(EmbeddedPKSLibraryIndexSummary(
                scannedFiles: totalScanned,
                indexedContentFiles: totalContent,
                metadataOnlyFiles: totalMetadata,
                deferredFiles: totalDeferred,
                deletedDocuments: totalDeleted,
                maintenance: lastMaintenanceReport
            ))
            let now = Date()
            let shouldPurge = lastExpiredPurgeAt.map { now.timeIntervalSince($0) >= Self.expiredPurgeCooldown } ?? true
            if shouldPurge, let indexer {
                if let purge = await indexer.purgeExpiredIndexData(retentionDays: 30) {
                    lastExpiredPurgeResult = purge
                    lastExpiredPurgeAt = now
                }
            }
        } catch is CancellationError {
            return
        } catch {
            statusIsError = true
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "部分资料库索引刷新失败"
                : "Some library indexes could not be refreshed."
        }
    }

    func remove(_ source: EmbeddedPKSLibrarySource) async {
        guard Self.activeSourceOperations.insert(source.id).inserted else {
            statusIsError = true
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "资料库正在处理，请完成后重试。"
                : "Library operation in progress. Try again when it finishes."
            return
        }
        defer { Self.activeSourceOperations.remove(source.id) }
        statusMessage = nil
        statusIsError = false
        do {
            await registry.markPendingPurge(id: source.id)
            await EmbeddedPKSLibraryReconciler.shared.invalidateSource(id: source.id)
            await indexer?.clearStamps(forSourceID: source.id)
            let core = try ensureCore()
            let purge = try await core.purgeSource(sourceId: source.id)
            if let maintenance = purge.maintenance {
                lastMaintenanceReport = maintenance
            }
            try await registry.remove(id: source.id)
            await registry.clearPendingPurge(id: source.id)
            sources = await registry.sources()
            await EmbeddedPKSLibraryReconciler.shared.syncWatchers()
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "已移除资料库并清理索引"
                : "Library folder removed and its index cleared."
        } catch {
            statusIsError = true
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "无法移除资料库文件夹"
                : "Unable to remove library folder."
        }
    }

    func refreshDiagnostics() async {
        updateIndexDatabaseBytes()
        guard let core = try? ensureCore(),
              let report = try? await core.maintainStorage() else {
            return
        }
        lastMaintenanceReport = report
        updateIndexDatabaseBytes()
    }

    func optimizeIndexStorage() async {
        guard !isRefreshingAll, workingSourceID == nil else { return }
        isRefreshingAll = true
        statusMessage = nil
        statusIsError = false
        defer { isRefreshingAll = false }
        do {
            let core = try ensureCore()
            let purge = try await core.purgeExpiredIndexData(retentionDays: 30)
            let maintenance = try await core.maintainStorage()
            lastExpiredPurgeResult = purge
            lastExpiredPurgeAt = Date()
            lastMaintenanceReport = maintenance
            updateIndexDatabaseBytes()
            let sizeText = ByteCountFormatter.string(
                fromByteCount: Int64(min(indexDatabaseBytes, UInt64(Int64.max))),
                countStyle: .file
            )
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "索引优化完成（派生索引 \(sizeText)）"
                : "Index optimized (derived index \(sizeText))."
        } catch {
            statusIsError = true
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "索引优化失败"
                : "Unable to optimize index."
        }
    }

    func auditOrphanedAttachments() async {
        guard !isAuditingAttachments else { return }
        let currentSources = await registry.sources()
        sources = currentSources
        var seenRoots: Set<String> = []
        var uniqueRoots: [URL] = []
        for source in currentSources {
            let rootURL = URL(fileURLWithPath: source.lastKnownPath).standardizedFileURL
            if seenRoots.insert(rootURL.path).inserted {
                uniqueRoots.append(rootURL)
            }
        }
        guard !uniqueRoots.isEmpty else {
            lastAttachmentAuditReport = LeafspanAttachmentAuditReport(
                scannedNotes: 0,
                scannedAttachments: 0,
                orphanedAttachments: []
            )
            statusIsError = false
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "请先添加至少一个本地资料库文件夹。"
                : "Add at least one local library folder first."
            return
        }

        isAuditingAttachments = true
        statusMessage = nil
        statusIsError = false
        defer { isAuditingAttachments = false }

        let aggregated = await Task.detached(priority: .utility) {
            var totalNotes = 0
            var totalAttachments = 0
            var orphans: [LeafspanOrphanedAttachment] = []
            for root in uniqueRoots {
                let report = LeafspanAttachmentAuditor.audit(workspaceRoot: root)
                totalNotes += report.scannedNotes
                totalAttachments += report.scannedAttachments
                orphans.append(contentsOf: report.orphanedAttachments)
            }
            return LeafspanAttachmentAuditReport(
                scannedNotes: totalNotes,
                scannedAttachments: totalAttachments,
                orphanedAttachments: orphans
            )
        }.value

        lastAttachmentAuditReport = aggregated
        statusIsError = false
        if aggregated.orphanedAttachments.isEmpty {
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "已检查 \(aggregated.scannedNotes) 篇笔记与 \(aggregated.scannedAttachments) 个附件，未发现孤立附件。"
                : "Checked \(aggregated.scannedNotes) notes and \(aggregated.scannedAttachments) attachments: no orphaned files found."
        } else {
            let sizeText = ByteCountFormatter.string(
                fromByteCount: Int64(min(aggregated.reclaimableBytes, UInt64(Int64.max))),
                countStyle: .file
            )
            statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                ? "在 \(aggregated.scannedNotes) 篇笔记中发现 \(aggregated.orphanedAttachments.count) 个孤立附件（约 \(sizeText)，仅只读巡检）。"
                : "Found \(aggregated.orphanedAttachments.count) orphaned attachments (\(sizeText)) across \(aggregated.scannedNotes) notes (read-only audit)."
        }
    }

    private func updateIndexDatabaseBytes() {
        let dbURL = core?.databaseFileURL ?? (try? EmbeddedPKSCore.defaultDatabaseURL())
        guard let dbURL else { return }
        let fm = FileManager.default
        let candidates = [
            dbURL.path,
            dbURL.path + "-wal",
            dbURL.path + "-shm",
        ]
        var total: UInt64 = 0
        for path in candidates {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                total = total.addingReportingOverflow(size.uint64Value).partialValue
            }
        }
        indexDatabaseBytes = total
    }

    private func ensureCore() throws -> EmbeddedPKSCore {
        if let core { return core }
        let url = try EmbeddedPKSCore.defaultDatabaseURL()
        do {
            let opened = try EmbeddedPKSCore(databaseURL: url)
            core = opened
            indexer = EmbeddedPKSLibraryIndexer(core: opened)
            return opened
        } catch {
            let recovery = try EmbeddedPKSCore.recoverIfCorrupt(databaseURL: url)
            let opened = try EmbeddedPKSCore(databaseURL: url)
            core = opened
            indexer = EmbeddedPKSLibraryIndexer(core: opened)
            if recovery.recovered {
                statusIsError = false
                statusMessage = AppLanguage.current.resolved == .simplifiedChinese
                    ? "检测到本地索引损坏，已隔离旧索引并准备重建。"
                    : "Corrupt local index was quarantined and reset for rebuild."
            }
            return opened
        }
    }

    private func ensureIndexer() throws -> EmbeddedPKSLibraryIndexer {
        if let indexer { return indexer }
        _ = try ensureCore()
        guard let indexer else { throw EmbeddedPKSCoreError.unavailable }
        return indexer
    }

    private static func summaryMessage(_ summary: EmbeddedPKSLibraryIndexSummary) -> String {
        let deferred = summary.deferredFiles > 0 ? summary.deferredFiles : nil
        if AppLanguage.current.resolved == .simplifiedChinese {
            let cloud = deferred.map { " · 云端待下载 \($0)" } ?? ""
            return "已扫描 \(summary.scannedFiles) 个文件 · 正文索引 \(summary.indexedContentFiles) · 仅元数据 \(summary.metadataOnlyFiles)\(cloud) · 清理 \(summary.deletedDocuments)"
        }
        let cloud = deferred.map { " · \($0) cloud-only files deferred" } ?? ""
        return "Scanned \(summary.scannedFiles) files · \(summary.indexedContentFiles) content indexed · \(summary.metadataOnlyFiles) metadata only\(cloud) · \(summary.deletedDocuments) removed"
    }
}
