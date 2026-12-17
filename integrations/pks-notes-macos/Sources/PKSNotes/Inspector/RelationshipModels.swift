import SwiftUI
import AppKit
import Foundation

struct OutlineWarmupKey: Hashable {
    let identity: String
    let revision: UInt64
    let enabled: Bool
}

struct RelationshipWarmupKey: Hashable {
    let identity: String
    let revision: UInt64
    let indexRevision: UInt64
    let enabled: Bool
}


struct PDFCaptureRequest: Equatable {
    let id = UUID()
    let pdf: URL
    let page: Int
    let selectedText: String?
    let anchor: PDFSourceAnchor?
    let selectionWasUnanchored: Bool
}


enum RelationshipLinkKind: Equatable, Sendable {
    case currentDocument
    case leafspanNote
    case leafspanPDF
    case workspaceFile
    case web(host: String)
    case unavailable

    var symbol: String {
        switch self {
        case .currentDocument: "number"
        case .leafspanNote: "doc.text"
        case .leafspanPDF: "doc.richtext"
        case .workspaceFile: "doc"
        case .web: "arrow.up.right"
        case .unavailable: "exclamationmark.circle"
        }
    }

    func label(language: AppLanguage) -> String {
        switch self {
        case .currentDocument: language.text("This document")
        case .leafspanNote: language.text("Leafspan note")
        case .leafspanPDF: language.text("Leafspan PDF")
        case .workspaceFile: language.text("Workspace file")
        case .web(let host): host.isEmpty ? language.text("Web page") : host
        case .unavailable: language.text("Target not found")
        }
    }

    func interactionHint(language: AppLanguage) -> String {
        switch self {
        case .currentDocument:
            language.text("Jump within this document")
        case .leafspanNote, .leafspanPDF, .workspaceFile:
            language.text("Open in Leafspan")
        case .web:
            language.text("Open in browser")
        case .unavailable:
            language.text("Repair link")
        }
    }

    func hoverActionTitle(language: AppLanguage) -> String? {
        self == .unavailable ? language.text("Repair") : nil
    }
}

struct RelationshipLinkPresentation: Equatable, Sendable {
    let link: MindMapLink
    let kind: RelationshipLinkKind

    func detail(language: AppLanguage) -> String {
        "\(kind.label(language: language)) · \(link.target)"
    }
}

struct RelationshipRowButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    let title: String
    let detail: String
    let symbol: String
    let hoverActionTitle: String?
    let interactionHint: String?
    var secondaryActionSymbol: String? = nil
    var secondaryActionHelp: String? = nil
    var onSecondaryAction: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if let onSecondaryAction,
                   NSEvent.modifierFlags.contains(.option) {
                    onSecondaryAction()
                } else {
                    action()
                }
            } label: {
                HStack(spacing: 9) {
                    LeafspanIcon(systemName: symbol, size: 14)
                        .foregroundStyle(isHovered ? .primary : .secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if isHovered, let hoverActionTitle {
                        Text(hoverActionTitle)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.inspector.relationship.row.\(title)")

            if isHovered, let secondaryActionSymbol, let onSecondaryAction {
                Button(action: onSecondaryAction) {
                    LeafspanIcon(systemName: secondaryActionSymbol, size: 12.5)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(secondaryActionHelp ?? "")
                .accessibilityLabel(secondaryActionHelp ?? title)
                .accessibilityIdentifier("leafspan.inspector.relationship.secondary.\(secondaryActionSymbol)")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            isHovered
                ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
        .pointingHandCursor()
        .help(interactionHint ?? detail)
        .accessibilityHint(interactionHint ?? "")
    }
}

