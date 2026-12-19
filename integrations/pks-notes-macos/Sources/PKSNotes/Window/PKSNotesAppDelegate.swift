import AppKit
import SwiftUI

enum LeafspanMainWindowID {
    static let main = "leafspan-main"
}

enum LeafspanMainWindowReopenPolicy {
    static func shouldOpenNewWindow(hasActiveMainWindow: Bool) -> Bool {
        !hasActiveMainWindow
    }
}

@MainActor
final class PKSNotesAppDelegate: NSObject, NSApplicationDelegate {
    weak var notesModel: NotesModel?
    var openMainWindowAction: (() -> Void)?
    private var markdownKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        GlobalSearchController.shared.install()
        VoiceGlobalHotKeyRegistrar.shared.install()
        markdownKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if MarkdownSlashCommandHandler.handleKeyDown(event, model: self?.notesModel) { return nil }
            if MarkdownNativeCommand.handleSmartEditingKey(event) { return nil }
            guard let command = MarkdownShortcut.command(for: event),
                  MarkdownNativeCommand.perform(command) else { return event }
            return nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        VoiceGlobalHotKeyRegistrar.shared.uninstall()
        VoiceQuickCapturePanelPresenter.dismiss()
        if let markdownKeyMonitor {
            NSEvent.removeMonitor(markdownKeyMonitor)
            self.markdownKeyMonitor = nil
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = notesModel else { return .terminateNow }
        return model.confirmClosingNote() ? .terminateNow : .terminateCancel
    }

    @discardableResult
    func showMainWindow(fallbackOpenWindow: (() -> Void)? = nil) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if let window = existingMainWindow() {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            return true
        }
        if LeafspanMainWindowReopenPolicy.shouldOpenNewWindow(hasActiveMainWindow: false),
           let opener = fallbackOpenWindow ?? openMainWindowAction {
            opener()
            return true
        }
        return false
    }

    private func existingMainWindow() -> NSWindow? {
        NSApp.windows.first { window in
            guard window.canBecomeMain, !(window is NSPanel) else { return false }
            guard window.isVisible || window.isMiniaturized else { return false }
            if let identifier = window.identifier?.rawValue,
               identifier.contains("Settings") {
                return false
            }
            return true
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if showMainWindow() {
            return false
        }
        return !flag
    }
}
