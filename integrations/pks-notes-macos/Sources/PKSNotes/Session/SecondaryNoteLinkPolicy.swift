import Foundation
import LeafspanShared
import SwiftUI

enum SecondaryNoteLinkDisposition: Equatable {
    case externalWeb(URL)
    case sameDocumentHeading(MarkdownOutlineHeading)
    case missingHeading
    case internalNavigation(URL)
    case ignored
}

enum SecondaryPreviewOpenDisposition: Equatable {
    case handled
    case systemAction
    case discarded

    var openURLResult: OpenURLAction.Result {
        switch self {
        case .handled: .handled
        case .systemAction: .systemAction
        case .discarded: .discarded
        }
    }
}

enum SecondaryInPlaceAnchorOutcome: Equatable {
    case notCurrentSecondary
    case jumpToHeading(MarkdownOutlineHeading)
    case headingNotFound
    case clearMessage
}

/// Shared link classification and click-disposition policy for `SecondaryNotePaneView`
/// across both Live/Classic editors and Read Preview.
enum SecondaryNoteLinkPolicy {
    static func classify(
        _ url: URL,
        draft: String
    ) -> SecondaryNoteLinkDisposition {
        if LeafspanLinkKind.classify(url: url, rawString: url.absoluteString) == .externalWeb {
            return .externalWeb(url)
        }
        let raw = url.relativeString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .ignored }

        if raw.hasPrefix("#") {
            guard let fragment = WorkspaceFiles.knowledgeFragment(in: raw),
                  let matched = MarkdownOutline.heading(matchingFragment: fragment, in: draft) else {
                return .missingHeading
            }
            return .sameDocumentHeading(matched)
        }

        guard url.scheme == nil || url.isFileURL else {
            return .ignored
        }
        return .internalNavigation(url)
    }

    static func previewOpenDisposition(
        for url: URL,
        draft: String,
        sourceURL: URL?,
        onJumpToHeading: (MarkdownOutlineHeading) -> Void,
        onHeadingNotFound: () -> Void,
        onOpenInternalLink: (URL, URL?) -> Bool
    ) -> SecondaryPreviewOpenDisposition {
        switch classify(url, draft: draft) {
        case .externalWeb:
            return .systemAction
        case .sameDocumentHeading(let heading):
            onJumpToHeading(heading)
            return .handled
        case .missingHeading:
            onHeadingNotFound()
            return .discarded
        case .internalNavigation(let targetURL):
            return onOpenInternalLink(targetURL, sourceURL) ? .handled : .discarded
        case .ignored:
            return .discarded
        }
    }

    static func previewOpenResult(
        for url: URL,
        draft: String,
        sourceURL: URL?,
        onJumpToHeading: (MarkdownOutlineHeading) -> Void,
        onHeadingNotFound: () -> Void,
        onOpenInternalLink: (URL, URL?) -> Bool
    ) -> OpenURLAction.Result {
        previewOpenDisposition(
            for: url,
            draft: draft,
            sourceURL: sourceURL,
            onJumpToHeading: onJumpToHeading,
            onHeadingNotFound: onHeadingNotFound,
            onOpenInternalLink: onOpenInternalLink
        ).openURLResult
    }

    static func editorOpenHandled(
        for url: URL,
        draft: String,
        sourceURL: URL?,
        onJumpToHeading: (MarkdownOutlineHeading) -> Void,
        onHeadingNotFound: () -> Void,
        onOpenInternalLink: (URL, URL?) -> Bool,
        openExternal: (URL) -> Bool
    ) -> Bool {
        switch classify(url, draft: draft) {
        case .externalWeb(let externalURL):
            return openExternal(externalURL)
        case .sameDocumentHeading(let heading):
            onJumpToHeading(heading)
            return true
        case .missingHeading:
            onHeadingNotFound()
            return false
        case .internalNavigation(let targetURL):
            return onOpenInternalLink(targetURL, sourceURL)
        case .ignored:
            return false
        }
    }

    /// Resolves whether a secondary internal link targets the currently open secondary note itself
    /// (without Option-click override) so callers can jump in-place without reloading from disk.
    static func resolveInPlaceSecondaryAnchor(
        resolvedURL: URL,
        fragment: String?,
        openInPrimary: Bool,
        currentSecondaryURL: URL?,
        currentDraft: String
    ) -> SecondaryInPlaceAnchorOutcome {
        guard !openInPrimary,
              let currentSecondaryURL,
              currentSecondaryURL.standardizedFileURL == resolvedURL.standardizedFileURL else {
            return .notCurrentSecondary
        }
        guard let fragment, !fragment.isEmpty else {
            return .clearMessage
        }
        if let matched = MarkdownOutline.heading(matchingFragment: fragment, in: currentDraft) {
            return .jumpToHeading(matched)
        }
        return .headingNotFound
    }
}
