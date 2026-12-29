import AppKit
import LeafspanShared
import SwiftUI

struct VersionHistorySheet: View {
    let documentURL: URL
    let workspaceRoot: URL
    let language: AppLanguage
    var onPrepareForMutation: (() async -> Bool)? = nil
    var onRestored: ((URL) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var versions: [LeafspanDocumentVersionEntry] = []
    @State private var selectedID: String?
    @State private var diffResult: LeafspanVersionDiffResult?
    @State private var isLoading = true
    @State private var isSavingSnapshot = false
    @State private var isRestoring = false
    @State private var confirmingRestore = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var reloadGeneration = 0
    @State private var diffTask: Task<Void, Never>?

    private var selectedEntry: LeafspanDocumentVersionEntry? {
        guard let selectedID else { return nil }
        return versions.first(where: { $0.id == selectedID })
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HSplitView {
                versionListPane
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)
                diffPreviewPane
                    .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footerBar
        }
        .frame(minWidth: 740, idealWidth: 840, minHeight: 480, idealHeight: 560)
        .task(id: documentURL.path) {
            reloadVersions()
        }
        .onChange(of: selectedID) { _, _ in
            loadSelectedDiff()
        }
        .onDisappear {
            diffTask?.cancel()
            diffTask = nil
        }
        .confirmationDialog(
            language.text("Restore Selected Version?"),
            isPresented: $confirmingRestore,
            titleVisibility: .visible
        ) {
            Button(language.text("Restore This Version")) {
                if let entry = selectedEntry {
                    restore(entry)
                }
            }
            Button(language.text("Cancel"), role: .cancel) {}
        } message: {
            Text(language.text("A safety snapshot of the current document will be saved automatically before restoring."))
        }
        .alert(
            language.text("Version History Error"),
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button(language.text("OK"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(language.text("Version History"))
                    .font(.headline)
                Text(documentURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Button {
                reloadVersions()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(language.text("Refresh"))
            Button {
                saveManualSnapshot()
            } label: {
                Label(language.text("Save Snapshot"), systemImage: "camera.aperture")
            }
            .disabled(isSavingSnapshot)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var versionListPane: some View {
        Group {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if versions.isEmpty {
                ContentUnavailableView(
                    language.text("No Version History Yet"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(language.text("Save a snapshot to keep a checkpoint, or wait for cloud versions and conflict copies to appear here."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(versions, selection: $selectedID) { entry in
                    versionRow(entry)
                        .tag(entry.id)
                        .contextMenu {
                            if entry.isDeletable {
                                Button(role: .destructive) {
                                    deleteSnapshot(entry)
                                } label: {
                                    Label(language.text("Delete Snapshot"), systemImage: "trash")
                                }
                            }
                        }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private func versionRow(_ entry: LeafspanDocumentVersionEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol(for: entry.source))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color(for: entry.source))
                Text(sourceTitle(for: entry.source))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color(for: entry.source))
                Spacer()
                if let size = entry.fileSize {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Text(formattedDate(entry.displayDate))
                .font(.subheadline)
                .foregroundStyle(.primary)
            if let label = entry.label, !label.isEmpty {
                Text(entry.source == .localSnapshot ? language.text(label) : label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private var diffPreviewPane: some View {
        Group {
            if let entry = selectedEntry {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(sourceTitle(for: entry.source))
                            .font(.subheadline.weight(.semibold))
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(formattedDate(entry.displayDate))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if entry.isDeletable {
                            Button(role: .destructive) {
                                deleteSnapshot(entry)
                            } label: {
                                Label(language.text("Delete Snapshot"), systemImage: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .controlBackgroundColor))
                    Divider()

                    switch diffResult {
                    case .text(let lines):
                        if lines.isEmpty || lines.allSatisfy({ $0.kind == .unchanged }) {
                            ContentUnavailableView(
                                language.text("No text differences detected."),
                                systemImage: "checkmark.circle"
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView([.vertical, .horizontal]) {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(lines) { line in
                                        diffLineRow(line)
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                        }
                    case .binaryOrUnavailable:
                        ContentUnavailableView(
                            language.text("Binary or unavailable diff preview."),
                            systemImage: "doc.questionmark"
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .none:
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ContentUnavailableView(
                    language.text("Select a version to inspect changes."),
                    systemImage: "doc.text.magnifyingglass"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func diffLineRow(_ line: LeafspanCloudConflictDetector.DiffLine) -> some View {
        let prefix: String
        let bg: Color
        let fg: Color
        switch line.kind {
        case .added:
            prefix = "+"
            bg = Color.green.opacity(0.14)
            fg = Color.green
        case .removed:
            prefix = "−"
            bg = Color.red.opacity(0.14)
            fg = Color.red
        case .unchanged:
            prefix = " "
            bg = Color.clear
            fg = Color.secondary
        }
        return HStack(alignment: .top, spacing: 8) {
            Text(prefix)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(fg)
                .frame(width: 14, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(line.kind == .unchanged ? Color.primary.opacity(0.8) : Color.primary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 1.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bg)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button(language.text("Done")) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            if let entry = selectedEntry {
                Button(language.text("Save as Copy…")) {
                    saveAsCopy(entry)
                }
                .disabled(isRestoring)

                Button(language.text("Restore This Version")) {
                    confirmingRestore = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRestoring)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func symbol(for source: LeafspanDocumentVersionSource) -> String {
        switch source {
        case .localSnapshot: return "camera.aperture"
        case .cloudVersion: return "icloud"
        case .conflictCopy: return "exclamationmark.triangle"
        case .resolvedConflictArchive: return "archivebox"
        }
    }

    private func color(for source: LeafspanDocumentVersionSource) -> Color {
        switch source {
        case .localSnapshot: return .accentColor
        case .cloudVersion: return .blue
        case .conflictCopy: return .orange
        case .resolvedConflictArchive: return .secondary
        }
    }

    private func sourceTitle(for source: LeafspanDocumentVersionSource) -> String {
        switch source {
        case .localSnapshot: return language.text("Local Snapshot")
        case .cloudVersion: return language.text("Cloud Version")
        case .conflictCopy: return language.text("Conflict Copy")
        case .resolvedConflictArchive: return language.text("Resolved Conflict")
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }

    private func showStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            statusBanner = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if statusBanner == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    statusBanner = nil
                }
            }
        }
    }

    private func reloadVersions() {
        reloadGeneration += 1
        let generation = reloadGeneration
        let docURL = documentURL
        let rootURL = workspaceRoot
        isLoading = true
        Task { @MainActor in
            let list = await Task.detached(priority: .userInitiated) {
                LeafspanDocumentVersionHistory.listVersions(
                    for: docURL,
                    workspaceRoot: rootURL
                )
            }.value
            guard generation == reloadGeneration else { return }
            versions = list
            if let current = selectedID, list.contains(where: { $0.id == current }) {
                loadSelectedDiff()
            } else {
                selectedID = list.first?.id
                loadSelectedDiff()
            }
            isLoading = false
        }
    }

    private func loadSelectedDiff() {
        diffTask?.cancel()
        diffTask = nil
        guard let entry = selectedEntry else {
            diffResult = nil
            return
        }
        diffResult = nil
        let docURL = documentURL
        diffTask = Task { @MainActor in
            let computed = await Task.detached(priority: .userInitiated) {
                LeafspanDocumentVersionHistory.loadDiff(
                    currentURL: docURL,
                    versionEntry: entry
                )
            }.value
            guard !Task.isCancelled, selectedID == entry.id else { return }
            diffResult = computed
        }
    }

    private func saveManualSnapshot() {
        guard !isSavingSnapshot else { return }
        isSavingSnapshot = true
        let docURL = documentURL
        let rootURL = workspaceRoot
        Task { @MainActor in
            defer { isSavingSnapshot = false }
            if let onPrepareForMutation, await !onPrepareForMutation() {
                errorMessage = language.text("Could not save unsaved edits before capturing a snapshot.")
                return
            }
            do {
                let outcome = try await Task.detached(priority: .userInitiated) { () -> (LeafspanDocumentVersionEntry?, [LeafspanDocumentVersionEntry]) in
                    let saved = try LeafspanDocumentVersionHistory.recordSnapshot(
                        for: docURL,
                        workspaceRoot: rootURL,
                        label: "Manual Snapshot",
                        force: false
                    )
                    let updated = LeafspanDocumentVersionHistory.listVersions(
                        for: docURL,
                        workspaceRoot: rootURL
                    )
                    return (saved, updated)
                }.value
                reloadGeneration += 1
                versions = outcome.1
                if selectedID == nil || !outcome.1.contains(where: { $0.id == selectedID }) {
                    selectedID = outcome.1.first?.id
                }
                loadSelectedDiff()
                if outcome.0 != nil {
                    showStatus(language.text("Snapshot saved."))
                } else {
                    showStatus(language.text("Content matches the latest snapshot."))
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteSnapshot(_ entry: LeafspanDocumentVersionEntry) {
        let docURL = documentURL
        let rootURL = workspaceRoot
        Task { @MainActor in
            do {
                let updated = try await Task.detached(priority: .userInitiated) { () -> [LeafspanDocumentVersionEntry] in
                    try LeafspanDocumentVersionHistory.deleteSnapshot(
                        entry,
                        for: docURL,
                        workspaceRoot: rootURL
                    )
                    return LeafspanDocumentVersionHistory.listVersions(
                        for: docURL,
                        workspaceRoot: rootURL
                    )
                }.value
                reloadGeneration += 1
                versions = updated
                if !updated.contains(where: { $0.id == selectedID }) {
                    selectedID = updated.first?.id
                }
                loadSelectedDiff()
                showStatus(language.text("Snapshot deleted."))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func saveAsCopy(_ entry: LeafspanDocumentVersionEntry) {
        let panel = NSSavePanel()
        let stem = documentURL.deletingPathExtension().lastPathComponent
        let ext = documentURL.pathExtension
        panel.nameFieldStringValue = ext.isEmpty
            ? "\(stem) (Restored)"
            : "\(stem) (Restored).\(ext)"
        panel.directoryURL = documentURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destURL = panel.url else { return }
        let rootURL = workspaceRoot
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    guard !LeafspanPathSecurity.isSymbolicLink(at: destURL) else {
                        throw LeafspanDocumentVersionHistoryError.symbolicLinkNotAllowed
                    }
                    let data = try LeafspanDocumentVersionHistory.readVersionData(
                        entry,
                        workspaceRoot: rootURL
                    )
                    try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destURL)
                }.value
                showStatus(language.text("Saved as copy."))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func restore(_ entry: LeafspanDocumentVersionEntry) {
        guard !isRestoring else { return }
        isRestoring = true
        let docURL = documentURL
        let rootURL = workspaceRoot
        Task { @MainActor in
            defer { isRestoring = false }
            if let onPrepareForMutation, await !onPrepareForMutation() {
                errorMessage = language.text("Could not save unsaved edits before restoring. Restore cancelled to protect your changes.")
                return
            }
            do {
                let updated = try await Task.detached(priority: .userInitiated) { () -> [LeafspanDocumentVersionEntry] in
                    _ = try LeafspanDocumentVersionHistory.restoreVersion(
                        entry,
                        to: docURL,
                        workspaceRoot: rootURL
                    )
                    return LeafspanDocumentVersionHistory.listVersions(
                        for: docURL,
                        workspaceRoot: rootURL
                    )
                }.value
                reloadGeneration += 1
                versions = updated
                if !updated.contains(where: { $0.id == selectedID }) {
                    selectedID = updated.first?.id
                }
                loadSelectedDiff()
                showStatus(language.text("Version restored. A safety snapshot of the previous state was saved."))
                onRestored?(docURL)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
