import SwiftUI

struct ThemeSwatchCard: View {
    let option: NotesTheme
    let title: String
    let selected: Bool
    var tintsChrome: Bool = true
    var isImported: Bool = false
    var onPreview: (() -> Void)? = nil
    var onExport: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notesLanguage) private var language

    var body: some View {
        let syntax = option.syntaxPalette
        let isCenteredHeading = option.heading1Alignment == .center
        let showsUnderline = option.heading1RuleStyle == .underlined || option.heading2RuleStyle == .underlined
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Circle().fill(tintsChrome ? option.chromeAccent : Color.secondary.opacity(0.45)).frame(width: 4, height: 4)
                        RoundedRectangle(cornerRadius: 1).fill(option.ink.opacity(0.24)).frame(width: 22, height: 2.5)
                        Spacer()
                        RoundedRectangle(cornerRadius: 1).fill((tintsChrome ? option.chromeAccent : Color.secondary).opacity(0.28)).frame(width: 8, height: 2.5)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 11)
                    .background(option.chromeToolbarSurface(for: colorScheme, tintsChrome: tintsChrome))

                    VStack(alignment: isCenteredHeading ? .center : .leading, spacing: 3.5) {
                        Group {
                            if option.heading2RuleStyle == .accentBar {
                                HStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(option.chromeAccent)
                                        .frame(width: 2, height: 5.5)
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(option.headingColor)
                                        .frame(width: 38, height: 3.5)
                                }
                            } else if showsUnderline {
                                VStack(alignment: isCenteredHeading ? .center : .leading, spacing: 1.5) {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(option.headingColor)
                                        .frame(width: 42, height: 3.5)
                                    Rectangle()
                                        .fill(option.headingRuleColor)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 0.75)
                                }
                            } else {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(option.headingColor)
                                    .frame(width: 38, height: 3.5)
                            }
                        }

                        RoundedRectangle(cornerRadius: 1)
                            .fill(option.ink.opacity(0.28))
                            .frame(maxWidth: 68, maxHeight: 2)
                            .frame(height: 2)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(option.blockquoteBorderColor)
                                .frame(width: max(1.5, min(2.5, option.quoteRuleWidth)), height: 6)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(option.ink.opacity(0.26))
                                .frame(width: 34, height: 2)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 3)
                        .padding(.vertical, 2)
                        .background(option.blockquoteBackground, in: RoundedRectangle(cornerRadius: min(3, option.quoteCornerRadius), style: .continuous))

                        HStack(spacing: 3) {
                            Circle().fill(syntax.keyword).frame(width: 4, height: 4)
                            Circle().fill(syntax.string).frame(width: 4, height: 4)
                            Circle().fill(syntax.type).frame(width: 4, height: 4)
                            Circle().fill(syntax.function).frame(width: 4, height: 4)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(option.codeBackground, in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(option.canvas)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                }

                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isImported, let id = option.rawValue.split(separator: ":").last {
                        Menu {
                            if let onPreview {
                                Button(language.text("Preview"), action: onPreview)
                            }
                            if let onExport {
                                Button(language.text("Export Theme…"), action: onExport)
                            }
                            if let onRemove {
                                Divider()
                                Button(language.text("Remove Theme"), role: .destructive, action: onRemove)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 15, height: 15)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 15)
                        .accessibilityLabel(language.text("Theme Actions"))
                        .accessibilityIdentifier("pks-community-theme-actions-" + String(id))
                    }
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(option.chromeAccent)
                    }
                }
            }
            .padding(6)
            .background(
                selected
                    ? option.chromeAccent.opacity(colorScheme == .dark ? 0.16 : 0.09)
                    : Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.02),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        selected ? option.chromeAccent.opacity(0.75) : Color.primary.opacity(0.07),
                        lineWidth: selected ? 1.5 : 0.5
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier("pks-theme-card-\(option.rawValue)")
    }
}
