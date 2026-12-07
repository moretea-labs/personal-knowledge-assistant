import LeafspanShared
import SwiftUI

@main
struct LeafspanIPadApp: App {
    @StateObject private var workspace = IPadWorkspaceCoordinator()
    @StateObject private var platform = IPadPlatformServices()
    @StateObject private var foundation = IPadWorkspaceFoundationState()
    @StateObject private var appearance = IPadAppearanceStore()
    @StateObject private var purchases = LeafspanProPurchases(
        isLocalQA: ProcessInfo.processInfo.arguments.contains("-LEAFSPAN_UITEST_WORKSPACE")
    )

    var body: some Scene {
        WindowGroup {
            LeafspanIPadRootView()
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(foundation)
                .environmentObject(appearance)
                .environmentObject(purchases)
                .tint(appearance.theme.accent)
                .task {
                    await purchases.start()
                }
        }
        .commands {
            LeafspanIPadCommands(platform: platform)
        }
    }
}
