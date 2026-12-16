import LeafspanShared
import SwiftUI

struct IPadLibraryNewDocumentMenu: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let size: CGFloat
    let isCompact: Bool
    let currentFolderURL: URL?
    let onCreateNote: (URL?) -> Void
    let onQuickCapture: () -> Void
    var onVoiceCapture: (() -> Void)? = nil
    let onCreateHandwritten: (URL?) -> Void
    let onCreateMindMap: (URL?) -> Void
    let onCreateFolder: (URL?) -> Void
    let onCreateStarterGuide: (URL?) -> Void
    let onImportFile: (URL?) -> Void
    let onOpenDocument: (LeafspanDocument) -> Void
    let onShowToast: (String) -> Void

    @State private var showsDailyNotesSheet = false

    var body: some View {
        Menu {
            if isCompact, let onVoiceCapture {
                Button { onVoiceCapture() } label: {
                    Label(String(localized: "Voice Note"), systemImage: "mic.fill")
                }
                .accessibilityIdentifier("leafspan.library.voiceCapture")
                Button { onQuickCapture() } label: {
                    Label(String(localized: "Quick Capture"), systemImage: "bolt.fill")
                }
                .accessibilityIdentifier("leafspan.library.quickCapture")
                Divider()
            }
            Button {
                guard let root = workspace.root else { return }
                let preferChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
                Task {
                    let result = await Task.detached(priority: .userInitiated) {
                        try? LeafspanDailyNotesStore.openOrCreateDailyNote(
                            for: Date(), in: root, preferChinese: preferChinese, carryOverUnfinishedTasks: true
                        )
                    }.value
                    guard let result else { return }
                    let doc = LeafspanDocument(url: result.url, kind: .markdown, modifiedAt: Date())
                    if result.created { workspace.refresh(selecting: result.url) }
                    onOpenDocument(doc)
                }
            } label: {
                Label(String(localized: "Today's Daily Note"), systemImage: "calendar.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.todayDailyNote")
            Button { showsDailyNotesSheet = true } label: {
                Label(String(localized: "Daily Notes & Tasks"), systemImage: "checklist")
            }
            .accessibilityIdentifier("leafspan.library.dailyNotesAndTasks")
            Button { onCreateNote(currentFolderURL) } label: {
                Label(String(localized: "New Note"), systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newTextNote")
            Menu {
                if workspace.availableTemplates.isEmpty {
                    Button {
                        workspace.seedStarterTemplates()
                        onShowToast(String(localized: "Created starter templates in Templates/"))
                    } label: {
                        Label(String(localized: "Create Starter Templates"), systemImage: "doc.on.doc")
                    }
                } else {
                    ForEach(workspace.availableTemplates) { template in
                        Button {
                            if let doc = workspace.createNoteFromTemplate(template, inDirectory: currentFolderURL) {
                                onOpenDocument(doc)
                            }
                        } label: {
                            Label(template.name, systemImage: "doc.text")
                        }
                    }
                    Divider()
                    Button {
                        workspace.seedStarterTemplates()
                        onShowToast(String(localized: "Created starter templates in Templates/"))
                    } label: {
                        Label(String(localized: "Add Starter Templates"), systemImage: "doc.on.doc")
                    }
                }
            } label: {
                Label(String(localized: "New from Template"), systemImage: "doc.on.doc")
            }
            .accessibilityIdentifier("leafspan.library.newFromTemplate")
            if !(isCompact && onVoiceCapture != nil) {
                Button { onQuickCapture() } label: {
                    Label(String(localized: "Quick Capture"), systemImage: "bolt.fill")
                }
                .accessibilityIdentifier("leafspan.library.quickCapture")
            }
            Button { onCreateHandwritten(currentFolderURL) } label: {
                Label(String(localized: "Handwritten Canvas"), systemImage: "pencil.and.scribble")
            }
            .accessibilityIdentifier("leafspan.library.newHandwrittenNote")
            Button { onCreateMindMap(currentFolderURL) } label: {
                Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
            }
            .accessibilityIdentifier("leafspan.library.newMindMap")
            Button { onCreateFolder(currentFolderURL) } label: {
                Label(String(localized: "New Folder"), systemImage: "folder.badge.plus")
            }
            .accessibilityIdentifier("leafspan.library.newFolder")
            Divider()
            Button { onCreateStarterGuide(currentFolderURL) } label: {
                Label(String(localized: "Create Starter Guide"), systemImage: "sparkles")
            }
            .accessibilityIdentifier("leafspan.library.createStarterGuide")
            Button { onImportFile(currentFolderURL) } label: {
                Label(String(localized: "Import File…"), systemImage: "square.and.arrow.down")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                if !isCompact {
                    Text(String(localized: "New")).font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(Color.white)
            .frame(width: isCompact ? size : nil, height: size)
            .padding(.horizontal, isCompact ? 0 : 15)
            .background(
                Capsule(style: .continuous)
                    .fill(appearance.theme.accent)
                    .shadow(color: appearance.theme.accent.opacity(0.24), radius: 6, y: 2)
            )
        }
        .accessibilityIdentifier("leafspan.library.newMenu")
        .sheet(isPresented: $showsDailyNotesSheet) {
            IPadDailyNotesSheet(onOpenDocument: onOpenDocument)
        }
    }


}

struct IPadLibraryCompactMoreMenu: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let size: CGFloat
    @Binding var showsAppearancePopover: Bool
    var sortOrder: IPadLibrarySortOrder = .name
    var onSelectSortOrder: ((IPadLibrarySortOrder) -> Void)? = nil
    var displayMode: IPadLibraryDisplayMode = .grid
    var onToggleDisplayMode: (() -> Void)? = nil
    var canSelectItems: Bool = false
    var isSelecting: Bool = false
    var onToggleSelectMode: (() -> Void)? = nil
    let onShowProPaywall: () -> Void
    var onShowFeatureGuide: (() -> Void)? = nil

    var body: some View {
        Menu {
            if let onSelectSortOrder {
                Menu {
                    ForEach(IPadLibrarySortOrder.allCases) { order in
                        Button { onSelectSortOrder(order) } label: {
                            if sortOrder == order {
                                Label(order.title, systemImage: "checkmark")
                            } else {
                                Text(order.title)
                            }
                        }
                    }
                } label: {
                    Label(String(localized: "Sort"), systemImage: "arrow.up.arrow.down")
                }
            }
            if let onToggleDisplayMode {
                Button { onToggleDisplayMode() } label: {
                    Label(
                        displayMode == .grid ? String(localized: "List") : String(localized: "Grid"),
                        systemImage: displayMode == .grid ? "list.bullet" : "square.grid.2x2"
                    )
                }
            }
            if canSelectItems, let onToggleSelectMode {
                Button { onToggleSelectMode() } label: {
                    Label(
                        isSelecting ? String(localized: "Done") : String(localized: "Select"),
                        systemImage: "checkmark.circle"
                    )
                }
            }
            if onSelectSortOrder != nil || onToggleDisplayMode != nil || canSelectItems {
                Divider()
            }
            Button { platform.requestQuickOpen() } label: {
                Label(String(localized: "Quick Open"), systemImage: "magnifyingglass")
            }
            Button { workspace.refresh() } label: {
                Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
            }
            Divider()
            if horizontalSizeClass != .compact {
                Button { showsAppearancePopover = true } label: {
                    Label(String(localized: "Appearance"), systemImage: "textformat.size")
                }
            }
            Button { platform.requestWorkspacePicker() } label: {
                Label(String(localized: "Switch Workspace…"), systemImage: "folder.badge.gearshape")
            }
            Button { platform.requestSettings() } label: {
                Label(String(localized: "Settings"), systemImage: "gearshape")
            }
            Divider()
            if let onShowFeatureGuide {
                Button { onShowFeatureGuide() } label: {
                    Label(String(localized: "Feature Guide"), systemImage: "questionmark.circle")
                }
            }
            Button { onShowProPaywall() } label: {
                Label(
                    purchases.unlocked ? String(localized: "Pro Unlocked") : String(localized: "Leafspan Pro"),
                    systemImage: purchases.unlocked ? "checkmark.seal.fill" : "sparkles"
                )
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(appearance.theme.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(appearance.theme.surface))
                .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
        }
        .accessibilityLabel(String(localized: "More"))
        .popover(isPresented: $showsAppearancePopover) {
            IPadAppearancePopover()
                .environmentObject(appearance)
                .environmentObject(platform)
        }
    }


}

struct IPadLibraryBreadcrumbBar: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    @Binding var folderStack: [LeafspanDocument]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    folderStack = []
                } label: {
                    Text(String(localized: "All Files"))
                        .font(.system(size: 20, weight: .semibold, design: appearance.fontStyle.fontDesign))
                        .foregroundStyle(appearance.theme.secondaryInk)
                }
                .buttonStyle(.plain)

                ForEach(Array(folderStack.enumerated()), id: \.element.id) { idx, folder in
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.mutedInk)
                    let isLast = idx == folderStack.count - 1
                    Button {
                        folderStack = Array(folderStack.prefix(idx + 1))
                    } label: {
                        Text(folder.name)
                            .font(.system(size: 20, weight: isLast ? .bold : .semibold, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(isLast ? appearance.theme.ink : appearance.theme.secondaryInk)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }


}

struct IPadLibraryCompactSectionStrip: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let selectedSection: IPadLibrarySection
    @Binding var selectedTag: String?
    let isSearchActive: Bool
    let onSelectSection: (IPadLibrarySection) -> Void
    let onSelectTag: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(IPadLibrarySection.allCases) { section in
                    let isSelected = selectedSection == section && selectedTag == nil && !isSearchActive
                    Button {
                        onSelectSection(section)
                    } label: {
                        Label(section.title, systemImage: section.symbolName)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule(style: .continuous).fill(isSelected ? appearance.theme.accent : appearance.theme.surface))
                    }
                    .buttonStyle(.plain)
                }

                if !workspace.tagIndex.tags.isEmpty {
                    Menu {
                        if selectedTag != nil {
                            Button {
                                selectedTag = nil
                            } label: {
                                Label(String(localized: "Clear Tag Filter"), systemImage: "xmark.circle")
                            }
                            Divider()
                        }
                        ForEach(Array(workspace.tagIndex.tags.prefix(20))) { summary in
                            Button {
                                onSelectTag(summary.name)
                            } label: {
                                if selectedTag == summary.name {
                                    Label("#\(summary.name) (\(summary.documentCount))", systemImage: "checkmark")
                                } else {
                                    Text("#\(summary.name) (\(summary.documentCount))")
                                }
                            }
                        }
                    } label: {
                        let tagActive = selectedTag != nil && !isSearchActive
                        Label(
                            selectedTag.map { "#\($0)" } ?? String(localized: "Tags"),
                            systemImage: "number"
                        )
                        .font(.caption.weight(tagActive ? .semibold : .medium))
                        .foregroundStyle(tagActive ? Color.white : appearance.theme.secondaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule(style: .continuous).fill(tagActive ? appearance.theme.accent : appearance.theme.surface))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }


}
