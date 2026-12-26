import SwiftUI

/// Concentric elevated segmented control for Edit / Split / Read modes.
/// Owns its own hover state locally with always-mounted zero-flicker capsule backgrounds.
struct ReadingModePickerView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    let mode: ReadingMode
    let showingMindMap: Bool
    let showingMindMapSourcePane: Bool
    let allowsSplit: Bool
    let onSelect: (ReadingMode) -> Void

    @State private var hoveredReadingMode: ReadingMode?

    var body: some View {
        HStack(spacing: LeafspanRawTokens.ModePicker.spacing) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                let enabled = choice != .split || allowsSplit
                let selected = showingMindMap ? choice == .split && showingMindMapSourcePane : mode == choice
                Button {
                    onSelect(choice)
                } label: {
                    LeafspanIcon(systemName: choice.symbol, size: 15, strokeWidth: 1.5)
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.68))
                        .padding(.horizontal, LeafspanRawTokens.ModePicker.segmentHorizontalPadding)
                        .frame(maxWidth: .infinity, minHeight: LeafspanRawTokens.ModePicker.segmentHeight)
                        .background {
                            ZStack {
                                Capsule()
                                    .fill(LeafspanSemanticTokens.modeHoverFill(for: colorScheme))
                                    .opacity(!selected && hoveredReadingMode == choice ? 1 : 0)
                                Capsule()
                                    .fill(
                                        LeafspanSemanticTokens.modeSelectionFill(for: colorScheme)
                                    )
                                    .shadow(
                                        color: LeafspanSemanticTokens.modeSelectionShadow(for: colorScheme),
                                        radius: 3,
                                        x: 0,
                                        y: 1
                                    )
                                    .opacity(selected ? 1 : 0)
                            }
                            .allowsHitTesting(false)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(LeafspanSemanticTokens.enabledOpacity(enabled))
                .onHover { hovering in
                    if hovering {
                        hoveredReadingMode = choice
                    } else if hoveredReadingMode == choice {
                        hoveredReadingMode = nil
                    }
                }
                .keyboardShortcut(choice.shortcut, modifiers: .command)
                .help(!enabled
                      ? (language.resolved == .simplifiedChinese
                         ? "PDF 学习模式下不提供第三栏分屏"
                         : "Split is unavailable while PDF Study is open")
                      : (showingMindMap && choice == .split
                         ? language.text("Show Markdown Beside Map")
                         : language.text(choice.rawValue)))
                .accessibilityLabel(language.text(choice.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityRemoveTraits(selected ? [] : .isSelected)
                .accessibilityIdentifier("pks-mode-\(choice.rawValue.lowercased())")
            }
        }
        .padding(LeafspanRawTokens.ModePicker.containerPadding)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    LeafspanSemanticTokens.modeBorder(for: colorScheme),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
        // Keep selected-state changes layout-neutral inside the native toolbar.
        .transaction { $0.animation = nil }
    }
}
