import AppKit
import LeafspanShared
import SwiftUI

/// Presents the macOS GUI tag editor sheet for any Markdown file without
/// adding modal state boilerplate to `PKSNotesApp.swift`.
@MainActor
enum FileTagEditorWindowPresenter {
    private static var activeWindow: NSWindow?

    static func menuTitle(for language: AppLanguage) -> String {
        language.resolved == .simplifiedChinese ? "管理标签…" : "Manage Tags…"
    }

    static func present(for url: URL, model: NotesModel, language: AppLanguage) {
        activeWindow?.close()
        activeWindow = nil

        let view = FileTagEditorSheet(
            fileURL: url,
            workspaceRoot: model.root,
            language: language,
            onSaved: { _ in
                if model.selected?.standardizedFileURL == url.standardizedFileURL {
                    model.openFile(url)
                }
                model.refresh()
            },
            onClose: {
                activeWindow?.close()
                activeWindow = nil
            }
        )

        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = language.resolved == .simplifiedChinese ? "管理标签" : "Manage Tags"
        window.styleMask = NSWindow.StyleMask([.titled, .closable])
        window.isReleasedWhenClosed = false
        window.center()
        activeWindow = window

        if let parent = NSApp.keyWindow ?? NSApp.mainWindow {
            parent.beginSheet(window) { _ in
                activeWindow = nil
            }
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }
}

struct FileTagEditorSheet: View {
    let fileURL: URL
    let workspaceRoot: URL?
    let language: AppLanguage
    let onSaved: (String) -> Void
    let onClose: () -> Void

    @State private var tags: [String] = []
    @State private var draftTag = ""
    @State private var workspaceTags: [String] = []
    @State private var errorMessage: String?
    @State private var isLoadingTags = true
    @State private var loadFailed = false
    @State private var isSaving = false
    @FocusState private var inputFocused: Bool

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
    }

    private var suggestedTags: [String] {
        let activeLowered = Set(tags.map { $0.lowercased() })
        return workspaceTags.filter { !activeLowered.contains($0.lowercased()) }.prefix(18).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(fileURL.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(isChinese
                     ? "标签将自动写入原 Markdown 文件顶部的 YAML Frontmatter。"
                     : "Tags are saved directly into the Markdown file's YAML frontmatter.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField(
                    isChinese ? "输入标签，回车添加（支持逗号分隔）…" : "Add tag and press Return (comma-separated)…",
                    text: $draftTag
                )
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onSubmit { commitDraftTag() }

                Button(isChinese ? "添加" : "Add") {
                    commitDraftTag()
                }
                .disabled(draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("leafspan.tagEditor.add")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(isChinese ? "当前标签" : "Current Tags")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                if isLoadingTags {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 4)
                } else if tags.isEmpty {
                    Text(isChinese ? "暂无标签" : "No tags yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 4)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tags, id: \.self) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                        .font(.system(size: 12, weight: .medium))
                                    Button {
                                        tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                    .help(isChinese ? "移除标签" : "Remove Tag")
                                    .accessibilityLabel(isChinese ? "移除标签 \(tag)" : "Remove tag \(tag)")
                                    .accessibilityIdentifier("leafspan.tagEditor.remove.\(tag)")
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }

            if !suggestedTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isChinese ? "工作区已有标签（点击添加）" : "Workspace Tags (click to add)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedTags, id: \.self) { suggestion in
                                Button {
                                    tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + [suggestion])
                                } label: {
                                    Text("+ #\(suggestion)")
                                        .font(.system(size: 11.5))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(isChinese ? "取消" : "Cancel") {
                    dismissSheet()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("leafspan.tagEditor.cancel")

                Button(isChinese ? "保存标签" : "Save Tags") {
                    saveAndClose()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isLoadingTags || loadFailed || isSaving)
                .accessibilityIdentifier("leafspan.tagEditor.save")
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear {
            DispatchQueue.main.async { inputFocused = true }
        }
        .task {
            await loadInitialTags()
            await loadWorkspaceSuggestions()
        }
    }

    private func commitDraftTag() {
        let parts = draftTag
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map(String.init)
        tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + parts)
        draftTag = ""
    }

    private func loadInitialTags() async {
        isLoadingTags = true
        loadFailed = false
        errorMessage = nil
        let targetURL = fileURL
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try LeafspanFrontmatterTagEditor.loadTags(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            tags = loaded
            loadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            loadFailed = true
            errorMessage = error.localizedDescription
        }
        isLoadingTags = false
    }

    private func loadWorkspaceSuggestions() async {
        guard let root = workspaceRoot else { return }
        let index = await Task.detached(priority: .utility) {
            LeafspanTagIndex.build(root: root)
        }.value
        workspaceTags = index.tags.map(\.name)
    }

    private func saveAndClose() {
        guard !isLoadingTags, !loadFailed, !isSaving else { return }
        if !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitDraftTag()
        }
        isSaving = true
        let tagsToSave = tags
        let targetURL = fileURL
        Task {
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try LeafspanFrontmatterTagEditor.saveTags(tagsToSave, to: targetURL)
                }.value
                isSaving = false
                onSaved(updated)
                dismissSheet()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func dismissSheet() {
        if let sheet = NSApp.keyWindow, let parent = sheet.sheetParent {
            parent.endSheet(sheet)
        }
        onClose()
    }
}


/// Context menu items for workspace Markdown files (Favorites + GUI Tag Editor).
struct MarkdownFileContextActionsView: View {
    let url: URL
    let model: NotesModel
    let language: AppLanguage

    var body: some View {
        if let root = model.root,
           ["md", "markdown"].contains(url.pathExtension.lowercased()),
           WorkspaceFiles.contains(url, in: root) {
            let isFav = model.favoriteNotes.contains(url.standardizedFileURL)
            Button(
                language.text(isFav ? "Remove from Favorites" : "Add to Favorites"),
                systemImage: isFav ? "star.slash" : "star"
            ) {
                model.toggleFavorite(url)
            }
            Button(FileTagEditorWindowPresenter.menuTitle(for: language), systemImage: "tag") {
                FileTagEditorWindowPresenter.present(for: url, model: model, language: language)
            }
        }
    }
}
