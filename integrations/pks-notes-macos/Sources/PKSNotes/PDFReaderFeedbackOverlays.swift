import AppKit
import LeafspanShared
import PDFKit
import SwiftUI

enum MacPDFCitedAnnotationRenderer {
    static func render(
        citedRegions: [PDFCitedRegion],
        in document: PDFDocument
    ) -> [Int: Int] {
        var nextCitedPageCounts: [Int: Int] = [:]
        for region in citedRegions {
            nextCitedPageCounts[region.anchor.page, default: 0] += 1
            let idx = region.anchor.page - 1
            guard idx >= 0, idx < document.pageCount,
                  let page = document.page(at: idx) else { continue }
            let pageBounds = page.bounds(for: .cropBox)
            for rect in region.anchor.rects(in: pageBounds) {
                let wash = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
                wash.color = NSColor.controlAccentColor.withAlphaComponent(0.16)
                wash.userName = "leafspan-cited:\(region.id)"
                wash.contents = nil
                wash.popup = nil
                page.addAnnotation(wash)

                let underline = PDFAnnotation(bounds: rect, forType: .underline, withProperties: nil)
                underline.color = NSColor.controlAccentColor.withAlphaComponent(0.82)
                underline.userName = "leafspan-cited:\(region.id)"
                underline.contents = nil
                underline.popup = nil
                page.addAnnotation(underline)
            }
        }
        return nextCitedPageCounts
    }
}

struct MacPDFJumpPulseOverlay: View {
    let active: Bool

    var body: some View {
        if active {
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.accentColor.opacity(0.65), lineWidth: 2.5)
                .padding(2)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

struct MacPDFJumpArrivalBanner: View {
    let message: String?
    let hasAnchor: Bool

    var body: some View {
        if let message {
            HStack(spacing: 6) {
                Image(systemName: hasAnchor ? "mappin.and.ellipse" : "arrow.turn.down.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            .padding(.top, 12)
            .allowsHitTesting(false)
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(message)
            .accessibilityIdentifier("pks-pdf-jump-banner")
        }
    }
}

enum MacPDFJumpArrivalMessage {
    static func resolve(
        requestedPage: Int?,
        requestedAnchor: PDFSourceAnchor?,
        invalidRequestedSelection: Bool,
        invalidRequestedPage: Int?,
        citedPageCounts: [Int: Int],
        isChinese: Bool
    ) -> String? {
        resolve(
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            invalidRequestedSelection: invalidRequestedSelection,
            invalidRequestedPage: invalidRequestedPage,
            citedPageCounts: citedPageCounts,
            language: isChinese ? .simplifiedChinese : .english
        )
    }

    static func resolve(
        requestedPage: Int?,
        requestedAnchor: PDFSourceAnchor?,
        invalidRequestedSelection: Bool,
        invalidRequestedPage: Int?,
        citedPageCounts: [Int: Int],
        language: AppLanguage
    ) -> String? {
        let targetPage = requestedAnchor?.page ?? requestedPage
        guard let targetPage else { return nil }
        let citedOnPage = citedPageCounts[targetPage] ?? 0
        if requestedAnchor != nil && !invalidRequestedSelection {
            return language.localized(
                en: "Jumped to cited passage · p. \(targetPage)",
                zh: "已定位至第 \(targetPage) 页引用选区",
                ja: "引用箇所へ移動しました · p. \(targetPage)"
            )
        }
        guard invalidRequestedPage == nil else { return nil }
        if citedOnPage > 0 {
            return language.localized(
                en: "Jumped to p. \(targetPage) · \(citedOnPage) cited",
                zh: "已跳转至第 \(targetPage) 页 · 本页 \(citedOnPage) 处引用",
                ja: "p. \(targetPage) へ移動しました · このページに \(citedOnPage) 件の引用"
            )
        }
        return language.localized(
            en: "Jumped to p. \(targetPage)",
            zh: "已跳转至第 \(targetPage) 页",
            ja: "p. \(targetPage) へ移動しました"
        )
    }
}

enum MacPDFJumpFeedbackRecovery {
    static func shouldPresentOnInvalidPageCleared(
        newInvalidRequestedPage: Int?,
        hasPendingJump: Bool,
        requestedPage: Int?,
        requestedAnchor: PDFSourceAnchor?
    ) -> Bool {
        newInvalidRequestedPage == nil
            && hasPendingJump
            && (requestedAnchor != nil || requestedPage != nil)
    }
}

struct MacPDFJumpFeedbackModifier: ViewModifier {
    let url: URL
    let navigationSequence: UInt64
    let requestedPage: Int?
    let requestedAnchor: PDFSourceAnchor?
    let invalidRequestedSelection: Bool
    let invalidRequestedPage: Int?
    let citedPageCounts: [Int: Int]
    let language: AppLanguage

    @State private var jumpArrivalMessage: String?
    @State private var jumpPulseActive = false
    @State private var jumpFeedbackTask: Task<Void, Never>?
    @State private var hasPendingJump = false

    func body(content: Content) -> some View {
        content
            .overlay {
                MacPDFJumpPulseOverlay(active: jumpPulseActive)
            }
            .overlay(alignment: .top) {
                MacPDFJumpArrivalBanner(
                    message: jumpArrivalMessage,
                    hasAnchor: requestedAnchor != nil && !invalidRequestedSelection
                )
            }
            .animation(.easeOut(duration: 0.22), value: jumpArrivalMessage != nil)
            .animation(.easeOut(duration: 0.25), value: jumpPulseActive)
            .onAppear {
                if requestedAnchor != nil || requestedPage != nil {
                    hasPendingJump = true
                    presentFeedback()
                }
            }
            .onChange(of: navigationSequence) { _, _ in
                if requestedAnchor != nil || requestedPage != nil {
                    hasPendingJump = true
                    presentFeedback()
                }
            }
            .onChange(of: url) { _, _ in
                if requestedAnchor != nil || requestedPage != nil {
                    hasPendingJump = true
                    presentFeedback()
                } else {
                    clearFeedback()
                }
            }
            .onChange(of: invalidRequestedPage) { _, newValue in
                if MacPDFJumpFeedbackRecovery.shouldPresentOnInvalidPageCleared(
                    newInvalidRequestedPage: newValue,
                    hasPendingJump: hasPendingJump,
                    requestedPage: requestedPage,
                    requestedAnchor: requestedAnchor
                ) {
                    presentFeedback()
                } else {
                    refreshFeedbackIfVisible()
                }
            }
            .onChange(of: invalidRequestedSelection) { _, _ in
                refreshFeedbackIfVisible()
            }
            .onChange(of: citedPageCounts[requestedAnchor?.page ?? requestedPage ?? -1] ?? 0) { _, _ in
                refreshFeedbackIfVisible()
            }
    }

    private func clearFeedback() {
        jumpFeedbackTask?.cancel()
        jumpFeedbackTask = nil
        jumpArrivalMessage = nil
        jumpPulseActive = false
        hasPendingJump = false
    }

    private func refreshFeedbackIfVisible() {
        guard jumpArrivalMessage != nil else { return }
        guard let resolved = MacPDFJumpArrivalMessage.resolve(
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            invalidRequestedSelection: invalidRequestedSelection,
            invalidRequestedPage: invalidRequestedPage,
            citedPageCounts: citedPageCounts,
            language: language
        ) else {
            clearFeedback()
            return
        }
        if jumpArrivalMessage != resolved {
            jumpArrivalMessage = resolved
        }
    }

    private func presentFeedback() {
        jumpFeedbackTask?.cancel()
        guard let message = MacPDFJumpArrivalMessage.resolve(
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            invalidRequestedSelection: invalidRequestedSelection,
            invalidRequestedPage: invalidRequestedPage,
            citedPageCounts: citedPageCounts,
            language: language
        ) else {
            jumpArrivalMessage = nil
            jumpPulseActive = false
            return
        }
        hasPendingJump = false
        jumpArrivalMessage = message
        jumpPulseActive = true
        jumpFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            jumpPulseActive = false
            try? await Task.sleep(for: .milliseconds(3200))
            guard !Task.isCancelled else { return }
            jumpArrivalMessage = nil
        }
    }
}

extension Notification.Name {
    static let leafspanMacMarkdownDidSave = Notification.Name("leafspan.macos.markdownDidSave")
}

enum MacPDFOverlaySyncPolicy {
    /// Returns true only when a saved Markdown file lives strictly inside the
    /// active workspace root without symlink traversal.
    static func shouldRescan(savedURL: URL?, workspaceRoot: URL?) -> Bool {
        guard let savedURL, let workspaceRoot else { return false }
        guard ["md", "markdown"].contains(savedURL.pathExtension.lowercased()) else {
            return false
        }
        guard case .success = LeafspanPathSecurity.validateContainedURL(
            savedURL,
            in: workspaceRoot,
            allowSymlinks: false
        ) else {
            return false
        }
        return true
    }
}

struct MacPDFMarkdownSaveSyncModifier: ViewModifier {
    let workspaceRoot: URL?
    let onSavedMarkdown: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .leafspanMacMarkdownDidSave)) { notification in
            guard MacPDFOverlaySyncPolicy.shouldRescan(
                savedURL: notification.object as? URL,
                workspaceRoot: workspaceRoot
            ) else { return }
            onSavedMarkdown()
        }
    }
}

@MainActor
enum MacPDFOverlaySyncCoordinator {
    static func cachedBacklinksIfMatching(
        targetPDF: URL?,
        inspectedDocumentURL: URL?,
        backlinks: [NoteBacklink],
        forceRescan: Bool = false
    ) -> [NoteBacklink]? {
        guard !forceRescan,
              let targetPDF,
              !backlinks.isEmpty,
              inspectedDocumentURL?.standardizedFileURL == targetPDF.standardizedFileURL else {
            return nil
        }
        return backlinks
    }

    static func sync(
        pdf: URL?,
        root: URL?,
        controller: PDFReaderController,
        annotationStore: PDFAnnotationStore,
        cachedBacklinks: [NoteBacklink]?,
        workspaceFiles: [NoteItem],
        preserveExistingCitedRegions: Bool = false,
        isStillCurrent: @escaping @MainActor () -> Bool
    ) -> Task<Void, Never>? {
        guard let pdf else {
            controller.syncOverlayAnnotations(highlights: [], citedRegions: [])
            return nil
        }
        let targetPDF = pdf.standardizedFileURL
        let stdRoot = root?.standardizedFileURL
        annotationStore.syncEmbeddedAnnotations(
            from: controller.document,
            for: targetPDF,
            in: stdRoot
        )
        let highlights = annotationStore.annotations(for: targetPDF, in: stdRoot)
        controller.syncOverlayAnnotations(
            highlights: highlights,
            citedRegions: preserveExistingCitedRegions ? controller.citedRegions : []
        )
        guard let stdRoot else { return nil }
        if let cachedBacklinks, cachedBacklinks.isEmpty, workspaceFiles.isEmpty {
            return nil
        }
        return Task { @MainActor in
            let extractTask = Task.detached(priority: .userInitiated) { () -> [PDFCitedRegion] in
                let backlinks: [NoteBacklink]
                if let cachedBacklinks {
                    backlinks = cachedBacklinks
                } else {
                    backlinks = WorkspaceBacklinks.scan(
                        target: targetPDF,
                        root: stdRoot,
                        files: workspaceFiles
                    ).backlinks
                }
                guard !Task.isCancelled, !backlinks.isEmpty else { return [] }
                return PDFCitationReferenceComposer.extractCitedRegions(
                    for: targetPDF,
                    in: stdRoot,
                    backlinks: backlinks
                )
            }
            let citedRegions = await withTaskCancellationHandler {
                await extractTask.value
            } onCancel: {
                extractTask.cancel()
            }
            guard !Task.isCancelled, isStillCurrent() else { return }
            let latestHighlights = annotationStore.annotations(for: targetPDF, in: stdRoot)
            controller.syncOverlayAnnotations(
                highlights: latestHighlights,
                citedRegions: citedRegions
            )
        }
    }
}

struct MacPDFCitedRegionsListView: View {
    let citedRegions: [PDFCitedRegion]
    let hasHighlightsAbove: Bool
    let language: AppLanguage
    let colorScheme: ColorScheme
    let onJumpToCitedRegion: (PDFCitedRegion) -> Void
    let onOpenCitedRegionSource: (PDFCitedRegion) -> Void

    var body: some View {
        if !citedRegions.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(language.localized(
                    en: "Linked Note Citations (\(citedRegions.count))",
                    zh: "关联笔记引用 (\(citedRegions.count))",
                    ja: "リンクされたノートの引用 (\(citedRegions.count))"
                ))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, hasHighlightsAbove ? 8 : 2)
            .padding(.horizontal, 4)

            ForEach(citedRegions) { region in
                LeafspanHoverContainer { isHovered in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            onJumpToCitedRegion(region)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(Color.accentColor.opacity(0.85))
                                    .frame(width: 3)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(region.sourceTitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !region.excerpt.isEmpty {
                                        Text(region.excerpt)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            region.excerpt.isEmpty
                                ? "\(region.sourceTitle), p.\(region.anchor.page)"
                                : "\(region.sourceTitle), p.\(region.anchor.page), \(region.excerpt)"
                        )
                        .accessibilityIdentifier("pks-pdf-cited-region-\(region.anchor.page)")

                        HStack(spacing: 6) {
                            Button {
                                onJumpToCitedRegion(region)
                            } label: {
                                Text("p.\(region.anchor.page)")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(language.localized(
                                en: "Jump to citation on page \(region.anchor.page)",
                                zh: "跳转到第 \(region.anchor.page) 页引用",
                                ja: "\(region.anchor.page) ページの引用へ移動"
                            ))
                            Spacer()
                            Button {
                                onOpenCitedRegionSource(region)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(.system(size: 10.5))
                                    Text(language.localized(en: "Open Note", zh: "打开笔记", ja: "ノートを開く"))
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("pks-pdf-cited-open-note-\(region.anchor.page)")
                        }
                        .padding(.leading, 11)
                    }
                    .padding(10)
                    .background(
                        Color.accentColor.opacity(isHovered ? (colorScheme == .dark ? 0.14 : 0.09) : (colorScheme == .dark ? 0.08 : 0.045)),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pks-pdf-cited-regions-list")
        }
    }
}
