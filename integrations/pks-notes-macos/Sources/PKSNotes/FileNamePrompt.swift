import SwiftUI

/// Shared presentation for the two filesystem naming operations. Validation
/// and writes continue to belong to NotesModel.
struct FileNamePrompt: View {
    let title: String
    let symbol: String
    let location: String
    let fieldLabel: String
    let actionTitle: String
    let fieldIdentifier: String
    @Binding var name: String
    let onCommit: () -> Void
    let onCancel: () -> Void
    @Environment(\.notesLanguage) private var language
    @FocusState private var focused: Bool

    private var valid: Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value != "." && value != ".."
            && !value.contains("/") && !value.contains(":" ) && !value.contains("\0")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .light)).foregroundStyle(.secondary)
                    .frame(width: 46, height: 46)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 19, weight: .semibold))
                    Text(location).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(fieldLabel).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                TextField(fieldLabel, text: $name).textFieldStyle(.roundedBorder)
                    .controlSize(.large).focused($focused)
                    .accessibilityIdentifier(fieldIdentifier)
                    .onSubmit { if valid { onCommit() } }
            }
            Divider()
            HStack {
                Spacer()
                Button(language.text("Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Button(actionTitle, action: onCommit).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).disabled(!valid)
            }
        }
        .padding(22)
        .frame(width: 420)
        .leafspanTransientPanelSurface()
        .padding(1)
        .onAppear { focused = true }
    }
}

struct LeafspanTransientPanelSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                colorScheme == .dark
                    ? Color(nsColor: .windowBackgroundColor)
                    : Color.white.opacity(0.98),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func leafspanTransientPanelSurface(cornerRadius: CGFloat = 16) -> some View {
        modifier(LeafspanTransientPanelSurface(cornerRadius: cornerRadius))
    }
}
