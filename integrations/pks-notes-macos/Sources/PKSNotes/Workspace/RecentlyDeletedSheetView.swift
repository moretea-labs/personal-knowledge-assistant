import Foundation
import LeafspanShared
import SwiftUI

@MainActor
final class MacRecentlyDeletedSheetModel: ObservableObject {
    let workspaceRoot: URL

    @Published private(set) var items: [LeafspanTrashedDocument] = []
    @Published private(set) var skippedCloudPlaceholderCount = 0
    @Published private(set) var isLoading = false
    @Published private(set) var isMutating = false
    @Published private(set) var lastPurgedExpiredCount = 0
    @Published var errorMessage: String?

    init(workspaceRoot: URL) {
        self.workspaceRoot = workspaceRoot.standardizedFileURL
    }

    func load(now: Date = Date()) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let root = workspaceRoot
        let (purged, listing) = await Task.detached(priority: .userInitiated) {
            let purged = LeafspanDocumentTrashManager.purgeExpired(workspaceRoot: root, now: now)
            let listing = LeafspanDocumentTrashManager.listTrashedDetailed(workspaceRoot: root)
            return (purged, listing)
        }.value
        lastPurgedExpiredCount = purged
        items = listing.items
        skippedCloudPlaceholderCount = listing.skippedCloudPlaceholderCount
    }

    @discardableResult
    func restore(_ entry: LeafspanTrashedDocument) async -> URL? {
        guard !isMutating else { return nil }
        isMutating = true
        errorMessage = nil
        defer { isMutating = false }
        let root = workspaceRoot
        let entryID = entry.id
        do {
            let restored = try await Task.detached(priority: .userInitiated) {
                try LeafspanDocumentTrashManager.restore(entryID, workspaceRoot: root)
            }.value
            await reloadListingOnly()
            return restored.restoredURL
        } catch {
            errorMessage = error.localizedDescription
            await reloadListingOnly()
            return nil
        }
    }

    @discardableResult
    func permanentlyDelete(_ entry: LeafspanTrashedDocument) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        errorMessage = nil
        defer { isMutating = false }
        let root = workspaceRoot
        let entryID = entry.id
        do {
            try await Task.detached(priority: .userInitiated) {
                try LeafspanDocumentTrashManager.permanentlyDelete(entryID, workspaceRoot: root)
            }.value
            await reloadListingOnly()
            return true
        } catch {
            errorMessage = error.localizedDescription
            await reloadListingOnly()
            return false
        }
    }

    @discardableResult
    func emptyTrash() async -> Int {
        guard !isMutating else { return 0 }
        isMutating = true
        errorMessage = nil
        defer { isMutating = false }
        let root = workspaceRoot
        do {
            let removed = try await Task.detached(priority: .userInitiated) {
                try LeafspanDocumentTrashManager.emptyTrash(workspaceRoot: root)
            }.value
            await reloadListingOnly()
            return removed
        } catch {
            errorMessage = error.localizedDescription
            await reloadListingOnly()
            return 0
        }
    }

    private func reloadListingOnly() async {
        let root = workspaceRoot
        let listing = await Task.detached(priority: .userInitiated) {
            LeafspanDocumentTrashManager.listTrashedDetailed(workspaceRoot: root)
        }.value
        items = listing.items
        skippedCloudPlaceholderCount = listing.skippedCloudPlaceholderCount
    }
}

struct MacRecentlyDeletedSheetView: View {
    @StateObject private var sheetModel: MacRecentlyDeletedSheetModel
    let language: AppLanguage
    let onDidRestore: (URL) -> Void
    let onDismiss: () -> Void

    @State private var showingEmptyConfirm = false

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    init(
        workspaceRoot: URL,
        language: AppLanguage,
        onDidRestore: @escaping (URL) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        _sheetModel = StateObject(wrappedValue: MacRecentlyDeletedSheetModel(workspaceRoot: workspaceRoot))
        self.language = language
        self.onDidRestore = onDidRestore
        self.onDismiss = onDismiss
    }

    private var isBusy: Bool {
        sheetModel.isLoading || sheetModel.isMutating
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            contentArea
            Divider()
            footerBar
        }
        .frame(width: 580, height: 460)
        .task {
            await sheetModel.load()
        }
        .alert(
            language.localized(
                en: "Empty Recently Deleted?",
                zh: "清空最近删除？",
                ja: "最近削除した項目を空にしますか？"
            ),
            isPresented: $showingEmptyConfirm
        ) {
            Button(
                language.localized(en: "Empty Trash", zh: "清空废纸篓", ja: "ゴミ箱を空にする"),
                role: .destructive
            ) {
                Task { _ = await sheetModel.emptyTrash() }
            }
            Button(language.text("Cancel"), role: .cancel) {}
        } message: {
            Text(
                language.localized(
                    en: "All items in Recently Deleted will be permanently removed and cannot be recovered.",
                    zh: "「最近删除」中的所有项目将被永久移除且无法恢复。",
                    ja: "「最近削除した項目」のすべての項目が完全に削除され、復元できなくなります。"
                )
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(language.localized(en: "Recently Deleted", zh: "最近删除", ja: "最近削除した項目"))
                    .font(.system(size: 14, weight: .semibold))
                Text(
                    language.localized(
                        en: "Synced across Mac and iPad · Auto-purged after 30 days",
                        zh: "在 Mac 与 iPad 间同步 · 30 天后自动永久清理",
                        ja: "Mac と iPad で同期 · 30 日後に自動で完全削除"
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                Task { await sheetModel.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)
            .help(language.localized(en: "Refresh", zh: "刷新", ja: "更新"))

            Button(role: .destructive) {
                showingEmptyConfirm = true
            } label: {
                Text(language.localized(en: "Empty Trash", zh: "清空", ja: "空にする"))
            }
            .disabled(sheetModel.items.isEmpty || isBusy)

            Button(language.localized(en: "Done", zh: "完成", ja: "完了")) {
                onDismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var contentArea: some View {
        VStack(spacing: 0) {
            if let errorMessage = sheetModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {
                        sheetModel.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.10))
                Divider()
            }

            if sheetModel.skippedCloudPlaceholderCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.and.arrow.down")
                        .foregroundStyle(Color.accentColor)
                    Text(cloudPlaceholderBannerText(count: sheetModel.skippedCloudPlaceholderCount))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }

            if sheetModel.isLoading && sheetModel.items.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(language.localized(en: "Loading…", zh: "加载中…", ja: "読み込み中…"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sheetModel.items.isEmpty && sheetModel.skippedCloudPlaceholderCount == 0 {
                VStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(language.localized(en: "No Recently Deleted Items", zh: "没有最近删除的项目", ja: "最近削除した項目はありません"))
                        .font(.system(size: 14, weight: .medium))
                    Text(
                        language.localized(
                            en: "Deleted notes, PDFs, and folders stay here for 30 days before permanent removal.",
                            zh: "删除的笔记、PDF 与文件夹会在此保留 30 天，之后将被永久清理。",
                            ja: "削除されたノート、PDF、フォルダはここに 30 日間保管されたあと完全に削除されます。"
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                List {
                    ForEach(sheetModel.items) { entry in
                        row(for: entry)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(for entry: LeafspanTrashedDocument) -> some View {
        let daysLeft = entry.record.daysRemaining()
        let parentFolder = (entry.record.originalRelativePath as NSString).deletingLastPathComponent
        return HStack(spacing: 10) {
            Image(systemName: symbol(for: entry.record.kind))
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(entry.record.itemName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if entry.record.hasLockedContent {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 5) {
                    if !parentFolder.isEmpty && parentFolder != "." {
                        Text(parentFolder)
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(entry.record.trashedAt, style: .relative)
                    Text("·")
                    Text(daysRemainingText(daysLeft))
                        .foregroundStyle(daysLeft <= 3 ? Color.orange : .secondary)
                    if entry.record.byteSize > 0 {
                        Text("·")
                        Text(Self.byteFormatter.string(fromByteCount: Int64(clamping: entry.record.byteSize)))
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(language.localized(en: "Restore", zh: "恢复", ja: "復元")) {
                Task {
                    if let restoredURL = await sheetModel.restore(entry) {
                        onDidRestore(restoredURL)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy)

            Button(role: .destructive) {
                Task { _ = await sheetModel.permanentlyDelete(entry) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)
            .help(language.localized(en: "Delete Permanently", zh: "永久删除", ja: "完全に削除"))
        }
        .padding(.vertical, 3)
    }

    private var footerBar: some View {
        HStack {
            Text(
                language.localized(
                    en: "Items are permanently removed after 30 days.",
                    zh: "项目将在 30 天后被永久移除。",
                    ja: "項目は 30 日後に完全に削除されます。"
                )
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func symbol(for kind: LeafspanDocumentKind) -> String {
        switch kind {
        case .folder: return "folder"
        case .markdown: return "doc.text"
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .mindMap: return "point.3.connected.trianglepath.dotted"
        case .handwritten: return "square.on.square"
        case .other: return "doc"
        }
    }

    private func daysRemainingText(_ days: Int) -> String {
        language.localized(
            en: "\(days)d left",
            zh: "剩余 \(days) 天",
            ja: "残り \(days) 日"
        )
    }

    private func cloudPlaceholderBannerText(count: Int) -> String {
        language.localized(
            en: "\(count) deleted item(s) are in iCloud and not downloaded yet.",
            zh: "有 \(count) 个已删除项目仍在 iCloud 中未下载，请在访达或 iPad 下载后查看。",
            ja: "削除済みの \(count) 件の項目が iCloud 上にあり未ダウンロードです。"
        )
    }
}


struct MacRecentlyDeletedPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let controlActiveState: ControlActiveState
    let model: NotesModel
    let language: AppLanguage

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.showRecentlyDeleted)) { _ in
                guard controlActiveState == .key, model.root != nil else { return }
                isPresented = true
            }
            .onChange(of: model.root) { _, _ in
                if isPresented { isPresented = false }
            }
            .sheet(isPresented: $isPresented) {
                if let root = model.root {
                    MacRecentlyDeletedSheetView(
                        workspaceRoot: root,
                        language: language,
                        onDidRestore: { _ in model.refresh() },
                        onDismiss: { isPresented = false }
                    )
                }
            }
    }
}
