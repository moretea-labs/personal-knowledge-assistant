import LeafspanShared
import SwiftUI

struct IPadDocumentHost: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var onStudyModeChange: ((Bool) -> Void)? = nil

    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @State private var showsAppearancePopover = false
    @State private var showsInfoPopover = false

    var body: some View {
        LeafspanDocumentDetail(
            document: document,
            workspaceRoot: workspaceRoot,
            initialPresentationMode: currentPresentationMode,
            onPresentationModeChange: updatePresentationMode,
            onStudyModeChange: onStudyModeChange
        )
        .background(appearance.theme.canvas)
        .navigationTitle(document?.name ?? "Leafspan")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: document?.id) {
            foundation.activatePrimary(document)
        }
        .toolbar {
            if document != nil, !foundation.isSplit {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if foundation.isContentFocused {
                                foundation.showNavigation()
                            } else {
                                foundation.focusPrimary()
                            }
                        }
                    } label: {
                        Image(
                            systemName: foundation.isContentFocused
                                ? "sidebar.left"
                                : "arrow.up.left.and.arrow.down.right"
                        )
                        .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(
                        foundation.isContentFocused
                            ? String(localized: "Show Navigation")
                            : String(localized: "Focus Document")
                    )
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if let document {
                    Button {
                        showsInfoPopover.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(String(localized: "Document Info"))
                    .popover(isPresented: $showsInfoPopover) {
                        IPadDocumentInfoPopover(
                            document: document,
                            workspaceRoot: workspaceRoot,
                            onSelectBacklink: { target in
                                showsInfoPopover = false
                                workspace.selectedDocument = target
                            }
                        )
                        .environmentObject(workspace)
                        .environmentObject(appearance)
                        .environmentObject(platform)
                    }
                }

                Button {
                    showsAppearancePopover.toggle()
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel(String(localized: "Appearance"))
                .popover(isPresented: $showsAppearancePopover) {
                    IPadAppearancePopover()
                        .environmentObject(appearance)
                }
            }
        }
    }

    private var currentPresentationMode: LeafspanDocumentPresentationMode? {
        guard let document else { return nil }
        return foundation.session(for: document).presentationMode
    }

    private func updatePresentationMode(
        _ mode: LeafspanDocumentPresentationMode
    ) {
        guard let document else { return }
        foundation.updateSession(document: document) { session in
            session.presentationMode = mode
        }
    }
}

private struct IPadDocumentInfoPopover: View {
    let document: LeafspanDocument
    let workspaceRoot: URL?
    let onSelectBacklink: (LeafspanDocument) -> Void

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices

    @State private var backlinks: [LeafspanDocument] = []
    @State private var isLoadingBacklinks = true
    @State private var copiedPath = false

    private var relativePath: String {
        guard let workspaceRoot else { return document.url.lastPathComponent }
        let rootPath = workspaceRoot.standardizedFileURL.path
        let docPath = document.url.standardizedFileURL.path
        if docPath.hasPrefix(rootPath + "/") {
            return String(docPath.dropFirst(rootPath.count + 1))
        }
        return document.url.lastPathComponent
    }

    private var fileMetadata: (sizeText: String, modifiedText: String) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: document.url.path)
        let bytes = (attrs?[.size] as? Int64) ?? 0
        let sizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let modified = (attrs?[.modificationDate] as? Date)
            .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—"
        return (sizeText, modified)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: document.kind.iPadSymbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                        .frame(width: 40, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(appearance.theme.surface)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.name)
                            .font(.headline)
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(2)
                        Text(relativePath)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .lineLimit(2)
                    }
                }

                VStack(spacing: 0) {
                    infoRow(label: String(localized: "Size"), value: fileMetadata.sizeText)
                    Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                    infoRow(label: String(localized: "Modified"), value: fileMetadata.modifiedText)
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(appearance.theme.surface)
                )

                HStack(spacing: 10) {
                    Button {
                        platform.copyText(relativePath)
                        copiedPath = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedPath = false
                        }
                    } label: {
                        Label(
                            copiedPath ? String(localized: "Copied") : String(localized: "Copy Path"),
                            systemImage: copiedPath ? "checkmark" : "doc.on.doc"
                        )
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        platform.share(url: document.url)
                    } label: {
                        Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.bordered)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(String(localized: "Backlinks"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        Spacer()
                        if !isLoadingBacklinks {
                            Text("\(backlinks.count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(appearance.theme.mutedInk)
                        }
                    }

                    if isLoadingBacklinks {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    } else if backlinks.isEmpty {
                        Text(String(localized: "No backlinks found in this workspace."))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(backlinks) { linkDoc in
                                Button {
                                    onSelectBacklink(linkDoc)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "arrow.turn.down.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(appearance.theme.accent)
                                        Text(linkDoc.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(appearance.theme.ink)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(width: 320, height: 420)
        .background(appearance.theme.canvas)
        .task(id: document.id) {
            isLoadingBacklinks = true
            backlinks = await workspace.backlinks(for: document)
            isLoadingBacklinks = false
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(appearance.theme.ink)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
