import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

struct LeafspanDocumentDetail: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var initialPresentationMode: LeafspanDocumentPresentationMode? = nil
    var onPresentationModeChange: ((LeafspanDocumentPresentationMode) -> Void)? = nil
    var pendingMarkdownAnchor: IPadPendingMarkdownAnchor? = nil
    var onConsumeMarkdownAnchor: ((UInt64) -> Void)? = nil
    var initialPDFPage: Int? = nil
    var pendingPDFNavigation: IPadPendingPDFNavigation? = nil
    var onConsumePDFNavigation: ((UInt64) -> Void)? = nil
    var onPDFPageChange: ((Int) -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil
    var onCompactHUDVisibilityChange: ((Bool) -> Void)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

    @EnvironmentObject private var appLock: IPadAppLockController

    var body: some View {
        Group {
            if let document {
                if document.kind.opensInsideLeafspan && appLock.isNoteContentProtected(document.url) {
                    IPadLockedNoteGateView(document: document)
                } else {
                    switch document.kind {
                case .markdown:
                    MarkdownFilePreview(
                        url: document.url,
                        initialPresentationMode: initialPresentationMode,
                        onPresentationModeChange: onPresentationModeChange,
                        pendingMarkdownAnchor: pendingMarkdownAnchor,
                        onConsumeMarkdownAnchor: onConsumeMarkdownAnchor,
                        isActive: isActive,
                        onActivate: onActivate
                    )
                case .pdf:
                    PDFFilePreview(
                        url: document.url,
                        workspaceRoot: workspaceRoot,
                        initialPage: initialPDFPage,
                        pendingNavigation: pendingPDFNavigation,
                        onConsumeNavigation: onConsumePDFNavigation,
                        onPageChange: onPDFPageChange,
                        onStudyModeChange: onStudyModeChange,
                        onCompactHUDVisibilityChange: onCompactHUDVisibilityChange,
                        isActive: isActive,
                        onActivate: onActivate
                    )
                    .id(document.url.standardizedFileURL)
                case .image:
                    LocalImagePreview(url: document.url, isActive: isActive)
                case .mindMap:
                    ExternalMindMapImportView(url: document.url)
                case .handwritten:
                    IPadHandwrittenNoteView(
                        url: document.url,
                        initialPage: initialPDFPage,
                        isActive: isActive,
                        onActivate: onActivate
                    )
                    case .folder, .other:
                        ContentUnavailableView(
                            String(localized: "Select a Document"),
                            systemImage: "doc.text"
                        )
                    }
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Select a Document"),
                    systemImage: "doc.text",
                    description: Text(
                        String(localized: "Choose a note, PDF, image, or mind map from the file list.")
                    )
                )
            }
        }
    }
}
