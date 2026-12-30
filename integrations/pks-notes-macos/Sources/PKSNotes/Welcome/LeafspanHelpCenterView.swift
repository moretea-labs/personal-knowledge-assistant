import Foundation
import LeafspanShared
import SwiftUI

/// Non-destructive interactive starter guide generator for new Leafspan users.
/// Always creates a dedicated subfolder (`Leafspan 上手指南` / `Leafspan Starter Guide`,
/// with numeric suffix if needed) so existing workspace files are never overwritten.
enum LeafspanOnboardingKit {
    struct StarterGuideResult: Sendable {
        let folderURL: URL
        let welcomeNoteURL: URL
        let samplePDFURL: URL
        let studyNoteURL: URL
        let shortcutsNoteURL: URL
        let flowchartURL: URL
    }

    static func createStarterGuide(
        in root: URL,
        language: AppLanguage
    ) async throws -> StarterGuideResult {
        let sharedLanguage: LeafspanStarterGuideKit.Language =
            language.resolved == .simplifiedChinese ? .simplifiedChinese : .english
        let result = try await LeafspanStarterGuideKit.createStarterGuide(
            in: root,
            language: sharedLanguage
        )
        return StarterGuideResult(
            folderURL: result.folderURL,
            welcomeNoteURL: result.welcomeNoteURL,
            samplePDFURL: result.samplePDFURL,
            studyNoteURL: result.studyNoteURL,
            shortcutsNoteURL: result.shortcutsNoteURL,
            flowchartURL: result.flowchartURL
        )
    }

    static func makeInfiniteWhiteboardDescriptor() -> LeafspanInkDocumentDescriptor {
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        return LeafspanInkDocumentDescriptor(
            canvasMode: .infinite,
            paperPreset: .infinite,
            orientation: .landscape,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(
                        canvasSize: LeafspanInkPaperPreset.infinite.canvasSize(orientation: .landscape)
                    )
                )
            ],
            layers: [
                LeafspanInkLayerDescriptor(
                    id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                    pageID: pageID
                )
            ]
        )
    }

    @MainActor
    static func createStarterGuideInWorkspace(
        model: NotesModel,
        language: AppLanguage,
        onCreated: @escaping @MainActor (StarterGuideResult) -> Void
    ) {
        guard let root = model.root else {
            model.chooseWorkspace()
            return
        }
        let expectedRoot = root.standardizedFileURL
        Task { @MainActor in
            do {
                let result = try await createStarterGuide(
                    in: root,
                    language: language
                )
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                model.refresh()
                onCreated(result)
                model.openFile(result.welcomeNoteURL)
            } catch {
                guard !Task.isCancelled,
                      FlowchartAsyncCreationGuard.isSameWorkspace(currentRoot: model.root, expectedRoot: expectedRoot) else {
                    return
                }
                model.message = error.localizedDescription
            }
        }
    }
}

/// System-wide Help, Keyboard Shortcuts, and Feature Overview sheet (`⌘/`).
struct LeafspanHelpCenterView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable {
        case shortcuts
        case features
    }

    let hasWorkspace: Bool
    let onCreateStarterGuide: () -> Void
    var proUnlocked: Bool = false
    var onShowProPaywall: ((LeafspanProFeature?) -> Void)? = nil

    @State private var selectedTab: Tab = .shortcuts
    @State private var searchQuery = ""

    private var shortcutGroups: [LeafspanHelpCenterCatalog.ShortcutGroup] {
        LeafspanHelpCenterCatalog.shortcutGroups(for: language)
    }

    private var filteredGroups: [LeafspanHelpCenterCatalog.ShortcutGroup] {
        LeafspanHelpCenterCatalog.filteredShortcutGroups(from: shortcutGroups, query: searchQuery)
    }

    private var featureCards: [LeafspanFeatureGuideCard] {
        LeafspanFeatureGuideCatalog.cards
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color.accentColor)
                    Text(language.text("Help & Shortcuts"))
                        .font(.headline)
                }

                Spacer()

                Picker("", selection: $selectedTab) {
                    Text(language.text("Shortcuts")).tag(Tab.shortcuts)
                    Text(language.text("Feature Guide")).tag(Tab.features)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if selectedTab == .shortcuts {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        TextField(
                            LeafspanHelpCenterCatalog.searchPlaceholder(language: language),
                            text: $searchQuery
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(LeafspanHelpCenterCatalog.clearFilterLabel(language: language))
                            .accessibilityLabel(LeafspanHelpCenterCatalog.clearFilterLabel(language: language))
                            .accessibilityIdentifier("pks-help-center-clear-search")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045))
                    )
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 6)

                    ScrollView {
                        if filteredGroups.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(.tertiary)
                                Text(LeafspanHelpCenterCatalog.emptySearchTitle(language: language))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Button(LeafspanHelpCenterCatalog.clearFilterButtonTitle(language: language)) {
                                    searchQuery = ""
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
                            .accessibilityIdentifier("pks-help-center-empty-search")
                        } else {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(filteredGroups) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: group.icon)
                                            .font(.system(size: 11.5, weight: .regular))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 15)
                                        Text(group.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }

                                    VStack(spacing: 0) {
                                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                            HStack(alignment: .center, spacing: 10) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(.system(size: 12.5, weight: .medium))
                                                    if let detail = item.detail {
                                                        Text(detail)
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                Spacer(minLength: 12)
                                                Text(item.keys)
                                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055))
                                                    )
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            if index < group.items.count - 1 {
                                                Divider().padding(.leading, 12)
                                            }
                                        }
                                    }
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.028))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        }
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(featureCards) { card in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: card.icon)
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 28, height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.11))
                                    )
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(card.title(language: language.studyLanguage))
                                            .font(.system(size: 13, weight: .semibold))
                                        if let badge = card.badge(language: language.studyLanguage) {
                                            Text(badge)
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Color.accentColor)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        }
                                        if card.isPro && !proUnlocked {
                                            LeafspanProBadge(compact: true)
                                        }
                                    }
                                    Text(card.summary(language: language.studyLanguage))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.028))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
                            )
                        }
                    }
                    .padding(20)
                }
            }

            Divider()

            // Footer with optional one-click starter guide creation
            HStack(spacing: 10) {
                Button {
                    dismiss()
                    onCreateStarterGuide()
                } label: {
                    Label(language.text("Create Starter Guide"), systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                }
                .disabled(!hasWorkspace)
                .help(
                    LeafspanHelpCenterCatalog.starterGuideHelpText(
                        hasWorkspace: hasWorkspace,
                        language: language
                    )
                )

                Spacer()

                if let onShowProPaywall, !proUnlocked {
                    Button {
                        dismiss()
                        onShowProPaywall(nil)
                    } label: {
                        Label(language.text("Leafspan Pro"), systemImage: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("pks-help-center-pro")
                }

                Button(language.text("Done")) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 620, height: 520)
        .accessibilityIdentifier("pks-help-center-sheet")
    }
}
