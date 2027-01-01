import SwiftUI

/// App-level Edit menu commands for reversing workspace file operations
/// (rename, move, trash) without intercepting AppKit's text-editor `Cmd+Z`.
struct WorkspaceFileUndoCommands: Commands {
    @ObservedObject var undoManager: WorkspaceFileOperationUndoManager
    let model: NotesModel
    let language: AppLanguage

    var body: some Commands {
        CommandGroup(after: .undoRedo) {
            Divider()
            Button(undoManager.undoMenuTitle(language: language)) {
                Task { @MainActor in
                    _ = await undoManager.undo(on: model, language: language)
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(!undoManager.canUndo)

            Button(undoManager.redoMenuTitle(language: language)) {
                Task { @MainActor in
                    _ = await undoManager.redo(on: model, language: language)
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .option, .shift])
            .disabled(!undoManager.canRedo)
        }
    }
}

/// Non-blocking floating toast shown briefly after rename, move, or trash
/// operations so accidental workspace changes are one click from reversal.
struct WorkspaceUndoToastOverlay: View {
    @ObservedObject var undoManager: WorkspaceFileOperationUndoManager
    let model: NotesModel
    let theme: NotesTheme
    let language: AppLanguage
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let toast = undoManager.toast {
                HStack(spacing: 10) {
                    Image(systemName: toast.iconName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(toast.message)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(toast.actionLabel) {
                        Task { @MainActor in
                            switch toast.actionKind {
                            case .undo:
                                _ = await undoManager.undo(on: model, language: language)
                            case .redo:
                                _ = await undoManager.redo(on: model, language: language)
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(undoManager.isExecuting)
                    .accessibilityIdentifier("pks-file-undo-toast-action")

                    Button {
                        undoManager.dismissToast()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(language.text("Dismiss"))
                    .accessibilityLabel(language.text("Dismiss"))
                    .accessibilityIdentifier("pks-file-undo-toast-dismiss")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(theme.chromeToolbarSurface(for: colorScheme))
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.12),
                            radius: 10,
                            y: 4
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09),
                            lineWidth: 0.75
                        )
                )
                .padding(.bottom, model.message == nil ? 16 : 52)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pks-file-undo-toast")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: undoManager.toast?.id)
    }
}
