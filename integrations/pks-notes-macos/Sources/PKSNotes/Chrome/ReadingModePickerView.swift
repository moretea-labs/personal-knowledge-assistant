import SwiftUI

/// Concentric elevated segmented control for Edit / Split / Read modes.
/// Owns its own matchedGeometryEffect namespace and hover state locally.
struct ReadingModePickerView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let mode: ReadingMode
    let showingMindMap: Bool
    let showingMindMapSourcePane: Bool
    let onSelect: (ReadingMode) -> Void

    @Namespace private var readingModeNamespace
    @State private var hoveredReadingMode: ReadingMode?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ReadingMode.allCases, id: \.self) { choice in
                let selected = showingMindMap ? choice == .split && showingMindMapSourcePane : mode == choice
                Button {
                    onSelect(choice)
                } label: {
                    Image(systemName: choice.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 29)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.14)
                                            : Color.white.opacity(0.92)
                                    )
                                    .shadow(
                                        color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.07),
                                        radius: 2,
                                        x: 0,
                                        y: 0.5
                                    )
                                    .matchedGeometryEffect(id: "reading-mode", in: readingModeNamespace)
                            } else if hoveredReadingMode == choice {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering {
                        hoveredReadingMode = choice
                    } else if hoveredReadingMode == choice {
                        hoveredReadingMode = nil
                    }
                }
                .keyboardShortcut(choice.shortcut, modifiers: .command)
                .help(showingMindMap && choice == .split
                      ? language.text("Show Markdown Beside Map")
                      : "\(language.text(choice.rawValue)) Markdown")
                .accessibilityLabel(language.text(choice.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("pks-mode-\(choice.rawValue.lowercased())")
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }
}
