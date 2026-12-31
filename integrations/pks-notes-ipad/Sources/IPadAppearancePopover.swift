import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct IPadAppearancePopover: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "Appearance Mode"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    Picker(
                        String(localized: "Appearance Mode"),
                        selection: Binding(get: { appearance.colorSchemePreference }, set: { appearance.colorSchemePreference = $0 })
                    ) {
                        ForEach(IPadColorSchemePreference.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Typography"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    Picker(
                        String(localized: "Font Style"),
                        selection: Binding(get: { appearance.fontStyle }, set: { appearance.fontStyle = $0 })
                    ) {
                        ForEach(IPadReadingFontStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 4) {
                        ForEach(IPadReadingScale.allCases) { scale in
                            let selected = appearance.readingScale == scale
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    appearance.readingScale = scale
                                }
                            } label: {
                                Text(scale.displayName)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? appearance.theme.ink : appearance.theme.secondaryInk)
                                    .lineLimit(1)
                                    .allowsTightening(true)
                                    .minimumScaleFactor(0.78)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: scale == .comfortable ? .infinity : nil)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(selected ? appearance.theme.canvas : Color.clear)
                                            .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(scale.displayName)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityRemoveTraits(selected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.appearance.readingScale.\(scale.rawValue)")
                        }
                    }
                    .padding(3)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(String(localized: "Text Size"))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Reading Theme"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(IPadThemePreset.allCases) { preset in
                            themeSwatchCard(preset)
                        }
                    }
                }

                if !appearance.installedCommunityThemes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Community Themes"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        ForEach(appearance.installedCommunityThemes) { community in
                            let selected = appearance.activeCommunityTheme?.id == community.id
                            let resolved = IPadActiveTheme.from(community: community, fallback: appearance.themePreset)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    appearance.selectCommunityTheme(community)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    themeMiniSwatch(
                                        canvas: resolved.canvas,
                                        hairline: resolved.hairline,
                                        headingColor: resolved.headingColor,
                                        accent: resolved.accent,
                                        ink: resolved.ink,
                                        heading2RuleStyle: resolved.heading2RuleStyle
                                    )
                                    Text(community.name)
                                        .font(.subheadline.weight(selected ? .semibold : .medium))
                                        .foregroundStyle(appearance.theme.ink)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(appearance.theme.accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(selected ? appearance.theme.selectionFill : appearance.theme.surface)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(selected ? appearance.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1.2)
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(community.name)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityRemoveTraits(selected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.appearance.communityTheme.\(community.id)")
                        }
                    }
                }

                Button {
                    dismiss()
                    Task { @MainActor in platform.requestSettings() }
                } label: {
                    HStack {
                        Label(String(localized: "All Settings…"), systemImage: "gearshape")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.mutedInk)
                    }
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.appearance.openSettings")
            }
            .padding(16)
        }
        .adaptivePopoverFrame(width: 392, height: 540)
        .background(appearance.theme.canvas)
        .preferredColorScheme(appearance.preferredColorScheme)
    }

    private func themeSwatchCard(_ preset: IPadThemePreset) -> some View {
        let selected = appearance.activeCommunityTheme == nil && appearance.themePreset == preset
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { appearance.selectPreset(preset) }
        } label: {
            HStack(spacing: 8) {
                themeMiniSwatch(
                    canvas: preset.canvas,
                    hairline: preset.hairline,
                    headingColor: preset.headingColor,
                    accent: preset.accent,
                    ink: preset.ink,
                    heading2RuleStyle: preset.heading2RuleStyle
                )
                Text(preset.displayName)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.78)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(appearance.theme.accent)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? appearance.theme.selectionFill : appearance.theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(selected ? appearance.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1.2))
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.appearance.themePreset.\(preset.rawValue)")
    }

    private func themeMiniSwatch(
        canvas: Color,
        hairline: Color,
        headingColor: Color,
        accent: Color,
        ink: Color,
        heading2RuleStyle: IPadHeadingRuleStyle
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(canvas)
                .frame(width: 28, height: 28)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 2) {
                    if heading2RuleStyle == .accentBar {
                        RoundedRectangle(cornerRadius: 1).fill(accent).frame(width: 2, height: 5)
                    }
                    RoundedRectangle(cornerRadius: 1.5).fill(headingColor).frame(width: heading2RuleStyle == .accentBar ? 11 : 14, height: 2.2)
                }
                if heading2RuleStyle == .underlined {
                    Rectangle().fill(headingColor.opacity(0.28)).frame(width: 14, height: 0.75)
                }
                HStack(spacing: 2.5) {
                    RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 3.5, height: 3.5)
                    RoundedRectangle(cornerRadius: 1.5).fill(ink.opacity(0.45)).frame(width: 8, height: 1.8)
                }
            }
        }
    }
}
