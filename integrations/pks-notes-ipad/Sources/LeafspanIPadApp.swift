import SwiftUI

@main
struct LeafspanIPadApp: App {
    @StateObject private var workspace = IPadWorkspaceCoordinator()

    var body: some Scene {
        WindowGroup {
            LeafspanIPadRootView()
                .environmentObject(workspace)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(String(localized: "Open Workspace…")) {
                    NotificationCenter.default.post(name: .leafspanOpenWorkspace, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}

extension Notification.Name {
    static let leafspanOpenWorkspace = Notification.Name("leafspan.ipad.open-workspace")
}
