import LeafspanShared
import SwiftUI

struct IPadDailyNotesSheet: View {
    enum Tab: String, CaseIterable {
        case daily
        case tasks
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let onOpenDocument: (LeafspanDocument) -> Void

    @State private var tab: Tab = .daily
    @State private var entries: [LeafspanDailyNoteEntry] = []
    @State private var tasks: [LeafspanWorkspaceTask] = []
    @State private var showCompletedTasks = false
    @State private var reloadTask: Task<Void, Never>?

    private var todayKey: String { LeafspanDailyNotesStore.dateKey(for: Date()) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text(String(localized: "Daily")).tag(Tab.daily)
                    Text(String(localized: "Tasks")).tag(Tab.tasks)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if tab == .daily {
                    dailyList
                } else {
                    tasksList
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Daily Notes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(String(localized: "Close"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        openTodayNote()
                    } label: {
                        Image(systemName: "calendar.badge.plus")
                    }
                    .accessibilityLabel(String(localized: "Today's Daily Note"))
                }
            }
        }
        .onAppear { reload() }
        .onDisappear { reloadTask?.cancel() }
        .onChange(of: showCompletedTasks) { _, _ in reloadTasks() }
    }

    @ViewBuilder
    private var dailyList: some View {
        if entries.isEmpty {
            VStack(spacing: 14) {
                Spacer()
                Button {
                    openTodayNote()
                } label: {
                    Label(String(localized: "Today's Daily Note"), systemImage: "calendar.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(appearance.theme.accent, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(entries) { entry in
                    Button {
                        openURL(entry.url)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.dateKey)
                                    .font(.subheadline.monospaced().weight(entry.dateKey == todayKey ? .semibold : .medium))
                                    .foregroundStyle(entry.dateKey == todayKey ? appearance.theme.accent : appearance.theme.ink)
                                Spacer()
                                if entry.openTaskCount > 0 || entry.completedTaskCount > 0 {
                                    Text("\(entry.completedTaskCount)/\(entry.openTaskCount + entry.completedTaskCount)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(entry.openTaskCount == 0 ? .green : appearance.theme.secondaryInk)
                                }
                            }
                            if !entry.preview.isEmpty {
                                Text(entry.preview)
                                    .font(.footnote)
                                    .foregroundStyle(appearance.theme.secondaryInk)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowBackground(appearance.theme.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private var tasksList: some View {
        List {
            Section {
                Toggle(String(localized: "Show Completed"), isOn: $showCompletedTasks)
                    .tint(appearance.theme.accent)
            }
            .listRowBackground(appearance.theme.surface)

            Section {
                if tasks.isEmpty {
                    Text(String(localized: "No open tasks"))
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .listRowBackground(appearance.theme.surface)
                } else {
                    ForEach(tasks) { task in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                toggleTask(task)
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.body)
                                    .foregroundStyle(task.isCompleted ? .green : appearance.theme.secondaryInk)
                            }
                            .buttonStyle(.plain)

                            Button {
                                openURL(task.fileURL)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.text)
                                        .font(.subheadline)
                                        .strikethrough(task.isCompleted)
                                        .foregroundStyle(task.isCompleted ? appearance.theme.secondaryInk : appearance.theme.ink)
                                        .lineLimit(2)
                                    Text(task.noteTitle)
                                        .font(.caption)
                                        .foregroundStyle(appearance.theme.secondaryInk)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(appearance.theme.surface)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func openTodayNote() {
        guard let root = workspace.root else { return }
        let preferChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                try? LeafspanDailyNotesStore.openOrCreateDailyNote(
                    for: Date(), in: root, preferChinese: preferChinese, carryOverUnfinishedTasks: true
                )
            }.value
            guard let result else { return }
            if result.created { workspace.refresh(selecting: result.url) }
            openURL(result.url)
        }
    }

    private func openURL(_ url: URL) {
        let doc = workspace.document(at: url) ?? LeafspanDocument(url: url, kind: .markdown, modifiedAt: Date())
        dismiss()
        onOpenDocument(doc)
    }

    private func toggleTask(_ task: LeafspanWorkspaceTask) {
        Task {
            let toggled = await Task.detached(priority: .userInitiated) {
                (try? LeafspanDailyNotesStore.toggleTask(task)) != nil
            }.value
            if toggled {
                reload()
                workspace.refresh()
            }
        }
    }

    private func reload() {
        reloadTask?.cancel()
        guard let root = workspace.root else {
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
        guard let root = workspace.root else { tasks = []; return }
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
