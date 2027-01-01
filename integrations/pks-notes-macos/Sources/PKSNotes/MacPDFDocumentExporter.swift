import AppKit
import Foundation
import LeafspanShared
import PDFKit
import UniformTypeIdentifiers

enum MacPDFExportCopy {
    static func exportCenterTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export & Print PDF", zh: "导出与打印 PDF", ja: "PDF の書き出しと印刷")
    }

    static func toolbarHelp(_ language: AppLanguage) -> String {
        language.localized(en: "Export or Print PDF (⇧⌘E)", zh: "导出或打印 PDF (⇧⌘E)", ja: "PDF を書き出しまたは印刷 (⇧⌘E)")
    }

    static func menuTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export & Print PDF…", zh: "导出与打印 PDF…", ja: "PDF の書き出しと印刷…")
    }

    static func formatLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Format", zh: "导出格式", ja: "書き出し形式")
    }

    static func flattenedTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Flattened PDF", zh: "扁平化 PDF", ja: "フラット化 PDF")
    }

    static func flattenedSubtitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Burns highlights, notes, and annotations into page content for sharing or printing.",
            zh: "将高亮、批注和标记烧录为页面内容，适合分享或打印。",
            ja: "ハイライトや注釈をページ内容に焼き付け、共有や印刷に適した形式で保存します。"
        )
    }

    static func editableTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Editable PDF", zh: "可编辑 PDF", ja: "編集可能な PDF")
    }

    static func editableSubtitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Keeps PDF annotations editable in compatible readers.",
            zh: "在兼容的 PDF 阅读器中保留可编辑批注。",
            ja: "対応する PDF リーダーで注釈を編集できる状態を維持します。"
        )
    }

    static func pageScopeLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Pages", zh: "页面范围", ja: "ページ範囲")
    }

    static func allPagesTitle(_ language: AppLanguage, pageCount: Int) -> String {
        language.localized(
            en: "All (\(pageCount))",
            zh: "全部 (\(pageCount))",
            ja: "すべて (\(pageCount))"
        )
    }

    static func currentPageTitle(_ language: AppLanguage, currentPage: Int) -> String {
        language.localized(
            en: "Page \(currentPage)",
            zh: "第 \(currentPage) 页",
            ja: "\(currentPage) ページ"
        )
    }

    static func customRangeTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Range", zh: "自定义", ja: "範囲指定")
    }

    static func customRangePlaceholder(_ language: AppLanguage) -> String {
        language.localized(en: "e.g. 1-3, 5", zh: "例如 1-3, 5", ja: "例: 1-3, 5")
    }

    static func invalidRangeHint(_ language: AppLanguage, pageCount: Int) -> String {
        language.localized(
            en: "Enter pages between 1 and \(pageCount), such as 1-3, 5.",
            zh: "请输入 1 到 \(pageCount) 之间的页码，例如 1-3, 5。",
            ja: "1〜\(pageCount) の範囲でページを入力してください（例: 1-3, 5）。"
        )
    }

    static func includeAnnotationsTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Include annotations", zh: "包含高亮与批注", ja: "ハイライトと注釈を含める")
    }

    static func includeAnnotationsHint(_ language: AppLanguage) -> String {
        language.localized(
            en: "Turn off to export or print clean pages without PDF annotations.",
            zh: "关闭后将导出或打印不含批注的干净页面。",
            ja: "オフにすると注釈を含まないクリーンなページを書き出し・印刷します。"
        )
    }

    static func printAction(_ language: AppLanguage) -> String {
        language.localized(en: "Print…", zh: "打印…", ja: "印刷…")
    }

    static func cancelAction(_ language: AppLanguage) -> String {
        language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")
    }

    static func exportAction(_ language: AppLanguage) -> String {
        language.localized(en: "Export…", zh: "导出…", ja: "書き出す…")
    }

    static func savePanelTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export PDF", zh: "导出 PDF", ja: "PDF を書き出す")
    }

    static func exportingStatus(_ language: AppLanguage) -> String {
        language.localized(en: "Exporting PDF…", zh: "正在导出 PDF…", ja: "PDF を書き出しています…")
    }

    static func exportedStatus(filename: String, language: AppLanguage) -> String {
        language.localized(
            en: "Exported \(filename)",
            zh: "已导出 \(filename)",
            ja: "\(filename) を書き出しました"
        )
    }

    static func exportFailedStatus(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "PDF export failed: \(message)",
            zh: "PDF 导出失败：\(message)",
            ja: "PDF の書き出しに失敗しました: \(message)"
        )
    }

    static func printFailedStatus(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "Could not print PDF: \(message)",
            zh: "无法打印 PDF：\(message)",
            ja: "PDF を印刷できませんでした: \(message)"
        )
    }

    static func localizedError(_ error: Error, language: AppLanguage) -> String {
        guard let exportError = error as? LeafspanPDFExportError else {
            return error.localizedDescription
        }
        switch exportError {
        case .invalidDocument:
            return language.localized(
                en: "Could not read this PDF document.",
                zh: "无法读取此 PDF 文档。",
                ja: "この PDF ドキュメントを読み込めませんでした。"
            )
        case .emptyPageSelection:
            return language.localized(
                en: "No pages were selected for export.",
                zh: "未选择任何要导出的页面。",
                ja: "書き出すページが選択されていません。"
            )
        case .invalidPageRange:
            return language.localized(
                en: "Enter a valid page range such as 1-3, 5 or 2.",
                zh: "请输入有效的页码范围，例如 1-3, 5 或 2。",
                ja: "有効なページ範囲を入力してください（例: 1-3, 5 または 2）。"
            )
        case .cloudUnavailable:
            return language.localized(
                en: "This file is stored in iCloud and has not finished downloading.",
                zh: "此文件位于 iCloud，尚未完成下载。",
                ja: "このファイルは iCloud 上にあり、ダウンロードが完了していません。"
            )
        case .writeFailed:
            return language.localized(
                en: "Could not create PDF export file.",
                zh: "无法创建导出的 PDF 文件。",
                ja: "書き出し用の PDF ファイルを作成できませんでした。"
            )
        }
    }
}

/// Coordinates macOS PDF flattened/editable exports and native NSPrintOperation printing.
@MainActor
final class MacPDFDocumentExporter: NSObject {
    static let shared = MacPDFDocumentExporter()

    private var activePrintOperation: NSPrintOperation?
    private var activePrintCompletion: ((Result<Void, Error>) -> Void)?

    nonisolated static func preparePrintableDocument(
        from document: PDFDocument,
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true
    ) throws -> PDFDocument {
        let indices = try LeafspanPDFExportEngine.resolvePageIndices(
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            pageCount: document.pageCount
        )
        return try LeafspanPDFExportEngine.buildEditableDocument(
            from: document,
            pageIndices: indices,
            includeAnnotations: includeAnnotations
        )
    }

    nonisolated static func writeExportWithSecurityScope(
        document: PDFDocument,
        baseName: String,
        mode: LeafspanPDFExportMode,
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        destinationURL: URL
    ) throws -> URL {
        let accessed = destinationURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                destinationURL.stopAccessingSecurityScopedResource()
            }
        }
        return try LeafspanPDFExportEngine.exportPDF(
            document: document,
            baseName: baseName,
            mode: mode,
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            includeAnnotations: includeAnnotations,
            outputURL: destinationURL
        )
    }

    func exportPDF(
        document: PDFDocument,
        baseName: String,
        mode: LeafspanPDFExportMode,
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        language: AppLanguage = .current,
        onStart: (() -> Void)? = nil,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = LeafspanPDFExportEngine.sanitizedFileName(baseName: baseName, mode: mode)
        panel.title = MacPDFExportCopy.savePanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }

        onStart?()
        // Snapshot the document data on MainActor only if needed? PDFDocument is not Sendable,
        // so pass its serialized data or copy safely to the background worker.
        guard let snapshotData = document.dataRepresentation() else {
            onComplete(.failure(LeafspanPDFExportError.invalidDocument))
            return
        }
        Task.detached(priority: .userInitiated) {
            let result: Result<URL, Error>
            do {
                guard let workerDoc = PDFDocument(data: snapshotData) else {
                    throw LeafspanPDFExportError.invalidDocument
                }
                let exportedURL = try Self.writeExportWithSecurityScope(
                    document: workerDoc,
                    baseName: baseName,
                    mode: mode,
                    scope: scope,
                    currentPage: currentPage,
                    customRangeText: customRangeText,
                    includeAnnotations: includeAnnotations,
                    destinationURL: destination
                )
                result = .success(exportedURL)
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                onComplete(result)
            }
        }
    }

    func printPDF(
        document: PDFDocument,
        baseName: String,
        scope: LeafspanPDFExportPageScope = .allPages,
        currentPage: Int = 1,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        window: NSWindow? = nil,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        do {
            let printable = try Self.preparePrintableDocument(
                from: document,
                scope: scope,
                currentPage: currentPage,
                customRangeText: customRangeText,
                includeAnnotations: includeAnnotations
            )
            let printInfo = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
            printInfo.horizontalPagination = .fit
            printInfo.verticalPagination = .fit
            printInfo.isHorizontallyCentered = true
            printInfo.isVerticallyCentered = true

            guard let operation = printable.printOperation(
                for: printInfo,
                scalingMode: .pageScaleToFit,
                autoRotate: true
            ) else {
                onComplete(.failure(LeafspanPDFExportError.invalidDocument))
                return
            }
            operation.jobTitle = baseName.isEmpty ? "Document" : baseName
            operation.showsPrintPanel = true
            operation.showsProgressPanel = true

            activePrintOperation = operation
            activePrintCompletion = onComplete

            if let targetWindow = window ?? NSApp.keyWindow {
                operation.runModal(
                    for: targetWindow,
                    delegate: self,
                    didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                    contextInfo: nil
                )
            } else {
                let succeeded = operation.run()
                finishPrintOperation(success: succeeded)
            }
        } catch {
            onComplete(.failure(error))
        }
    }

    @objc private func printOperationDidRun(
        _ operation: NSPrintOperation,
        success: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        finishPrintOperation(success: success)
    }

    private func finishPrintOperation(success: Bool) {
        let completion = activePrintCompletion
        activePrintOperation = nil
        activePrintCompletion = nil
        if success {
            completion?(.success(()))
        } else {
            completion?(.failure(CancellationError()))
        }
    }
}
