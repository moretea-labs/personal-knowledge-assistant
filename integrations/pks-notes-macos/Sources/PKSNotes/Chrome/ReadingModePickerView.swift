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
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 7)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(
                                        colorScheme == .dark
                                            ? Color.white.opacity(0.15)
                                            : Color.white.opacity(0.92)
                                    )
                                    .shadow(
                                        color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.06),
                                        radius: 3,
                                        x: 0,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "reading-mode", in: readingModeNamespace)
                            } else if hoveredReadingMode == choice {
                                Capsule()
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04))
                            }
                        }
                        .contentShape(Capsule())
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
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }
}
