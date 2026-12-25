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
        let targetPage = requestedAnchor?.page ?? requestedPage
        guard let targetPage else { return nil }
        let citedOnPage = citedPageCounts[targetPage] ?? 0
        if requestedAnchor != nil && !invalidRequestedSelection {
            return isChinese
                ? "已定位至第 \(targetPage) 页引用选区"
                : "Jumped to cited passage · p. \(targetPage)"
        }
        guard invalidRequestedPage == nil else { return nil }
        if citedOnPage > 0 {
            return isChinese
                ? "已跳转至第 \(targetPage) 页 · 本页 \(citedOnPage) 处引用"
                : "Jumped to p. \(targetPage) · \(citedOnPage) cited"
        }
        return isChinese
            ? "已跳转至第 \(targetPage) 页"
            : "Jumped to p. \(targetPage)"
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
                    presentFeedback()
                }
            }
            .onChange(of: navigationSequence) { _, _ in
                if requestedAnchor != nil || requestedPage != nil {
                    presentFeedback()
                }
            }
            .onChange(of: url) { _, _ in
                if requestedAnchor != nil || requestedPage != nil {
                    presentFeedback()
                } else {
                    clearFeedback()
                }
            }
            .onChange(of: invalidRequestedPage) { _, _ in
                refreshFeedbackIfVisible()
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
    }

    private func refreshFeedbackIfVisible() {
        guard jumpArrivalMessage != nil else { return }
        let isChinese = language.resolved == .simplifiedChinese
        guard let resolved = MacPDFJumpArrivalMessage.resolve(
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            invalidRequestedSelection: invalidRequestedSelection,
            invalidRequestedPage: invalidRequestedPage,
            citedPageCounts: citedPageCounts,
            isChinese: isChinese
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
        let isChinese = language.resolved == .simplifiedChinese
        guard let message = MacPDFJumpArrivalMessage.resolve(
            requestedPage: requestedPage,
            requestedAnchor: requestedAnchor,
            invalidRequestedSelection: invalidRequestedSelection,
            invalidRequestedPage: invalidRequestedPage,
            citedPageCounts: citedPageCounts,
            isChinese: isChinese
        ) else {
            return
        }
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
