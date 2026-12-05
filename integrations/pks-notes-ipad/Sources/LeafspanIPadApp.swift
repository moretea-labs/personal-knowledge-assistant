import SwiftUI

@main
struct LeafspanIPadApp: App {
    @StateObject private var workspace = IPadWorkspaceCoordinator()
    @StateObject private var platform = IPadPlatformServices()

    var body: some Scene {
        WindowGroup {
            LeafspanIPadRootView()
                .environmentObject(workspace)
                .environmentObject(platform)
        }
        .commands {
            LeafspanIPadCommands(platform: platform)
        }
    }
}
