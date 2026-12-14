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

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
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
                        isChinese ? "新建并嵌入交互式流程图画布" : "New Interactive Flowchart Canvas",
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
                        isChinese ? "嵌入已有流程图 / 画布" : "Embed Existing Flowchart / Canvas",
                        systemImage: "scribble.variable"
                    )
                }
            }

            Divider()

            ForEach(LeafspanMermaidTemplate.allCases) { template in
                Button {
                    insertBlock(template.markdownSnippet(chinese: isChinese))
                } label: {
                    Label(template.localizedTitle(chinese: isChinese), systemImage: template.symbolName)
                }
            }
        } label: {
            Label(
                isChinese ? "插入流程图 / 图表" : "Insert Flowchart / Diagram",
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
                    isChinese ? "插入文档双向链接" : "Insert Document Link",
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
            baseTitle = isChinese ? "\(noteStem) 流程图" : "\(noteStem) Flowchart"
        } else {
            baseTitle = isChinese ? "流程图" : "Flowchart"
        }

        Task { @MainActor in
            do {
                let createdURL = try await LeafspanCrossDocumentLinkBuilder.createEmbeddedFlowchartPackage(
                    baseTitle: baseTitle,
                    in: targetDir,
                    chinese: isChinese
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
                ProSettingsView()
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
                let isChinese = language.resolved == .simplifiedChinese
                let dir = model.selected?.deletingLastPathComponent() ?? root
                let stem = model.selected?.deletingPathExtension().lastPathComponent
                let title = (stem?.isEmpty == false)
                    ? (isChinese ? "\(stem!) 流程图" : "\(stem!) Flowchart")
                    : (isChinese ? "流程图画布" : "Flowchart Canvas")
                Task { @MainActor in
                    do {
                        let created = try await LeafspanMermaidToLeafnoteConverter.createLeafnotePackage(
                            fromMermaid: mermaidSource,
                            baseTitle: title,
                            in: dir,
                            chinese: isChinese
                        )
                        model.refresh()
                        onOpenInSplitPane(created)
                    } catch {
                        model.message = error.localizedDescription
                    }
                }
            }
    }
}
