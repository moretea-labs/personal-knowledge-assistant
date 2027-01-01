import LeafspanShared
import SwiftUI
import UIKit

struct IPadLiveImageThumbnailView: View {
    let alt: String
    let path: String
    let workspaceRoot: URL?
    let currentNoteURL: URL?
    let theme: IPadActiveTheme

    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var localImage: UIImage?
    @State private var remoteURL: URL?
    @State private var isLockedImage = false
    @State private var isLoading = false
    @State private var privacyRevision = 0

    private var loadKey: String {
        "\(path)|\(currentNoteURL?.standardizedFileURL.path ?? "")|\(workspaceRoot?.standardizedFileURL.path ?? "")#\(privacyRevision)"
    }

    var body: some View {
        Group {
            if let localImage {
                Image(uiImage: localImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if let remoteURL {
                AsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    case .failure:
                        missingPlaceholder
                    default:
                        ProgressView()
                    }
                }
            } else if isLockedImage {
                lockedPlaceholder
            } else if isLoading {
                ProgressView()
            } else {
                missingPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            privacyRevision &+= 1
        }
        .task(id: loadKey) {
            localImage = nil
            remoteURL = nil
            isLockedImage = false
            isLoading = true
            let targetPath = path
            let note = currentNoteURL
            let root = workspaceRoot
            let protectedPaths = appLock.contentProtectedNotePaths
            let outcome = await Task.detached(priority: .utility) {
                IPadLocalImageResolver.loadImageRespectingPrivacy(
                    path: targetPath,
                    noteURL: note,
                    workspaceRoot: root,
                    protectedPaths: protectedPaths,
                    maxPixelSize: 1_600
                )
            }.value
            guard !Task.isCancelled else { return }
            switch outcome {
            case .remote(let url):
                remoteURL = url
            case .locked:
                isLockedImage = true
            case .image(let decodedImage):
                localImage = decodedImage
            case .unavailable:
                break
            }
            isLoading = false
        }
    }

    private var lockedPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.accent)
            Text(String(localized: "Locked"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.ink.opacity(0.7))
        }
        .accessibilityIdentifier("leafspan.liveRichBlock.imageLocked")
    }

    private var missingPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 18))
                .foregroundStyle(theme.ink.opacity(0.45))
            let fallbackTitle = LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(path)
            Text(alt.isEmpty ? (fallbackTitle.isEmpty ? path : fallbackTitle) : alt)
                .font(.system(size: 11))
                .foregroundStyle(theme.ink.opacity(0.55))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }
}

struct IPadLiveTableMiniPreview: View {
    let table: LeafspanLiveMarkdownTable
    let theme: IPadActiveTheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ForEach(Array(table.headers.prefix(6).enumerated()), id: \.offset) { col, header in
                        Text(header)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                            .frame(minWidth: 64, maxWidth: .infinity, alignment: liveTableAlignment(for: col, in: table))
                    }
                }
                Divider()
                ForEach(Array(table.rows.prefix(5).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(Array(row.prefix(6).enumerated()), id: \.offset) { col, cell in
                            Text(cell)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.ink.opacity(0.8))
                                .lineLimit(1)
                                .frame(minWidth: 64, maxWidth: .infinity, alignment: liveTableAlignment(for: col, in: table))
                        }
                    }
                }
                if table.rows.count > 5 || table.headers.count > 6 {
                    Text("+\(max(0, table.rows.count - 5)) / +\(max(0, table.headers.count - 6))")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.ink.opacity(0.5))
                }
            }
        }
    }
}
