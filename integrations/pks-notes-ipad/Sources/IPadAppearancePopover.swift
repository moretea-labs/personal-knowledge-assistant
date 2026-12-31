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
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 7)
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
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    appearance.selectCommunityTheme(community)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(IPadThemePreset.pair(community.colors.canvas.light, community.colors.canvas.dark))
                                        .frame(width: 22, height: 22)
                                        .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 1))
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
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? appearance.theme.selectionFill : appearance.theme.surface))
                            }
                            .buttonStyle(.plain)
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
            .padding(18)
        }
        .adaptivePopoverFrame(width: 340, height: 520)
        .background(appearance.theme.canvas)
    }

    private func themeSwatchCard(_ preset: IPadThemePreset) -> some View {
        let selected = appearance.activeCommunityTheme == nil && appearance.themePreset == preset
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { appearance.selectPreset(preset) }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(preset.canvas)
                        .frame(width: 32, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(preset.hairline, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 2) {
                            if preset.heading2RuleStyle == .accentBar {
                                RoundedRectangle(cornerRadius: 1).fill(preset.accent).frame(width: 2.5, height: 6)
                            }
                            RoundedRectangle(cornerRadius: 1.5).fill(preset.headingColor).frame(width: preset.heading2RuleStyle == .accentBar ? 13 : 16, height: 2.5)
                        }
                        if preset.heading2RuleStyle == .underlined {
                            Rectangle().fill(preset.headingColor.opacity(0.28)).frame(width: 16, height: 0.75)
                        }
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 1.5).fill(preset.accent).frame(width: 4, height: 4)
                            RoundedRectangle(cornerRadius: 1.5).fill(preset.ink.opacity(0.45)).frame(width: 9, height: 2)
                        }
                    }
                }
                Text(preset.displayName)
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
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? appearance.theme.selectionFill : appearance.theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(selected ? appearance.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1.2))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.appearance.themePreset.\(preset.rawValue)")
    }
}
