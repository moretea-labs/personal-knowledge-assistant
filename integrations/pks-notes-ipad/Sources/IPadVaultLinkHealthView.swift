import LeafspanShared
import SwiftUI

/// Vault-wide Link Health diagnostics view pushed inside `IPadLocalGraphPopover`'s
/// `NavigationStack` (zero nested-sheet conflicts on iPad/iPhone).
struct IPadVaultLinkHealthView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case broken
        case ambiguous
        case orphans

        var id: String { rawValue }
    }

    let report: LeafspanVaultLinkHealthReport
    let workspaceIndex: LeafspanWorkspaceIndex
    let workspaceRoot: URL
    let protectedRelativePaths: Set<String>
    let accentColor: Color
    let onSelectPath: (String) -> Void
    let onCreateMissingNote: (_ sourceRelativePath: String, _ rawTarget: String) -> String?
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?

    @State private var selectedTab: Tab = .broken
    @State private var relinkTarget: LeafspanResolvedLink?
    @State private var relinkQuery = ""
    @State private var errorMessage: String?
    @State private var isRepairing = false

    private var relinkCandidates: [LeafspanIndexedDocument] {
        let q = relinkQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            return Array(
                workspaceIndex.allDocuments
                    .filter { !protectedRelativePaths.contains($0.relativePath) }
                    .sorted { $0.relativePath < $1.relativePath }
                    .prefix(12)
            )
        }
        return LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: workspaceIndex,
            query: q,
            limit: 12,
            excludingRelativePaths: protectedRelativePaths
        ).compactMap { workspaceIndex.document(at: $0.relativePath) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(String(localized: "Link Health"), selection: $selectedTab) {
                Text("\(String(localized: "Broken")) (\(report.brokenLinks.count))").tag(Tab.broken)
                Text("\(String(localized: "Ambiguous")) (\(report.ambiguousLinks.count))").tag(Tab.ambiguous)
                Text("\(String(localized: "Orphans")) (\(report.orphanDocuments.count))").tag(Tab.orphans)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .accessibilityIdentifier("leafspan.linkHealth.picker")

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let targetItem = relinkTarget {
                        relinkCard(for: targetItem)
                    }

                    switch selectedTab {
                    case .broken:
                        brokenTabContent
                    case .ambiguous:
                        ambiguousTabContent
                    case .orphans:
                        orphansTabContent
                    }
                }
                .padding(14)
            }
        }
        .navigationTitle(String(localized: "Vault Link Health"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if report.brokenLinks.isEmpty && !report.ambiguousLinks.isEmpty {
                selectedTab = .ambiguous
            } else if report.brokenLinks.isEmpty && report.ambiguousLinks.isEmpty && !report.orphanDocuments.isEmpty {
                selectedTab = .orphans
            }
        }
        .onChange(of: selectedTab) { _, _ in
            relinkTarget = nil
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(String(localized: "OK"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func relinkCard(for targetItem: LeafspanResolvedLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(targetItem.link.rawTarget)
                    .font(.caption.monospaced().weight(.semibold))
                Spacer()
                Button {
                    relinkTarget = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(
                            minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Cancel"))
                .accessibilityIdentifier("leafspan.linkHealth.relinkCancel")
            }
            TextField(String(localized: "Search existing notes…"), text: $relinkQuery)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .autocorrectionDisabled()
            ForEach(relinkCandidates, id: \.relativePath) { doc in
                Button {
                    guard !isRepairing else { return }
                    isRepairing = true
                    Task { @MainActor in
                        defer { isRepairing = false }
                        if let err = await onRewriteLink(targetItem.sourceRelativePath, targetItem.link.rawTarget, doc.relativePath, false) {
                            errorMessage = err
                        } else {
                            relinkTarget = nil
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                            .font(.caption2)
                            .foregroundStyle(accentColor)
                        Text(doc.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text(doc.relativePath)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }
                .disabled(isRepairing)
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func sourceInfoHeader(for item: LeafspanResolvedLink) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(item.link.rawTarget)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(item.sourceRelativePath)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        if let srcURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: item.sourceRelativePath, in: workspaceRoot) {
            Button {
                onSelectPath(srcURL.path)
            } label: {
                content
                    .frame(
                        maxWidth: .infinity,
                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(String(localized: "Open")): \(item.sourceRelativePath)")
        } else {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var brokenTabContent: some View {
        if report.brokenLinks.isEmpty {
            emptyPlaceholder(String(localized: "No broken links"))
        } else {
            ForEach(report.brokenLinks) { item in
                HStack(spacing: 8) {
                    sourceInfoHeader(for: item)
                    Spacer(minLength: 4)
                    Button {
                        relinkTarget = item
                        relinkQuery = URL(fileURLWithPath: item.link.targetPathComponent)
                            .deletingPathExtension()
                            .lastPathComponent
                    } label: {
                        Text(String(localized: "Relink"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        if let err = onCreateMissingNote(item.sourceRelativePath, item.link.rawTarget) {
                            errorMessage = err
                        }
                    } label: {
                        Text(String(localized: "Create"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var ambiguousTabContent: some View {
        if report.ambiguousLinks.isEmpty {
            emptyPlaceholder(String(localized: "No ambiguous links"))
        } else {
            ForEach(report.ambiguousLinks) { item in
                VStack(alignment: .leading, spacing: 4) {
                    sourceInfoHeader(for: item)
                    ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                        HStack(spacing: 8) {
                            if let candidateURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
                                forRelativePath: candidate,
                                in: workspaceRoot
                            ) {
                                Button {
                                    onSelectPath(candidateURL.path)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.text")
                                            .font(.caption2)
                                            .foregroundStyle(accentColor)
                                        Text(candidate)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .frame(
                                        maxWidth: .infinity,
                                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                        alignment: .leading
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(String(localized: "Open")): \(candidate)")
                                .accessibilityIdentifier("leafspan.linkHealth.ambiguous.\(item.link.rawTarget).\(candidate)")
                            } else {
                                Text(candidate)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                            }
                            Button {
                                guard !isRepairing else { return }
                                isRepairing = true
                                Task { @MainActor in
                                    defer { isRepairing = false }
                                    if let err = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true) {
                                        errorMessage = err
                                    }
                                }
                            } label: {
                                Text(String(localized: "Use"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 8)
                                    .frame(
                                        minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .disabled(isRepairing)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.linkHealth.disambiguate.\(candidate)")
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var orphansTabContent: some View {
        if report.orphanDocuments.isEmpty {
            emptyPlaceholder(String(localized: "No orphan notes"))
        } else {
            ForEach(report.orphanDocuments, id: \.relativePath) { doc in
                if let docURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: doc.relativePath, in: workspaceRoot) {
                    Button {
                        onSelectPath(docURL.path)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(doc.relativePath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func emptyPlaceholder(_ text: String) -> some View {
        HStack {
            Spacer()
            Label(text, systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 32)
            Spacer()
        }
    }
}
