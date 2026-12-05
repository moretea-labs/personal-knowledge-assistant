import SwiftUI

/// Concentric elevated segmented control for Edit / Split / Read modes.
/// Owns its own matchedGeometryEffect namespace and hover state locally.
struct ReadingModePickerView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let mode: ReadingMode
    let showingMindMap: Bool
    let showingMindMapSourcePane: Bool
    let allowsSplit: Bool
    let onSelect: (ReadingMode) -> Void

    @Namespace private var readingModeNamespace
    @State private var hoveredReadingMode: ReadingMode?

    var body: some View {
        HStack(spacing: LeafspanRawTokens.ModePicker.spacing) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                let enabled = choice != .split || allowsSplit
                let selected = showingMindMap ? choice == .split && showingMindMapSourcePane : mode == choice
                Button {
                    onSelect(choice)
                } label: {
                    Image(systemName: choice.symbol)
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: LeafspanRawTokens.ModePicker.symbolSize, weight: .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, LeafspanRawTokens.ModePicker.segmentHorizontalPadding)
                        .frame(maxWidth: .infinity, minHeight: LeafspanRawTokens.ModePicker.segmentHeight)
                        .background {
                            if selected {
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
                                    .matchedGeometryEffect(id: "reading-mode", in: readingModeNamespace)
                            } else if hoveredReadingMode == choice {
                                Capsule()
                                    .fill(LeafspanSemanticTokens.modeHoverFill(for: colorScheme))
                            }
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
                         : "\(language.text(choice.rawValue)) Markdown"))
                .accessibilityLabel(language.text(choice.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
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
        // Animate only the selector capsule. Mode changes must not put the
        // surrounding window toolbar/sidebar chrome into the same transaction.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mode)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showingMindMapSourcePane)
    }
}
