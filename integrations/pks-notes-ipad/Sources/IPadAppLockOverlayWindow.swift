import LeafspanShared
import SwiftUI
import UIKit

enum IPadAppLockOverlayMode: Equatable {
    case hidden
    case privacyShield
    case locked
}

enum IPadAppLockOverlayWindowPolicy {
    static var overlayWindowLevel: UIWindow.Level {
        .alert + 1
    }

    static func overlayMode(isLocked: Bool, isPrivacyShieldVisible: Bool) -> IPadAppLockOverlayMode {
        if isLocked {
            return .locked
        }
        if isPrivacyShieldVisible {
            return .privacyShield
        }
        return .hidden
    }

    static func shouldPresentOverlayWindow(for mode: IPadAppLockOverlayMode) -> Bool {
        mode != .hidden
    }

    static func shouldBecomeKeyWindow(for mode: IPadAppLockOverlayMode) -> Bool {
        mode == .locked
    }

    static func canReuseOverlayWindow(existingScene: UIWindowScene?, hostScene: UIWindowScene?) -> Bool {
        guard let existingScene, let hostScene else { return false }
        return existingScene === hostScene
    }
}

struct IPadAppLockWindowModifier: ViewModifier {
    @ObservedObject var appLock: IPadAppLockController
    @ObservedObject var appearance: IPadAppearanceStore
    @State private var isWindowOverlayAttached = false

    private var overlayMode: IPadAppLockOverlayMode {
        IPadAppLockOverlayWindowPolicy.overlayMode(
            isLocked: appLock.isLocked,
            isPrivacyShieldVisible: appLock.isPrivacyShieldVisible
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                IPadAppLockWindowHost(
                    mode: overlayMode,
                    appLock: appLock,
                    appearance: appearance,
                    onAttachmentChange: { attached in
                        if isWindowOverlayAttached != attached {
                            isWindowOverlayAttached = attached
                        }
                    }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .overlay {
                if !isWindowOverlayAttached && overlayMode != .hidden {
                    IPadAppLockOverlayView()
                        .environmentObject(appLock)
                        .environmentObject(appearance)
                }
            }
    }
}

private struct IPadAppLockOverlayWindowRootView: View {
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        IPadAppLockOverlayView()
            .environmentObject(appLock)
            .environmentObject(appearance)
            .tint(appearance.theme.accent)
            .preferredColorScheme(appearance.preferredColorScheme)
    }
}

private struct IPadAppLockWindowHost: UIViewRepresentable {
    let mode: IPadAppLockOverlayMode
    let appLock: IPadAppLockController
    let appearance: IPadAppearanceStore
    let onAttachmentChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(appLock: appLock, appearance: appearance)
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        let coordinator = context.coordinator
        coordinator.onAttachmentChange = onAttachmentChange
        view.onWindowChange = { [weak coordinator] window in
            coordinator?.handleHostWindowChange(window)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onAttachmentChange = onAttachmentChange
        coordinator.update(
            mode: mode,
            appLock: appLock,
            appearance: appearance,
            hostWindow: uiView.window
        )
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        uiView.onWindowChange = nil
        coordinator.tearDown()
    }

    final class AnchorView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            isHidden = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator {
        private var latestMode: IPadAppLockOverlayMode = .hidden
        private var latestAppLock: IPadAppLockController
        private var latestAppearance: IPadAppearanceStore
        private weak var hostWindow: UIWindow?
        private var overlayWindow: UIWindow?
        private var hostingController: UIHostingController<AnyView>?
        private var lastNotifiedAttached: Bool?
        private var attachmentTask: Task<Void, Never>?
        var onAttachmentChange: ((Bool) -> Void)?

        init(appLock: IPadAppLockController, appearance: IPadAppearanceStore) {
            self.latestAppLock = appLock
            self.latestAppearance = appearance
        }

        func handleHostWindowChange(_ window: UIWindow?) {
            hostWindow = window
            applyOverlay()
            scheduleAttachmentNotification(attached: window?.windowScene != nil)
        }

        func update(
            mode: IPadAppLockOverlayMode,
            appLock: IPadAppLockController,
            appearance: IPadAppearanceStore,
            hostWindow: UIWindow?
        ) {
            latestMode = mode
            latestAppLock = appLock
            latestAppearance = appearance
            if let hostWindow {
                self.hostWindow = hostWindow
            }
            applyOverlay()
            scheduleAttachmentNotification(attached: (hostWindow ?? self.hostWindow)?.windowScene != nil)
        }

        func tearDown() {
            attachmentTask?.cancel()
            attachmentTask = nil
            if let win = overlayWindow {
                let wasKey = win.isKeyWindow
                win.isHidden = true
                if wasKey {
                    restoreKeyWindow(excluding: win)
                }
                win.rootViewController = nil
            }
            overlayWindow = nil
            hostingController = nil
            lastNotifiedAttached = nil
        }

        private func scheduleAttachmentNotification(attached: Bool) {
            guard lastNotifiedAttached != attached else { return }
            lastNotifiedAttached = attached
            attachmentTask?.cancel()
            attachmentTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self else { return }
                self.onAttachmentChange?(attached)
            }
        }

        private func applyOverlay() {
            guard IPadAppLockOverlayWindowPolicy.shouldPresentOverlayWindow(for: latestMode) else {
                hideOverlayWindowIfNeeded()
                return
            }
            guard let scene = hostWindow?.windowScene else {
                hideOverlayWindowIfNeeded()
                return
            }

            let window = ensureOverlayWindow(for: scene)
            window.isUserInteractionEnabled = true
            if IPadAppLockOverlayWindowPolicy.shouldBecomeKeyWindow(for: latestMode) {
                if window.isHidden || !window.isKeyWindow {
                    window.makeKeyAndVisible()
                }
            } else if window.isHidden {
                window.isHidden = false
            }
        }

        private func ensureOverlayWindow(for scene: UIWindowScene) -> UIWindow {
            if let existing = overlayWindow,
               IPadAppLockOverlayWindowPolicy.canReuseOverlayWindow(
                existingScene: existing.windowScene,
                hostScene: scene
               ) {
                return existing
            }
            tearDownOverlayWindowOnly()
            let window = UIWindow(windowScene: scene)
            window.windowLevel = IPadAppLockOverlayWindowPolicy.overlayWindowLevel
            window.backgroundColor = .clear
            let rootView = AnyView(
                IPadAppLockOverlayWindowRootView()
                    .environmentObject(latestAppLock)
                    .environmentObject(latestAppearance)
            )
            let hosting = UIHostingController(rootView: rootView)
            hosting.view.backgroundColor = .clear
            window.rootViewController = hosting
            overlayWindow = window
            hostingController = hosting
            return window
        }

        private func tearDownOverlayWindowOnly() {
            if let win = overlayWindow {
                let wasKey = win.isKeyWindow
                win.isHidden = true
                if wasKey {
                    restoreKeyWindow(excluding: win)
                }
                win.rootViewController = nil
            }
            overlayWindow = nil
            hostingController = nil
        }

        private func hideOverlayWindowIfNeeded() {
            guard let window = overlayWindow, !window.isHidden else { return }
            let wasKey = window.isKeyWindow
            window.isHidden = true
            if wasKey {
                restoreKeyWindow(excluding: window)
            }
        }

        private func restoreKeyWindow(excluding excludedWindow: UIWindow) {
            if let hostWindow, hostWindow !== excludedWindow, !hostWindow.isHidden {
                hostWindow.makeKey()
                return
            }
            if let fallback = excludedWindow.windowScene?.windows.first(where: {
                $0 !== excludedWindow && !$0.isHidden && $0.windowLevel == .normal
            }) {
                fallback.makeKey()
            }
        }
    }
}

struct IPadAppLockOverlayView: View {
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        if appLock.isPrivacyShieldVisible || appLock.isLocked {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea()

                appearance.theme.surface.opacity(appLock.isLocked ? 0.55 : 0.3)
                    .ignoresSafeArea()

                if appLock.isLocked {
                    VStack(spacing: 20) {
                        Image(systemName: appLock.biometryKind.systemImage)
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(appearance.theme.accent)
                            .padding(.bottom, 4)

                        Text(String(localized: "Leafspan is Locked"))
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)

                        if let errorMessage = appLock.lastErrorMessage, !errorMessage.isEmpty {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 300)
                        }

                        Button {
                            Task {
                                await appLock.unlock()
                            }
                        } label: {
                            Label(
                                String(format: String(localized: "Unlock with %@"), appLock.biometryKind.displayName),
                                systemImage: appLock.biometryKind.systemImage
                            )
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appearance.theme.accent)
                        .disabled(appLock.isAuthenticating)
                        .accessibilityIdentifier("leafspan.appLock.unlockButton")
                    }
                    .padding(32)
                } else {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(appearance.theme.accent.opacity(0.65))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(appLock.isLocked ? "leafspan.appLock.lockedOverlay" : "leafspan.appLock.privacyShield")
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.16), value: appLock.isPrivacyShieldVisible)
            .animation(.easeInOut(duration: 0.16), value: appLock.isLocked)
        }
    }
}

struct IPadLockedNoteGateView: View {
    let document: LeafspanDocument
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(appearance.theme.accent.opacity(0.12))
                    .frame(width: 78, height: 78)
                Image(systemName: "lock.fill")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(appearance.theme.accent)
            }

            VStack(spacing: 6) {
                Text(String(localized: "This Note is Locked"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                Text(document.name)
                    .font(.subheadline)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            if let errorMessage = appLock.lastErrorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            Button {
                Task {
                    await appLock.unlockNote(at: document.url, title: document.name)
                }
            } label: {
                Label(
                    String(format: String(localized: "Unlock with %@"), appLock.biometryKind.displayName),
                    systemImage: appLock.biometryKind.systemImage
                )
                .font(.headline)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.theme.accent)
            .disabled(appLock.isAuthenticating)
            .accessibilityIdentifier("leafspan.noteLock.unlockButton")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas)
        .accessibilityIdentifier("leafspan.noteLock.gateOverlay")
    }
}
