import AppKit
import SwiftUI
import LeafspanShared

enum ImageDocumentLoadFailure: Error, Equatable {
    case missing
    case permissionDenied
    case cloudUnavailable
    case unsupported
    case unreadable
    case cancelled

    func message(language: AppLanguage) -> String {
        switch self {
        case .missing:
            language.text("The image file could not be found. It may have been moved or deleted.")
        case .permissionDenied:
            language.text("Leafspan cannot read this image. Check the file's permissions or choose the workspace folder again.")
        case .cloudUnavailable:
            language.text("This image is not available from its cloud provider yet. Check your connection and cloud-drive status, then retry.")
        case .unsupported:
            language.text("This image format is not supported by this Mac.")
        case .unreadable:
            language.text("Leafspan could not decode this image. The file may be damaged.")
        case .cancelled:
            language.text("Opening this image was cancelled.")
        }
    }
}

enum ImageDocumentLoading {
    static func load(_ url: URL) async -> Result<NSImage, ImageDocumentLoadFailure> {
        let loader = Task.detached(priority: .userInitiated) {
            () -> Result<NSImage, ImageDocumentLoadFailure> in
            do {
                try await WorkspaceFiles.hydrateUbiquitousItemIfNeeded(
                    url,
                    timeout: .seconds(600)
                )
                try Task.checkCancellation()
                let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: url)
                try Task.checkCancellation()
                guard let image = NSImage(data: data), image.isValid else {
                    return .failure(.unreadable)
                }
                return .success(image)
            } catch {
                if error is CancellationError { return .failure(.cancelled) }
                let value = error as NSError
                if value.domain == NSCocoaErrorDomain {
                    if value.code == CocoaError(.fileNoSuchFile).code.rawValue
                        || value.code == CocoaError(.fileReadNoSuchFile).code.rawValue {
                        return .failure(.missing)
                    }
                    if value.code == CocoaError(.fileReadNoPermission).code.rawValue {
                        return .failure(.permissionDenied)
                    }
                }
                if WorkspaceFiles.isDataless(url) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url) { return .failure(.cloudUnavailable) }
                return .failure(.unreadable)
            }
        }
        let loaded = await withTaskCancellationHandler {
            await loader.value
        } onCancel: {
            loader.cancel()
        }
        return Task.isCancelled ? .failure(.cancelled) : loaded
    }
}

struct ImageReaderView: View {
    let url: URL
    let language: AppLanguage

    @State private var image: NSImage?
    @State private var failure: ImageDocumentLoadFailure?
    @State private var loading = false
    @State private var fitted = true
    @State private var zoom: CGFloat = 1
    @State private var reloadToken = 0

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(nsColor: .textBackgroundColor)

                if let image {
                    imageSurface(image, viewport: geometry.size)
                } else if loading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(language.text("Opening image…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let failure {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(failure.message(language: language))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        Button(language.text("Retry")) { reloadToken &+= 1 }
                    }
                    .padding(28)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: "\(url.standardizedFileURL.path)#\(reloadToken)") {
            await load()
        }
        .onChange(of: url) { _, _ in
            fitted = true
            zoom = 1
        }
        .accessibilityIdentifier("pks-image-reader")
    }

    private func imageSurface(_ image: NSImage, viewport: CGSize) -> some View {
        let native = image.size
        let available = CGSize(
            width: max(1, viewport.width - 36),
            height: max(1, viewport.height - 54)
        )
        let fitScale = min(
            1,
            available.width / max(1, native.width),
            available.height / max(1, native.height)
        )
        let scale = fitted ? fitScale : zoom
        let percent = Int((scale * 100).rounded())

        return ZStack(alignment: .bottomTrailing) {
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(
                        width: max(1, native.width * scale),
                        height: max(1, native.height * scale)
                    )
                    .frame(
                        minWidth: available.width,
                        minHeight: available.height,
                        alignment: .center
                    )
                    .padding(18)
            }

            HStack(spacing: 4) {
                Button {
                    beginManualZoom(from: fitScale)
                    zoom = max(0.1, zoom / 1.25)
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(language.text("Zoom Out"))
                .accessibilityLabel(language.text("Zoom Out"))
                .accessibilityIdentifier("leafspan.imageReader.zoomOut")

                Text("\(percent)%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 48)

                Button {
                    beginManualZoom(from: fitScale)
                    zoom = min(8, zoom * 1.25)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(language.text("Zoom In"))
                .accessibilityLabel(language.text("Zoom In"))
                .accessibilityIdentifier("leafspan.imageReader.zoomIn")

                Divider().frame(height: 18)

                Button(language.text("Fit")) {
                    fitted = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .help(language.text("Fit Image"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .padding(14)
        }
    }

    private func beginManualZoom(from fitScale: CGFloat) {
        if fitted {
            zoom = fitScale
            fitted = false
        }
    }

    @MainActor
    private func load() async {
        image = nil
        failure = nil
        loading = true
        let result = await ImageDocumentLoading.load(url.standardizedFileURL)
        guard !Task.isCancelled else { return }
        loading = false
        switch result {
        case .success(let loaded):
            image = loaded
        case .failure(let problem):
            if problem != .cancelled {
                failure = problem
            }
        }
    }
}
