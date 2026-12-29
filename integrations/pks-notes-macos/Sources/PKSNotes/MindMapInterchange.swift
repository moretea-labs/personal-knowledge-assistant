import Foundation
import LeafspanShared

/// OPML is supported by MindNode Classic and MindNode Next.
/// Native .mindnode packages are a distinct, versioned format; never mislabel OPML.
enum MindMapInterchange {
    enum Failure: LocalizedError {
        case empty
        case emptyOutline
        case invalid
        case tooLarge
        case tooDeep

        var errorDescription: String? {
            localizedDescription(for: AppLanguage.current)
        }

        func localizedDescription(for language: AppLanguage) -> String {
            switch self {
            case .empty:
                return language.localized(
                    en: "No headings or list nodes were found.",
                    zh: "未找到标题或列表节点。",
                    ja: "見出しまたはリストノードが見つかりません。"
                )
            case .emptyOutline:
                return language.localized(
                    en: "No outline nodes were found.",
                    zh: "未找到大纲节点。",
                    ja: "アウトラインノードが見つかりません。"
                )
            case .invalid:
                return language.localized(
                    en: "This is not a valid OPML mind map.",
                    zh: "这不是有效的 OPML 思维导图。",
                    ja: "有効な OPML マインドマップではありません。"
                )
            case .tooLarge:
                return language.localized(
                    en: "This OPML file is too large (maximum 5 MB).",
                    zh: "此 OPML 文件过大（最大 5 MB）。",
                    ja: "この OPML ファイルは大きすぎます（最大 5 MB）。"
                )
            case .tooDeep:
                return language.localized(
                    en: "This mind map is nested too deeply (maximum 64 levels).",
                    zh: "此思维导图层级过深（最多 64 层）。",
                    ja: "このマインドマップは階層が深すぎます（最大 64 階層）。"
                )
            }
        }
    }

    enum CloudImportFailure: LocalizedError, Equatable {
        case notDownloaded(fileName: String, language: AppLanguage)
        case downloadFailed(fileName: String, detail: String, language: AppLanguage)

        var errorDescription: String? {
            switch self {
            case .notDownloaded(let fileName, let language):
                return language.localized(
                    en: "\"\(fileName)\" is still downloading from iCloud. Please try importing again in a moment.",
                    zh: "“\(fileName)”仍在从 iCloud 下载中，请稍后重试导入。",
                    ja: "「\(fileName)」は iCloud からダウンロード中です。しばらくしてから再度お試しください。"
                )
            case .downloadFailed(let fileName, let detail, let language):
                return language.localized(
                    en: "Could not download \"\(fileName)\" from iCloud (\(detail)). Check your network and try again.",
                    zh: "无法从 iCloud 下载“\(fileName)”（\(detail)）。请检查网络后重试。",
                    ja: "iCloud から「\(fileName)」をダウンロードできませんでした（\(detail)）。通信状況を確認して再試行してください。"
                )
            }
        }
    }

    /// Triggers and waits for evicted iCloud Drive files or `.mindnode` package
    /// contents before running an external mind map import on macOS.
    @MainActor
    static func hydrateSourceIfNeeded(
        at url: URL,
        language: AppLanguage,
        timeout: Duration = .seconds(15),
        fileManager: FileManager = .default,
        onStartDownload: () -> Void = {}
    ) async throws {
        let target = url.standardizedFileURL
        let initialResult: LeafspanCloudDownloadResult? = await Task.detached(priority: .userInitiated) {
            let evicted = LeafspanCloudFileInspector.evictedItemURLs(under: target, fileManager: fileManager)
            guard !evicted.isEmpty else { return nil }
            return LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(
                under: target,
                fileManager: fileManager
            )
        }.value

        guard let initialResult else { return }
        if initialResult.requestedCount == 0, let detail = initialResult.firstErrorMessage {
            throw CloudImportFailure.downloadFailed(
                fileName: target.lastPathComponent,
                detail: detail,
                language: language
            )
        }

        onStartDownload()

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            try Task.checkCancellation()
            let ready = await Task.detached(priority: .utility) {
                Self.isHydratedSourceReady(at: target, fileManager: fileManager)
            }.value
            if ready { return }
            try await Task.sleep(for: .milliseconds(150))
        }

        let ready = await Task.detached(priority: .utility) {
            Self.isHydratedSourceReady(at: target, fileManager: fileManager)
        }.value
        if ready { return }

        if let detail = initialResult.firstErrorMessage {
            throw CloudImportFailure.downloadFailed(
                fileName: target.lastPathComponent,
                detail: detail,
                language: language
            )
        }
        throw CloudImportFailure.notDownloaded(
            fileName: target.lastPathComponent,
            language: language
        )
    }

    private nonisolated static func isHydratedSourceReady(at url: URL, fileManager: FileManager) -> Bool {
        guard LeafspanCloudFileInspector.evictedItemURLs(under: url, fileManager: fileManager).isEmpty else {
            return false
        }
        return fileManager.fileExists(atPath: url.path)
    }

    static func exportOPML(_ markdown: String, title: String = "Leafspan Mind Map") throws -> Data {
        do {
            return try LeafspanOPMLMindMapExport.exportOPML(markdown, title: title)
        } catch let shared as LeafspanOPMLMindMapExport.Failure {
            throw mapSharedExportFailure(shared)
        }
    }

    static func writeOPML(_ markdown: String, title: String = "Leafspan Mind Map", to destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let data = try exportOPML(markdown, title: title)
            let accessed = destination.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    destination.stopAccessingSecurityScopedResource()
                }
            }
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destination)
        }.value
    }

    static func exportStatusLabel(forKind kind: String, language: AppLanguage) -> String {
        switch kind {
        case "mindnode":
            return language.localized(en: "Exporting MindNode…", zh: "正在导出 MindNode…", ja: "MindNode を書き出し中…")
        default:
            return language.localized(en: "Exporting OPML…", zh: "正在导出 OPML…", ja: "OPML を書き出し中…")
        }
    }

    static func exportCompletedLabel(forKind kind: String, language: AppLanguage) -> String {
        switch kind {
        case "mindnode":
            return language.localized(en: "MindNode exported", zh: "MindNode 已导出", ja: "MindNode を書き出しました")
        default:
            return language.localized(en: "OPML exported", zh: "OPML 已导出", ja: "OPML を書き出しました")
        }
    }

    static func writeMindNodePackage(
        _ markdown: String,
        usingTemplate template: URL,
        to destination: URL
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let accessedTemplate = template.startAccessingSecurityScopedResource()
            defer {
                if accessedTemplate {
                    template.stopAccessingSecurityScopedResource()
                }
            }
            let accessedDestination = destination.startAccessingSecurityScopedResource()
            defer {
                if accessedDestination {
                    destination.stopAccessingSecurityScopedResource()
                }
            }
            try MindNodePackage.exportOutline(markdown, usingTemplate: template, to: destination)
        }.value
    }

    static func importOPML(from url: URL) throws -> String {
        do {
            return try LeafspanOPMLMindMapImport.markdown(from: url)
        } catch let shared as LeafspanOPMLMindMapImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    static func importOPML(_ data: Data) throws -> String {
        do {
            return try LeafspanOPMLMindMapImport.markdown(from: data)
        } catch let shared as LeafspanOPMLMindMapImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    private static func mapSharedExportFailure(_ failure: LeafspanOPMLMindMapExport.Failure) -> Failure {
        switch failure {
        case .empty: .empty
        case .tooDeep: .tooDeep
        }
    }

    private static func mapSharedFailure(_ failure: LeafspanOPMLMindMapImport.Failure) -> Failure {
        switch failure {
        case .empty: .emptyOutline
        case .invalid: .invalid
        case .tooLarge: .tooLarge
        case .tooDeep: .tooDeep
        }
    }
}
