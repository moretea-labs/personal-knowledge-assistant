import SwiftUI
import UniformTypeIdentifiers

/// Hosts the study note header and body alongside a PDF reader, handling
/// citation drop highlighting and drop dispatch without bloating `NotesWindow`.
struct StudyNotePaneContainerView<Header: View, Content: View>: View {
    let canvasColor: Color
    let showsHeader: Bool
    @Binding var isDropTargeted: Bool
    let onDropProviders: ([NSItemProvider]) -> Bool
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header()
            }
            content()
        }
        .background(canvasColor)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 2)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [
                UTType.utf8PlainText,
                UTType.plainText,
                UTType(PDFCitationPasteboard.type.rawValue) ?? .plainText
            ],
            isTargeted: $isDropTargeted
        ) { providers, _ in
            onDropProviders(providers)
        }
        .accessibilityIdentifier("pks-study-note-pane")
    }
}

/// Toolbar strip above the PDF study note pane, offering Note/Mind Map switching,
/// linked-note selector, sidebar reveal, autosave status, and pane actions.
struct StudyNoteHeaderView<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let note: URL
    let folderHint: String
    let language: AppLanguage
    let theme: NotesTheme
    let relationshipState: WorkspaceRelationshipPresentationState
    let backlinks: [NoteBacklink]
    let showsMindMapOption: Bool
    let showingMindMap: Bool
    let canCreateLinkedNote: Bool
    let autoSavePending: Bool
    let onSetMindMapVisible: (Bool) -> Void
    let onOpenStudyNote: (URL) -> Void
    let onCreateLinkedNote: () -> Void
    let onRevealInSidebar: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        RelationshipStateInvalidationHost(state: relationshipState) {
            HStack(spacing: 8) {
                StudyNoteModeToggleView(
                    language: language,
                    showsMindMapOption: showsMindMapOption,
                    showingMindMap: showingMindMap,
                    onSetMindMapVisible: onSetMindMapVisible
                )
                StudyNoteTitleControlView(
                    note: note,
                    folderHint: folderHint,
                    language: language,
                    backlinks: backlinks,
                    canCreateLinkedNote: canCreateLinkedNote,
                    onOpenStudyNote: onOpenStudyNote,
                    onCreateLinkedNote: onCreateLinkedNote
                )
                LeafspanHoverIconButton(
                    symbol: "scope",
                    size: 22,
                    cornerRadius: 6,
                    symbolSize: 11,
                    action: onRevealInSidebar
                )
                .help(language.resolved == .simplifiedChinese
                      ? "在侧边栏定位（\(folderHint)）"
                      : "Reveal in sidebar (\(folderHint))")
                .accessibilityLabel(language.text("Reveal in Sidebar"))
                Spacer(minLength: 8)
                if autoSavePending {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel(language.text("Save"))
                }
                actions()
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: NotesGeometry.secondaryToolbarHeight)
            .background(theme.chromeToolbarSurface(for: colorScheme))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(NotesGeometry.chromeHairline(for: colorScheme))
                    .frame(height: 0.5)
            }
        }
    }
}

private struct StudyNoteModeToggleView: View {
    @Environment(\.colorScheme) private var colorScheme

    let language: AppLanguage
    let showsMindMapOption: Bool
    let showingMindMap: Bool
    let onSetMindMapVisible: (Bool) -> Void

    var body: some View {
        if showsMindMapOption {
            HStack(spacing: 2) {
                segment(title: "Note", isActive: !showingMindMap) {
                    onSetMindMapVisible(false)
                }
                segment(title: "Mind Map", isActive: showingMindMap) {
                    onSetMindMapVisible(true)
                }
            }
            .padding(2)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045),
                in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            )
            .fixedSize()
        } else {
            Image(systemName: "note.text")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: NotesGeometry.symbolSize, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func segment(
        title: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let fill = isActive
            ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.92))
            : Color.clear
        return Button(action: action) {
            Text(language.text(title))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(fill, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct StudyNoteTitleControlView: View {
    let note: URL
    let folderHint: String
    let language: AppLanguage
    let backlinks: [NoteBacklink]
    let canCreateLinkedNote: Bool
    let onOpenStudyNote: (URL) -> Void
    let onCreateLinkedNote: () -> Void

    var body: some View {
        let title = note.deletingPathExtension().lastPathComponent
        if backlinks.count > 1 {
            Menu {
                ForEach(backlinks) { backlink in
                    Button {
                        onOpenStudyNote(backlink.source.standardizedFileURL)
                    } label: {
                        if backlink.source.standardizedFileURL == note.standardizedFileURL {
                            Label(backlink.title, systemImage: "checkmark")
                        } else {
                            Text(backlink.title)
                        }
                    }
                }
                if canCreateLinkedNote {
                    Divider()
                    Button(action: onCreateLinkedNote) {
                        Label(
                            language.resolved == .simplifiedChinese ? "新建关联笔记…" : "New Linked Note…",
                            systemImage: "plus"
                        )
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("\(folderHint)/\(note.lastPathComponent)")
            .accessibilityLabel(title)
        } else {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("\(folderHint)/\(note.lastPathComponent)")
                .accessibilityLabel(title)
        }
    }
}
