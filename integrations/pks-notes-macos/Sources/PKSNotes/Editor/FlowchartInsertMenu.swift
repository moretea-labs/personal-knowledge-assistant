import AppKit
import LeafspanShared
import SwiftUI

/// Ubiquitous flowchart and cross-document linkage insert menu for the macOS
/// Markdown editor toolbar.
struct FlowchartAndLinkageInsertMenuSection: View {
    let model: NotesModel
    let language: AppLanguage
    let onInsertMarkdown: (String) -> Void
    let onOpenInSplitPane: (URL) -> Void

    private var studyLanguage: LeafspanStudyLanguage {
        language.studyLanguage
    }

    private var existingLeafnotes: [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        func collect(_ items: [NoteItem]) {
            for item in items {
                if item.isLeafnote {
                    let key = item.url.standardizedFileURL.path
                    if seen.insert(key).inserted {
                        found.append(item.url)
                    }
                }
                if let children = item.children {
                    collect(children)
                }
            }
        }
        collect(model.files)
        return Array(found.prefix(10))
    }

    private var linkableRecentDocuments: [URL] {
        let currentPath = model.selected?.standardizedFileURL.path
        return model.recentNotes.filter { url in
            let path = url.standardizedFileURL.path
            return path != currentPath && WorkspaceFiles.opensInsideLeafspan(url)
        }.prefix(8).map { $0 }
    }

    var body: some View {
        Divider()

        Menu {
            if model.root != nil {
                Button {
                    createAndEmbedInteractiveFlowchart()
                } label: {
                    Label(
                        language.localized(
                            en: "New Interactive Flowchart Canvas",
                            zh: "新建并嵌入交互式流程图画布",
                            ja: "新しいインタラクティブ図キャンバス"
                        ),
                        systemImage: "plus.rectangle.on.rectangle"
                    )
                }
            }

            if !existingLeafnotes.isEmpty {
                Menu {
                    ForEach(existingLeafnotes, id: \.path) { leafnoteURL in
                        Button {
                            insertBlock(LeafspanCrossDocumentLinkBuilder.wikilink(for: leafnoteURL))
                        } label: {
                            Label(
                                leafnoteURL.deletingPathExtension().lastPathComponent,
                                systemImage: "scribble.variable"
                            )
                        }
                    }
                } label: {
                    Label(
                        language.localized(
                            en: "Embed Existing Flowchart / Canvas",
                            zh: "嵌入已有流程图 / 画布",
                            ja: "既存のフローチャート / キャンバスを埋め込む"
                        ),
                        systemImage: "scribble.variable"
                    )
                }
            }

            Divider()

            ForEach(LeafspanMermaidTemplate.allCases) { template in
                Button {
                    insertBlock(template.markdownSnippet(language: studyLanguage))
                } label: {
                    Label(template.localizedTitle(language: studyLanguage), systemImage: template.symbolName)
                }
            }
        } label: {
            Label(
                language.localized(
                    en: "Insert Flowchart / Diagram",
                    zh: "插入流程图 / 图表",
                    ja: "フローチャート / 図を挿入"
                ),
                systemImage: "arrow.triangle.branch"
            )
        }

        if !linkableRecentDocuments.isEmpty {
            Menu {
                ForEach(linkableRecentDocuments, id: \.path) { docURL in
                    let item = NoteItem(url: docURL, children: nil)
                    Button {
                        onInsertMarkdown(LeafspanCrossDocumentLinkBuilder.wikilink(for: docURL))
                    } label: {
                        Label(item.name, systemImage: item.iconName)
                    }
                }
            } label: {
                Label(
                    language.localized(
                        en: "Insert Document Link",
                        zh: "插入文档双向链接",
                        ja: "ドキュメントリンクを挿入"
                    ),
                    systemImage: "link.badge.plus"
                )
            }
        }
    }

    private func insertBlock(_ snippet: String) {
        onInsertMarkdown("\n\(snippet)\n")
    }

    private func createAndEmbedInteractiveFlowchart() {
        guard let root = model.root else { return }
        let targetDir = model.selected?.deletingLastPathComponent() ?? root
        let noteStem = model.selected?.deletingPathExtension().lastPathComponent
        let baseTitle: String
        if let noteStem, !noteStem.isEmpty {
            baseTitle = language.localized(
                en: "\(noteStem) Flowchart",
                zh: "\(noteStem) 流程图",
                ja: "\(noteStem) フローチャート"
            )
        } else {
            baseTitle = language.localized(
                en: "Flowchart",
                zh: "流程图",
                ja: "フローチャート"
            )
        }

        Task { @MainActor in
            do {
                let createdURL = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                    baseTitle: baseTitle,
                    in: targetDir,
                    language: studyLanguage
                )
                let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: createdURL)
                insertBlock(embed)
                model.refresh()
                onOpenInSplitPane(createdURL)
            } catch {
                model.message = error.localizedDescription
            }
        }
    }
}

private struct OpenInSecondarySplitPaneKey: EnvironmentKey {
    static let defaultValue: ((URL) -> Void)? = nil
}

extension EnvironmentValues {
    var openInSecondarySplitPane: ((URL) -> Void)? {
        get { self[OpenInSecondarySplitPaneKey.self] }
        set { self[OpenInSecondarySplitPaneKey.self] = newValue }
    }
}

extension Notification.Name {
    static let leafspanConvertMermaidToCanvas = Notification.Name("LeafspanConvertMermaidToCanvas")
}

struct LeafspanFlowchartBridgeModifier: ViewModifier {
    @EnvironmentObject private var purchases: ProPurchases
    @State private var showsProPaywall = false
    let model: NotesModel
    let language: AppLanguage
    let onOpenInSplitPane: (URL) -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.openInSecondarySplitPane, onOpenInSplitPane)
            .sheet(isPresented: $showsProPaywall) {
                ProSettingsView(highlightedFeature: .whiteboardStudio)
                    .environmentObject(purchases)
                    .environment(\.notesLanguage, language)
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanOpenInSecondarySplitPane)) { note in
                if let url = note.object as? URL {
                    onOpenInSplitPane(url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanConvertMermaidToCanvas)) { note in
                guard let mermaidSource = note.object as? String,
                      let root = model.root else { return }
                guard purchases.allows(.whiteboardStudio) else {
                    showsProPaywall = true
                    return
                }
                let studyLanguage = language.studyLanguage
                let isChinese = studyLanguage == .simplifiedChinese
                let sourceNoteURL = model.selected
                let dir = sourceNoteURL?.deletingLastPathComponent() ?? root
                let stem = sourceNoteURL?.deletingPathExtension().lastPathComponent
                let title = (stem?.isEmpty == false)
                    ? language.localized(
                        en: "\(stem!) Flowchart",
                        zh: "\(stem!) 流程图",
                        ja: "\(stem!) フローチャート"
                    )
                    : language.localized(
                        en: "Flowchart Canvas",
                        zh: "流程图画布",
                        ja: "フローチャートキャンバス"
                    )
                if sourceNoteURL != nil,
                   let existingEmbed = Self.existingEmbeddedLeafnote(afterMermaid: mermaidSource, in: model.draft, directory: dir) {
                    model.message = language.localized(
                        en: "Opened linked whiteboard \"\(existingEmbed.lastPathComponent)\" (no duplicate created).",
                        zh: "已打开当前图表关联的白板「\(existingEmbed.lastPathComponent)」（未重复创建）",
                        ja: "リンクされたホワイトボード「\(existingEmbed.lastPathComponent)」を開きました（重複作成なし）。"
                    )
                    onOpenInSplitPane(existingEmbed)
                    return
                }
                Task { @MainActor in
                    do {
                        let created = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
                            fromMermaid: mermaidSource,
                            baseTitle: title,
                            in: dir,
                            chinese: isChinese
                        )
                        let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: created)
                        var embedded = false
                        if let sourceNoteURL,
                           model.selected?.standardizedFileURL == sourceNoteURL.standardizedFileURL {
                            let updated = Self.insertingEmbed(embed, afterMermaid: mermaidSource, in: model.draft)
                            if updated != model.draft {
                                model.draft = updated
                                embedded = true
                            }
                        }
                        model.refresh()
                        model.message = embedded
                            ? language.localized(
                                en: "Created \"\(created.lastPathComponent)\" and embedded it in this note (original Mermaid kept).",
                                zh: "已在同目录生成「\(created.lastPathComponent)」并嵌入当前笔记（原 Mermaid 已保留）",
                                ja: "同じフォルダに「\(created.lastPathComponent)」を作成してこのノートに埋め込みました（元の Mermaid は保持）。"
                            )
                            : language.localized(
                                en: "Created \"\(created.lastPathComponent)\" in the same folder (original Mermaid kept).",
                                zh: "已在同目录生成「\(created.lastPathComponent)」（原 Mermaid 已保留）",
                                ja: "同じフォルダに「\(created.lastPathComponent)」を作成しました（元の Mermaid は保持）。"
                            )
                        onOpenInSplitPane(created)
                    } catch {
                        model.message = error.localizedDescription
                    }
                }
            }
    }

    private static func mermaidClosingLineEnd(
        for mermaidSource: String,
        in markdown: String
    ) -> String.Index? {
        let targetLines = mermaidSource
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !targetLines.isEmpty else { return nil }

        var lineRanges: [(start: String.Index, end: String.Index, trimmed: String)] = []
        var idx = markdown.startIndex
        while idx < markdown.endIndex {
            let lineEnd = markdown[idx...].firstIndex(of: "\n") ?? markdown.endIndex
            let rawLine = markdown[idx..<lineEnd].replacingOccurrences(of: "\r", with: "")
            lineRanges.append((idx, lineEnd, rawLine.trimmingCharacters(in: .whitespaces)))
            if lineEnd == markdown.endIndex { break }
            idx = markdown.index(after: lineEnd)
        }

        for i in lineRanges.indices {
            guard lineRanges[i].trimmed == targetLines[0] else { continue }
            var matched = true
            var cursor = i
            for targetLine in targetLines {
                while cursor < lineRanges.count && lineRanges[cursor].trimmed.isEmpty {
                    cursor += 1
                }
                guard cursor < lineRanges.count, lineRanges[cursor].trimmed == targetLine else {
                    matched = false
                    break
                }
                cursor += 1
            }
            if matched {
                while cursor < lineRanges.count {
                    let t = lineRanges[cursor].trimmed
                    if t.hasPrefix("```") || t.hasPrefix("~~~") {
                        return lineRanges[cursor].end
                    }
                    cursor += 1
                }
            }
        }
        return nil
    }

    private static func existingEmbeddedLeafnote(
        afterMermaid mermaidSource: String,
        in markdown: String,
        directory: URL
    ) -> URL? {
        guard let closeEnd = mermaidClosingLineEnd(for: mermaidSource, in: markdown) else { return nil }
        let trailing = markdown[closeEnd...]
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(4)
        for rawLine in trailing {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard line.hasPrefix("![["), let endIdx = line.range(of: "]]") else { break }
            let inner = String(line[line.index(line.startIndex, offsetBy: 3)..<endIdx.lowerBound])
            let targetPart = inner.split(separator: "|", maxSplits: 1).first.map(String.init) ?? inner
            let filePart = targetPart.split(separator: "#", maxSplits: 1).first.map(String.init) ?? targetPart
            let trimmedFile = filePart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedFile.lowercased().hasSuffix(".leafnote") else { break }
            let candidate = directory.appendingPathComponent(trimmedFile)
            if LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: candidate) {
                return candidate
            }
            break
        }
        return nil
    }

    private static func insertingEmbed(
        _ embed: String,
        afterMermaid mermaidSource: String,
        in markdown: String
    ) -> String {
        if markdown.contains(embed) { return markdown }
        if let lineEnd = mermaidClosingLineEnd(for: mermaidSource, in: markdown) {
            var next = markdown
            next.insert(contentsOf: "\n\n\(embed)\n", at: lineEnd)
            return next
        }
        let separator = markdown.hasSuffix("\n") ? "\n" : "\n\n"
        return "\(markdown)\(separator)\(embed)\n"
    }
}
