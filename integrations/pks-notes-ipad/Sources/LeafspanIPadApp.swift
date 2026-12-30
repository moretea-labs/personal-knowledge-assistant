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
                .modifier(IPadAppLockWindowModifier(appLock: appLock, appearance: appearance))
                .task {
                    LeafspanResourceGovernor.shared.start()
                    syncThumbnailCacheLockState()
                    await syncSpotlightIndex()
                    await purchases.start()
                }
                .onChange(of: workspace.libraryRevision) { _, _ in
                    Task { await syncSpotlightIndex() }
                }
                .onChange(of: workspace.hasCompletedFullScan) { _, completed in
                    if completed {
                        Task { await syncSpotlightIndex() }
                    }
                }
                .onChange(of: appLock.isEnabled) { _, _ in
                    workspace.syncWidgetShortNotesSnapshot()
                    workspace.syncShareFoldersSnapshot()
                    Task { await syncSpotlightIndex() }
                }
                .onChange(of: appLock.lockedNotePaths) { _, _ in
                    syncThumbnailCacheLockState()
                    workspace.reconcileContentProtectionChange()
                    workspace.syncWidgetShortNotesSnapshot()
                    workspace.syncShareFoldersSnapshot()
                    Task { await syncSpotlightIndex() }
                }
                .onChange(of: appLock.unlockedNotePaths) { _, _ in
                    syncThumbnailCacheLockState()
                    workspace.reconcileContentProtectionChange()
                }
                .onChange(of: spotlight.isIndexingEnabled) { _, _ in
                    Task { await syncSpotlightIndex() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentLocationDidChange)) { notification in
                    guard let oldURL = notification.userInfo?["oldURL"] as? URL else { return }
                    let newURL = notification.userInfo?["newURL"] as? URL
                    appLock.reconcileLocationChange(from: oldURL, to: newURL)
                }
                .onReceive(NotificationCenter.default.publisher(for: .leafspanInkPackageDidSave)) { notification in
                    guard let url = notification.object as? URL else { return }
                    spotlight.markDocumentContentUpdated(at: url)
                    Task { await syncSpotlightIndex() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .leafspanMarkdownDidSave)) { notification in
                    guard let url = notification.object as? URL else { return }
                    spotlight.markDocumentContentUpdated(at: url)
                    Task { await syncSpotlightIndex() }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let url = IPadSpotlightIdentifierCodec.documentURL(from: activity) else { return }
                    platform.requestOpenSpotlightDocument(at: url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    LeafspanResourceGovernor.shared.setBackgrounded(newPhase == .background)
                    appLock.handleScenePhase(newPhase)
                    if newPhase == .active {
                        workspace.drainWidgetOutboxIfNeeded()
                        workspace.drainShareInboxIfNeeded()
                        if spotlight.hasPendingIndexClear {
                            Task { await syncSpotlightIndex() }
                        }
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
                .modifier(IPadAppLockWindowModifier(appLock: appLock, appearance: appearance))
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let url = IPadSpotlightIdentifierCodec.documentURL(from: activity) else { return }
                    platform.requestOpenSpotlightDocument(at: url)
                }
                .task {
                    LeafspanResourceGovernor.shared.start()
                    syncThumbnailCacheLockState()
                    await purchases.start()
                }
        }
    }

    @MainActor
    private func syncThumbnailCacheLockState() {
        IPadShelfThumbnailCache.shared.updateLockState(
            lockedPaths: appLock.lockedNotePaths,
            unlockedPaths: appLock.unlockedNotePaths
        )
    }

    @MainActor
    private func syncSpotlightIndex() async {
        await spotlight.syncDocuments(
            workspace.flattenedOpenableDocuments,
            workspaceRoot: workspace.root,
            appLockEnabled: appLock.isEnabled,
            lockedNotePaths: appLock.lockedNotePaths,
            isFullScanComplete: workspace.hasCompletedFullScan
        )
    }
}
