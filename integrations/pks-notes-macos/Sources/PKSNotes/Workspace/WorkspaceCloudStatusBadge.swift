import Foundation
import LeafspanShared
import SwiftUI

/// Observes the active macOS document's cloud/File Provider state via
/// `LeafspanCloudFileInspector` and live `NSFilePresenter` notifications.
@MainActor
final class WorkspaceCloudStatusObserver: ObservableObject {
    @Published private(set) var status: LeafspanCloudFileStatus = .local
    @Published private(set) var hasRemoteChange = false

    private var observedURL: URL?
    private var presenter: LeafspanDocumentFilePresenter?
    private var inspectTask: Task<Void, Never>?

    deinit {
        presenter?.stop()
        inspectTask?.cancel()
    }

    func observe(_ url: URL?) {
        let normalized = url?.standardizedFileURL
        guard normalized != observedURL else { return }
        observedURL = normalized
        hasRemoteChange = false
        presenter?.stop()
        presenter = nil
        inspectTask?.cancel()

        guard let target = normalized else {
            status = .local
            return
        }

        inspectTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.status(for: target)
            }.value
            guard !Task.isCancelled, let self, self.observedURL == target else { return }
            self.status = detected

            if detected != .local {
                let filePresenter = LeafspanDocumentFilePresenter(url: target) { [weak self] event in
                    Task { @MainActor [weak self] in
                        guard let self, self.observedURL == target else { return }
                        switch event {
                        case .didChange:
                            self.hasRemoteChange = true
                            self.refreshStatus(for: target)
                        case .didGainConflictVersion, .didLoseConflictVersion, .didResolveConflictVersion:
                            self.refreshStatus(for: target)
                        case .didMove(_, let newURL):
                            self.observedURL = newURL
                            self.refreshStatus(for: newURL)
                        case .willDelete:
                            self.status = .permissionRevoked
                        }
                    }
                }
                self.presenter = filePresenter
                filePresenter.start()
            }
        }
    }

    private func refreshStatus(for url: URL) {
        inspectTask?.cancel()
        inspectTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                LeafspanCloudFileInspector.status(for: url)
            }.value
            guard !Task.isCancelled, let self, self.observedURL == url else { return }
            self.status = detected
        }
    }
}

/// Compact toolbar status icon for cloud-backed documents. Stays invisible for
/// local APFS files so the titlebar remains uncluttered.
struct WorkspaceCloudStatusBadgeView: View {
    let url: URL?
    let language: AppLanguage

    @StateObject private var observer = WorkspaceCloudStatusObserver()

    var body: some View {
        Group {
            if let badge = descriptor(for: observer.status) {
                Image(systemName: badge.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(badge.color)
                    .help(badge.tooltip)
                    .accessibilityLabel(badge.tooltip)
                    .accessibilityIdentifier("pks-cloud-status-badge")
            } else {
                Color.clear
            }
        }
        .onAppear { observer.observe(url) }
        .onChange(of: url) { _, newURL in
            observer.observe(newURL)
        }
    }

    private struct BadgeDescriptor {
        let symbol: String
        let color: Color
        let tooltip: String
    }

    private func descriptor(for status: LeafspanCloudFileStatus) -> BadgeDescriptor? {
        let zh = language.resolved == .simplifiedChinese
        switch status {
        case .local:
            return nil
        case .downloaded:
            return BadgeDescriptor(
                symbol: observer.hasRemoteChange ? "icloud.and.arrow.down" : "icloud",
                color: observer.hasRemoteChange ? .accentColor : .secondary,
                tooltip: observer.hasRemoteChange
                    ? (zh ? "检测到云端更新" : "Cloud update detected")
                    : (zh ? "云盘已同步" : "Cloud synced")
            )
        case .metadataOnly:
            return BadgeDescriptor(
                symbol: "icloud.and.arrow.down",
                color: .orange,
                tooltip: zh ? "云端占位文件（尚未下载到本地）" : "Cloud placeholder (not downloaded locally)"
            )
        case .downloading:
            return BadgeDescriptor(
                symbol: "arrow.triangle.2.circlepath.icloud",
                color: .accentColor,
                tooltip: zh ? "正在从云端下载…" : "Downloading from cloud…"
            )
        case .conflict(let count):
            return BadgeDescriptor(
                symbol: "exclamationmark.icloud",
                color: .red,
                tooltip: zh ? "检测到 \(count) 个云端冲突版本" : "\(count) unresolved cloud conflict(s)"
            )
        case .permissionRevoked:
            return BadgeDescriptor(
                symbol: "lock.icloud",
                color: .red,
                tooltip: zh ? "云盘目录访问权限失效，请重新选择目录" : "Cloud folder permission needed"
            )
        case .providerSyncUnknown:
            return BadgeDescriptor(
                symbol: "externaldrive.badge.icloud",
                color: .secondary,
                tooltip: zh ? "已本地保存（由第三方云盘后台同步）" : "Saved locally (synced by third-party cloud provider)"
            )
        }
    }
}
