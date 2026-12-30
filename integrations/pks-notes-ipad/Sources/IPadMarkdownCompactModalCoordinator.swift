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
        appLock: IPadAppLockController? = nil,
        sourceURL: URL? = nil,
        mode: IPadMarkdownMode,
        isLivePreviewEngine: Bool,
        setMode: (IPadMarkdownMode) -> Void,
        setScrollToHeadingID: (Int) -> Void
    ) {
        switch followUp {
        case .selectGraphDocument(let path):
            guard !(appLock?.isLocked ?? false),
                  sourceURL.map({ appLock?.isNoteContentProtected($0) != true }) ?? true else {
                return
            }
            workspace.selectDocument(at: URL(fileURLWithPath: path))
        case .openGraphSideBySide(let path):
            guard !(appLock?.isLocked ?? false),
                  sourceURL.map({ appLock?.isNoteContentProtected($0) != true }) ?? true else {
                return
            }
            if let doc = workspace.document(at: URL(fileURLWithPath: path)),
               IPadLockedNotePrivacyPolicy.canOpenCompanion(
                   targetURL: doc.url,
                   isAppLocked: appLock?.isLocked ?? false,
                   protectedPaths: appLock?.contentProtectedNotePaths ?? []
               ) {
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
        appLock: IPadAppLockController? = nil,
        appendSnippet: (String) -> Void
    ) {
        guard IPadLockedNotePrivacyPolicy.canInsertAsset(
            sourceNoteURL: url,
            assetURL: asset.url,
            isAppLocked: appLock?.isLocked ?? false,
            protectedPaths: appLock?.contentProtectedNotePaths ?? []
        ) else {
            return
        }
        let embed = IPadMarkdownSnippetHelper.embedSnippet(for: asset, relativeTo: url)
        appendSnippet(embed)
        if openInSplit {
            foundation.activateCompanion(asset)
        }
    }

    @discardableResult
    static func insertLinkedSketch(
        template: LeafspanHandwrittenStarterTemplate,
        sourceURL: URL,
        language: LeafspanStudyLanguage = IPadPDFDocumentHelpers.resolvedDigestLanguage(),
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController? = nil,
        appendSnippet: @escaping (String) -> Void
    ) -> Task<Void, Never>? {
        guard !(appLock?.isNoteContentProtected(sourceURL) ?? false) else { return nil }
        let suffix: String
        switch (template, language) {
        case (.flowchart, .english): suffix = " Flowchart"
        case (.flowchart, .simplifiedChinese): suffix = " 流程图"
        case (.flowchart, .japanese): suffix = " フローチャート"
        case (_, .english): suffix = " Sketch"
        case (_, .simplifiedChinese): suffix = " 手绘"
        case (_, .japanese): suffix = " スケッチ"
        }
        let baseTitle = sourceURL.deletingPathExtension().lastPathComponent + suffix
        let folder = sourceURL.deletingLastPathComponent()
        let expectedRoot = workspace.root?.standardizedFileURL
        return Task { @MainActor in
            if let created = await workspace.createNewHandwrittenNote(
                title: baseTitle,
                canvasMode: .infinite,
                paperPreset: .infinite,
                orientation: .landscape,
                starterTemplate: template,
                inDirectory: folder,
                selectImmediately: false
            ) {
                appLock?.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: created.url)
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                      !(appLock?.isLocked ?? false),
                      !(appLock?.isNoteContentProtected(sourceURL) ?? false) else {
                    return
                }
                let embedLine = "\n![[\(created.url.lastPathComponent)]]\n"
                appendSnippet(embedLine)
                foundation.activateCompanion(created)
            }
        }
    }

    @discardableResult
    static func createLinkedSketchFromEmbed(
        target: String,
        sourceURL: URL?,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController? = nil,
        onOpen: ((LeafspanDocument) -> Void)?,
        onSplit: ((LeafspanDocument) -> Void)?
    ) -> Task<Void, Never>? {
        if let sourceURL, appLock?.isNoteContentProtected(sourceURL) == true {
            return nil
        }
        let baseTitle = URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
        let parentDir = sourceURL?.deletingLastPathComponent()
        let expectedRoot = workspace.root?.standardizedFileURL
        return Task { @MainActor in
            if let created = await workspace.createNewHandwrittenNote(
                title: baseTitle,
                canvasMode: .infinite,
                paperPreset: .infinite,
                orientation: .landscape,
                starterTemplate: .flowchart,
                inDirectory: parentDir,
                selectImmediately: false
            ) {
                if let sourceURL {
                    appLock?.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: created.url)
                }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                      !(appLock?.isLocked ?? false),
                      sourceURL.map({ appLock?.isNoteContentProtected($0) != true }) ?? true else {
                    return
                }
                if let onSplit {
                    onSplit(created)
                } else {
                    onOpen?(created)
                }
            }
        }
    }

    @discardableResult
    static func convertMermaidToInteractiveCanvas(
        _ mermaidSource: String,
        sourceURL: URL,
        currentMarkdown: @escaping () -> String,
        language: LeafspanStudyLanguage = IPadPDFDocumentHelpers.resolvedDigestLanguage(),
        isCompact: Bool,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        purchases: LeafspanProPurchases,
        appLock: IPadAppLockController? = nil,
        showProPaywall: () -> Void,
        commitEdit: @escaping (_ before: String, _ after: String) -> Void,
        onError: @escaping (String) -> Void
    ) -> Task<Void, Never>? {
        guard !(appLock?.isNoteContentProtected(sourceURL) ?? false) else { return nil }
        guard purchases.allows(.whiteboardStudio) else {
            showProPaywall()
            return nil
        }
        let initialMarkdown = currentMarkdown()
        let expectedRoot = workspace.root?.standardizedFileURL
        return Task { @MainActor in
            do {
                let result = try await IPadMermaidCanvasBridge.convert(
                    mermaidSource: mermaidSource,
                    sourceMarkdownURL: sourceURL,
                    currentMarkdown: initialMarkdown,
                    language: language
                )
                if result.createdNew {
                    appLock?.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: result.document.url)
                }
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else {
                    return
                }
                if workspace.document(withID: result.document.id) == nil {
                    workspace.registerCreatedDocument(
                        at: result.document.url,
                        kind: .handwritten,
                        selectImmediately: false
                    )
                }
                guard !(appLock?.isLocked ?? false),
                      !(appLock?.isNoteContentProtected(sourceURL) ?? false) else {
                    return
                }
                if isCompact {
                    workspace.selectedDocument = result.document
                }
                if result.createdNew, let embed = result.embedWikilink {
                    let latest = currentMarkdown()
                    let updated = LeafspanMermaidEmbedHelper.insertingEmbed(
                        embed,
                        afterMermaid: mermaidSource,
                        in: latest
                    )
                    if updated != latest {
                        commitEdit(latest, updated)
                    }
                }
                if !isCompact {
                    foundation.activateCompanion(result.document)
                }
            } catch {
                guard !Task.isCancelled,
                      LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                      !(appLock?.isLocked ?? false),
                      !(appLock?.isNoteContentProtected(sourceURL) ?? false) else {
                    return
                }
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

@MainActor
enum IPadLocalGraphBrokenLinkPolicy {
    static func resolvedCenterRelativePath(
        centerURL: URL,
        focusedRelativePath: String?,
        workspaceRoot: URL?,
        protectedRelativePaths: Set<String>
    ) -> String? {
        if let focusedRelativePath {
            let normalized = LeafspanWorkspaceIndex.normalizeRelativePath(focusedRelativePath)
            if !protectedRelativePaths.contains(normalized) {
                return focusedRelativePath
            }
        }
        guard let workspaceRoot,
              let centerPath = LeafspanDocumentLinkGraphLayout.relativePath(of: centerURL, in: workspaceRoot) else {
            return nil
        }
        let normalizedCenter = LeafspanWorkspaceIndex.normalizeRelativePath(centerPath)
        guard !protectedRelativePaths.contains(normalizedCenter) else {
            return nil
        }
        return centerPath
    }

    /// Creates a missing Markdown note from a broken link in Local Graph while
    /// enforcing AppLock protection and inheriting lock state from a locked source note.
    static func createMissingNote(
        rawTarget: String,
        sourceURL: URL,
        workspaceRoot: URL,
        appLock: IPadAppLockController
    ) throws -> URL? {
        guard !appLock.isLocked,
              !appLock.isNoteContentProtected(sourceURL) else {
            return nil
        }
        let created = try LeafspanBrokenLinkNoteCreator.createMissingNote(
            for: rawTarget,
            relativeTo: sourceURL,
            workspaceRoot: workspaceRoot
        )
        appLock.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: created)
        guard !appLock.isLocked,
              !appLock.isNoteContentProtected(created) else {
            return nil
        }
        return created
    }
}

struct IPadLocalGraphLockGuardModifier: ViewModifier {
    let noteURL: URL
    @Binding var showsLocalGraph: Bool
    @Binding var modalCoordinator: IPadMarkdownCompactModalCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController

    func body(content: Content) -> some View {
        content
            .onChange(of: showsLocalGraph) { _, isPresented in
                if isPresented {
                    modalCoordinator.clearLocalGraphPending()
                }
            }
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    modalCoordinator.clearLocalGraphPending()
                    showsLocalGraph = false
                }
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if appLock.isNoteContentProtected(noteURL) {
                    modalCoordinator.clearLocalGraphPending()
                    showsLocalGraph = false
                }
            }
    }
}
