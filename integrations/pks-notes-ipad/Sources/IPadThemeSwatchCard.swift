import LeafspanShared
import SwiftUI

struct IPadThemeSwatchPreviewSpec: Equatable {
    enum HeadingOrnament: Equatable {
        case clean
        case underlined
        case accentBar
    }

    let isCenteredHeading: Bool
    let headingOrnament: HeadingOrnament
    let showsBlockquoteItalicAccent: Bool
    let hasInlineCodeBorder: Bool
    let quoteCornerRadius: CGFloat

    init(theme: IPadActiveTheme) {
        self.isCenteredHeading = theme.heading1Alignment == .center
        if theme.heading2RuleStyle == .accentBar {
            self.headingOrnament = .accentBar
        } else if theme.heading1RuleStyle == .underlined || theme.heading2RuleStyle == .underlined {
            self.headingOrnament = .underlined
        } else {
            self.headingOrnament = .clean
        }
        self.showsBlockquoteItalicAccent = theme.blockquoteItalic
        self.hasInlineCodeBorder = theme.inlineCodeBorder != nil
        self.quoteCornerRadius = min(3.5, max(1.5, theme.blockquoteCornerRadius * 0.25))
    }
}

struct IPadThemeSwatchCard: View {
    let theme: IPadActiveTheme
    let title: String
    let selected: Bool
    let containerTheme: IPadActiveTheme
    let accessibilityID: String
    let action: () -> Void

    private var spec: IPadThemeSwatchPreviewSpec {
        IPadThemeSwatchPreviewSpec(theme: theme)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                miniDocumentPreview
                HStack(spacing: 4) {
                    Text(title)
                        .font(.caption.weight(selected ? .semibold : .medium))
                        .foregroundStyle(containerTheme.ink)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.78)
                    Spacer(minLength: 2)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(containerTheme.accent)
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? containerTheme.selectionFill : containerTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        selected ? containerTheme.accent.opacity(0.72) : containerTheme.hairline,
                        lineWidth: selected ? 1.5 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier(accessibilityID)
    }

    private var miniDocumentPreview: some View {
        let previewSpec = spec
        let headingAlign: HorizontalAlignment = previewSpec.isCenteredHeading ? .center : .leading

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 4, height: 4)
                RoundedRectangle(cornerRadius: 1)
                    .fill(theme.ink.opacity(0.24))
                    .frame(width: 24, height: 2.5)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1)
                    .fill(theme.accent.opacity(0.32))
                    .frame(width: 9, height: 2.5)
            }
            .padding(.horizontal, 6)
            .frame(height: 11)
            .background(theme.sidebarCanvas)

            VStack(alignment: headingAlign, spacing: 3.5) {
                headingOrnamentPreview(previewSpec, alignment: headingAlign)

                VStack(alignment: .leading, spacing: 2) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.ink.opacity(0.28))
                        .frame(maxWidth: .infinity)
                        .frame(height: 2)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.ink.opacity(0.18))
                        .frame(width: 46, height: 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.quoteBar)
                        .frame(width: max(1.5, min(2.5, theme.quoteRuleWidth)), height: 6)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.ink.opacity(previewSpec.showsBlockquoteItalicAccent ? 0.30 : 0.24))
                        .frame(width: 34, height: 2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 3.5)
                .padding(.vertical, 2)
                .background(
                    theme.blockquoteBackground,
                    in: RoundedRectangle(cornerRadius: previewSpec.quoteCornerRadius, style: .continuous)
                )

                HStack(spacing: 3.5) {
                    Circle().fill(theme.accent).frame(width: 4, height: 4)
                    Circle().fill(theme.linkColor).frame(width: 4, height: 4)
                    Circle().fill(theme.headingColor).frame(width: 4, height: 4)
                    Circle().fill(theme.inlineCodeColor).frame(width: 4, height: 4)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2.5)
                .background(
                    theme.codeBackground,
                    in: RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                )
                .overlay {
                    if let border = theme.inlineCodeBorder {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(border, lineWidth: 0.6)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.canvas)
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func headingOrnamentPreview(
        _ previewSpec: IPadThemeSwatchPreviewSpec,
        alignment: HorizontalAlignment
    ) -> some View {
        switch previewSpec.headingOrnament {
        case .accentBar:
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(theme.accent)
                    .frame(width: 2, height: 5.5)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.headingColor)
                    .frame(width: 38, height: 3.5)
            }
            .frame(maxWidth: .infinity, alignment: previewSpec.isCenteredHeading ? .center : .leading)
        case .underlined:
            VStack(alignment: alignment, spacing: 1.5) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(theme.headingColor)
                    .frame(width: 42, height: 3.5)
                Rectangle()
                    .fill(theme.headingRuleColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 0.75)
            }
        case .clean:
            RoundedRectangle(cornerRadius: 1.5)
                .fill(theme.headingColor)
                .frame(width: 38, height: 3.5)
                .frame(maxWidth: .infinity, alignment: previewSpec.isCenteredHeading ? .center : .leading)
        }
    }
}

struct IPadThemeGalleryGrid: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let compactColumns: Int
    let regularColumns: Int
    let presetIDPrefix: String
    let communityIDPrefix: String
    let includeCommunityThemes: Bool

    init(
        columnCount: Int = 2,
        regularColumnCount: Int? = nil,
        presetIDPrefix: String,
        communityIDPrefix: String,
        includeCommunityThemes: Bool = true
    ) {
        self.compactColumns = max(2, columnCount)
        self.regularColumns = max(2, regularColumnCount ?? columnCount)
        self.presetIDPrefix = presetIDPrefix
        self.communityIDPrefix = communityIDPrefix
        self.includeCommunityThemes = includeCommunityThemes
    }

    private var columns: [GridItem] {
        let count = horizontalSizeClass == .regular ? regularColumns : compactColumns
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(IPadThemePreset.allCases) { preset in
                    let selected = appearance.activeCommunityTheme == nil && appearance.themePreset == preset
                    IPadThemeSwatchCard(
                        theme: IPadActiveTheme.from(preset: preset),
                        title: preset.displayName,
                        selected: selected,
                        containerTheme: appearance.theme,
                        accessibilityID: "\(presetIDPrefix).\(preset.rawValue)"
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            appearance.selectPreset(preset)
                        }
                    }
                }
            }

            if includeCommunityThemes, !appearance.installedCommunityThemes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Community Themes"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(appearance.installedCommunityThemes) { community in
                            let selected = appearance.activeCommunityTheme?.id == community.id
                            let resolved = IPadActiveTheme.from(
                                community: community,
                                fallback: appearance.themePreset
                            )
                            IPadThemeSwatchCard(
                                theme: resolved,
                                title: community.name,
                                selected: selected,
                                containerTheme: appearance.theme,
                                accessibilityID: "\(communityIDPrefix).\(community.id)"
                            ) {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    appearance.selectCommunityTheme(community)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
