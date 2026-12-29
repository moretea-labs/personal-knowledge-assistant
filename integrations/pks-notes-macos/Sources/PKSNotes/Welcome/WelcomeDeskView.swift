import SwiftUI

struct WelcomeDeskView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var model: NotesModel

    let theme: NotesTheme
    let onChooseWorkspace: () -> Void
    let onNewNote: () -> Void
    let onNewMindMap: () -> Void
    var onVoiceCapture: (() -> Void)? = nil
    let onQuickOpen: () -> Void
    var onCreateStarterGuide: (() -> Void)? = nil
    var onOpenHelp: (() -> Void)? = nil
    let onOpenFile: (URL) -> Void
    let onOpenDraft: (UUID) -> Void

    @State private var hoveredAction: String?
    @State private var hoveredRecentPath: String?

    var body: some View {
        // Responsive reading desk: scrollable vertically and wraps action pills on narrow widths.
        ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Leafspan")
                    .font(.system(size: 38, weight: .regular, design: .serif))
                    .tracking(-1.0)
                    .foregroundStyle(.primary)
                if let root = model.root {
                    Text(NotesGeometry.workspaceTitle(root, language: language))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                            in: Capsule()
                        )
                }
            }
            .padding(.bottom, 16)

            if model.root == nil {
                Text(language.text("Open a notes folder"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 16)
                Button(language.text("Choose Workspace…"), action: onChooseWorkspace)
                    .buttonStyle(.borderedProminent)
                Text(WelcomeDeskCopy.noWorkspaceStarterHint(language: language))
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 10)
            } else {
                WelcomeActionFlowLayout(horizontalSpacing: 10, verticalSpacing: 8) {
                    Button(action: onNewNote) {
                        HStack(spacing: 7) {
                            LeafspanIcon(.squarePen, size: 14, strokeWidth: 1.5)
                                .foregroundStyle(theme.brandAccent)
                            Text(language.text("New Note"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text("⌘N")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            hoveredAction == "new-note"
                                ? theme.brandAccent.opacity(colorScheme == .dark ? 0.26 : 0.22)
                                : theme.brandAccentFill,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(theme.brandAccent.opacity(0.32), lineWidth: 0.75)
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredAction = hovering ? "new-note" : (hoveredAction == "new-note" ? nil : hoveredAction)
                    }
                    .pointingHandCursor()

                    Button(action: onNewMindMap) {
                        HStack(spacing: 7) {
                            LeafspanIcon(.network, size: 14, strokeWidth: 1.5)
                                .foregroundStyle(.secondary)
                            Text(language.text("New Mind Map"))
                                .font(.system(size: 12.5, weight: .medium))
                        }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                Color.primary.opacity(
                                    hoveredAction == "new-map"
                                        ? (colorScheme == .dark ? 0.11 : 0.07)
                                        : (colorScheme == .dark ? 0.06 : 0.038)
                                ),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredAction = hovering ? "new-map" : (hoveredAction == "new-map" ? nil : hoveredAction)
                    }
                    .pointingHandCursor()

                    if let onVoiceCapture {
                        Button(action: onVoiceCapture) {
                            HStack(spacing: 7) {
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Text(language.text("Voice Capture"))
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("⌥⇧V")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                Color.primary.opacity(
                                    hoveredAction == "voice-capture"
                                        ? (colorScheme == .dark ? 0.11 : 0.07)
                                        : (colorScheme == .dark ? 0.06 : 0.038)
                                ),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredAction = hovering ? "voice-capture" : (hoveredAction == "voice-capture" ? nil : hoveredAction)
                        }
                        .pointingHandCursor()
                    }

                    Button(action: onQuickOpen) {
                        HStack(spacing: 7) {
                            LeafspanIcon(.fileSearch, size: 14, strokeWidth: 1.5)
                                .foregroundStyle(.secondary)
                            Text(language.text("Quick Open…"))
                                .font(.system(size: 12.5, weight: .medium))
                            Text("⌘P")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            Color.primary.opacity(
                                hoveredAction == "quick-open"
                                    ? (colorScheme == .dark ? 0.11 : 0.07)
                                    : (colorScheme == .dark ? 0.06 : 0.038)
                            ),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredAction = hovering ? "quick-open" : (hoveredAction == "quick-open" ? nil : hoveredAction)
                    }
                    .pointingHandCursor()

                    if !model.recentNotes.isEmpty, let onCreateStarterGuide {
                        Button(action: onCreateStarterGuide) {
                            HStack(spacing: 7) {
                                LeafspanIcon(.sparkles, size: 14, strokeWidth: 1.5)
                                    .foregroundStyle(.secondary)
                                Text(language.text("Create Starter Guide"))
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(
                                    Color.primary.opacity(
                                        hoveredAction == "starter-guide"
                                            ? (colorScheme == .dark ? 0.11 : 0.07)
                                            : (colorScheme == .dark ? 0.06 : 0.038)
                                    ),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredAction = hovering ? "starter-guide" : (hoveredAction == "starter-guide" ? nil : hoveredAction)
                        }
                        .pointingHandCursor()
                    }
                }
                .foregroundStyle(.primary)
                .padding(.bottom, model.recentNotes.isEmpty && onCreateStarterGuide != nil ? 16 : 28)

                if model.recentNotes.isEmpty, let onCreateStarterGuide {
                    starterGuideOnboardingCard(action: onCreateStarterGuide)
                        .padding(.bottom, 24)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 36) {
                        recentColumn
                            .frame(minWidth: 320, maxWidth: .infinity, alignment: .leading)
                        secondaryColumn
                            .frame(width: 236, alignment: .leading)
                    }
                    .frame(minWidth: 600)

                    VStack(alignment: .leading, spacing: 24) {
                        recentColumn
                        secondaryColumn
                    }
                }
            }
        }
        .frame(maxWidth: 740, alignment: .leading)
        .padding(.horizontal, 44)
        .padding(.top, 36)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var recentColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(language.text("Recent"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 10)

            if model.recentNotes.isEmpty {
                Button(action: onNewNote) {
                    HStack(spacing: 8) {
                        LeafspanIcon(.squarePen, size: 14, strokeWidth: 1.45)
                            .foregroundStyle(.secondary)
                        Text(language.text("New Note"))
                            .font(.system(size: 13))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            } else {
                ForEach(Array(model.recentNotes.prefix(6)), id: \.path) { note in
                    Button {
                        onOpenFile(note)
                    } label: {
                        HStack(spacing: 12) {
                            LeafspanIcon(.fileText, size: 14, strokeWidth: 1.45)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.deletingPathExtension().lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(NoteTreePresentation.quickOpenFolder(for: note, in: model.root))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            LeafspanIcon(.arrowUpRight, size: 12, strokeWidth: 1.45)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(
                            hoveredRecentPath == note.path
                                ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035)
                                : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredRecentPath = hovering ? note.path : (hoveredRecentPath == note.path ? nil : hoveredRecentPath)
                    }
                    .pointingHandCursor()
                    .accessibilityIdentifier("pks-welcome-recent-\(note.lastPathComponent)")
                }
            }
        }
    }

    private var secondaryColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !model.favoriteNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text("Favorites"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(Array(model.favoriteNotes.prefix(5)), id: \.path) { note in
                        Button {
                            onOpenFile(note)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(note.deletingPathExtension().lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                    }
                }
            }

            if !model.savedDrafts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text("Drafts"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(Array(model.savedDrafts.prefix(4))) { draft in
                        Button {
                            onOpenDraft(draft.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Text(draft.title == "Untitled" ? language.text("Untitled") : draft.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                    Text(language.text("Shortcuts"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    shortcutHintRow(language.text("New Note"), keys: "⌘N")
                    shortcutHintRow(language.text("Quick Open…"), keys: "⌘P")
                    shortcutHintRow(language.text("Split View"), keys: "⌘\\")
                    shortcutHintRow(language.text("Help & Shortcuts"), keys: "⌘/")
                    if let onOpenHelp {
                        Button(action: onOpenHelp) {
                            Label(language.text("View All Shortcuts & Guide…"), systemImage: "questionmark.circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        .pointingHandCursor()
                    }
                }
        }
    }

    private func starterGuideOnboardingCard(action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(theme.brandAccent)
                .frame(width: 40, height: 40)
                .background(
                    theme.brandAccent.opacity(colorScheme == .dark ? 0.18 : 0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(WelcomeDeskCopy.starterGuideCardTitle(language: language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(WelcomeDeskCopy.starterGuideCardBody(language: language))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Button(action: action) {
                Text(language.text("Create Starter Guide"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.brandAccent)
            .accessibilityIdentifier("pks-welcome-starter-guide-card")
        }
        .padding(14)
        .background(
            theme.brandAccent.opacity(colorScheme == .dark ? 0.08 : 0.05),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.brandAccent.opacity(0.24), lineWidth: 0.75)
        }
    }

    private func shortcutHintRow(_ title: String, keys: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(keys)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
        }
    }
}

private struct WelcomeActionFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 10
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            measuredWidth = max(measuredWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
        return CGSize(width: min(maxWidth, measuredWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
    }
}

enum WelcomeDeskCopy {
    static func noWorkspaceStarterHint(language: AppLanguage) -> String {
        language.localized(
            en: "After opening a folder, generate an isolated Starter Guide & Rich Showcase sample anytime—safe to delete.",
            zh: "打开任意本地文件夹后，可一键生成独立「上手指南与富媒体展示厅」示例包，随时可删除。",
            ja: "ローカルフォルダを開くと、独立した「スターターガイド＆リッチ表現ショーケース」サンプルをいつでも作成でき、不要になれば削除できます。"
        )
    }

    static func starterGuideCardTitle(language: AppLanguage) -> String {
        language.localized(
            en: "New here? Explore the Starter Guide & Showcase",
            zh: "初次使用？先看看上手指南与富媒体展示厅",
            ja: "初めての方はスターターガイド＆ショーケースをご覧ください"
        )
    }

    static func starterGuideCardBody(language: AppLanguage) -> String {
        language.localized(
            en: "Creates an isolated subfolder with a sample PDF, mind map, .leafnote whiteboard, and rich formatting showcase (callouts, math, 4 diagram types & tables)—safe to delete anytime.",
            zh: "在独立子文件夹中生成示例 PDF、思维导图、.leafnote 白板与完整富媒体排版展示厅（提示框、公式、4 类流程图与表格），熟悉后可随时删除。",
            ja: "独立したサブフォルダにサンプル PDF、マインドマップ、.leafnote ホワイトボード、リッチ書式ショーケース（コールアウト・数式・4種の図・表）を作成します。確認後はいつでも削除できます。"
        )
    }
}
