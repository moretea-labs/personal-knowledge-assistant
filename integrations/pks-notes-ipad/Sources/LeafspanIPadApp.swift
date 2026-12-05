import SwiftUI

@main
struct LeafspanIPadApp: App {
    @StateObject private var workspace = IPadWorkspaceCoordinator()
    @StateObject private var platform = IPadPlatformServices()
    @StateObject private var foundation = IPadWorkspaceFoundationState()

    var body: some Scene {
        WindowGroup {
            LeafspanIPadRootView()
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(foundation)
        }
        .commands {
            LeafspanIPadCommands(platform: platform)
        }
    }
}
