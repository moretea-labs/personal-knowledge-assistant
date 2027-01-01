import Foundation

enum LeafspanDiagramCopy {
    static func actionFailed(_ language: AppLanguage) -> String {
        language.localized(en: "Action failed", zh: "操作失败", ja: "操作に失敗しました")
    }

    static func ok(_ language: AppLanguage) -> String {
        language.localized(en: "OK", zh: "好", ja: "OK")
    }

    static func showDiagram(_ language: AppLanguage) -> String {
        language.localized(en: "Show diagram", zh: "显示图表", ja: "図を表示")
    }

    static func showSource(_ language: AppLanguage) -> String {
        language.localized(en: "Show source", zh: "显示源码", ja: "ソースを表示")
    }

    static func sourceCopied(_ language: AppLanguage) -> String {
        language.localized(en: "Source copied", zh: "已复制源码", ja: "ソースをコピーしました")
    }

    static func copyAsCode(_ language: AppLanguage) -> String {
        language.localized(en: "Copy as code", zh: "复制为代码", ja: "コードとしてコピー")
    }

    static func convertToWhiteboard(_ language: AppLanguage) -> String {
        language.localized(
            en: "Create Draggable Whiteboard & Embed (.leafnote)",
            zh: "生成可拖拽白板并嵌入 (.leafnote)",
            ja: "ドラッグ可能なホワイトボードを作成して埋め込む (.leafnote)"
        )
    }

    static func copyImage(_ language: AppLanguage) -> String {
        language.localized(en: "Copy image", zh: "复制图片", ja: "画像をコピー")
    }

    static func exportPNG(_ language: AppLanguage) -> String {
        language.localized(en: "Export PNG", zh: "导出 PNG", ja: "PNG を書き出す")
    }

    static func exportPDF(_ language: AppLanguage) -> String {
        language.localized(en: "Export PDF", zh: "导出 PDF", ja: "PDF を書き出す")
    }

    static func exportSVG(_ language: AppLanguage) -> String {
        language.localized(en: "Export SVG", zh: "导出 SVG", ja: "SVG を書き出す")
    }

    static func exporting(_ language: AppLanguage) -> String {
        language.localized(en: "Exporting…", zh: "正在导出…", ja: "書き出し中…")
    }

    static func exported(_ language: AppLanguage, filename: String) -> String {
        language.localized(
            en: "Exported \(filename)",
            zh: "已导出 \(filename)",
            ja: "\(filename) を書き出しました"
        )
    }

    static func copiedImage(_ language: AppLanguage) -> String {
        language.localized(en: "Copied image", zh: "已复制图片", ja: "画像をコピーしました")
    }

    static func diagramActions(_ language: AppLanguage) -> String {
        language.localized(en: "Diagram actions", zh: "图表操作", ja: "図の操作")
    }

    static func expandInContentArea(_ language: AppLanguage) -> String {
        language.localized(en: "Expand in content area", zh: "在内容区展开", ja: "コンテンツエリアで展開")
    }

    static func zoomOutShortcut(_ language: AppLanguage) -> String {
        language.localized(en: "Zoom out (-)", zh: "缩小 (-)", ja: "縮小 (-)")
    }

    static func fitToWindowShortcut(_ language: AppLanguage) -> String {
        language.localized(en: "Fit to window (0)", zh: "居中适配窗口 (0)", ja: "ウィンドウに合わせる (0)")
    }

    static func zoomInShortcut(_ language: AppLanguage) -> String {
        language.localized(en: "Zoom in (+)", zh: "放大 (+)", ja: "拡大 (+)")
    }

    static func zoomOut(_ language: AppLanguage) -> String {
        language.localized(en: "Zoom out", zh: "缩小", ja: "縮小")
    }

    static func zoomIn(_ language: AppLanguage) -> String {
        language.localized(en: "Zoom in", zh: "放大", ja: "拡大")
    }

    static func fitToWindow(_ language: AppLanguage) -> String {
        language.localized(en: "Fit to window", zh: "适合窗口", ja: "ウィンドウに合わせる")
    }

    static func actualSize(_ language: AppLanguage) -> String {
        language.localized(en: "Actual size", zh: "实际大小", ja: "実際のサイズ")
    }

    static func close(_ language: AppLanguage) -> String {
        language.localized(en: "Close", zh: "关闭", ja: "閉じる")
    }

    static func couldNotCopyRenderedDiagram(_ language: AppLanguage) -> String {
        language.localized(
            en: "Could not copy the rendered diagram.",
            zh: "无法复制渲染后的图表。",
            ja: "レンダリングされた図をコピーできませんでした。"
        )
    }
}

enum MacLiveRichBlockCopy {
    static func tableLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Table", zh: "表格", ja: "テーブル")
    }

    static func editTable(_ language: AppLanguage) -> String {
        language.localized(en: "Edit Table", zh: "编辑表格", ja: "テーブルを編集")
    }

    static func cancel(_ language: AppLanguage) -> String {
        language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")
    }

    static func done(_ language: AppLanguage) -> String {
        language.localized(en: "Done", zh: "完成", ja: "完了")
    }

    static func source(_ language: AppLanguage) -> String {
        language.localized(en: "Source", zh: "源码", ja: "ソース")
    }

    static func visualTableEditor(_ language: AppLanguage) -> String {
        language.localized(en: "Visual Table Editor", zh: "可视化表格编辑器", ja: "ビジュアルテーブルエディタ")
    }

    static func defaultColumnTitle(index: Int, language: AppLanguage) -> String {
        language.localized(en: "Col \(index)", zh: "列 \(index)", ja: "列 \(index)")
    }

    static func addColumn(_ language: AppLanguage) -> String {
        language.localized(en: "Add Column", zh: "加一列", ja: "列を追加")
    }

    static func addRow(_ language: AppLanguage) -> String {
        language.localized(en: "Add Row", zh: "加一行", ja: "行を追加")
    }

    static func cycleAlignment(_ language: AppLanguage) -> String {
        language.localized(en: "Cycle Alignment", zh: "切换对齐方式", ja: "配置を切り替え")
    }

    static func removeColumn(_ language: AppLanguage) -> String {
        language.localized(en: "Remove Column", zh: "删除列", ja: "列を削除")
    }

    static func removeRow(_ language: AppLanguage) -> String {
        language.localized(en: "Remove Row", zh: "删除行", ja: "行を削除")
    }

    static func apply(_ language: AppLanguage) -> String {
        language.localized(en: "Apply", zh: "应用到文档", ja: "適用")
    }

    static func copySource(_ language: AppLanguage) -> String {
        language.localized(en: "Copy source", zh: "复制源码", ja: "ソースをコピー")
    }

    static func copied(_ language: AppLanguage) -> String {
        language.localized(en: "Copied", zh: "已复制", ja: "コピーしました")
    }

    static func duplicateBlock(_ language: AppLanguage) -> String {
        language.localized(en: "Duplicate block", zh: "克隆块", ja: "ブロックを複製")
    }

    static func collapseBlock(_ language: AppLanguage) -> String {
        language.localized(en: "Collapse block", zh: "折叠块", ja: "折りたたむ")
    }

    static func expandBlock(_ language: AppLanguage) -> String {
        language.localized(en: "Expand block", zh: "展开块", ja: "展開する")
    }

    static func undo(_ language: AppLanguage) -> String {
        language.localized(en: "Undo", zh: "撤销", ja: "取り消す")
    }

    static func redo(_ language: AppLanguage) -> String {
        language.localized(en: "Redo", zh: "重做", ja: "やり直す")
    }

    static func discardChangesTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Discard Edits?", zh: "放弃编辑？", ja: "編集を破棄しますか？")
    }

    static func discardChangesMessage(_ language: AppLanguage) -> String {
        language.localized(en: "You have unsaved table edits.", zh: "表格有尚未应用的修改。", ja: "未適用の表の編集内容があります。")
    }

    static func discardChangesAction(_ language: AppLanguage) -> String {
        language.localized(en: "Discard Edits", zh: "放弃修改", ja: "編集を破棄")
    }

    static func keepEditing(_ language: AppLanguage) -> String {
        language.localized(en: "Keep Editing", zh: "继续编辑", ja: "編集を続ける")
    }
}

enum MarkdownExportCopy {
    static func exportHTMLPanelTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export as HTML", zh: "导出为 HTML", ja: "HTML として書き出す")
    }

    static func exportPDFPanelTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export as PDF", zh: "导出为 PDF", ja: "PDF として書き出す")
    }

    static func untitledNote(_ language: AppLanguage) -> String {
        language.localized(en: "Untitled Note", zh: "未命名笔记", ja: "無題のノート")
    }

    static func exportedHTML(filename: String, language: AppLanguage) -> String {
        language.localized(
            en: "Exported HTML: \(filename)",
            zh: "已导出 HTML：\(filename)",
            ja: "HTML を書き出しました: \(filename)"
        )
    }

    static func htmlExportFailed(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "HTML export failed: \(message)",
            zh: "导出 HTML 失败：\(message)",
            ja: "HTML の書き出しに失敗しました: \(message)"
        )
    }

    static func exportingPDF(_ language: AppLanguage) -> String {
        language.localized(
            en: "Exporting PDF…",
            zh: "正在导出 PDF…",
            ja: "PDF を書き出し中…"
        )
    }

    static func exportedPDF(filename: String, language: AppLanguage) -> String {
        language.localized(
            en: "Exported PDF: \(filename)",
            zh: "已导出 PDF：\(filename)",
            ja: "PDF を書き出しました: \(filename)"
        )
    }

    static func pdfExportFailed(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "PDF export failed: \(message)",
            zh: "导出 PDF 失败：\(message)",
            ja: "PDF の書き出しに失敗しました: \(message)"
        )
    }

    static func printFailed(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "Print failed: \(message)",
            zh: "打印失败：\(message)",
            ja: "印刷に失敗しました: \(message)"
        )
    }

    static func exportCenterMenuTitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Export & Print…",
            zh: "导出与打印…",
            ja: "書き出しと印刷…"
        )
    }

    static func exportCenterSheetTitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Export & Print",
            zh: "导出与打印",
            ja: "書き出しと印刷"
        )
    }

    static func exportPNGMenuTitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Export as Long Image (PNG)…",
            zh: "导出为长图（PNG）…",
            ja: "長い画像（PNG）として書き出す…"
        )
    }

    static func exportPNGPanelTitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Export as Long Image (PNG)",
            zh: "导出为长图（PNG）",
            ja: "長い画像（PNG）として書き出す"
        )
    }

    static func exportingPNG(_ language: AppLanguage) -> String {
        language.localized(
            en: "Exporting Long Image…",
            zh: "正在导出长图…",
            ja: "長い画像を書き出し中…"
        )
    }

    static func exportedPNG(filename: String, language: AppLanguage) -> String {
        language.localized(
            en: "Exported Long Image: \(filename)",
            zh: "已导出长图：\(filename)",
            ja: "長い画像を書き出しました: \(filename)"
        )
    }

    static func pngExportFailed(message: String, language: AppLanguage) -> String {
        language.localized(
            en: "Long image export failed: \(message)",
            zh: "导出长图失败：\(message)",
            ja: "長い画像の書き出しに失敗しました: \(message)"
        )
    }

    static func formatLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Format", zh: "格式", ja: "形式")
    }

    static func pdfFormatTitle(_ language: AppLanguage) -> String {
        "PDF"
    }

    static func htmlFormatTitle(_ language: AppLanguage) -> String {
        "HTML"
    }

    static func pngFormatTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Long Image (PNG)", zh: "长图（PNG）", ja: "長い画像（PNG）")
    }

    static func pdfFormatSubtitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Paginated vector PDF with current theme, math formulas, and diagrams.",
            zh: "使用当前阅读主题导出分页矢量 PDF，完整保留公式与图表。",
            ja: "現在の読書テーマで数式や図を含むページ分割 PDF を書き出します。"
        )
    }

    static func htmlFormatSubtitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Self-contained offline HTML document with embedded styles and images.",
            zh: "自包含的离线 HTML 文档，内置样式与本地图片。",
            ja: "スタイルと画像を埋め込んだ単体のオフライン HTML ファイルを書き出します。"
        )
    }

    static func pngFormatSubtitle(_ language: AppLanguage) -> String {
        language.localized(
            en: "Continuous high-resolution vertical PNG image for sharing and archiving.",
            zh: "连续高清竖版 PNG 长图，适合分享与归档。",
            ja: "共有や保存に適した高解像度の縦長 PNG 画像を書き出します。"
        )
    }

    static func darkAppearanceToggle(_ language: AppLanguage) -> String {
        language.localized(en: "Dark Appearance", zh: "深色外观", ja: "ダーク外観")
    }

    static func darkAppearanceHint(_ language: AppLanguage) -> String {
        language.localized(
            en: "Render exported document and print output with dark theme colors.",
            zh: "使用当前主题的深色配色渲染导出结果与打印输出。",
            ja: "現在のテーマのダーク配色で書き出しおよび印刷出力を描画します。"
        )
    }

    static func activeThemeLabel(_ language: AppLanguage) -> String {
        language.localized(en: "Reading Theme", zh: "阅读主题", ja: "読書テーマ")
    }

    static func exportActionTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Export…", zh: "导出…", ja: "書き出す…")
    }

    static func printActionTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Print…", zh: "打印…", ja: "印刷…")
    }

    static func cancelActionTitle(_ language: AppLanguage) -> String {
        language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")
    }

    static func pngRasterizeFailed(_ language: AppLanguage) -> String {
        language.localized(
            en: "Unable to rasterize document into a PNG image.",
            zh: "无法将文档渲染为 PNG 长图。",
            ja: "ドキュメントを PNG 画像として描画できませんでした。"
        )
    }
}
