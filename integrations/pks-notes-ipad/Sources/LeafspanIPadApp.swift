import CoreSpotlight
import LeafspanShared
import SwiftUI
import UIKit

@main
struct LeafspanIPadApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var workspace = IPadWorkspaceCoordinator()
    @StateObject private var platform = IPadPlatformServices()
    @StateObject private var foundation = IPadWorkspaceFoundationState()
    @StateObject private var appearance = IPadAppearanceStore()
    @StateObject private var appLock = IPadAppLockController()
    @StateObject private var spotlight = IPadCoreSpotlightIndexer()
    @StateObject private var purchases = LeafspanProPurchases(
        isLocalQA: ProcessInfo.processInfo.arguments.contains("-LEAFSPAN_UITEST_WORKSPACE")
            && !ProcessInfo.processInfo.arguments.contains("-LEAFSPAN_UITEST_FREE_TIER")
    )

    init() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-LEAFSPAN_UITEST_WORKSPACE")
            && !args.contains("-LEAFSPAN_UITEST_KEEP_ANIMATIONS") {
            UIView.setAnimationsEnabled(false)
        }
    }

    var body: some Scene {
        WindowGroup(id: "workspace") {
            LeafspanIPadRootView()
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(foundation)
                .environmentObject(appearance)
                .environmentObject(appLock)
                .environmentObject(spotlight)
                .environmentObject(purchases)
                .tint(appearance.theme.accent)
                .overlay {
                    IPadAppLockOverlayView()
                        .environmentObject(appLock)
                        .environmentObject(appearance)
                }
                .task {
                    LeafspanResourceGovernor.shared.start()
                    await spotlight.syncDocuments(
                        workspace.flattenedOpenableDocuments,
                        workspaceRoot: workspace.root,
                        appLockEnabled: appLock.isEnabled,
                        lockedNotePaths: appLock.lockedNotePaths
                    )
                    await purchases.start()
                }
                .onChange(of: workspace.libraryRevision) { _, _ in
                    Task {
                        await spotlight.syncDocuments(
                            workspace.flattenedOpenableDocuments,
                            workspaceRoot: workspace.root,
                            appLockEnabled: appLock.isEnabled,
                            lockedNotePaths: appLock.lockedNotePaths
                        )
                    }
                }
                .onChange(of: appLock.isEnabled) { _, _ in
                    Task {
                        await spotlight.syncDocuments(
                            workspace.flattenedOpenableDocuments,
                            workspaceRoot: workspace.root,
                            appLockEnabled: appLock.isEnabled,
                            lockedNotePaths: appLock.lockedNotePaths
                        )
                    }
                }
                .onChange(of: appLock.lockedNotePaths) { _, _ in
                    if !workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        workspace.updateSearch(workspace.searchQuery)
                    }
                    Task {
                        await spotlight.syncDocuments(
                            workspace.flattenedOpenableDocuments,
                            workspaceRoot: workspace.root,
                            appLockEnabled: appLock.isEnabled,
                            lockedNotePaths: appLock.lockedNotePaths
                        )
                    }
                }
                .onChange(of: appLock.unlockedNotePaths) { _, _ in
                    if !workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        workspace.updateSearch(workspace.searchQuery)
                    }
                }
                .onChange(of: spotlight.isIndexingEnabled) { _, _ in
                    Task {
                        await spotlight.syncDocuments(
                            workspace.flattenedOpenableDocuments,
                            workspaceRoot: workspace.root,
                            appLockEnabled: appLock.isEnabled,
                            lockedNotePaths: appLock.lockedNotePaths
                        )
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentLocationDidChange)) { notification in
                    guard let oldURL = notification.userInfo?["oldURL"] as? URL else { return }
                    let newURL = notification.userInfo?["newURL"] as? URL
                    appLock.reconcileLocationChange(from: oldURL, to: newURL)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let url = IPadSpotlightIdentifierCodec.documentURL(from: activity) else { return }
                    workspace.selectDocument(at: url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    LeafspanResourceGovernor.shared.setBackgrounded(newPhase == .background)
                    appLock.handleScenePhase(newPhase)
                    if newPhase == .active {
                        workspace.drainWidgetOutboxIfNeeded()
                        workspace.drainShareInboxIfNeeded()
                    }
                }
                .onOpenURL { url in
                    if let action = LeafspanDeepLink.parse(url) {
                        platform.pendingDeepLinkAction = action
                    }
                }
        }
        .commands {
            LeafspanIPadCommands(platform: platform, appearance: appearance)
        }

        WindowGroup(id: "document-window", for: URL.self) { $documentURL in
            LeafspanIPadRootView(initialDocumentURL: documentURL)
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(foundation)
                .environmentObject(appearance)
                .environmentObject(appLock)
                .environmentObject(spotlight)
                .environmentObject(purchases)
                .tint(appearance.theme.accent)
                .overlay {
                    IPadAppLockOverlayView()
                        .environmentObject(appLock)
                        .environmentObject(appearance)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let url = IPadSpotlightIdentifierCodec.documentURL(from: activity) else { return }
                    workspace.selectDocument(at: url)
                }
                .task {
                    LeafspanResourceGovernor.shared.start()
                    await purchases.start()
                }
        }
    }
}
