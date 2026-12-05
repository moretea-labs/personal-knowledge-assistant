import SwiftUI
import UIKit

@MainActor
final class IPadPlatformServices: ObservableObject {
    @Published var isWorkspacePickerPresented = false
    @Published var isQuickOpenPresented = false
    @Published var isNewNoteRequested = false
    @Published var isDocumentImporterPresented = false
    @Published var shareRequest: IPadShareRequest?

    func requestWorkspacePicker() {
        isWorkspacePickerPresented = true
    }

    func requestQuickOpen() {
        isQuickOpenPresented = true
    }

    func requestNewNote() {
        isNewNoteRequested = true
    }

    func requestDocumentImporter() {
        isDocumentImporterPresented = true
    }

    func copyText(_ value: String) {
        UIPasteboard.general.string = value
    }

    func copyImage(_ image: UIImage) {
        UIPasteboard.general.image = image
    }

    func share(url: URL) {
        shareRequest = IPadShareRequest(items: [url])
    }
}

struct IPadShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct IPadActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(
        context: Context
    ) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}

struct IPadDocumentCommandActions {
    let canSave: Bool
    let save: () -> Void
    let toggleEditing: () -> Void
    let toggleSplit: () -> Void
    let toggleMindMap: () -> Void
}

private struct IPadDocumentCommandActionsKey: FocusedValueKey {
    typealias Value = IPadDocumentCommandActions
}

extension FocusedValues {
    var leafspanDocumentCommands: IPadDocumentCommandActions? {
        get { self[IPadDocumentCommandActionsKey.self] }
        set { self[IPadDocumentCommandActionsKey.self] = newValue }
    }
}

struct LeafspanIPadCommands: Commands {
    @ObservedObject var platform: IPadPlatformServices
    @FocusedValue(\.leafspanDocumentCommands)
    private var documentCommands

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(String(localized: "New Note")) {
                platform.requestNewNote()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(String(localized: "Open Workspace…")) {
                platform.requestWorkspacePicker()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button(String(localized: "Quick Open")) {
                platform.requestQuickOpen()
            }
            .keyboardShortcut("k", modifiers: .command)
        }

        CommandGroup(replacing: .saveItem) {
            Button(String(localized: "Save")) {
                documentCommands?.save()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(documentCommands?.canSave != true)
        }

        CommandMenu(String(localized: "Document")) {
            Button(String(localized: "Edit / Read")) {
                documentCommands?.toggleEditing()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Split / Read")) {
                documentCommands?.toggleSplit()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(documentCommands == nil)

            Button(String(localized: "Mind Map / Read")) {
                documentCommands?.toggleMindMap()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(documentCommands == nil)
        }
    }
}
