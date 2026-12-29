import AppKit
import LeafspanShared
import SwiftUI

struct VersionHistorySheet: View {
    let documentURL: URL
    let workspaceRoot: URL
    let language: AppLanguage
    var onPrepareForMutation: (() async -> Bool)? = nil
    var onRestored: ((URL) async -> Void)? = nil
    var onSavedCopy: ((URL) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var sheetModel: VersionHistorySheetModel

    init(
        documentURL: URL,
        workspaceRoot: URL,
        language: AppLanguage,
        onPrepareForMutation: (() async -> Bool)? = nil,
        onRestored: ((URL) async -> Void)? = nil,
        onSavedCopy: ((URL) -> Void)? = nil
    ) {
        self.documentURL = documentURL
        self.workspaceRoot = workspaceRoot
        self.language = language
        self.onPrepareForMutation = onPrepareForMutation
        self.onRestored = onRestored
        self.onSavedCopy = onSavedCopy
        _sheetModel = StateObject(
            wrappedValue: VersionHistorySheetModel(
                documentURL: documentURL,
                workspaceRoot: workspaceRoot,
                language: language,
                onPrepareForMutation: onPrepareForMutation,
                onRestored: onRestored,
                onSavedCopy: onSavedCopy
            )
        )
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
            await sheetModel.performReloadVersions()
        }
        .onChange(of: sheetModel.selectedID) { _, _ in
            sheetModel.loadSelectedDiff()
        }
        .onDisappear {
            sheetModel.dispose()
        }
        .confirmationDialog(
            language.text("Restore Selected Version?"),
            isPresented: $sheetModel.confirmingRestore,
            titleVisibility: .visible
        ) {
            Button(language.text("Restore This Version")) {
                if let entry = sheetModel.selectedEntry {
                    sheetModel.restore(entry)
                }
            }
            Button(language.text("Cancel"), role: .cancel) {}
        } message: {
            Text(language.text("A safety snapshot of the current document will be saved automatically before restoring."))
        }
        .alert(
            language.text("Version History Error"),
            isPresented: Binding(
                get: { sheetModel.errorMessage != nil },
                set: { if !$0 { sheetModel.errorMessage = nil } }
            )
        ) {
            Button(language.text("OK"), role: .cancel) {}
        } message: {
            Text(sheetModel.errorMessage ?? "")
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
            if let statusBanner = sheetModel.statusBanner {
                Text(statusBanner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Button {
                sheetModel.reloadVersions()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(sheetModel.isLoading || sheetModel.isMutating)
            .help(language.text("Refresh"))
            Button {
                sheetModel.saveManualSnapshot()
            } label: {
                Label(language.text("Save Snapshot"), systemImage: "camera.aperture")
            }
            .disabled(sheetModel.isLoading || sheetModel.isMutating)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .animation(.easeInOut(duration: 0.2), value: sheetModel.statusBanner)
    }

    private var versionListPane: some View {
        Group {
            if sheetModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sheetModel.versions.isEmpty {
                ContentUnavailableView(
                    language.text("No Version History Yet"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(language.text("Save a snapshot to keep a checkpoint, or wait for cloud versions and conflict copies to appear here."))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(sheetModel.versions, selection: $sheetModel.selectedID) { entry in
                    versionRow(entry)
                        .tag(entry.id)
                        .contextMenu {
                            if entry.isDeletable {
                                Button(role: .destructive) {
                                    sheetModel.deleteSnapshot(entry)
                                } label: {
                                    Label(language.text("Delete Snapshot"), systemImage: "trash")
                                }
                                .disabled(sheetModel.isMutating)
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
            if let entry = sheetModel.selectedEntry {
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
                                sheetModel.deleteSnapshot(entry)
                            } label: {
                                Label(language.text("Delete Snapshot"), systemImage: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .disabled(sheetModel.isMutating)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .controlBackgroundColor))
                    Divider()

                    switch sheetModel.diffResult {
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

            if let entry = sheetModel.selectedEntry {
                Button(language.text("Save as Copy…")) {
                    saveAsCopy(entry)
                }
                .disabled(sheetModel.isBusy)

                Button(language.text("Restore This Version")) {
                    sheetModel.confirmingRestore = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(sheetModel.isMutating)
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

    private func saveAsCopy(_ entry: LeafspanDocumentVersionEntry) {
        guard !sheetModel.isBusy else { return }
        let panel = NSSavePanel()
        let stem = documentURL.deletingPathExtension().lastPathComponent
        let ext = documentURL.pathExtension
        panel.nameFieldStringValue = ext.isEmpty
            ? "\(stem) (Restored)"
            : "\(stem) (Restored).\(ext)"
        panel.directoryURL = documentURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let destURL = panel.url else { return }
        Task { @MainActor in
            await sheetModel.performSaveAsCopy(entry, to: destURL)
        }
    }
}
