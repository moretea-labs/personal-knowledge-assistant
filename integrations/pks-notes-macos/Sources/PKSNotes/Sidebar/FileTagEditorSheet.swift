import AppKit
import LeafspanShared
import SwiftUI

/// Coordinates primary and secondary editor sessions around out-of-band
/// YAML frontmatter tag edits so dirty drafts are flushed before reading and
/// open panes never retain stale content that autosave could overwrite.
@MainActor
enum FileTagEditorSessionCoordinator {
    static func prepareForTagEdit(
        at url: URL,
        model: NotesModel,
        language: AppLanguage
    ) async -> String? {
        let target = url.standardizedFileURL
        if model.selected?.standardizedFileURL == target && model.isDirty {
            let saved = await model.saveAsync()
            if !saved || model.isDirty {
                return model.message ?? saveRequiredMessage(for: language)
            }
        }

        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == target, session.isDirty else { continue }
            switch await DocumentSessionPersistence.flush(session) {
            case .saved, .unavailable:
                if session.isDirty {
                    return saveRequiredMessage(for: language)
                }
            case .failed(let message):
                return message
            }
        }
        return nil
    }

    static func syncAfterTagSave(at url: URL, model: NotesModel) async {
        let target = url.standardizedFileURL
        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.path)
        model.reloadUnmodifiedNoteIfOpen(at: target, forceIfDirty: false)

        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == target, !session.isDirty else { continue }
            if case .success(let reloaded) = await DocumentSessionPersistence.openSession(
                at: target,
                readingMode: session.readingMode
            ),
               session.fileURL?.standardizedFileURL == target,
               !session.isDirty {
                session.reset(
                    to: target,
                    content: reloaded.draft,
                    textEncoding: reloaded.textEncoding,
                    lineEnding: reloaded.lineEnding
                )
            }
        }

        NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: target)
        model.refresh()
    }


    static func prepareForVaultTagMutation(urls: [URL], model: NotesModel, language: AppLanguage) async -> String? {
        for url in urls {
            if let err = await prepareForTagEdit(at: url, model: model, language: language) {
                return err
            }
        }
        return nil
    }

    static func syncAfterVaultTagMutation(
        report: LeafspanVaultTagMutationReport,
        model: NotesModel,
        language: AppLanguage = .current
    ) async {
        for path in report.updatedPaths {
            await syncAfterTagSave(at: URL(fileURLWithPath: path), model: model)
        }
        model.message = report.summary(language: language.studyLanguage)
    }

    static func saveRequiredMessage(for language: AppLanguage) -> String {
        language.localized(
            en: "Save or resolve the active note before editing its tags.",
            zh: "请先保存或解决当前笔记的冲突，再管理标签。",
            ja: "タグを編集する前に、開いているノートを保存するか競合を解決してください。"
        )
    }
}

/// Presents the macOS GUI tag editor sheet for any Markdown file without
/// adding modal state boilerplate to `PKSNotesApp.swift`.
@MainActor
enum FileTagEditorWindowPresenter {
    private static var activeWindow: NSWindow?

    static func menuTitle(for language: AppLanguage) -> String {
        language.localized(en: "Manage Tags…", zh: "管理标签…", ja: "タグを管理…")
    }

    static func windowTitle(for language: AppLanguage) -> String {
        language.localized(en: "Manage Tags", zh: "管理标签", ja: "タグを管理")
    }

    static func present(for url: URL, model: NotesModel, language: AppLanguage) {
        activeWindow?.close()
        activeWindow = nil

        let view = FileTagEditorSheet(
            fileURL: url,
            workspaceRoot: model.root,
            language: language,
            onPrepareForMutation: {
                await FileTagEditorSessionCoordinator.prepareForTagEdit(
                    at: url,
                    model: model,
                    language: language
                )
            },
            onSaved: { _ in
                await FileTagEditorSessionCoordinator.syncAfterTagSave(at: url, model: model)
            },
            onClose: {
                activeWindow?.close()
                activeWindow = nil
            }
        )

        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = windowTitle(for: language)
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
    var onPrepareForMutation: (@MainActor () async -> String?)? = nil
    let onSaved: @MainActor (String) async -> Void
    let onClose: () -> Void

    @State private var tags: [String] = []
    @State private var draftTag = ""
    @State private var workspaceTags: [String] = []
    @State private var suggestionFilter = ""
    @State private var errorMessage: String?
    @State private var isLoadingTags = true
    @State private var loadFailed = false
    @State private var isSaving = false
    @FocusState private var inputFocused: Bool

    private var availableWorkspaceTags: [String] {
        let activeLowered = Set(tags.map { $0.lowercased() })
        return workspaceTags.filter { !activeLowered.contains($0.lowercased()) }
    }

    private var suggestedTags: [String] {
        let needle = suggestionFilter
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !needle.isEmpty else { return availableWorkspaceTags }
        return availableWorkspaceTags.filter { $0.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(fileURL.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(language.localized(
                    en: "Tags are saved directly into the Markdown file's YAML frontmatter.",
                    zh: "标签将自动写入原 Markdown 文件顶部的 YAML Frontmatter。",
                    ja: "タグは Markdown ファイル先頭の YAML フロントマターに直接保存されます。"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField(
                    language.localized(
                        en: "Add tag and press Return (comma-separated)…",
                        zh: "输入标签，回车添加（支持逗号分隔）…",
                        ja: "タグを入力して Return で追加（カンマ区切り可）…"
                    ),
                    text: $draftTag
                )
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onSubmit { commitDraftTag() }

                Button(language.localized(en: "Add", zh: "添加", ja: "追加")) {
                    commitDraftTag()
                }
                .disabled(draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("leafspan.tagEditor.add")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(language.localized(en: "Current Tags", zh: "当前标签", ja: "現在のタグ"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                if isLoadingTags {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 4)
                } else if tags.isEmpty {
                    Text(language.localized(en: "No tags yet", zh: "暂无标签", ja: "タグはまだありません"))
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
                                    .help(language.localized(en: "Remove Tag", zh: "移除标签", ja: "タグを削除"))
                                    .accessibilityLabel(language.localized(
                                        en: "Remove tag \(tag)",
                                        zh: "移除标签 \(tag)",
                                        ja: "タグ「\(tag)」を削除"
                                    ))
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

            if !availableWorkspaceTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(language.localized(
                            en: "Workspace Tags (click to add)",
                            zh: "工作区已有标签（点击添加）",
                            ja: "ワークスペース内のタグ（クリックで追加）"
                        ))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(suggestedTags.count)/\(availableWorkspaceTags.count)")
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }

                    if availableWorkspaceTags.count > 8 {
                        TextField(
                            language.localized(
                                en: "Search workspace tags…",
                                zh: "搜索工作区标签…",
                                ja: "ワークスペース内のタグを検索…"
                            ),
                            text: $suggestionFilter
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .accessibilityIdentifier("leafspan.tagEditor.search")
                    }

                    if suggestedTags.isEmpty {
                        Text(language.localized(
                            en: "No matching workspace tags.",
                            zh: "没有匹配的工作区标签。",
                            ja: "一致するタグがありません。"
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 2)
                    } else {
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
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")) {
                    dismissSheet()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("leafspan.tagEditor.cancel")

                Button(language.localized(en: "Save Tags", zh: "保存标签", ja: "タグを保存")) {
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

    static func splitDraftTagInput(_ raw: String) -> [String] {
        raw
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .split(separator: ",")
            .map(String.init)
    }

    private func commitDraftTag() {
        tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + Self.splitDraftTagInput(draftTag))
        draftTag = ""
    }

    private func loadInitialTags() async {
        isLoadingTags = true
        loadFailed = false
        errorMessage = nil
        if let onPrepareForMutation, let prepareError = await onPrepareForMutation() {
            guard !Task.isCancelled else { return }
            loadFailed = true
            errorMessage = prepareError
            isLoadingTags = false
            return
        }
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
        guard !Task.isCancelled else { return }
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
                await onSaved(updated)
                isSaving = false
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
