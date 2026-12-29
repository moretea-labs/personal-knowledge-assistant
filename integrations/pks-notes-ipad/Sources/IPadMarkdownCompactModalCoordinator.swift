import Foundation
import LeafspanShared
import SwiftUI

enum IPadMarkdownModalFollowUp: Equatable {
    case selectGraphDocument(path: String)
    case openGraphSideBySide(path: String)
    case selectOutlineHeading(index: Int)
}

struct IPadMarkdownCompactModalCoordinator: Equatable {
    struct RequestPlan: Equatable {
        let shouldDismissModal: Bool
        let pendingFollowUp: IPadMarkdownModalFollowUp?
        let immediateFollowUp: IPadMarkdownModalFollowUp?
    }

    private(set) var pendingOutlineFollowUp: IPadMarkdownModalFollowUp?
    private(set) var pendingLocalGraphFollowUp: IPadMarkdownModalFollowUp?

    mutating func requestOutlineFollowUp(
        _ followUp: IPadMarkdownModalFollowUp,
        isCompact: Bool
    ) -> RequestPlan {
        if isCompact {
            pendingOutlineFollowUp = followUp
            return RequestPlan(
                shouldDismissModal: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil
            )
        }
        pendingOutlineFollowUp = nil
        return RequestPlan(
            shouldDismissModal: true,
            pendingFollowUp: nil,
            immediateFollowUp: followUp
        )
    }

    mutating func requestLocalGraphFollowUp(
        _ followUp: IPadMarkdownModalFollowUp,
        isCompact: Bool
    ) -> RequestPlan {
        if isCompact {
            pendingLocalGraphFollowUp = followUp
            return RequestPlan(
                shouldDismissModal: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil
            )
        }
        pendingLocalGraphFollowUp = nil
        return RequestPlan(
            shouldDismissModal: true,
            pendingFollowUp: nil,
            immediateFollowUp: followUp
        )
    }

    mutating func consumeOutlineDismissal() -> IPadMarkdownModalFollowUp? {
        defer { pendingOutlineFollowUp = nil }
        return pendingOutlineFollowUp
    }

    mutating func consumeLocalGraphDismissal() -> IPadMarkdownModalFollowUp? {
        defer { pendingLocalGraphFollowUp = nil }
        return pendingLocalGraphFollowUp
    }

    mutating func clearOutlinePending() {
        pendingOutlineFollowUp = nil
    }

    mutating func clearLocalGraphPending() {
        pendingLocalGraphFollowUp = nil
    }

    mutating func clearAll() {
        pendingOutlineFollowUp = nil
        pendingLocalGraphFollowUp = nil
    }
}

@MainActor
enum IPadMarkdownPreviewActionRouter {
    static func handleFollowUp(
        _ followUp: IPadMarkdownModalFollowUp,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        mode: IPadMarkdownMode,
        isLivePreviewEngine: Bool,
        setMode: (IPadMarkdownMode) -> Void,
        setScrollToHeadingID: (Int) -> Void
    ) {
        switch followUp {
        case .selectGraphDocument(let path):
            workspace.selectDocument(at: URL(fileURLWithPath: path))
        case .openGraphSideBySide(let path):
            if let doc = workspace.document(at: URL(fileURLWithPath: path)) {
                foundation.activateCompanion(doc)
            }
        case .selectOutlineHeading(let idx):
            let targetMode = IPadMarkdownSplitTransition.resolvedModeAfterOutlineSelection(
                currentMode: mode,
                isLivePreviewEngine: isLivePreviewEngine
            )
            if targetMode != mode {
                setMode(targetMode)
            }
            setScrollToHeadingID(idx)
        }
    }

    static func insertExistingAsset(
        _ asset: LeafspanDocument,
        relativeTo url: URL,
        openInSplit: Bool,
        foundation: IPadWorkspaceFoundationState,
        appendSnippet: (String) -> Void
    ) {
        let embed = IPadMarkdownSnippetHelper.embedSnippet(for: asset, relativeTo: url)
        appendSnippet(embed)
        if openInSplit {
            foundation.activateCompanion(asset)
        }
    }

    static func insertLinkedSketch(
        template: LeafspanHandwrittenStarterTemplate,
        sourceURL: URL,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appendSnippet: @escaping (String) -> Void
    ) {
        let studyLanguage = LeafspanStudyLanguage.resolve()
        let suffix: String
        switch (template, studyLanguage) {
        case (.flowchart, .english): suffix = " Flowchart"
        case (.flowchart, .simplifiedChinese): suffix = " 流程图"
        case (.flowchart, .japanese): suffix = " フローチャート"
        case (_, .english): suffix = " Sketch"
        case (_, .simplifiedChinese): suffix = " 手绘"
        case (_, .japanese): suffix = " スケッチ"
        }
        let baseTitle = sourceURL.deletingPathExtension().lastPathComponent + suffix
        let folder = sourceURL.deletingLastPathComponent()
        Task {
            if let created = await workspace.createNewHandwrittenNote(
                title: baseTitle,
                canvasMode: .infinite,
                paperPreset: .infinite,
                orientation: .landscape,
                starterTemplate: template,
                inDirectory: folder,
                selectImmediately: false
            ) {
                let embedLine = "\n![[\(created.url.lastPathComponent)]]\n"
                appendSnippet(embedLine)
                foundation.activateCompanion(created)
            }
        }
    }

    static func convertMermaidToInteractiveCanvas(
        _ mermaidSource: String,
        sourceURL: URL,
        isCompact: Bool,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        purchases: LeafspanProPurchases,
        showProPaywall: () -> Void,
        appendSnippet: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard purchases.allows(.whiteboardStudio) else {
            showProPaywall()
            return
        }
        Task { @MainActor in
            do {
                let doc = try await IPadMermaidCanvasBridge.convert(
                    mermaidSource: mermaidSource,
                    sourceMarkdownURL: sourceURL,
                    workspace: workspace,
                    appendSnippet: appendSnippet
                )
                if isCompact {
                    workspace.selectedDocument = doc
                } else {
                    foundation.activateCompanion(doc)
                }
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    static func droppedCitationMergedText(_ items: [String]) -> String? {
        let merged = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("leafspan-mindmap-node:") }
            .joined(separator: "\n\n")
        return merged.isEmpty ? nil : merged
    }

    static func droppedCitationOutput(
        merged: String,
        current: String,
        fallbackSelection: Any?
    ) -> IPadMarkdownSnippetHelper.EditOutput {
        let updated = IPadMarkdownSnippetHelper.appendingBlock(merged, to: current)
        let endSelection = IPadMarkdownSnippetHelper.selectionBox(
            for: NSRange(location: (updated as NSString).length, length: 0),
            in: updated,
            fallback: fallbackSelection
        )
        return IPadMarkdownSnippetHelper.EditOutput(updated: updated, nextSelectionBox: endSelection)
    }
}

struct IPadExpandedRichBlockOverlayModifier: ViewModifier {
    @Binding var expandedRichBlock: IPadExpandedRichBlock?
    let mode: IPadMarkdownMode
    let noteURL: URL

    func body(content: Content) -> some View {
        content
            .overlay {
                if IPadMarkdownSplitTransition.shouldPresentExpandedRichBlock(expandedRichBlock, mode: mode),
                   let expandedRichBlock {
                    IPadRichBlockExpandedView(
                        block: expandedRichBlock,
                        onClose: {
                            self.expandedRichBlock = nil
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onChange(of: noteURL.standardizedFileURL) { _, _ in
                expandedRichBlock = nil
            }
    }
}
