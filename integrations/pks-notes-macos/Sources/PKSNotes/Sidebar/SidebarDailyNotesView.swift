import LeafspanShared
import SwiftUI

struct SidebarDailyNotesView: View {
    enum PanelMode: String, CaseIterable {
        case daily
        case tasks
    }

    @Environment(\.notesLanguage) private var language

    let root: URL?
    let selectedURL: URL?
    let theme: NotesTheme
    let onOpenFile: (URL) -> Void
    let onPrefetchFile: (URL) -> Void
    let onWorkspaceMutated: () -> Void
    let onShowMessage: (String) -> Void

    @State private var panelMode: PanelMode = .daily
    @State private var entries: [LeafspanDailyNoteEntry] = []
    @State private var tasks: [LeafspanWorkspaceTask] = []
    @State private var showCompletedTasks = false
    @State private var reloadTask: Task<Void, Never>?

    private var isChinese: Bool { language.resolved == .simplifiedChinese }
    private var todayKey: String { LeafspanDailyNotesStore.dateKey(for: Date()) }
    private var streak: Int { LeafspanDailyNotesStore.streakDays(from: entries) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            todayActionHeader
            modePicker
            if root == nil {
                emptyState(isChinese ? "请先打开一个笔记工作区。" : "Open a workspace folder first.")
            } else if panelMode == .daily {
                dailyEntriesSection
            } else {
                workspaceTasksSection
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .onAppear { reload() }
        .onDisappear { reloadTask?.cancel() }
        .onChange(of: root) { _, _ in reload() }
        .onChange(of: showCompletedTasks) { _, _ in reloadTasks() }
    }

    private var todayActionHeader: some View {
        HStack(spacing: 6) {
            Button(action: { openDailyNote(for: Date()) }) {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text(isChinese ? "今日日记" : "Today's Note")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 4)
                    Text(todayKey)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(theme.brandAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(root == nil)
        }
    }

    private var modePicker: some View {
        HStack(spacing: 6) {
            Picker("", selection: $panelMode) {
                Text(isChinese ? "日记" : "Daily").tag(PanelMode.daily)
                Text(isChinese ? "待办" : "Tasks").tag(PanelMode.tasks)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if panelMode == .daily && streak > 0 {
                Text(isChinese ? "\(streak)天" : "\(streak)d")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var dailyEntriesSection: some View {
        if entries.isEmpty {
            emptyState(isChinese ? "还没有每日笔记，点击上方「今日日记」开始记录。" : "No daily notes yet. Click Today's Note to start.")
        } else {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(entries) { entry in
                    dailyRow(entry)
                }
            }
        }
    }

    private func dailyRow(_ entry: LeafspanDailyNoteEntry) -> some View {
        let isSelected = selectedURL?.standardizedFileURL == entry.url.standardizedFileURL
        return Button {
            onOpenFile(entry.url)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.dateKey)
                        .font(.system(size: 12, weight: entry.dateKey == todayKey ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(entry.dateKey == todayKey ? theme.brandAccent : .primary)
                    if entry.dateKey == todayKey {
                        Text(isChinese ? "今天" : "Today")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.brandAccent)
                    }
                    Spacer(minLength: 4)
                    if entry.openTaskCount > 0 || entry.completedTaskCount > 0 {
                        Text("\(entry.completedTaskCount)/\(entry.openTaskCount + entry.completedTaskCount)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(entry.openTaskCount == 0 ? .green : .secondary)
                    }
                }
                if !entry.preview.isEmpty {
                    Text(entry.preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? theme.brandAccent.opacity(0.14) : Color.primary.opacity(0.03))
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { onPrefetchFile(entry.url) }
        }
    }

    @ViewBuilder
    private var workspaceTasksSection: some View {
        HStack {
            Text(isChinese ? "全库未完成待办" : "Workspace Tasks")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button(showCompletedTasks ? (isChinese ? "隐藏已完成" : "Hide Done") : (isChinese ? "显示已完成" : "Show Done")) {
                showCompletedTasks.toggle()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5))
            .foregroundStyle(theme.brandAccent)
        }

        if tasks.isEmpty {
            emptyState(isChinese ? "当前工作区没有待办任务。" : "No tasks found in this workspace.")
        } else {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(tasks) { task in
                    taskRow(task)
                }
            }
        }
    }

    private func taskRow(_ task: LeafspanWorkspaceTask) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Button {
                toggleTask(task)
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(task.isCompleted ? .green : .secondary)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain)

            Button {
                onOpenFile(task.fileURL)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.text)
                        .font(.system(size: 12))
                        .strikethrough(task.isCompleted)
                        .foregroundStyle(task.isCompleted ? .secondary : .primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(task.noteTitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 12)
    }

    private func openDailyNote(for date: Date) {
        guard let root else { return }
        let preferChinese = isChinese
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try LeafspanDailyNotesStore.openOrCreateDailyNote(
                        for: date,
                        in: root,
                        preferChinese: preferChinese,
                        carryOverUnfinishedTasks: true
                    )
                }.value
                reload()
                onWorkspaceMutated()
                onOpenFile(result.url)
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func toggleTask(_ task: LeafspanWorkspaceTask) {
        Task {
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try LeafspanDailyNotesStore.toggleTask(task)
                }.value
                reload()
                onWorkspaceMutated()
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func reload() {
        reloadTask?.cancel()
        guard let root else {
            entries = []
            tasks = []
            return
        }
        let includeCompleted = showCompletedTasks
        reloadTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                (
                    LeafspanDailyNotesStore.scanDailyNotes(in: root),
                    LeafspanDailyNotesStore.scanWorkspaceTasks(in: root, includeCompleted: includeCompleted)
                )
            }.value
            guard !Task.isCancelled else { return }
            entries = result.0
            tasks = result.1
        }
    }

    private func reloadTasks() {
        reloadTask?.cancel()
        guard let root else { tasks = []; return }
        let includeCompleted = showCompletedTasks
        reloadTask = Task {
            let scanned = await Task.detached(priority: .userInitiated) {
                LeafspanDailyNotesStore.scanWorkspaceTasks(in: root, includeCompleted: includeCompleted)
            }.value
            guard !Task.isCancelled else { return }
            tasks = scanned
        }
    }
}
