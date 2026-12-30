import LeafspanShared
import SwiftUI

enum IPadRootPromptValidation {
    static func canConfirmRename(_ raw: String, document: LeafspanDocument) -> Bool {
        LeafspanWorkspacePathUtilities.sanitizedRenameFilename(
            raw,
            originalFilename: document.url.lastPathComponent,
            isFolder: document.kind == .folder
        ) != nil
    }
}

struct IPadTextPromptSheet: View {
    let title: String
    let placeholder: String
    let confirmTitle: String
    let validateInput: (String) -> Bool
    let onConfirm: (String) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var text: String
    @FocusState private var isFieldFocused: Bool

    private var canSubmit: Bool {
        validateInput(text)
    }

    init(
        title: String,
        placeholder: String,
        confirmTitle: String,
        initialValue: String,
        validateInput: @escaping (String) -> Bool = { _ in true },
        onConfirm: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.placeholder = placeholder
        self.confirmTitle = confirmTitle
        self.validateInput = validateInput
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _text = State(initialValue: initialValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(placeholder, text: $text)
                        .focused($isFieldFocused)
                        .accessibilityIdentifier("leafspan.prompt.textField")
                        .submitLabel(.done)
                        .onSubmit {
                            if canSubmit {
                                onConfirm(text)
                            }
                        }
                }
            }
            .scrollContentBackground(.hidden)
            .background(appearance.theme.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                isFieldFocused = true
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) { onConfirm(text) }
                        .fontWeight(.semibold)
                        .disabled(!canSubmit)
                        .accessibilityIdentifier("leafspan.prompt.confirm")
                }
            }
        }
    }
}

struct IPadWorkspaceRestoringView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(appearance.theme.accent)
            ProgressView()
                .controlSize(.regular)
                .tint(appearance.theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas.ignoresSafeArea())
    }
}

struct IPadWelcomeStudioView: View {
    let onOpenWorkspace: () -> Void
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(appearance.theme.surface)
                    .frame(width: 92, height: 92)
                    .rotationEffect(.degrees(-7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                    )

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(appearance.theme.canvas)
                    .frame(width: 92, height: 92)
                    .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                    )

                Image(systemName: "leaf.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(appearance.theme.accent)
            }

            VStack(spacing: 10) {
                Text("Leafspan")
                    .font(.system(size: 34, weight: .bold, design: appearance.fontStyle.fontDesign))
                    .tracking(-0.5)
                    .foregroundStyle(appearance.theme.ink)

                Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
                    .font(.body)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            Button(action: onOpenWorkspace) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 16, weight: .semibold))
                    Text(String(localized: "Open Workspace…"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 13)
                .background(
                    Capsule(style: .continuous)
                        .fill(appearance.theme.accent)
                        .shadow(color: appearance.theme.accent.opacity(0.28), radius: 10, y: 4)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            Spacer()
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas)
    }
}
