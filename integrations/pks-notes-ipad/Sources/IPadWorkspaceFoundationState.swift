import Foundation
import LeafspanShared
import SwiftUI

struct IPadPendingPDFNavigation: Equatable, Sendable {
    let token: UInt64
    let documentID: String
    let target: LeafspanPDFNavigationTarget
}

struct IPadPendingMarkdownAnchor: Equatable, Sendable {
    let token: UInt64
    let documentID: String
    let fragment: String
}

@MainActor
final class IPadWorkspaceFoundationState: ObservableObject {
    @Published private(set) var interaction = LeafspanWorkspaceInteractionState()
    @Published private(set) var sessions: [String: LeafspanDocumentSessionState] = [:]
    @Published private(set) var isCompanionBoundToPrimaryStudyNote = false
    @Published private(set) var pendingPDFNavigationByDocumentID: [String: IPadPendingPDFNavigation] = [:]
    @Published private(set) var pendingMarkdownAnchorByDocumentID: [String: IPadPendingMarkdownAnchor] = [:]

    private var workspaceRoot: URL?
    private var workspaceNamespace: String?
    private var knownDocuments: [String: LeafspanDocument] = [:]
    private var pendingRestoration: PersistedWorkspaceContext?
    private var persistTask: Task<Void, Never>?
    private var nextPDFNavigationToken: UInt64 = 0
    private var nextMarkdownAnchorToken: UInt64 = 0

    var isContentFocused: Bool {
        interaction.layout == .focus || interaction.navigation == .hidden
    }

    var isSplit: Bool {
        interaction.layout == .split && interaction.companionDocumentID != nil
    }

    /// Binds the transient UI state to one workspace and restores its last
    /// Primary/Companion context when those files still exist.
    ///
    /// Persistence uses workspace-relative locators, not LeafspanDocument.id as
    /// a promise of rename/move-stable identity. Missing files degrade safely.
    @discardableResult
    func bindWorkspace(
        root: URL?,
        documents: [LeafspanDocument],
        isFullScanComplete: Bool = true
    ) -> LeafspanDocument? {
        guard let root else {
            clearWorkspaceBinding()
            return nil
        }

        let namespace = Self.namespace(for: root)
        if workspaceNamespace != namespace {
            workspaceRoot = root.standardizedFileURL
            workspaceNamespace = namespace
            sessions = [:]
            pendingPDFNavigationByDocumentID = [:]
            pendingMarkdownAnchorByDocumentID = [:]
            interaction = LeafspanWorkspaceInteractionState()
            pendingRestoration = loadPersistedContext(namespace: namespace)
        } else {
            workspaceRoot = root.standardizedFileURL
        }

        knownDocuments = flatten(documents).reduce(into: [:]) { result, document in
            result[document.id] = document
        }

        if isFullScanComplete && !documents.isEmpty {
            let validPaths = Set(knownDocuments.values.map { $0.url.standardizedFileURL.path })
            _ = LeafspanWorkspacePreferenceCleanup.pruneStaleStudyNoteKeys(
                workspaceRoot: root,
                validDocumentPaths: validPaths
            )
            _ = LeafspanPDFBookmarkStore.shared.pruneStaleBookmarks(
                workspaceRoot: root,
                validDocumentPaths: validPaths
            )
        }

        guard let pendingRestoration else {
            if isFullScanComplete {
                pruneUnavailableSessions()
            }
            return nil
        }

        // Defer restoration during shallow Phase-1 scans unless every persisted
        // reference is already present, so subfolder sessions are never dropped.
        if !isFullScanComplete,
           pendingRestoration.hasDocumentReferences,
           !hasAllReferencedDocuments(in: pendingRestoration) {
            return nil
        }

        let restoredPrimary = restore(pendingRestoration)
        self.pendingRestoration = nil
        schedulePersistWorkspaceContext()
        return restoredPrimary
    }

    func activatePrimary(_ document: LeafspanDocument?) {
        let targetID = document?.id
        let primaryChanged = interaction.primaryDocumentID != targetID
        let conflictsWithCompanion = interaction.companionDocumentID != nil
            && (targetID == nil
                || targetID == interaction.companionDocumentID
                || (primaryChanged && isCompanionBoundToPrimaryStudyNote))
        if interaction.primaryDocumentID == targetID,
           interaction.focusedPane == .primary,
           !conflictsWithCompanion,
           (targetID == nil || sessions[targetID!] != nil) {
            return
        }
        if primaryChanged {
            interaction.closeInspector()
        }
        interaction.primaryDocumentID = targetID
        if conflictsWithCompanion {
            clearCompanionSplitState()
        }
        interaction.focusedPane = .primary
        if let document {
            ensureSession(for: document)
        }
        schedulePersistWorkspaceContext()
    }

    func swapPrimaryAndCompanion() {
        guard let currentPrimary = interaction.primaryDocumentID,
              let currentCompanion = interaction.companionDocumentID,
              currentPrimary != currentCompanion else { return }
        interaction.closeInspector()
        isCompanionBoundToPrimaryStudyNote = false
        interaction.primaryDocumentID = currentCompanion
        interaction.companionDocumentID = currentPrimary
        interaction.layout = .split
        interaction.focusedPane = .primary
        interaction.navigation = .hidden
        schedulePersistWorkspaceContext()
    }

    func activateCompanion(_ document: LeafspanDocument?, isPDFStudyNote: Bool = false) {
        if let document, document.id == interaction.primaryDocumentID {
            return
        }
        if interaction.companionDocumentID != document?.id {
            interaction.closeInspector()
        }
        interaction.companionDocumentID = document?.id
        guard let document else {
            isCompanionBoundToPrimaryStudyNote = false
            if interaction.layout == .split {
                interaction.layout = .browse
                interaction.navigation = .shown
            }
            interaction.focusedPane = .primary
            schedulePersistWorkspaceContext()
            return
        }

        isCompanionBoundToPrimaryStudyNote = isPDFStudyNote
        ensureSession(for: document)
        interaction.layout = .split
        interaction.focusedPane = .companion
        interaction.navigation = .hidden
        schedulePersistWorkspaceContext()
    }

    func focusPane(_ pane: LeafspanWorkspaceFocusedPane) {
        guard pane == .primary || interaction.companionDocumentID != nil else { return }
        if interaction.focusedPane != pane {
            interaction.closeInspector()
        }
        interaction.focusedPane = pane
    }

    func setInspector(_ mode: LeafspanWorkspaceInspectorMode, forDocumentURL url: URL? = nil) {
        if let url {
            let docID = url.standardizedFileURL.path
            if interaction.companionDocumentID == docID && interaction.primaryDocumentID != docID {
                interaction.focusedPane = .companion
            } else if interaction.primaryDocumentID == docID {
                interaction.focusedPane = .primary
            }
        }
        interaction.setInspector(mode)
    }

    func toggleInspector(_ mode: LeafspanWorkspaceInspectorMode, forDocumentURL url: URL? = nil) {
        if let url {
            let docID = url.standardizedFileURL.path
            let isCurrentlyPresented = interaction.isInspectorPresented(mode, for: docID)
            if isCurrentlyPresented {
                interaction.closeInspector()
            } else {
                setInspector(mode, forDocumentURL: url)
            }
            return
        }
        interaction.toggleInspector(mode)
    }

    func closeInspector() {
        interaction.closeInspector()
    }

    func isInspectorPresented(
        _ mode: LeafspanWorkspaceInspectorMode,
        forDocumentURL url: URL
    ) -> Bool {
        interaction.isInspectorPresented(mode, for: url.standardizedFileURL.path)
    }

    func focusPrimary() {
        interaction.layout = .focus
        interaction.navigation = .hidden
        interaction.focusedPane = .primary
    }

    func showNavigation() {
        interaction.layout = .browse
        interaction.navigation = .shown
        interaction.focusedPane = .primary
    }

    func updateSession(
        document: LeafspanDocument,
        _ update: (inout LeafspanDocumentSessionState) -> Void
    ) {
        var session = sessions[document.id]
            ?? LeafspanDocumentSessionState(documentID: document.id, kind: document.kind)
        update(&session)
        sessions[document.id] = session
        schedulePersistWorkspaceContext()
    }

    func session(for document: LeafspanDocument) -> LeafspanDocumentSessionState {
        sessions[document.id]
            ?? LeafspanDocumentSessionState(documentID: document.id, kind: document.kind)
    }

    func enqueuePDFNavigation(
        target: LeafspanPDFNavigationTarget,
        for document: LeafspanDocument
    ) {
        nextPDFNavigationToken &+= 1
        pendingPDFNavigationByDocumentID[document.id] = IPadPendingPDFNavigation(
            token: nextPDFNavigationToken,
            documentID: document.id,
            target: target
        )
    }

    func pendingPDFNavigation(for document: LeafspanDocument) -> IPadPendingPDFNavigation? {
        pendingPDFNavigationByDocumentID[document.id]
    }

    func consumePDFNavigation(token: UInt64, for document: LeafspanDocument) {
        guard pendingPDFNavigationByDocumentID[document.id]?.token == token else { return }
        pendingPDFNavigationByDocumentID.removeValue(forKey: document.id)
    }

    func enqueueMarkdownAnchor(
        fragment: String,
        for document: LeafspanDocument
    ) {
        let trimmed = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        nextMarkdownAnchorToken &+= 1
        pendingMarkdownAnchorByDocumentID[document.id] = IPadPendingMarkdownAnchor(
            token: nextMarkdownAnchorToken,
            documentID: document.id,
            fragment: trimmed
        )
    }

    func pendingMarkdownAnchor(for document: LeafspanDocument) -> IPadPendingMarkdownAnchor? {
        pendingMarkdownAnchorByDocumentID[document.id]
    }

    func consumeMarkdownAnchor(token: UInt64, for document: LeafspanDocument) {
        guard pendingMarkdownAnchorByDocumentID[document.id]?.token == token else { return }
        pendingMarkdownAnchorByDocumentID.removeValue(forKey: document.id)
    }

    func migrateDocumentLocation(from oldURL: URL, to newURL: URL?) {
        let oldPath = oldURL.standardizedFileURL.path
        let oldPrefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        let newPath = newURL?.standardizedFileURL.path
        let newPrefix = newPath.map { $0.hasSuffix("/") ? $0 : $0 + "/" }

        func mappedID(_ id: String) -> String? {
            if id == oldPath {
                return newPath
            }
            if id.hasPrefix(oldPrefix) {
                guard let newPrefix else { return nil }
                return newPrefix + String(id.dropFirst(oldPrefix.count))
            }
            return id
        }

        var nextSessions: [String: LeafspanDocumentSessionState] = [:]
        for (key, value) in sessions {
            guard let nextID = mappedID(key) else { continue }
            if nextID == key {
                nextSessions[key] = value
            } else {
                var migrated = LeafspanDocumentSessionState(
                    documentID: nextID,
                    kind: value.kind,
                    presentationMode: value.presentationMode
                )
                migrated.viewport = value.viewport
                nextSessions[nextID] = migrated
            }
        }
        sessions = nextSessions

        var nextPendingPDF: [String: IPadPendingPDFNavigation] = [:]
        for (key, value) in pendingPDFNavigationByDocumentID {
            guard let nextID = mappedID(key) else { continue }
            nextPendingPDF[nextID] = IPadPendingPDFNavigation(
                token: value.token,
                documentID: nextID,
                target: value.target
            )
        }
        pendingPDFNavigationByDocumentID = nextPendingPDF

        var nextPendingMarkdown: [String: IPadPendingMarkdownAnchor] = [:]
        for (key, value) in pendingMarkdownAnchorByDocumentID {
            guard let nextID = mappedID(key) else { continue }
            nextPendingMarkdown[nextID] = IPadPendingMarkdownAnchor(
                token: value.token,
                documentID: nextID,
                fragment: value.fragment
            )
        }
        pendingMarkdownAnchorByDocumentID = nextPendingMarkdown

        if let primaryID = interaction.primaryDocumentID {
            interaction.primaryDocumentID = mappedID(primaryID)
        }
        if let companionID = interaction.companionDocumentID {
            let nextCompanion = mappedID(companionID)
            let validCompanion = (interaction.primaryDocumentID != nil
                && nextCompanion != interaction.primaryDocumentID) ? nextCompanion : nil
            interaction.companionDocumentID = validCompanion
            if validCompanion == nil {
                isCompanionBoundToPrimaryStudyNote = false
                if interaction.layout == .split {
                    interaction.layout = .browse
                    interaction.navigation = .shown
                    interaction.focusedPane = .primary
                }
            }
        }
        schedulePersistWorkspaceContext()
    }

    private func clearCompanionSplitState() {
        isCompanionBoundToPrimaryStudyNote = false
        interaction.companionDocumentID = nil
        if interaction.layout == .split {
            interaction.layout = .browse
            interaction.navigation = .shown
        }
        interaction.focusedPane = .primary
    }

    private func ensureSession(for document: LeafspanDocument) {
        guard sessions[document.id] == nil else { return }
        sessions[document.id] = LeafspanDocumentSessionState(
            documentID: document.id,
            kind: document.kind
        )
    }

    private func clearWorkspaceBinding() {
        workspaceRoot = nil
        workspaceNamespace = nil
        knownDocuments = [:]
        pendingRestoration = nil
        sessions = [:]
        pendingPDFNavigationByDocumentID = [:]
        pendingMarkdownAnchorByDocumentID = [:]
        isCompanionBoundToPrimaryStudyNote = false
        interaction = LeafspanWorkspaceInteractionState()
    }

    @discardableResult
    private func restore(
        _ persisted: PersistedWorkspaceContext
    ) -> LeafspanDocument? {
        let liveSessions = sessions
        let livePrimaryID = interaction.primaryDocumentID
        let liveCompanionID = interaction.companionDocumentID

        var nextSessions: [String: LeafspanDocumentSessionState] = [:]
        for storedSession in persisted.sessions {
            guard let document = document(locator: storedSession.locator),
                  document.kind == storedSession.kind else {
                continue
            }

            var session = LeafspanDocumentSessionState(
                documentID: document.id,
                kind: document.kind,
                presentationMode: storedSession.presentationMode
            )
            session.viewport.page = storedSession.page
            nextSessions[document.id] = session
        }
        for (id, liveSession) in liveSessions where knownDocuments[id] != nil {
            nextSessions[id] = liveSession
        }
        sessions = nextSessions
        pendingPDFNavigationByDocumentID = pendingPDFNavigationByDocumentID.filter {
            knownDocuments[$0.key] != nil
        }
        pendingMarkdownAnchorByDocumentID = pendingMarkdownAnchorByDocumentID.filter {
            knownDocuments[$0.key] != nil
        }

        if let livePrimaryID, let livePrimary = knownDocuments[livePrimaryID] {
            let liveCompanion = liveCompanionID
                .flatMap { knownDocuments[$0] }
                .flatMap { $0.id != livePrimary.id ? $0 : nil }
            interaction.primaryDocumentID = livePrimary.id
            interaction.companionDocumentID = liveCompanion?.id
            interaction.layout = liveCompanion != nil ? .split : .browse
            interaction.navigation = liveCompanion != nil ? .hidden : .shown
            ensureSession(for: livePrimary)
            if let liveCompanion {
                ensureSession(for: liveCompanion)
            }
            return livePrimary
        }

        let primary = persisted.primaryLocator.flatMap(document(locator:))
        let rawCompanion = persisted.companionLocator.flatMap(document(locator:))
        let companion = (primary != nil && rawCompanion?.id != primary?.id) ? rawCompanion : nil

        interaction.primaryDocumentID = primary?.id
        interaction.companionDocumentID = companion?.id
        interaction.focusedPane = .primary

        if companion != nil {
            interaction.layout = .split
            interaction.navigation = .hidden
        } else {
            interaction.layout = .browse
            interaction.navigation = .shown
        }

        if let primary {
            ensureSession(for: primary)
        }
        if let companion {
            ensureSession(for: companion)
        }
        return primary
    }

    private func hasAllReferencedDocuments(
        in persisted: PersistedWorkspaceContext
    ) -> Bool {
        if let primary = persisted.primaryLocator, document(locator: primary) == nil {
            return false
        }
        if let companion = persisted.companionLocator, document(locator: companion) == nil {
            return false
        }
        return persisted.sessions.allSatisfy { document(locator: $0.locator) != nil }
    }

    private func pruneUnavailableSessions() {
        let availableIDs = Set(knownDocuments.keys)
        let previous = sessions
        sessions = sessions.filter { availableIDs.contains($0.key) }

        if let primaryID = interaction.primaryDocumentID,
           !availableIDs.contains(primaryID) {
            interaction.primaryDocumentID = nil
        }
        if let companionID = interaction.companionDocumentID,
           !availableIDs.contains(companionID)
            || interaction.primaryDocumentID == nil
            || companionID == interaction.primaryDocumentID {
            clearCompanionSplitState()
        }

        if previous != sessions {
            schedulePersistWorkspaceContext()
        }
    }

    private func document(locator: String) -> LeafspanDocument? {
        guard let root = workspaceRoot else { return nil }
        let candidate = root
            .appendingPathComponent(locator)
            .standardizedFileURL
        return knownDocuments[candidate.path]
            ?? knownDocuments.values.first {
                $0.url.standardizedFileURL.path == candidate.path
            }
    }

    private func locator(for document: LeafspanDocument) -> String? {
        guard let root = workspaceRoot else { return nil }

        let rootPath = root.standardizedFileURL.path
        let documentPath = document.url.standardizedFileURL.path
        guard documentPath != rootPath else { return "" }

        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard documentPath.hasPrefix(prefix) else { return nil }
        return String(documentPath.dropFirst(prefix.count))
    }

    private func schedulePersistWorkspaceContext() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.persistWorkspaceContext()
        }
    }

    private func persistWorkspaceContext() {
        guard let namespace = workspaceNamespace else { return }

        let primary = interaction.primaryDocumentID
            .flatMap { knownDocuments[$0] }
            .flatMap(locator(for:))
        let companion = interaction.companionDocumentID
            .flatMap { knownDocuments[$0] }
            .flatMap(locator(for:))

        let persistedSessions = sessions.values.compactMap { session -> PersistedSession? in
            guard let document = knownDocuments[session.documentID],
                  let locator = locator(for: document) else {
                return nil
            }
            return PersistedSession(
                locator: locator,
                kind: session.kind,
                presentationMode: session.presentationMode,
                page: session.viewport.page
            )
        }

        let payload = PersistedWorkspaceContext(
            primaryLocator: primary,
            companionLocator: companion,
            sessions: persistedSessions.sorted { $0.locator < $1.locator }
        )

        do {
            let data = try JSONEncoder().encode(payload)
            UserDefaults.standard.set(
                data,
                forKey: Self.persistenceKey(namespace: namespace)
            )
        } catch {
            // Session persistence must never block document work.
        }
    }

    private func loadPersistedContext(
        namespace: String
    ) -> PersistedWorkspaceContext? {
        guard let data = UserDefaults.standard.data(
            forKey: Self.persistenceKey(namespace: namespace)
        ) else {
            return nil
        }
        return try? JSONDecoder().decode(
            PersistedWorkspaceContext.self,
            from: data
        )
    }

    private func flatten(_ documents: [LeafspanDocument]) -> [LeafspanDocument] {
        documents.flatMap { document in
            [document] + flatten(document.children)
        }
    }

    private static func namespace(for root: URL) -> String {
        Data(root.standardizedFileURL.path.utf8).base64EncodedString()
    }

    private static func persistenceKey(namespace: String) -> String {
        "leafspan.ipad.session-context." + namespace
    }
}

private struct PersistedWorkspaceContext: Codable {
    let primaryLocator: String?
    let companionLocator: String?
    let sessions: [PersistedSession]

    var hasDocumentReferences: Bool {
        primaryLocator != nil || companionLocator != nil || !sessions.isEmpty
    }
}

private struct PersistedSession: Codable {
    let locator: String
    let kind: LeafspanDocumentKind
    let presentationMode: LeafspanDocumentPresentationMode
    let page: Int?
}

enum IPadDocumentHostChromePolicy {
    static func shouldHideCompactPDFChrome(
        isCompact: Bool,
        documentKind: LeafspanDocumentKind?,
        isCompactChromeVisible: Bool,
        isPDFStudyNoteActive: Bool,
        isSplit: Bool
    ) -> Bool {
        isCompact
            && documentKind == .pdf
            && !isCompactChromeVisible
            && !isPDFStudyNoteActive
            && !isSplit
    }

    static func shouldShowOpenTabsStrip(
        openTabCount: Int,
        hidesCompactPDFChrome: Bool
    ) -> Bool {
        openTabCount >= 2 && !hidesCompactPDFChrome
    }

    static func resolvedCompactChromeVisibilityAfterSplitChange(
        isCompactChromeVisible: Bool,
        isSplit: Bool
    ) -> Bool {
        isSplit ? isCompactChromeVisible : false
    }

    static func navigationBarTitle(hasDocument: Bool) -> String {
        hasDocument ? "" : "Leafspan"
    }

    static func showsBackToLibraryText(isCompact: Bool) -> Bool {
        !isCompact
    }

    static func documentSwitcherMaxWidth(isCompact: Bool, isSplit: Bool) -> CGFloat {
        if isCompact { return 188 }
        return isSplit ? 180 : 240
    }

    static func documentSwitcherMinTitleWidth(isCompact: Bool, isSplit: Bool) -> CGFloat {
        if isCompact { return 64 }
        return isSplit ? 84 : 116
    }

    static func documentSwitcherMaxTitleWidth(isCompact: Bool, isSplit: Bool) -> CGFloat {
        if isCompact { return 136 }
        return isSplit ? 120 : 156
    }

    static func clampedTitleWidth(
        idealWidth: CGFloat,
        proposedWidth: CGFloat?,
        minFloor: CGFloat,
        maxWidth: CGFloat
    ) -> CGFloat {
        let sanitizedIdeal = idealWidth.isFinite ? max(0, idealWidth) : 0
        let sanitizedMax = max(0, maxWidth)
        let cappedIdeal = min(sanitizedIdeal, sanitizedMax)
        let floorWidth = min(cappedIdeal, max(0, minFloor))
        guard let proposedWidth, proposedWidth.isFinite else {
            return cappedIdeal
        }
        return min(cappedIdeal, max(floorWidth, proposedWidth))
    }

    static func documentSwitcherTitleMaxChars(isCompact: Bool, isSplit: Bool) -> Int {
        if isCompact || isSplit { return 18 }
        return 24
    }

    static func shouldDrawCustomSwitcherCapsule(usesSystemGlassToolbar: Bool) -> Bool {
        !usesSystemGlassToolbar
    }
}

enum IPadDocumentSwitcherFollowUp: Equatable {
    case quickOpen
    case documentInfo
    case setCompanion(LeafspanDocument)
    case clearCompanion
}

enum IPadDocumentSwitcherFollowUpPolicy {
    struct RequestPlan: Equatable {
        let shouldDismissSwitcher: Bool
        let pendingFollowUp: IPadDocumentSwitcherFollowUp?
        let immediateFollowUp: IPadDocumentSwitcherFollowUp?
        let shouldSchedulePopoverFollowUp: Bool
    }

    static func planRequest(
        _ followUp: IPadDocumentSwitcherFollowUp,
        isCompact: Bool
    ) -> RequestPlan {
        if isCompact {
            return RequestPlan(
                shouldDismissSwitcher: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil,
                shouldSchedulePopoverFollowUp: false
            )
        }
        switch followUp {
        case .setCompanion, .clearCompanion:
            return RequestPlan(
                shouldDismissSwitcher: true,
                pendingFollowUp: nil,
                immediateFollowUp: followUp,
                shouldSchedulePopoverFollowUp: false
            )
        case .quickOpen, .documentInfo:
            return RequestPlan(
                shouldDismissSwitcher: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil,
                shouldSchedulePopoverFollowUp: true
            )
        }
    }

    static func consumePending(
        _ pending: inout IPadDocumentSwitcherFollowUp?
    ) -> IPadDocumentSwitcherFollowUp? {
        defer { pending = nil }
        return pending
    }
}

enum IPadDocumentHostModalFollowUp: Equatable {
    case openPrimary(LeafspanDocument)
    case openSplit(LeafspanDocument)
}

enum IPadDocumentHostModalFollowUpPolicy {
    struct RequestPlan: Equatable {
        let shouldDismissModal: Bool
        let pendingFollowUp: IPadDocumentHostModalFollowUp?
        let immediateFollowUp: IPadDocumentHostModalFollowUp?
    }

    static func planRequest(
        _ followUp: IPadDocumentHostModalFollowUp,
        isCompact: Bool
    ) -> RequestPlan {
        if isCompact {
            return RequestPlan(
                shouldDismissModal: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil
            )
        }
        return RequestPlan(
            shouldDismissModal: true,
            pendingFollowUp: nil,
            immediateFollowUp: followUp
        )
    }

    static func consumePending(
        _ pending: inout IPadDocumentHostModalFollowUp?
    ) -> IPadDocumentHostModalFollowUp? {
        defer { pending = nil }
        return pending
    }
}
