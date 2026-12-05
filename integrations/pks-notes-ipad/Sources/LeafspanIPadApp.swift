import SwiftUI

@main
struct LeafspanIPadApp: App {
    @StateObject private var workspace = IPadWorkspaceCoordinator()
    @StateObject private var platform = IPadPlatformServices()
    @StateObject private var foundation = IPadWorkspaceFoundationState()
    @StateObject private var appearance = IPadAppearanceStore()

    var body: some Scene {
        WindowGroup {
            LeafspanIPadRootView()
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(foundation)
                .environmentObject(appearance)
                .tint(appearance.theme.accent)
        }
        .commands {
            LeafspanIPadCommands(platform: platform)
        }
    }
}
