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

        let expectedRoot = root.standardizedFileURL
        let expectedSelection = model.selected?.standardizedFileURL

        Task { @MainActor in
            do {
                let createdURL = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                    baseTitle: baseTitle,
                    in: targetDir,
                    language: studyLanguage
                )
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                if FlowchartAsyncCreationGuard.isSameNote(currentSelected: model.selected, expectedSelected: expectedSelection) {
                    let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: createdURL)
                    insertBlock(embed)
                }
                model.refresh()
                onOpenInSplitPane(createdURL)
            } catch {
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                model.message = error.localizedDescription
            }
        }
    }
}

enum FlowchartAsyncCreationGuard {
    static func isSameWorkspace(currentRoot: URL?, expectedRoot: URL) -> Bool {
        guard let currentRoot else { return false }
        return currentRoot.standardizedFileURL.resolvingSymlinksInPath()
            == expectedRoot.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func isSameNote(currentSelected: URL?, expectedSelected: URL?) -> Bool {
        guard let expectedSelected else { return currentSelected == nil }
        return currentSelected?.standardizedFileURL.resolvingSymlinksInPath()
            == expectedSelected.standardizedFileURL.resolvingSymlinksInPath()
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
                let sourceNoteURL = model.selected
                let dir = sourceNoteURL?.deletingLastPathComponent() ?? root
                let stem = sourceNoteURL?.deletingPathExtension().lastPathComponent
                let title = LeafspanMermaidToLeafnoteConverter.defaultPackageBaseTitle(
                    forNoteStem: stem,
                    language: studyLanguage
                )
                if sourceNoteURL != nil,
                   let existingEmbed = LeafspanMermaidEmbedHelper.existingEmbeddedLeafnote(
                       afterMermaid: mermaidSource,
                       in: model.draft,
                       directory: dir
                   ) {
                    model.message = language.localized(
                        en: "Opened linked whiteboard \"\(existingEmbed.lastPathComponent)\" (no duplicate created).",
                        zh: "已打开当前图表关联的白板「\(existingEmbed.lastPathComponent)」（未重复创建）",
                        ja: "リンクされたホワイトボード「\(existingEmbed.lastPathComponent)」を開きました（重複作成なし）。"
                    )
                    onOpenInSplitPane(existingEmbed)
                    return
                }
                let expectedRoot = root.standardizedFileURL
                Task { @MainActor in
                    do {
                        let created = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
                            fromMermaid: mermaidSource,
                            baseTitle: title,
                            in: dir,
                            language: studyLanguage
                        )
                        guard !Task.isCancelled,
                              FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                            return
                        }
                        let embed = LeafspanCrossDocumentLinkBuilder.wikilink(for: created)
                        var embedded = false
                        if let sourceNoteURL,
                           FlowchartAsyncCreationGuard.isSameNote(currentSelected: model.selected, expectedSelected: sourceNoteURL) {
                            let updated = LeafspanMermaidEmbedHelper.insertingEmbed(
                                embed,
                                afterMermaid: mermaidSource,
                                in: model.draft
                            )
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
                        guard !Task.isCancelled,
                              FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                            return
                        }
                        model.message = error.localizedDescription
                    }
                }
            }
    }
}
