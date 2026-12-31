import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct IPadAppearancePopover: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @Environment(\.dismiss) private var dismiss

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
                    IPadThemeGalleryGrid(
                        columnCount: 2,
                        presetIDPrefix: "leafspan.appearance.themePreset",
                        communityIDPrefix: "leafspan.appearance.communityTheme",
                        includeCommunityThemes: true
                    )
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

}
