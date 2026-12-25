import SwiftUI

struct LeafnoteCanvasConnectorHandle: View {
    let hasLabel: Bool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if hasLabel {
                Capsule(style: .continuous)
                    .fill(Color.clear)
                    .frame(width: 64, height: 26)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor : Color.clear,
                                lineWidth: 1.4
                            )
                    )
                    .contentShape(Capsule(style: .continuous))
            } else {
                Circle()
                    .fill(isSelected ? Color.accentColor : Color.accentColor.opacity(0.18))
                    .frame(width: 18, height: 18)
                    .overlay(
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
    }
}
