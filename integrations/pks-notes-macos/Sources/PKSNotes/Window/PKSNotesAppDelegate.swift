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
    private final class WeakSecondarySession {
        weak var session: DocumentSession?
        init(_ session: DocumentSession) {
            self.session = session
        }
    }

    weak var notesModel: NotesModel?
    var openMainWindowAction: (() -> Void)?
    private var markdownKeyMonitor: Any?
    private var secondarySessions: [ObjectIdentifier: WeakSecondarySession] = [:]

    func registerSecondarySession(_ session: DocumentSession?, for ownerKey: ObjectIdentifier) {
        if let session {
            secondarySessions[ownerKey] = WeakSecondarySession(session)
        } else {
            secondarySessions.removeValue(forKey: ownerKey)
        }
    }

    func activeSecondarySessions() -> [DocumentSession] {
        var staleKeys: [ObjectIdentifier] = []
        var active: [DocumentSession] = []
        for (key, box) in secondarySessions {
            if let session = box.session {
                active.append(session)
            } else {
                staleKeys.append(key)
            }
        }
        for key in staleKeys {
            secondarySessions.removeValue(forKey: key)
        }
        return active
    }

    func confirmApplicationTermination(decision: NotesModel.UnsavedNoteDecision? = nil) -> Bool {
        DualPaneCloseGuard.confirmClosing(
            model: notesModel,
            secondarySessions: activeSecondarySessions(),
            decision: decision
        )
    }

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
        return confirmApplicationTermination() ? .terminateNow : .terminateCancel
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
