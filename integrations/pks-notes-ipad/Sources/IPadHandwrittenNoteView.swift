import LeafspanShared
import PDFKit
import PencilKit
import UniformTypeIdentifiers
import SwiftUI
import UIKit

struct IPadHandwrittenNoteView: View {
    let url: URL
    var initialPage: Int? = nil
    var insertionRequest: Binding<String?>? = nil
    var onOpenLink: ((URL) -> Bool)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var showingProPaywall = false
    @State private var showingPDFExportSheet = false
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("leafspan.ipad.fingerDraws") private var fingerDrawsPreference = false
    @AppStorage("leafspan.ipad.pixelEraser") private var pixelEraserPreference = false
    @AppStorage("leafspan.ipad.eraserAutoReturn") private var eraserAutoReturnPreference = false
    @AppStorage("leafspan.ipad.holdToSnapEnabled") private var holdToSnapEnabled = true
    @AppStorage("leafspan.ipad.palmRejectionAutoSuggested") private var palmRejectionAutoSuggested = false
    @AppStorage("leafspan.ipad.brushPresetsData") private var brushPresetsData = Data()
    @State private var brushPresets: [LeafspanInkBrushPreset] = LeafspanInkBrushPreset.defaultPresets
    @State private var hidesToolDocks = false
    @State private var isReadOnly = false
    @State private var isShapeSelectMode = false
    @State private var isLaserPointerMode = false
    @StateObject private var laserController = IPadLaserPointerController()
    @State private var showAudioTimelineBar = false
    @StateObject private var audioTimelineController = IPadAudioTimelineController()
    @StateObject private var inkState = IPadInkHostState(
        tool: .defaultPen,
        inputPolicy: LeafspanInputPolicy(
            pencilTool: .pen,
            fingerNavigates: true,
            fingerDraws: false,
            keyboardEditsText: false,
            trackpadSelects: true
        )
    )
    @State private var descriptor: LeafspanInkDocumentDescriptor?
    @State private var currentPageIndex = 0
    @State private var paperTemplate: LeafspanInkPaperTemplate = .dotGrid
    @State private var paperColorStyle: LeafspanInkPaperColorStyle = .theme
    @State private var selectedSwatchIndex = 0
    @State private var strokeWidthTier = 1
    @State private var saveTask: Task<Void, Never>?
    @State private var pageLoadTask: Task<Void, Never>?
    @State private var ocrTask: Task<Void, Never>?
    @State private var backgroundOCRTask: Task<Void, Never>?
    @State private var templateImportTask: Task<Void, Never>?
    @State private var exportTask: Task<Void, Never>?
    /// The ink layer whose payload is currently in `inkState`. Set only after
    /// `replaceDrawingPayload` succeeded for that page and cleared while a page is
    /// loading, so ink is never saved to a layer looked up by a (possibly stale) index.
    @State private var loadedLayer: LeafspanInkLayerDescriptor?
    /// Bumped by `loadPackage` so a debounced save can tell the document was reloaded.
    @State private var packageGeneration = 0
    @State private var loadErrorMessage: String?
    @State private var pageLoadErrorMessage: String?
    @State private var pageLoadErrorIsCloudEvicted = false
    @State private var packageIntegrityReport: LeafspanInkPackageIntegrityReport?
    @State private var packageReloadToken = 0
    @State private var suppressDisappearSave = false
    @State private var statusMessage: String?
    @State private var saveErrorMessage: String?
    @State private var failedStoreWriteRetry: (@MainActor () -> Void)?
    @State private var isExporting = false
    @State private var showsPagesPopover = false
    @State private var showsInsertPageSheet = false
    @State private var showsCoverPickerSheet = false
    @State private var showsTemplatePDFImporter = false
    @State private var customTemplatePDFPage: PDFPage?
    @State private var activePageConfirmation: IPadHandwrittenPageConfirmation?
    @StateObject private var pagesFollowUp = IPadHandwrittenPagesFollowUpController()
    @StateObject private var ocrFollowUp = IPadHandwrittenOCRFollowUpController()
    @State private var selectedNodeID: String?
    @State private var connectingFromNodeID: String?
    @State private var pendingConnectorStyle: LeafspanCanvasConnectorStyle = .curved
    @State private var editingNode: LeafspanCanvasNode?
    @State private var editingNodeTitle = ""
    @State private var editingNodeShape: LeafspanCanvasNodeShape = .rectangle
    @State private var editingNodeFillStyle: LeafspanCanvasFillStyle = .hachure
    @State private var editingNodeFontFamily: LeafspanCanvasFontFamily = .handwritten
    @State private var editingNodeRoughness: Double = 1.0
    @State private var editingConnector: LeafspanCanvasConnector?
    @State private var showsRecognizedTextSheet = false
    @State private var recognizedTextDraft = ""
    @State private var recognizedTextPageID: String?
    @State private var editingConnectorLabel = ""
    @State private var editingConnectorStyle: LeafspanCanvasConnectorStyle = .curved
    @State private var editingConnectorFontFamily: LeafspanCanvasFontFamily = .handwritten
    @State private var diagramUndoStack: [IPadHandwrittenDiagramSnapshot] = []
    @State private var diagramRedoStack: [IPadHandwrittenDiagramSnapshot] = []
    @State private var pageClearUndoStack: [IPadHandwrittenPageClearSnapshot] = []
    @State private var pageClearRedoStack: [IPadHandwrittenPageClearSnapshot] = []
    @State private var editUndoOrder: [IPadHandwrittenEditHistorySource] = []
    @State private var editRedoOrder: [IPadHandwrittenEditHistorySource] = []
    @State private var pageEditHistoryByID: [LeafspanInkPageID: IPadHandwrittenPageEditHistory] = [:]
    @State private var pagePayloadCache = IPadInkPagePayloadCache()
    @State private var preloadTask: Task<Void, Never>?
    @State private var lastPagePullProgress: Double = 0
    @State private var pendingProgrammaticInkCallbacks = 0
    @State private var programmaticInkResetTask: Task<Void, Never>?

    private var store: LeafspanInkPackageStore {
        LeafspanInkPackageStore(rootURL: url)
    }

    private var paperPreferenceKey: String {
        "leafspan.ipad.paperTemplate." + url.standardizedFileURL.path
    }

    private var inkSwatches: [(name: String, color: LeafspanInkColor, display: Color)] {
        IPadHandwrittenToolStyleHelper.inkSwatches(for: colorScheme)
    }

    private var currentPageID: LeafspanInkPageID {
        if let desc = descriptor, desc.pages.indices.contains(currentPageIndex) {
            return desc.pages[currentPageIndex].id
        }
        return LeafspanInkPageID(rawValue: "page-1")
    }

    private var activePageNodes: [LeafspanCanvasNode] {
        (descriptor?.nodes ?? []).filter { $0.pageID == currentPageID }
    }

    private var activePageConnectors: [LeafspanCanvasConnector] {
        (descriptor?.connectors ?? []).filter { $0.pageID == currentPageID }
    }

    private var activePageCount: Int {
        max(1, descriptor?.pages.count ?? 1)
    }

    private var isInfiniteCanvas: Bool {
        descriptor?.canvasMode == .infinite
    }

    private var activeCanvasSize: CGSize {
        if let desc = descriptor,
           desc.pages.indices.contains(currentPageIndex) {
            let size = desc.pages[currentPageIndex].coordinateSpace.canvasSize
            return CGSize(width: size.width, height: size.height)
        }
        let fallback = (descriptor?.paperPreset ?? .a4).canvasSize(orientation: descriptor?.orientation ?? .portrait)
        return CGSize(width: fallback.width, height: fallback.height)
    }

    private var activePaperAspectRatio: CGFloat {
        let size = activeCanvasSize
        return max(0.35, min(3.0, size.width / max(1, size.height)))
    }

    private var paperSizeLabel: String {
        IPadHandwrittenToolStyleHelper.paperSizeLabel(
            for: descriptor,
            isCompact: horizontalSizeClass == .compact
        )
    }

    var body: some View {
        ZStack {
            (isInfiniteCanvas ? paperColorStyle.canvasColor(for: appearance.theme) : appearance.theme.sidebarCanvas)
                .ignoresSafeArea()

            IPadHandwrittenPaperLayer(
                viewport: inkState.viewport,
                canvasSize: activeCanvasSize,
                isInfiniteCanvas: isInfiniteCanvas,
                paperTemplate: activePagePaperTemplate,
                paperColorStyle: paperColorStyle,
                customTemplatePDFPage: customTemplatePDFPage
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)

            IPadPencilKitInkCanvas(
                host: inkState,
                canvasSize: activeCanvasSize,
                isInfiniteCanvas: isInfiniteCanvas,
                isReadOnly: isReadOnly || pageLoadErrorMessage != nil || isShapeSelectMode || isLaserPointerMode,
                hidesToolbars: hidesToolDocks
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .bottom)

            diagramOverlay
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            IPadLaserPointerOverlay(
                controller: laserController,
                isActive: isLaserPointerMode && !isReadOnly
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .bottom)

            if inkState.isPencilSqueezeRadialPresented && !isReadOnly {
                IPadHandwrittenSqueezeRadialOverlay(
                    inkState: inkState,
                    canUndo: canUndoAny,
                    onSelectTool: { kind in
                        isShapeSelectMode = false
                        isLaserPointerMode = false
                        inkState.tool.kind = kind
                        applyToolSettings()
                    },
                    onUndo: {
                        isShapeSelectMode = false
                        isLaserPointerMode = false
                        if canUndoAny {
                            performUnifiedUndo()
                        }
                    }
                )
            }

            if isReadOnly {
                VStack {
                    if horizontalSizeClass == .compact {
                        handwrittenModePill
                            .padding(.top, 8)
                    }
                    Spacer()
                    bottomPageDock
                        .simultaneousGesture(pageDockSwipeGesture)
                        .padding(.bottom, 12)
                        .padding(.horizontal, 14)
                }
            } else if hidesToolDocks {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                hidesToolDocks = false
                            }
                        } label: {
                            IPadFloatingGlassPill(cornerRadius: 16) {
                                Image(systemName: "pencil.tip.crop.circle")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .frame(
                                        minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel(String(localized: "Show Toolbars"))
                        .accessibilityIdentifier("leafspan.handwritten.showToolbars")
                        .padding(.top, 10)
                        .padding(.trailing, 14)
                    }
                    IPadHandwrittenTopNoticeStack(saveErrorMessage: saveErrorMessage, statusMessage: statusMessage, theme: appearance.theme, onRetrySave: { failedStoreWriteRetry?() }, onSaveCopy: { saveRecoveryCopy() }, onDismissSaveError: { self.saveErrorMessage = nil; self.failedStoreWriteRetry = nil })
                    Spacer()
                }
            } else {
                VStack(spacing: 6) {
                    if horizontalSizeClass == .compact {
                        handwrittenModePill
                            .padding(.top, 8)
                    }
                    topToolDock
                        .padding(.top, horizontalSizeClass == .compact ? 0 : 8)
                        .padding(.horizontal, 14)

                    IPadHandwrittenTopNoticeStack(saveErrorMessage: saveErrorMessage, statusMessage: statusMessage, theme: appearance.theme, onRetrySave: { failedStoreWriteRetry?() }, onSaveCopy: { saveRecoveryCopy() }, onDismissSaveError: { self.saveErrorMessage = nil; self.failedStoreWriteRetry = nil })

                    if connectingFromNodeID != nil {
                        IPadFloatingGlassPill(cornerRadius: 14) {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.right.circle.fill")
                                    .foregroundStyle(Color.orange)
                                Text(String(localized: "Tap target shape to connect"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(appearance.theme.ink)
                                Button {
                                    connectingFromNodeID = nil
                                } label: {
                                    Text(String(localized: "Cancel"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.orange)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut(.cancelAction)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                        .padding(.top, 4)
                        .transition(.opacity)
                    } else if isShapeSelectMode {
                        IPadFloatingGlassPill(cornerRadius: 14) {
                            HStack(spacing: 8) {
                                Image(systemName: "cursorarrow.rays")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                Text(String(localized: "Shape Select Mode"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(appearance.theme.ink)
                                Button {
                                    isShapeSelectMode = false
                                    selectedNodeID = nil
                                } label: {
                                    Text(String(localized: "Done"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(appearance.theme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(appearance.theme.selectionFill))
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut(.cancelAction)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                        .padding(.top, 4)
                        .transition(.opacity)
                    }

                    Spacer()

                    if isInfiniteCanvas {
                        HStack {
                            Spacer()
                            IPadInfiniteCanvasMinimap(
                                viewport: inkState.viewport,
                                canvasSize: CGSize(
                                    width: max(activeCanvasSize.width, inkState.viewport.contentSize.width),
                                    height: max(activeCanvasSize.height, inkState.viewport.contentSize.height)
                                ),
                                nodes: activePageNodes,
                                onJumpTo: { pt in inkState.panToCanvasPoint(pt) }
                            )
                            .padding(.trailing, 16)
                            .padding(.bottom, 6)
                        }
                    }

                    if lastPagePullProgress > 0.08 && !isInfiniteCanvas && !isReadOnly {
                        IPadFloatingGlassPill(cornerRadius: 14) {
                            HStack(spacing: 6) {
                                Image(systemName: lastPagePullProgress >= 1 ? "plus.circle.fill" : "plus.circle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(lastPagePullProgress >= 1 ? appearance.theme.accent : appearance.theme.mutedInk)
                                Text(
                                    lastPagePullProgress >= 1
                                        ? String(localized: "Release to add page")
                                        : String(localized: "Keep swiping to add page")
                                )
                                .font(.caption.weight(.medium))
                                .foregroundStyle(appearance.theme.ink)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                        .transition(.opacity)
                    }

                    if showAudioTimelineBar {
                        IPadAudioTimelineBar(
                            controller: audioTimelineController,
                            pageIDs: descriptor?.pages.map(\.id.rawValue) ?? [],
                            currentPageIndex: currentPageIndex,
                            theme: appearance.theme,
                            onJumpToPage: { targetPage in
                                let maxIndex = max(0, (descriptor?.pages.count ?? 1) - 1)
                                currentPageIndex = max(0, min(maxIndex, targetPage))
                            },
                            onDismiss: {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                    showAudioTimelineBar = false
                                }
                            }
                        )
                        .padding(.horizontal, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    bottomPageDock
                        .simultaneousGesture(pageDockSwipeGesture)
                        .padding(.bottom, 12)
                        .padding(.horizontal, 14)
                }
            }
        }
        .overlay {
            IPadHandwrittenLoadStatusOverlay(
                descriptorPresent: descriptor != nil,
                loadErrorMessage: loadErrorMessage,
                integrityReport: packageIntegrityReport,
                canvasColor: appearance.theme.canvas,
                pageLoadErrorMessage: pageLoadErrorMessage,
                pageLoadErrorIsCloudEvicted: pageLoadErrorIsCloudEvicted,
                onRetryPage: retryCurrentPageLoad,
                onDownloadPage: downloadAndRetryCurrentPageLoad
            ) { packageReloadToken &+= 1 }
        }
        .toolbar {
            if horizontalSizeClass != .compact && isActive {
                ToolbarItem(placement: .principal) {
                    handwrittenModePill
                }
            }
        }
        .task(id: "\(url.standardizedFileURL.path)#\(packageReloadToken)") {
            suppressDisappearSave = false; saveErrorMessage = nil; failedStoreWriteRetry = nil
            inkState.inputPolicy.fingerDraws = UIDevice.current.userInterfaceIdiom == .phone ? true : fingerDrawsPreference
            inkState.usesPixelEraser = pixelEraserPreference
            inkState.autoReturnFromEraser = eraserAutoReturnPreference
            inkState.holdToSnapEnabled = holdToSnapEnabled
            loadBrushPresets()
            audioTimelineController.configure(packageURL: url)
            await loadPackage()
        }
        .onChange(of: inkState.usesPixelEraser) { _, newValue in
            pixelEraserPreference = newValue
        }
        .onChange(of: inkState.autoReturnFromEraser) { _, newValue in
            eraserAutoReturnPreference = newValue
        }
        .onChange(of: colorScheme) { _, _ in
            applyToolSettings()
        }
        .onChange(of: inkState.inputPolicy.fingerDraws) { _, newValue in
            fingerDrawsPreference = newValue
        }
        .onChange(of: currentPageIndex) { _, newIndex in handleCurrentPageIndexChange(newIndex) }
        .onChange(of: initialPage) { _, newPage in syncExternalInitialPage(newPage) }
        .onChange(of: insertionRequest?.wrappedValue) { _, _ in consumePendingInsertionIfReady() }
        .onDisappear {
            pagesFollowUp.cancelPending()
            ocrFollowUp.cancelPending()
            saveTask?.cancel()
            pageLoadTask?.cancel()
            ocrTask?.cancel()
            ocrTask = nil
            backgroundOCRTask?.cancel()
            backgroundOCRTask = nil
            templateImportTask?.cancel()
            templateImportTask = nil
            exportTask?.cancel()
            exportTask = nil
            isExporting = false
            programmaticInkResetTask?.cancel()
            programmaticInkResetTask = nil
            audioTimelineController.stopAll()
            if !suppressDisappearSave {
                flushCurrentPageSync()
            }
        }
        .onChange(of: showsPagesPopover) { _, isPresented in
            if isPresented {
                pagesFollowUp.cancelPending()
            }
        }
        .onChange(of: showsRecognizedTextSheet) { _, isPresented in
            if isPresented {
                ocrFollowUp.cancelPending()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                saveTask?.cancel()
                if !suppressDisappearSave {
                    flushCurrentPageSync()
                }
            }
            if phase == .background {
                audioTimelineController.handleDidEnterBackground()
            } else if phase == .active {
                audioTimelineController.refreshIfNeeded()
            }
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            if appLock.isNoteContentProtected(url) {
                cancelSensitiveWorkOnProtection()
            }
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if isLocked {
                cancelSensitiveWorkOnProtection()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentFlushPendingEdits)) { notification in
            guard IPadDocumentLocationChange.matchesFlushNotification(notification, documentURL: url).matches else {
                return
            }
            saveTask?.cancel()
            saveTask = nil
            if !suppressDisappearSave {
                flushCurrentPageSync()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentLocationDidChange)) { notification in
            guard IPadDocumentLocationChange.match(from: notification, documentURL: url) != nil else {
                return
            }
            suppressDisappearSave = true
            saveTask?.cancel()
            saveTask = nil
            pageLoadTask?.cancel()
            ocrTask?.cancel()
            ocrTask = nil
            backgroundOCRTask?.cancel()
            backgroundOCRTask = nil
            templateImportTask?.cancel()
            templateImportTask = nil
            exportTask?.cancel()
            exportTask = nil
            isExporting = false
            packageGeneration &+= 1
            audioTimelineController.stopAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentDidRestore)) { notification in
            guard let restoredURL = notification.object as? URL,
                  restoredURL.standardizedFileURL.path == url.standardizedFileURL.path else {
                return
            }
            handleExternalPackageRestore()
        }

        .modifier(
            IPadHandwrittenPageConfirmationModifier(
                activeConfirmation: $activePageConfirmation,
                onClearPage: clearCurrentPage,
                onDeletePage: deletePage(at:)
            )
        )
        .sheet(item: $editingNode) { node in
            IPadHandwrittenEditNodeSheet(
                title: $editingNodeTitle,
                shape: $editingNodeShape,
                fillStyle: $editingNodeFillStyle,
                fontFamily: $editingNodeFontFamily,
                roughness: $editingNodeRoughness,
                theme: appearance.theme,
                onCancel: { editingNode = nil },
                onSave: {
                    updateNode(
                        node.id,
                        title: editingNodeTitle,
                        shape: editingNodeShape,
                        fillStyle: editingNodeFillStyle,
                        fontFamily: editingNodeFontFamily,
                        roughness: editingNodeRoughness
                    )
                    editingNode = nil
                }
            )
        }
        .sheet(isPresented: $showingProPaywall) {
            IPadProPaywallView(highlightedFeature: .whiteboardStudio)
                .environmentObject(purchases)
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showingPDFExportSheet) {
            if let descriptor, !appLock.isNoteContentProtected(url) {
                IPadHandwrittenPDFExportSheet(
                    descriptor: descriptor,
                    noteURL: url,
                    baseName: url.deletingPathExtension().lastPathComponent,
                    currentPageIndex: currentPageIndex,
                    currentDrawingPayload: inkState.drawingPayload,
                    store: store,
                    theme: appearance.theme,
                    onStatus: { message in
                        showTransientStatus(message)
                    }
                )
                .environmentObject(appLock)
            }
        }
        .sheet(
            isPresented: $showsRecognizedTextSheet,
            onDismiss: {
                ocrFollowUp.handleSheetDismissed()
            }
        ) {
            IPadHandwrittenRecognizedTextSheet(
                draft: $recognizedTextDraft,
                onCopy: {
                    platform.copyText(recognizedTextDraft)
                    showTransientStatus(String(localized: "Copied"))
                },
                onCreateLinkedNote: {
                    let expectedRoot = workspace.root?.standardizedFileURL
                    ocrFollowUp.requestCreateLinkedNote(
                        draft: recognizedTextDraft,
                        pageIndex: currentPageIndex,
                        expectedWorkspaceRoot: expectedRoot,
                        dismissSheet: { showsRecognizedTextSheet = false },
                        perform: { request in
                            createMarkdownNoteFromOCR(
                                draft: request.draft,
                                pageIndex: request.pageIndex,
                                expectedRoot: request.expectedWorkspaceRoot
                            )
                        }
                    )
                },
                onClose: {
                    ocrFollowUp.cancelPending()
                    showsRecognizedTextSheet = false
                },
                onSave: {
                    ocrFollowUp.cancelPending()
                    if !appLock.isNoteContentProtected(url),
                       let pageKey = recognizedTextPageID,
                       var updated = descriptor {
                        LeafspanDiagramMutator.setRecognizedText(
                            recognizedTextDraft,
                            forPageKey: pageKey,
                            in: &updated
                        )
                        descriptor = updated
                        persistDescriptor(updated)
                        showTransientStatus(String(localized: "Saved to search index"))
                    }
                    showsRecognizedTextSheet = false
                }
            )
            .environmentObject(appearance)
        }
        .sheet(item: $editingConnector) { conn in
            IPadHandwrittenEditConnectorSheet(
                label: $editingConnectorLabel,
                style: $editingConnectorStyle,
                fontFamily: $editingConnectorFontFamily,
                theme: appearance.theme,
                onReverse: {
                    reverseConnector(conn.id)
                    showTransientStatus(String(localized: "Arrow direction reversed"))
                },
                onDelete: {
                    deleteConnector(conn.id)
                    editingConnector = nil
                    showTransientStatus(String(localized: "Arrow deleted"))
                },
                onCancel: { editingConnector = nil },
                onSave: {
                    updateConnector(
                        conn.id,
                        label: editingConnectorLabel,
                        style: editingConnectorStyle,
                        fontFamily: editingConnectorFontFamily
                    )
                    editingConnector = nil
                }
            )
        }
    }

    private var topToolDock: some View {
        IPadHandwrittenTopToolDock(
            inkState: inkState,
            audioTimelineController: audioTimelineController,
            theme: appearance.theme,
            isCompact: horizontalSizeClass == .compact,
            isActive: isActive,
            isShapeSelectMode: $isShapeSelectMode,
            isLaserPointerMode: $isLaserPointerMode,
            showAudioTimelineBar: $showAudioTimelineBar,
            selectedNodeID: $selectedNodeID,
            connectingFromNodeID: $connectingFromNodeID,
            selectedSwatchIndex: $selectedSwatchIndex,
            strokeWidthTier: $strokeWidthTier,
            holdToSnapEnabled: $holdToSnapEnabled,
            hidesToolDocks: $hidesToolDocks,
            activePageNodeCount: activePageNodes.count,
            currentPageAudioMarkerCount: {
                let pageIDs = descriptor?.pages.map(\.id.rawValue) ?? []
                let currentID = pageIDs.indices.contains(currentPageIndex) ? pageIDs[currentPageIndex] : nil
                return audioTimelineController.currentPageMarkerCount(
                    pageIndex: currentPageIndex,
                    pageID: currentID,
                    pageIDs: pageIDs
                )
            }(),
            brushPresets: brushPresets,
            inkSwatches: inkSwatches,
            canSaveCurrentBrushPreset: canSaveCurrentBrushPreset,
            canUndoAny: canUndoAny,
            canRedoAny: canRedoAny,
            onActivate: onActivate,
            onApplyToolSettings: applyToolSettings,
            onAddFlowchartNode: { shape, title in
                addFlowchartNode(shape: shape, defaultTitle: title)
            },
            onAutoArrangeDiagramVertically: autoArrangeDiagramVertically,
            onAlignDiagramCenterX: alignDiagramCenterX,
            onApplyBrushPreset: applyBrushPreset,
            onSaveCurrentBrushPreset: saveCurrentBrushPreset,
            onDeleteBrushPreset: deleteBrushPreset,
            onResetBrushPresets: resetBrushPresets,
            onUndo: performUnifiedUndo,
            onRedo: performUnifiedRedo,
            onStatus: showTransientStatus
        )
    }

    private var bottomPageDock: some View {
        IPadHandwrittenBottomPageDock(
            inkState: inkState,
            pagesFollowUp: pagesFollowUp,
            purchases: purchases,
            theme: appearance.theme,
            isCompact: horizontalSizeClass == .compact,
            isReadOnly: isReadOnly,
            isInfiniteCanvas: isInfiniteCanvas,
            isExporting: isExporting,
            descriptor: descriptor,
            activePageCount: activePageCount,
            activePagePaperTemplate: activePagePaperTemplate,
            activePageNodeCount: activePageNodes.count,
            paperTemplate: paperTemplate,
            paperColorStyle: paperColorStyle,
            paperSizeLabel: paperSizeLabel,
            notebookTitle: url.deletingPathExtension().lastPathComponent,
            noteFilename: url.lastPathComponent,
            currentPageIndex: $currentPageIndex,
            showsPagesPopover: $showsPagesPopover,
            showsInsertPageSheet: $showsInsertPageSheet,
            showsCoverPickerSheet: $showsCoverPickerSheet,
            showsTemplatePDFImporter: $showsTemplatePDFImporter,
            showingProPaywall: $showingProPaywall,
            showingPDFExportSheet: $showingPDFExportSheet,
            activePageConfirmation: $activePageConfirmation,
            onInsertPage: { position, template in
                insertNewPage(position: position, template: template)
            },
            onDuplicatePage: { index in
                duplicatePage(at: index)
            },
            onUpdateCoverStyle: updateCoverStyle,
            onImportTemplatePDF: importCustomTemplatePDF,
            onRemoveTemplatePDF: removeCustomTemplatePDF,
            onUpdatePaperStyle: { template, colorStyle, clearCustom in
                updatePaperStyle(template: template, colorStyle: colorStyle, clearCustomTemplate: clearCustom)
            },
            onToggleCanvasMode: toggleCanvasMode,
            onUpdatePaperFormat: { preset, orientation in
                updatePaperFormat(preset: preset, orientation: orientation)
            },
            onExportPNG: { await exportCurrentPagePNG() },
            onCopyImage: { await copyCurrentPageImage() },
            onCopyDiagramAsMermaid: copyDiagramAsMermaid,
            onRecognizeHandwriting: recognizeCurrentPageHandwriting,
            onCopyMarkdownEmbed: { embed in
                platform.copyText(embed)
                showTransientStatus(String(localized: "Copied Markdown Embed"))
            },
            onStatus: showTransientStatus,
            pagesPopover: { pagesPopover }
        )
    }

    private var pageDockSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { value in
                lastPagePullProgress = IPadHandwrittenPageTurnPolicy.edgePullProgress(
                    translationX: value.translation.width,
                    translationY: value.translation.height,
                    currentIndex: currentPageIndex,
                    pageCount: activePageCount,
                    canAppendPage: !isReadOnly,
                    isInfiniteCanvas: isInfiniteCanvas
                )
            }
            .onEnded { value in
                let action = IPadHandwrittenPageTurnPolicy.resolveHorizontalSwipe(
                    translationX: value.translation.width,
                    translationY: value.translation.height,
                    predictedTranslationX: value.predictedEndTranslation.width,
                    currentIndex: currentPageIndex,
                    pageCount: activePageCount,
                    canAppendPage: !isReadOnly,
                    isInfiniteCanvas: isInfiniteCanvas
                )
                withAnimation(.easeOut(duration: 0.16)) {
                    lastPagePullProgress = 0
                }
                switch action {
                case .none:
                    break
                case .previousPage(let targetIndex), .nextPage(let targetIndex):
                    currentPageIndex = targetIndex
                case .appendNewPage:
                    addNewPage()
                }
            }
    }

    private func toggleCanvasMode() {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let oldSize = current.pages.first?.coordinateSpace.canvasSize
            ?? current.paperPreset.canvasSize(orientation: current.orientation)
        let newSize: LeafspanInkCanvasSize
        if current.canvasMode == .infinite {
            current.canvasMode = .paged
            if current.paperPreset == .infinite {
                current.paperPreset = .a4
            }
            newSize = current.paperPreset.canvasSize(orientation: current.orientation)
        } else {
            current.canvasMode = .infinite
            current.paperPreset = .infinite
            newSize = LeafspanInkPaperPreset.infinite.canvasSize()
        }
        current.pages = current.pages.map {
            LeafspanInkPageDescriptor(
                id: $0.id,
                coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: newSize),
                paperTemplate: $0.paperTemplate
            )
        }
        LeafspanDiagramLayoutEngine.recenterNodes(in: &current, from: oldSize, to: newSize, clampInsidePaper: current.canvasMode == .paged)
        descriptor = current
        persistDescriptor(current)
        inkState.resetViewport()
    }

    private func updatePaperStyle(
        template: LeafspanInkPaperTemplate,
        colorStyle: LeafspanInkPaperColorStyle,
        clearCustomTemplate: Bool = false
    ) {
        paperTemplate = template
        paperColorStyle = colorStyle
        guard var current = descriptor else { return }
        let hasPageOverride = current.pages.indices.contains(currentPageIndex) && current.pages[currentPageIndex].paperTemplate != nil
        let shouldClearCustom = clearCustomTemplate && current.customPaperTemplateName != nil
        guard current.paperTemplate != template || current.paperColorStyle != colorStyle || hasPageOverride || shouldClearCustom else { return }
        current.paperTemplate = template
        current.paperColorStyle = colorStyle
        if current.pages.indices.contains(currentPageIndex) {
            current.pages[currentPageIndex].paperTemplate = nil
        }
        if shouldClearCustom {
            current.customPaperTemplateName = nil
            customTemplatePDFPage = nil
        }
        descriptor = current
        UserDefaults.standard.removeObject(forKey: paperPreferenceKey)
        if shouldClearCustom {
            enqueueStoreWrite(invalidating: url) { targetStore in
                try await targetStore.deleteBackgroundTemplatePDF()
                try await targetStore.saveDocument(current)
            }
        } else {
            persistDescriptor(current)
        }
    }

    private var isCurrentNoteProtected: Bool {
        appLock.isLocked || appLock.isNoteContentProtected(url)
    }

    private func cancelSensitiveWorkOnProtection() {
        pagesFollowUp.cancelPending()
        ocrFollowUp.cancelPending()
        ocrTask?.cancel()
        ocrTask = nil
        backgroundOCRTask?.cancel()
        backgroundOCRTask = nil
        templateImportTask?.cancel()
        templateImportTask = nil
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        audioTimelineController.stopAll()
        showingPDFExportSheet = false
        showsRecognizedTextSheet = false
        showsCoverPickerSheet = false
        showsInsertPageSheet = false
        showsPagesPopover = false
        showsTemplatePDFImporter = false
        editingNode = nil
        editingConnector = nil
    }

    private func importCustomTemplatePDF(from sourceURL: URL) {
        guard IPadHandwrittenAsyncActionPolicy.canStartTemplateImport(
            isProtected: isCurrentNoteProtected,
            isReadOnly: isReadOnly,
            suppressDisappearSave: suppressDisappearSave
        ) else { return }
        let targetURL = url
        let expectedGeneration = packageGeneration
        let expectedRoot = workspace.root?.standardizedFileURL
        templateImportTask?.cancel()
        templateImportTask = Task { @MainActor in
            defer { templateImportTask = nil }
            let importResult: Result<IPadImportedCustomPDFTemplate, Error> = await Task.detached(priority: .userInitiated) {
                Result { try IPadCustomPDFTemplateLoader.loadTemplate(from: sourceURL) }
            }.value
            guard canCommitAsyncAction(expectedURL: targetURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            switch importResult {
            case .success(let imported):
                applyImportedCustomTemplate(imported, targetURL: targetURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot)
            case .failure(let error):
                showTransientStatus(IPadCustomPDFTemplateLoader.localizedErrorMessage(for: error))
            }
        }
    }

    private func applyImportedCustomTemplate(
        _ imported: IPadImportedCustomPDFTemplate,
        targetURL: URL,
        expectedGeneration: Int,
        expectedRoot: URL?
    ) {
        guard var updated = descriptor else { return }
        let previousName = updated.customPaperTemplateName
        let previousPage = customTemplatePDFPage
        updated.customPaperTemplateName = imported.name
        descriptor = updated
        customTemplatePDFPage = imported.firstPage
        enqueueStoreWrite(invalidating: targetURL) { targetStore in
            let rollback = {
                if packageGeneration == expectedGeneration,
                   LeafspanWorkspacePathUtilities.isSamePath(url, targetURL),
                   descriptor?.customPaperTemplateName == imported.name {
                    descriptor?.customPaperTemplateName = previousName
                    customTemplatePDFPage = previousPage
                }
            }
            guard canCommitAsyncAction(isCancelled: false, expectedURL: targetURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else {
                rollback()
                return
            }
            do {
                try await targetStore.saveBackgroundTemplatePDF(imported.data)
                try await targetStore.saveDocument(updated)
                if packageGeneration == expectedGeneration,
                   LeafspanWorkspacePathUtilities.isSamePath(url, targetURL),
                   !isCurrentNoteProtected {
                    showTransientStatus(String(localized: "Custom PDF Template"))
                }
            } catch {
                rollback()
                throw error
            }
        }
    }

    private func canCommitAsyncAction(
        isCancelled: Bool = Task.isCancelled,
        expectedURL: URL,
        expectedGeneration: Int,
        expectedRoot: URL?
    ) -> Bool {
        IPadHandwrittenAsyncActionPolicy.canCommitPackageMutation(
            isCancelled: isCancelled,
            expectedURL: expectedURL,
            currentURL: url,
            expectedGeneration: expectedGeneration,
            currentGeneration: packageGeneration,
            expectedRoot: expectedRoot,
            currentRoot: workspace.root?.standardizedFileURL,
            suppressDisappearSave: suppressDisappearSave,
            isProtected: isCurrentNoteProtected
        )
    }

    private func canApplyPackageLoad(
        expectedURL: URL,
        expectedGeneration: Int,
        expectedRoot: URL?
    ) -> Bool {
        IPadHandwrittenAsyncActionPolicy.canApplyPackageLoadResult(
            isCancelled: Task.isCancelled,
            expectedURL: expectedURL,
            currentURL: url,
            expectedGeneration: expectedGeneration,
            currentGeneration: packageGeneration,
            expectedRoot: expectedRoot,
            currentRoot: workspace.root?.standardizedFileURL
        )
    }

    private func removeCustomTemplatePDF() {
        customTemplatePDFPage = nil
        guard var current = descriptor, current.customPaperTemplateName != nil else {
            enqueueStoreWrite(invalidating: url) { targetStore in
                try await targetStore.deleteBackgroundTemplatePDF()
            }
            return
        }
        current.customPaperTemplateName = nil
        descriptor = current
        enqueueStoreWrite(invalidating: url) { targetStore in
            try await targetStore.deleteBackgroundTemplatePDF()
            try await targetStore.saveDocument(current)
        }
    }

    private func updatePaperFormat(
        preset: LeafspanInkPaperPreset,
        orientation: LeafspanInkPageOrientation
    ) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let oldSize = current.pages.first?.coordinateSpace.canvasSize
            ?? current.paperPreset.canvasSize(orientation: current.orientation)
        let newSize = preset.canvasSize(orientation: orientation)
        current.paperPreset = preset
        current.orientation = orientation
        current.pages = current.pages.map { page in
            LeafspanInkPageDescriptor(
                id: page.id,
                coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: newSize),
                paperTemplate: page.paperTemplate
            )
        }
        LeafspanDiagramLayoutEngine.recenterNodes(in: &current, from: oldSize, to: newSize, clampInsidePaper: true)
        descriptor = current
        persistDescriptor(current)
        inkState.resetViewport()
    }

    private var diagramOverlay: some View {
        IPadCanvasDiagramOverlay(
            nodes: activePageNodes,
            connectors: activePageConnectors,
            viewport: inkState.viewport,
            isReadOnly: isReadOnly,
            isInteractive: !isReadOnly && (isShapeSelectMode || selectedNodeID != nil || connectingFromNodeID != nil),
            selectedNodeID: $selectedNodeID,
            connectingFromNodeID: $connectingFromNodeID,
            onMoveNode: { id, pt in moveNode(id, to: pt) },
            onResizeNode: { id, size in resizeNode(id, to: size) },
            onStyleNode: { id, fill, stroke in styleNode(id, fillHex: fill, strokeHex: stroke) },
            onCycleFillStyle: { id in cycleFillStyle(id) },
            onCycleFontFamily: { id in cycleFontFamily(id) },
            onDuplicateNode: { node in duplicateNode(node) },
            onSelectNode: { id in handleNodeTap(id) },
            onStartConnect: { id, style in
                pendingConnectorStyle = style
                connectingFromNodeID = (connectingFromNodeID == id) ? nil : id
            },
            onEditNode: { node in
                editingNodeTitle = node.title
                editingNodeShape = node.shape
                editingNodeFillStyle = node.effectiveFillStyle
                editingNodeFontFamily = node.effectiveFontFamily
                editingNodeRoughness = node.effectiveRoughness
                editingNode = node
            },
            onDeleteNode: { id in deleteNode(id) },
            onDeleteConnector: { id in deleteConnector(id) },
            onDisconnectNode: { id in disconnectNode(id) },
            onAddConnectedStep: { source in addConnectedStep(from: source) },
            onEditConnector: { conn in
                editingConnectorLabel = conn.label ?? ""
                editingConnectorStyle = conn.style
                editingConnectorFontFamily = conn.effectiveFontFamily
                editingConnector = conn
            },
            onQuickAddAtPoint: { pt in
                addFlowchartNode(shape: .rectangle, defaultTitle: String(localized: "Process"), atCanvasPoint: pt)
            },
            onOpenLink: onOpenLink
        )
    }

    private func resetEditHistory(clearAllPages: Bool = false) {
        diagramUndoStack.removeAll()
        diagramRedoStack.removeAll()
        pageClearUndoStack.removeAll()
        pageClearRedoStack.removeAll()
        editUndoOrder.removeAll()
        editRedoOrder.removeAll()
        if clearAllPages {
            pageEditHistoryByID.removeAll()
            inkState.requestResetAllUndoScopes()
        }
        pendingProgrammaticInkCallbacks = 0
        programmaticInkResetTask?.cancel()
        programmaticInkResetTask = nil
    }

    private func saveCurrentPageEditHistory(for pageID: LeafspanInkPageID) {
        pageEditHistoryByID[pageID] = IPadHandwrittenPageEditHistory(
            diagramUndoStack: diagramUndoStack,
            diagramRedoStack: diagramRedoStack,
            pageClearUndoStack: pageClearUndoStack,
            pageClearRedoStack: pageClearRedoStack,
            editUndoOrder: editUndoOrder,
            editRedoOrder: editRedoOrder
        )
    }

    private func restorePageEditHistory(for pageID: LeafspanInkPageID?) {
        let saved = pageID.flatMap { pageEditHistoryByID[$0] } ?? IPadHandwrittenPageEditHistory()
        diagramUndoStack = saved.diagramUndoStack
        diagramRedoStack = saved.diagramRedoStack
        pageClearUndoStack = saved.pageClearUndoStack
        pageClearRedoStack = saved.pageClearRedoStack
        editUndoOrder = saved.editUndoOrder
        editRedoOrder = saved.editRedoOrder
        pendingProgrammaticInkCallbacks = 0
        programmaticInkResetTask?.cancel()
        programmaticInkResetTask = nil
    }

    private func beginProgrammaticInkUndoRedo() {
        pendingProgrammaticInkCallbacks += 1
        programmaticInkResetTask?.cancel()
        programmaticInkResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            pendingProgrammaticInkCallbacks = 0
            programmaticInkResetTask = nil
        }
    }

    private var canUndoAny: Bool {
        inkState.canUndo || !diagramUndoStack.isEmpty || !pageClearUndoStack.isEmpty
    }

    private var canRedoAny: Bool {
        inkState.canRedo || !diagramRedoStack.isEmpty || !pageClearRedoStack.isEmpty
    }

    private func pushDiagramUndoSnapshot(from current: LeafspanInkDocumentDescriptor) {
        diagramUndoStack.append(IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
        if diagramUndoStack.count > 40 {
            diagramUndoStack.removeFirst(diagramUndoStack.count - 40)
        }
        diagramRedoStack.removeAll()
        pageClearRedoStack.removeAll()
        editUndoOrder.append(.diagram)
        if editUndoOrder.count > 80 {
            editUndoOrder.removeFirst(editUndoOrder.count - 80)
        }
        editRedoOrder.removeAll()
    }

    private func applyPageClearSnapshot(
        _ snap: IPadHandwrittenPageClearSnapshot,
        pushOppositeTo oppositeStack: inout [IPadHandwrittenPageClearSnapshot],
        pushOrderTo oppositeOrder: inout [IPadHandwrittenEditHistorySource]
    ) {
        guard var current = descriptor else { return }
        ocrTask?.cancel()
        ocrTask = nil
        backgroundOCRTask?.cancel()
        backgroundOCRTask = nil
        let currentInk = inkState.drawingPayload
        let currentOCR = LeafspanDiagramMutator.clearPageOCR(forPageID: currentPageID, in: &current)
        oppositeStack.append(
            IPadHandwrittenPageClearSnapshot(
                inkPayload: currentInk,
                diagram: IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors),
                ocrState: currentOCR
            )
        )
        oppositeOrder.append(.pageClear)
        inkState.replaceDrawingPayload(snap.inkPayload, clearsUndo: false)
        if let layer = loadedLayer {
            pagePayloadCache.set(snap.inkPayload, for: layer.id)
        }
        scheduleSave(payload: snap.inkPayload)
        current.nodes = snap.diagram.nodes
        current.connectors = snap.diagram.connectors
        LeafspanDiagramMutator.restorePageOCR(snap.ocrState, forPageID: currentPageID, in: &current)
        descriptor = current
        selectedNodeID = nil
        connectingFromNodeID = nil
        persistDescriptor(current)
    }

    private func performUnifiedUndo() {
        guard loadedLayer != nil else { return }
        if let last = editUndoOrder.last {
            editUndoOrder.removeLast()
            switch last {
            case .pageClear:
                if let snap = pageClearUndoStack.popLast(), descriptor != nil {
                    applyPageClearSnapshot(
                        snap,
                        pushOppositeTo: &pageClearRedoStack,
                        pushOrderTo: &editRedoOrder
                    )
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .diagram:
                if let snap = diagramUndoStack.popLast(), var current = descriptor {
                    diagramRedoStack.append(IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
                    editRedoOrder.append(.diagram)
                    current.nodes = snap.nodes
                    current.connectors = snap.connectors
                    descriptor = current
                    selectedNodeID = nil
                    connectingFromNodeID = nil
                    persistDescriptor(current)
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .ink:
                if inkState.canUndo {
                    editRedoOrder.append(.ink)
                    beginProgrammaticInkUndoRedo()
                    inkState.undo()
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            }
        }
        if let snap = pageClearUndoStack.popLast(), descriptor != nil {
            applyPageClearSnapshot(
                snap,
                pushOppositeTo: &pageClearRedoStack,
                pushOrderTo: &editRedoOrder
            )
        } else if inkState.canUndo {
            editRedoOrder.append(.ink)
            beginProgrammaticInkUndoRedo()
            inkState.undo()
        } else if let snap = diagramUndoStack.popLast(), var current = descriptor {
            diagramRedoStack.append(IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
            editRedoOrder.append(.diagram)
            current.nodes = snap.nodes
            current.connectors = snap.connectors
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        }
    }

    private func performUnifiedRedo() {
        guard loadedLayer != nil else { return }
        if let last = editRedoOrder.last {
            editRedoOrder.removeLast()
            switch last {
            case .pageClear:
                if let snap = pageClearRedoStack.popLast(), descriptor != nil {
                    applyPageClearSnapshot(
                        snap,
                        pushOppositeTo: &pageClearUndoStack,
                        pushOrderTo: &editUndoOrder
                    )
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .diagram:
                if let snap = diagramRedoStack.popLast(), var current = descriptor {
                    diagramUndoStack.append(IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
                    editUndoOrder.append(.diagram)
                    current.nodes = snap.nodes
                    current.connectors = snap.connectors
                    descriptor = current
                    selectedNodeID = nil
                    connectingFromNodeID = nil
                    persistDescriptor(current)
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .ink:
                if inkState.canRedo {
                    editUndoOrder.append(.ink)
                    beginProgrammaticInkUndoRedo()
                    inkState.redo()
                    return
                }
            }
        }
        if let snap = pageClearRedoStack.popLast(), descriptor != nil {
            applyPageClearSnapshot(
                snap,
                pushOppositeTo: &pageClearUndoStack,
                pushOrderTo: &editUndoOrder
            )
        } else if inkState.canRedo {
            editUndoOrder.append(.ink)
            beginProgrammaticInkUndoRedo()
            inkState.redo()
        } else if let snap = diagramRedoStack.popLast(), var current = descriptor {
            diagramUndoStack.append(IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
            editUndoOrder.append(.diagram)
            current.nodes = snap.nodes
            current.connectors = snap.connectors
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        }
    }

    private func autoArrangeDiagramVertically() {
        guard let current = descriptor else { return }
        guard activePageNodes.count >= 2 else { return }
        var draft = current
        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &draft,
            pageID: currentPageID,
            canvasSize: activeCanvasSize,
            isInfinite: isInfiniteCanvas
        )
        guard arranged > 0 else { return }
        pushDiagramUndoSnapshot(from: current)
        descriptor = draft
        persistDescriptor(draft)
    }

    private func alignDiagramCenterX() {
        guard let current = descriptor else { return }
        var draft = current
        guard LeafspanDiagramLayoutEngine.alignCenterX(in: &draft, pageID: currentPageID) else { return }
        pushDiagramUndoSnapshot(from: current)
        descriptor = draft
        persistDescriptor(draft)
    }

    private func consumePendingInsertionIfReady() {
        guard let binding = insertionRequest,
              let raw = binding.wrappedValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              descriptor != nil else { return }
        binding.wrappedValue = nil
        addStudyReferenceCard(text: raw)
    }

    private func addStudyReferenceCard(text: String) {
        onActivate?()
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let node = IPadHandwrittenOCRGeometry.makeStudyReferenceCard(
            text: text,
            pageID: currentPageID,
            existingCount: activePageNodes.count,
            zoomScale: inkState.zoomScale,
            contentOffset: inkState.contentOffset,
            canvasSize: activeCanvasSize,
            isInfiniteCanvas: isInfiniteCanvas
        )
        current.nodes.append(node)
        descriptor = current
        isShapeSelectMode = true
        selectedNodeID = node.id
        persistDescriptor(current)
        showTransientStatus(String(localized: "Added PDF reference card"))
    }

    private func addFlowchartNode(
        shape: LeafspanCanvasNodeShape,
        defaultTitle: String,
        atCanvasPoint customPoint: CGPoint? = nil
    ) {
        onActivate?()
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let existingCount = activePageNodes.count
        let safeZoom = max(0.25, Double(inkState.zoomScale))
        let viewOriginX = max(0, Double(inkState.contentOffset.x)) / safeZoom
        let viewOriginY = max(0, Double(inkState.contentOffset.y)) / safeZoom
        let rawX = customPoint.map { Double($0.x) } ?? (viewOriginX + 200.0 + Double((existingCount % 3) * 175))
        let rawY = customPoint.map { Double($0.y) } ?? (viewOriginY + 190.0 + Double(((existingCount / 3) % 4) * 105))
        let maxX = isInfiniteCanvas ? 4500.0 : max(140.0, Double(activeCanvasSize.width) - 110.0)
        let maxY = isInfiniteCanvas ? 3300.0 : max(140.0, Double(activeCanvasSize.height) - 90.0)
        let baseX = min(maxX, max(110.0, rawX))
        let baseY = min(maxY, max(110.0, rawY))
        let width: Double = shape == .diamond ? 150 : 164
        let height: Double = shape == .diamond ? 96 : (shape == .sticky ? 110 : 60)
        let node = LeafspanCanvasNode(
            pageID: currentPageID,
            shape: shape,
            title: defaultTitle,
            x: baseX,
            y: baseY,
            width: width,
            height: height,
            fillStyle: shape == .sticky || shape == .text ? .solid : .hachure,
            fontFamily: .handwritten,
            roughness: 1.0
        )
        current.nodes.append(node)
        descriptor = current
        isShapeSelectMode = true
        selectedNodeID = node.id
        persistDescriptor(current)
    }

    private func handleNodeTap(_ id: String) {
        onActivate?()
        if let sourceID = connectingFromNodeID, sourceID != id {
            guard var current = descriptor else { return }
            var draft = current
            if LeafspanDiagramMutator.connectNodes(
                in: &draft,
                pageID: currentPageID,
                from: sourceID,
                to: id,
                style: pendingConnectorStyle
            ) != nil {
                pushDiagramUndoSnapshot(from: current)
                current = draft
                descriptor = current
                persistDescriptor(current)
            }
            connectingFromNodeID = nil
            selectedNodeID = id
        } else {
            selectedNodeID = (selectedNodeID == id) ? nil : id
            connectingFromNodeID = nil
        }
    }

    private func moveNode(_ id: String, to point: CGPoint) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        let minX = max(60.0, current.nodes[idx].width / 2 + 12)
        let minY = max(60.0, current.nodes[idx].height / 2 + 12)
        current.nodes[idx].x = max(minX, Double(point.x))
        current.nodes[idx].y = max(minY, Double(point.y))
        descriptor = current
        persistDescriptor(current)
    }

    private func resizeNode(_ id: String, to size: CGSize) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        current.nodes[idx].width = max(80, Double(size.width))
        current.nodes[idx].height = max(40, Double(size.height))
        descriptor = current
        persistDescriptor(current)
    }

    private func styleNode(_ id: String, fillHex: String?, strokeHex: String?) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        current.nodes[idx].fillColorHex = fillHex
        current.nodes[idx].strokeColorHex = strokeHex
        descriptor = current
        persistDescriptor(current)
    }

    private func cycleFillStyle(_ id: String) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        let order: [LeafspanCanvasFillStyle] = [.hachure, .crossHatch, .solid]
        let cur = current.nodes[idx].effectiveFillStyle
        let next = order[((order.firstIndex(of: cur) ?? 0) + 1) % order.count]
        current.nodes[idx].fillStyle = next
        descriptor = current
        persistDescriptor(current)
        let label: String = switch next {
        case .hachure: String(localized: "Hachure")
        case .crossHatch: String(localized: "Cross-Hatch")
        case .solid: String(localized: "Solid")
        }
        showTransientStatus(label)
    }

    private func cycleFontFamily(_ id: String) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        let order: [LeafspanCanvasFontFamily] = [.handwritten, .sans, .code]
        let cur = current.nodes[idx].effectiveFontFamily
        let next = order[((order.firstIndex(of: cur) ?? 0) + 1) % order.count]
        current.nodes[idx].fontFamily = next
        descriptor = current
        persistDescriptor(current)
        let label: String = switch next {
        case .handwritten: String(localized: "Handwritten")
        case .sans: String(localized: "Sans")
        case .code: String(localized: "Code")
        }
        showTransientStatus(label)
    }

    private func duplicateNode(_ source: LeafspanCanvasNode) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let clone = LeafspanDiagramMutator.duplicateNode(source, in: &current)
        descriptor = current
        selectedNodeID = clone.id
        persistDescriptor(current)
    }

    private func addConnectedStep(from source: LeafspanCanvasNode) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        let created = LeafspanDiagramMutator.addConnectedStep(
            from: source,
            in: &current,
            nextTitle: String(localized: "Next Step"),
            connectorStyle: .curved,
            canvasSize: activeCanvasSize,
            isInfinite: isInfiniteCanvas
        )
        descriptor = current
        isShapeSelectMode = true
        selectedNodeID = created.node.id
        connectingFromNodeID = nil
        persistDescriptor(current)
    }

    private func updateNode(
        _ id: String,
        title newTitle: String,
        shape newShape: LeafspanCanvasNodeShape,
        fillStyle: LeafspanCanvasFillStyle,
        fontFamily: LeafspanCanvasFontFamily,
        roughness: Double
    ) {
        let cleaned = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        current.nodes[idx].title = cleaned
        current.nodes[idx].shape = newShape
        current.nodes[idx].fillStyle = fillStyle
        current.nodes[idx].fontFamily = fontFamily
        current.nodes[idx].roughness = roughness
        let shape = newShape
        let padX: CGFloat = shape == .diamond ? 56 : 32
        let padY: CGFloat = shape == .diamond ? 36 : 24
        let maxInnerWidth: CGFloat = shape == .diamond ? 240 : 300
        let ctFont = LeafspanSketchFont.ctFont(for: fontFamily, size: 15.0, bold: shape != .text)
        let measured = LeafspanSketchFont.measureText(cleaned, font: ctFont, maxWidth: maxInnerWidth)
        let neededWidth = ceil(measured.width) + padX
        let neededHeight = ceil(measured.height) + padY
        current.nodes[idx].width = max(current.nodes[idx].width, min(360, Double(neededWidth)))
        current.nodes[idx].height = max(current.nodes[idx].height, Double(neededHeight))
        descriptor = current
        persistDescriptor(current)
    }

    private func updateConnector(
        _ id: String,
        label: String,
        style: LeafspanCanvasConnectorStyle,
        fontFamily: LeafspanCanvasFontFamily
    ) {
        guard var current = descriptor,
              let idx = current.connectors.firstIndex(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        current.connectors[idx].label = cleaned.isEmpty ? nil : cleaned
        current.connectors[idx].style = style
        current.connectors[idx].fontFamily = fontFamily
        descriptor = current
        persistDescriptor(current)
    }

    private func reverseConnector(_ id: String) {
        guard var current = descriptor,
              current.connectors.contains(where: { $0.id == id }) else { return }
        pushDiagramUndoSnapshot(from: current)
        LeafspanDiagramMutator.reverseConnector(id, in: &current)
        descriptor = current
        persistDescriptor(current)
    }

    private func deleteConnector(_ id: String) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        current.connectors.removeAll { $0.id == id }
        descriptor = current
        persistDescriptor(current)
    }

    private func disconnectNode(_ id: String) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        LeafspanDiagramMutator.disconnectNode(id, in: &current)
        descriptor = current
        persistDescriptor(current)
    }

    private func deleteNode(_ id: String) {
        guard var current = descriptor else { return }
        pushDiagramUndoSnapshot(from: current)
        LeafspanDiagramMutator.deleteNode(id, in: &current)
        descriptor = current
        if selectedNodeID == id { selectedNodeID = nil }
        if connectingFromNodeID == id { connectingFromNodeID = nil }
        persistDescriptor(current)
    }

    private func persistDescriptor(_ updated: LeafspanInkDocumentDescriptor) {
        enqueueStoreWrite(invalidating: url) { targetStore in
            try await targetStore.saveDocument(updated)
        }
    }

    /// Runs package writes one after another per canonical bundle path across view
    /// instances so an older snapshot can never land on disk after a newer one.
    private func enqueueStoreWrite(
        invalidating targetURL: URL,
        _ write: @escaping @MainActor (LeafspanInkPackageStore) async throws -> Void
    ) {
        guard !suppressDisappearSave else { return }
        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: targetURL) { resolvedURL in
            try await write(LeafspanInkPackageStore(rootURL: resolvedURL))
            if targetURL.standardizedFileURL == url.standardizedFileURL { saveErrorMessage = nil; failedStoreWriteRetry = nil }
        } onError: { error in
            guard targetURL.standardizedFileURL == url.standardizedFileURL else { return }
            saveErrorMessage = error.localizedDescription
            failedStoreWriteRetry = { enqueueStoreWrite(invalidating: targetURL, write) }
        }
    }

    private func saveRecoveryCopy() {
        let targetURL = url
        let payloads = IPadSaveRecoveryHelper.collectInkLayerPayloads(descriptor: descriptor, cachedPayloads: pagePayloadCache.snapshot(), activeLayer: loadedLayer, activePayload: loadedLayer != nil ? inkState.drawingPayload : nil)
        IPadSaveRecoveryHelper.performInkPackageRecoveryCopy(targetURL: targetURL, descriptor: descriptor, layerPayloads: payloads, isStillCurrent: { targetURL.standardizedFileURL == url.standardizedFileURL }, onSuccess: { msg in saveErrorMessage = nil; failedStoreWriteRetry = nil; workspace.refresh(); showTransientStatus(msg) }, onError: { saveErrorMessage = $0 })
    }

    private var handwrittenModePill: some View {
        IPadHandwrittenModePill(
            isReadOnly: isReadOnly,
            surfaceColor: appearance.theme.surface,
            canvasColor: appearance.theme.canvas,
            hairlineColor: appearance.theme.hairline,
            inkColor: appearance.theme.ink,
            secondaryInkColor: appearance.theme.secondaryInk,
            onSelectRead: {
                onActivate?()
                pagesFollowUp.cancelPending()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isReadOnly = true
                    isShapeSelectMode = false
                    selectedNodeID = nil
                    connectingFromNodeID = nil
                    editingNode = nil
                    editingConnector = nil
                    activePageConfirmation = nil
                }
            },
            onSelectEdit: {
                onActivate?()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) { isReadOnly = false }
            }
        )
    }

    private func applyToolSettings() {
        let swatch = inkSwatches[min(selectedSwatchIndex, inkSwatches.count - 1)].color
        let isHighlighter = inkState.tool.kind == .highlighter
        let width: Double
        if isHighlighter {
            width = strokeWidthTier == 0 ? 12 : (strokeWidthTier == 1 ? 18 : 26)
        } else {
            width = strokeWidthTier == 0 ? 2.0 : (strokeWidthTier == 1 ? 3.5 : 6.0)
        }
        inkState.tool.color = swatch
        inkState.tool.width = width
        inkState.tool.opacity = isHighlighter ? 0.42 : 1.0
    }

    private var currentToolMatchesSavedPreset: Bool {
        brushPresets.contains {
            $0.matches(
                kind: inkState.tool.kind,
                brushStyle: inkState.tool.brushStyle,
                swatchIndex: selectedSwatchIndex,
                widthTier: strokeWidthTier
            )
        }
    }

    private var canSaveCurrentBrushPreset: Bool {
        (inkState.tool.kind == .pen || inkState.tool.kind == .highlighter)
            && brushPresets.count < LeafspanInkBrushPreset.maxPresets
            && !currentToolMatchesSavedPreset
    }

    private func loadBrushPresets() {
        brushPresets = LeafspanInkBrushPresetStore.decode(from: brushPresetsData.isEmpty ? nil : brushPresetsData)
    }

    private func persistBrushPresets(_ updated: [LeafspanInkBrushPreset]) {
        brushPresets = updated
        if let encoded = LeafspanInkBrushPresetStore.encode(updated) {
            brushPresetsData = encoded
        }
    }

    private func applyBrushPreset(_ preset: LeafspanInkBrushPreset) {
        isShapeSelectMode = false
        isLaserPointerMode = false
        inkState.tool.kind = preset.kind
        if preset.kind == .pen {
            inkState.tool.brushStyle = preset.brushStyle
        }
        selectedSwatchIndex = min(max(preset.swatchIndex, 0), max(0, inkSwatches.count - 1))
        strokeWidthTier = min(max(preset.widthTier, 0), 2)
        applyToolSettings()
        IPadHandwrittenHaptics.selectionChanged()
        showTransientStatus(IPadHandwrittenToolStyleHelper.brushPresetLabel(for: preset, swatches: inkSwatches))
    }

    private func saveCurrentBrushPreset() {
        let result = LeafspanInkBrushPresetStore.saveCurrent(
            kind: inkState.tool.kind,
            brushStyle: inkState.tool.brushStyle,
            swatchIndex: selectedSwatchIndex,
            widthTier: strokeWidthTier,
            into: brushPresets
        )
        if result.added != nil {
            persistBrushPresets(result.presets)
            IPadHandwrittenHaptics.selectionChanged()
            showTransientStatus(String(localized: "Saved Brush Preset"))
        } else if result.wasDuplicate {
            showTransientStatus(String(localized: "Preset already saved"))
        } else if result.reachedLimit {
            showTransientStatus(String(format: String(localized: "Up to %d presets"), LeafspanInkBrushPreset.maxPresets))
        }
    }

    private func deleteBrushPreset(id: String) {
        let updated = LeafspanInkBrushPresetStore.remove(id: id, from: brushPresets)
        persistBrushPresets(updated)
        IPadHandwrittenHaptics.selectionChanged()
    }

    private func resetBrushPresets() {
        persistBrushPresets(LeafspanInkBrushPreset.defaultPresets)
        IPadHandwrittenHaptics.selectionChanged()
        showTransientStatus(String(localized: "Default presets restored"))
    }

    private func loadPackage() async {
        loadErrorMessage = nil
        // Nothing is loaded in the canvas until `loadPagePayload` finishes for this document.
        pageLoadTask?.cancel()
        preloadTask?.cancel()
        preloadTask = nil
        templateImportTask?.cancel()
        templateImportTask = nil
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        pagePayloadCache.removeAll()
        loadedLayer = nil
        packageGeneration &+= 1
        let expectedURL = url
        let expectedGeneration = packageGeneration
        let expectedRoot = workspace.root?.standardizedFileURL

        resetEditHistory(clearAllPages: true)
        configureInkStateCallbacks()
        applyToolSettings()

        let packageStore = store
        do {
            await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: expectedURL)
            guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            if let existing = try await packageStore.loadDocument(), !existing.pages.isEmpty {
                guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
                await applyExistingPackage(existing, using: packageStore, expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot)
            } else {
                try await createInitialPackage(using: packageStore, expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot)
            }
            guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            currentPageIndex = IPadHandwrittenPageNavigationPolicy.initialPageIndex(
                explicitPage: initialPage,
                sessionPage: workspace.document(at: url).flatMap { foundation.session(for: $0).viewport.page },
                pageCount: descriptor?.pages.count ?? 1
            )
            await loadPagePayload(at: currentPageIndex)
            guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            consumePendingInsertionIfReady()
        } catch {
            guard !IPadHandwrittenAsyncActionPolicy.shouldIgnorePackageLoadError(
                error,
                isCancelled: Task.isCancelled,
                expectedURL: expectedURL,
                currentURL: url,
                expectedGeneration: expectedGeneration,
                currentGeneration: packageGeneration,
                expectedRoot: expectedRoot,
                currentRoot: workspace.root?.standardizedFileURL
            ) else { return }
            loadErrorMessage = error.localizedDescription
            statusMessage = error.localizedDescription
        }
    }

    private func configureInkStateCallbacks() {
        inkState.onDrawingChange = nil
        inkState.onDrawingRevisionChange = {
            if pendingProgrammaticInkCallbacks > 0 {
                pendingProgrammaticInkCallbacks -= 1
                if pendingProgrammaticInkCallbacks == 0 {
                    programmaticInkResetTask?.cancel()
                    programmaticInkResetTask = nil
                }
            } else {
                onActivate?()
                editUndoOrder.append(.ink)
                if editUndoOrder.count > 80 {
                    editUndoOrder.removeFirst(editUndoOrder.count - 80)
                }
                editRedoOrder.removeAll()
                diagramRedoStack.removeAll()
                pageClearRedoStack.removeAll()
            }
            scheduleSave()
        }
        inkState.onGestureFeedback = { feedback in
            switch feedback {
            case .undid:
                showTransientStatus(String(localized: "Undid"))
            case .redid:
                showTransientStatus(String(localized: "Redid"))
            case .palmRejectionEnabled:
                showTransientStatus(String(localized: "Apple Pencil detected · Palm rejection on"))
            }
        }
        inkState.onFirstPencilDetected = {
            guard IPadPencilKitInkCanvas.shouldAutoEnablePalmRejection(
                isPad: UIDevice.current.userInterfaceIdiom == .pad,
                isReadOnly: isReadOnly,
                fingerDraws: inkState.inputPolicy.fingerDraws,
                alreadySuggested: palmRejectionAutoSuggested
            ) else { return }
            palmRejectionAutoSuggested = true
            inkState.inputPolicy.fingerDraws = false
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showTransientStatus(String(localized: "Apple Pencil detected · Palm rejection on"))
        }
        inkState.onEraserAutoReturned = { _ in
            showTransientStatus(String(localized: "Switched back to previous tool"))
        }
        inkState.onShapeSnapped = { kind in
            let title: String
            switch kind {
            case .line: title = String(localized: "Snapped to Line")
            case .circle: title = String(localized: "Snapped to Circle")
            case .ellipse: title = String(localized: "Snapped to Ellipse")
            case .rectangle: title = String(localized: "Snapped to Rectangle")
            case .triangle: title = String(localized: "Snapped to Triangle")
            }
            showTransientStatus(title)
        }
    }

    private func applyExistingPackage(
        _ loaded: LeafspanInkDocumentDescriptor,
        using packageStore: LeafspanInkPackageStore,
        expectedURL: URL,
        expectedGeneration: Int,
        expectedRoot: URL?
    ) async {
        var existing = loaded
        if existing.paperTemplate == .dotGrid,
           let savedRaw = UserDefaults.standard.string(forKey: paperPreferenceKey),
           let legacyTemplate = LeafspanInkPaperTemplate(rawValue: savedRaw) {
            if legacyTemplate != .dotGrid {
                existing.paperTemplate = legacyTemplate
                try? await packageStore.saveDocument(existing)
            }
            UserDefaults.standard.removeObject(forKey: paperPreferenceKey)
        }
        guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
        paperTemplate = existing.paperTemplate
        paperColorStyle = existing.paperColorStyle
        descriptor = existing
        if existing.customPaperTemplateName != nil,
           let templateData = try? await packageStore.loadBackgroundTemplatePDF(),
           let templateDoc = PDFDocument(data: templateData) {
            guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            customTemplatePDFPage = templateDoc.page(at: 0)
        } else {
            guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            customTemplatePDFPage = nil
        }
        let report = try? await packageStore.verifyPackageIntegrity()
        guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
        if let report, !report.isComplete,
           (!report.evictedLayerIDs.isEmpty || report.hasUnresolvedConflicts || LeafspanCloudFileInspector.isCloudBackedURL(url)) {
            packageIntegrityReport = report
            if !report.evictedLayerIDs.isEmpty {
                IPadCloudDownloadActions.triggerDownload(for: url)
            }
        } else {
            packageIntegrityReport = nil
        }
    }

    private func createInitialPackage(
        using packageStore: LeafspanInkPackageStore,
        expectedURL: URL,
        expectedGeneration: Int,
        expectedRoot: URL?
    ) async throws {
        let seed = IPadHandwrittenPageNavigationPolicy.makeDefaultDocumentDescriptor()
        try await packageStore.saveDocument(seed.descriptor)
        try await packageStore.savePayload(Data(), for: seed.initialLayer)
        guard canApplyPackageLoad(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
        paperTemplate = seed.descriptor.paperTemplate
        paperColorStyle = seed.descriptor.paperColorStyle
        descriptor = seed.descriptor
        packageIntegrityReport = nil
    }

    private func syncExternalInitialPage(_ newPage: Int?) {
        let sessionPage = workspace.document(at: url).flatMap { foundation.session(for: $0).viewport.page }
        if let target = IPadHandwrittenPageNavigationPolicy.externalPageIndex(
            requestedPage: newPage,
            currentIndex: currentPageIndex,
            pageCount: descriptor?.pages.count ?? 0,
            latestSessionPage: sessionPage
        ) {
            currentPageIndex = target
        }
    }

    private func layerForPage(at index: Int) -> LeafspanInkLayerDescriptor? {
        guard let descriptor, index >= 0, index < descriptor.pages.count else { return nil }
        let pageID = descriptor.pages[index].id
        return descriptor.layers.first { $0.pageID == pageID }
    }

    private func retryCurrentPageLoad() {
        pageLoadTask?.cancel()
        pageLoadTask = Task { await loadPagePayload(at: currentPageIndex) }
    }

    private func downloadAndRetryCurrentPageLoad() {
        IPadCloudDownloadActions.triggerDownload(for: url)
        retryCurrentPageLoad()
    }

    private func loadPagePayload(at index: Int) async {
        loadedLayer = nil
        pageLoadErrorMessage = nil
        pageLoadErrorIsCloudEvicted = false
        guard let layer = layerForPage(at: index) else {
            guard !Task.isCancelled, currentPageIndex == index else { return }
            inkState.replaceDrawingPayload(Data())
            return
        }
        if let cachedPayload = pagePayloadCache.payload(for: layer.id) {
            guard !Task.isCancelled,
                  layerForPage(at: currentPageIndex)?.pageID == layer.pageID else { return }
            inkState.activeUndoScopeKey = layer.pageID.rawValue
            inkState.replaceDrawingPayload(cachedPayload, clearsUndo: false)
            loadedLayer = layer
            scheduleNeighborPreload(around: index)
            return
        }
        // Let queued writes (e.g. the ink of the page just left, a duplicated
        // page's copy, or a just-closed view's flush) land before reading back.
        await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: url)
        let result = await IPadInkPagePayloadLoader.fetchPayload {
            try await store.loadPayload(for: layer)
        }
        guard !Task.isCancelled,
              layerForPage(at: currentPageIndex)?.pageID == layer.pageID else { return }
        switch result {
        case .loaded(let payload):
            pagePayloadCache.set(payload, for: layer.id)
            inkState.activeUndoScopeKey = layer.pageID.rawValue
            inkState.replaceDrawingPayload(payload, clearsUndo: false)
            loadedLayer = layer
            scheduleNeighborPreload(around: index)
            if let existingReport = packageIntegrityReport {
                let generation = packageGeneration
                let updatedReport = await IPadInkPagePayloadLoader.reconcileIntegrityReportAfterPageLoad(
                    currentReport: existingReport
                ) {
                    try await store.verifyPackageIntegrity()
                }
                guard !Task.isCancelled, generation == packageGeneration else { return }
                packageIntegrityReport = updatedReport
            }
        case .failed(let message, let isCloudEvicted):
            // Never cache Data() or bind loadedLayer on read failure, so a
            // subsequent save/page turn cannot overwrite intact ink on disk.
            loadedLayer = nil
            inkState.replaceDrawingPayload(Data())
            pageLoadErrorMessage = message
            pageLoadErrorIsCloudEvicted = isCloudEvicted
            if isCloudEvicted {
                IPadCloudDownloadActions.triggerDownload(for: url)
            }
        }
    }

    private func scheduleNeighborPreload(around index: Int) {
        preloadTask?.cancel()
        guard let currentDesc = descriptor else { return }
        let neighbors = IPadInkPagePayloadCache.neighborIndices(
            around: index,
            pageCount: currentDesc.pages.count
        )
        let targets: [LeafspanInkLayerDescriptor] = neighbors.compactMap { neighborIndex in
            guard let layer = layerForPage(at: neighborIndex),
                  !pagePayloadCache.contains(layerID: layer.id) else {
                return nil
            }
            return layer
        }
        guard !targets.isEmpty else { return }
        let targetStore = store
        let generation = packageGeneration
        preloadTask = Task { @MainActor in
            for layer in targets {
                guard !Task.isCancelled, generation == packageGeneration else { return }
                if pagePayloadCache.contains(layerID: layer.id) { continue }
                let result = await IPadInkPagePayloadLoader.fetchPayload {
                    try await targetStore.loadPayload(for: layer)
                }
                guard !Task.isCancelled, generation == packageGeneration else { return }
                if case .loaded(let loaded) = result {
                    pagePayloadCache.set(loaded, for: layer.id)
                }
            }
        }
    }

    /// Shows the page at `index`. When the index does not change (the page list changed
    /// under it), `onChange(of: currentPageIndex)` does not fire, so load it here.
    /// Callers flush the loaded ink and clear `loadedLayer` first.
    private func showPage(at index: Int) {
        guard index != currentPageIndex else {
            pageLoadTask?.cancel()
            loadedLayer = nil
            selectedNodeID = nil
            connectingFromNodeID = nil
            resetEditHistory()
            pageLoadTask = Task {
                await loadPagePayload(at: index)
            }
            return
        }
        currentPageIndex = index
    }

    private var activePagePaperTemplate: LeafspanInkPaperTemplate {
        guard let desc = descriptor, desc.pages.indices.contains(currentPageIndex) else {
            return paperTemplate
        }
        return desc.effectivePaperTemplate(for: desc.pages[currentPageIndex])
    }

    private func updateCoverStyle(_ style: LeafspanNotebookCoverStyle) {
        guard var current = descriptor else { return }
        let normalized: LeafspanNotebookCoverStyle? = (style == .none) ? nil : style
        guard current.coverStyle != normalized else { return }
        current.coverStyle = normalized
        descriptor = current
        let key = url.standardizedFileURL.path
        IPadNotebookCoverCache.shared.setCoverStyle(style, forPath: key)
        NotificationCenter.default.post(name: .leafspanThumbnailDidInvalidate, object: key)
        persistDescriptor(current)
    }

    private func insertNewPage(
        position: LeafspanDiagramMutator.PageInsertionPosition,
        template: LeafspanInkPaperTemplate
    ) {
        saveTask?.cancel()
        guard var current = descriptor else { return }
        let inserted = LeafspanDiagramMutator.insertPage(
            position: position,
            currentIndex: currentPageIndex,
            paperTemplate: template,
            in: &current
        )
        audioTimelineController.adjustMarkersForInsertedPage(at: inserted.insertIndex)
        descriptor = current
        if loadedLayer != nil {
            flushCurrentPageSync()
        } else {
            persistDescriptor(current)
        }
        if let previousPageID = loadedLayer?.pageID {
            saveCurrentPageEditHistory(for: previousPageID)
        }
        loadedLayer = nil
        IPadHandwrittenHaptics.pageTurn()
        showPage(at: inserted.insertIndex)
    }

    private func addNewPage() {
        saveTask?.cancel()
        guard var current = descriptor else { return }
        let nextNumber = current.pages.count + 1
        let pageID = LeafspanInkPageID(rawValue: "page-\(nextNumber)-\(UUID().uuidString.prefix(6))")
        let layerID = LeafspanInkLayerID(rawValue: "layer-\(pageID.rawValue)")
        let pageCanvasSize = current.paperPreset.canvasSize(orientation: current.orientation)
        current.pages.append(
            LeafspanInkPageDescriptor(
                id: pageID,
                coordinateSpace: LeafspanInkCoordinateSpace(
                    canvasSize: pageCanvasSize
                )
            )
        )
        current.layers.append(
            LeafspanInkLayerDescriptor(id: layerID, pageID: pageID)
        )
        descriptor = current
        // Save the loaded page's ink (to the layer it came from) together with the new
        // page list in one queued write, then let the index change load the new page.
        if loadedLayer != nil {
            flushCurrentPageSync()
        } else {
            persistDescriptor(current)
        }
        if let previousPageID = loadedLayer?.pageID {
            saveCurrentPageEditHistory(for: previousPageID)
        }
        loadedLayer = nil
        let targetIndex = current.pages.count - 1
        if currentPageIndex == targetIndex {
            IPadHandwrittenHaptics.pageTurn()
        }
        currentPageIndex = targetIndex
    }

    private func scheduleSave(payload explicitPayload: Data? = nil) {
        saveTask?.cancel()
        // While a page is loading nothing is loaded: those strokes belong to no layer yet
        // and would otherwise be written to the page being loaded.
        guard !suppressDisappearSave,
              let layer = loadedLayer,
              let scheduledDoc = descriptor else { return }
        let generation = packageGeneration
        let targetURL = url
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            let resolvedPayload: Data?
            if let explicitPayload {
                resolvedPayload = explicitPayload
            } else {
                resolvedPayload = await inkState.serializedDrawingPayload()
            }
            guard let payload = resolvedPayload, generation == packageGeneration else { return }
            pagePayloadCache.set(payload, for: layer.id)
            // Write the descriptor as it is now, not the copy taken when the stroke ended,
            // so shape/paper edits made in the meantime are not rolled back on disk.
            // If the package was reloaded meanwhile, fall back to the scheduled snapshot.
            let doc = (generation == packageGeneration ? descriptor : nil) ?? scheduledDoc
            if let existingReport = packageIntegrityReport {
                enqueueStoreWrite(invalidating: targetURL) { packageStore in
                    try await packageStore.savePayload(payload, for: layer)
                    try await packageStore.saveDocument(doc)
                    let reverified = try? await packageStore.verifyPackageIntegrity()
                    guard generation == packageGeneration else { return }
                    if IPadInkPagePayloadLoader.shouldClearIntegrityReport(
                        currentReport: existingReport,
                        reverifiedReport: reverified
                    ) {
                        packageIntegrityReport = nil
                    } else if let reverified {
                        packageIntegrityReport = reverified
                    }
                }
            } else {
                enqueueStoreWrite(invalidating: targetURL) { packageStore in
                    try await packageStore.savePayload(payload, for: layer)
                    try await packageStore.saveDocument(doc)
                }
            }
            scheduleBackgroundOCRIndex(
                for: layer,
                payload: payload,
                generation: generation
            )
        }
    }

    private func handleCurrentPageIndexChange(_ newIndex: Int) {
        if let workspaceDoc = workspace.document(at: url) {
            foundation.updateSession(document: workspaceDoc) { session in
                session.viewport.page = newIndex + 1
            }
        }
        // A page move/delete can shift the index of the page that is already loaded.
        // The canvas still holds the right ink, so keep it instead of saving and reloading.
        if let loaded = loadedLayer, layerForPage(at: newIndex)?.pageID == loaded.pageID {
            return
        }
        saveTask?.cancel()
        pageLoadTask?.cancel()
        ocrTask?.cancel()
        ocrTask = nil
        backgroundOCRTask?.cancel()
        backgroundOCRTask = nil
        // Save the ink only to the layer it was loaded from, never to
        // `layerForPage(at: oldIndex)` of a descriptor that may already have changed.
        flushCurrentPageSync()
        if let previousPageID = loadedLayer?.pageID {
            saveCurrentPageEditHistory(for: previousPageID)
        }
        loadedLayer = nil
        pageLoadErrorMessage = nil
        pageLoadErrorIsCloudEvicted = false
        selectedNodeID = nil
        connectingFromNodeID = nil
        IPadHandwrittenHaptics.pageTurn()
        restorePageEditHistory(for: layerForPage(at: newIndex)?.pageID)
        pageLoadTask = Task { await loadPagePayload(at: newIndex) }
    }

    private func handleExternalPackageRestore() {
        pagesFollowUp.cancelPending()
        ocrFollowUp.cancelPending()
        saveTask?.cancel()
        pageLoadTask?.cancel()
        ocrTask?.cancel()
        ocrTask = nil
        backgroundOCRTask?.cancel()
        backgroundOCRTask = nil
        templateImportTask?.cancel()
        templateImportTask = nil
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        preloadTask?.cancel()
        preloadTask = nil
        programmaticInkResetTask?.cancel()
        programmaticInkResetTask = nil
        audioTimelineController.stopAll()
        loadedLayer = nil
        pagePayloadCache.removeAll()
        IPadShelfThumbnailCache.shared.invalidate(url: url)
        showingPDFExportSheet = false
        showsRecognizedTextSheet = false
        showsCoverPickerSheet = false
        showsInsertPageSheet = false
        showsPagesPopover = false
        editingNode = nil
        editingConnector = nil
        packageReloadToken &+= 1
    }

    private func flushCurrentPageSync() {
        guard let layer = loadedLayer,
              let doc = descriptor else { return }
        let payload = inkState.drawingPayload
        pagePayloadCache.set(payload, for: layer.id)
        enqueueStoreWrite(invalidating: url) { packageStore in
            try await packageStore.savePayload(payload, for: layer)
            try await packageStore.saveDocument(doc)
        }
    }

    private func scheduleBackgroundOCRIndex(
        for layer: LeafspanInkLayerDescriptor,
        payload: Data,
        generation: Int
    ) {
        let pageKey = layer.pageID.rawValue
        guard !isCurrentNoteProtected,
              let currentDesc = descriptor,
              currentDesc.needsOCRUpdate(forPageID: pageKey, payload: payload) else {
            return
        }
        backgroundOCRTask?.cancel()
        if payload.isEmpty {
            var updated = currentDesc
            updated.recognizedTextByPage.removeValue(forKey: pageKey)
            updated.ocrSourceHashesByPage.removeValue(forKey: pageKey)
            descriptor = updated
            persistDescriptor(updated)
            return
        }
        let fingerprint = LeafspanInkDocumentDescriptor.ocrPayloadFingerprint(for: payload)
        backgroundOCRTask = Task(priority: .utility) { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, packageGeneration == generation,
                  let drawing = try? PKDrawing(data: payload), !drawing.strokes.isEmpty else { return }
            let outcome = await IPadHandwrittenOCRRunner.recognizeText(
                from: drawing,
                maxPixelDimension: 1800,
                priority: .utility
            )
            guard !Task.isCancelled,
                  packageGeneration == generation,
                  var latest = descriptor,
                  case .success(let recognized) = outcome else { return }
            if IPadHandwrittenPageOCRLifecyclePolicy.commitBackgroundOCR(
                recognized: recognized,
                fingerprint: fingerprint,
                for: layer.pageID,
                in: &latest,
                isContentProtected: isCurrentNoteProtected
            ) {
                descriptor = latest
                persistDescriptor(latest)
            }
        }
    }

    private func recognizeCurrentPageHandwriting() {
        guard !isCurrentNoteProtected,
              let currentDesc = descriptor,
              currentDesc.pages.indices.contains(currentPageIndex) else { return }
        let page = currentDesc.pages[currentPageIndex]
        let resolvedDrawing: PKDrawing?
        if let cached = inkState.liveDrawing {
            resolvedDrawing = cached
        } else {
            let payload = inkState.drawingPayload
            resolvedDrawing = payload.isEmpty ? nil : (try? PKDrawing(data: payload))
        }
        guard let drawing = resolvedDrawing, !drawing.strokes.isEmpty else {
            showTransientStatus(String(localized: "No handwriting strokes on this page"))
            return
        }
        let expectedURL = url
        let expectedGeneration = packageGeneration
        let expectedRoot = workspace.root?.standardizedFileURL
        let maxPixelDimension: CGFloat = 2400
        showTransientStatus(String(localized: "Recognizing handwriting…"))

        ocrTask?.cancel()
        ocrTask = Task { @MainActor in
            let outcome = await IPadHandwrittenOCRRunner.recognizeText(
                from: drawing,
                maxPixelDimension: maxPixelDimension,
                priority: .userInitiated
            )
            guard canCommitAsyncAction(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot),
                  currentPageID == page.id else { return }
            switch outcome {
            case .success(let recognized):
                guard !recognized.isEmpty else {
                    showTransientStatus(String(localized: "No handwriting text detected"))
                    return
                }
                if var updated = descriptor {
                    updated.recognizedTextByPage[page.id.rawValue] = recognized
                    updated.ocrSourceHashesByPage[page.id.rawValue] = LeafspanInkDocumentDescriptor.ocrPayloadFingerprint(
                        for: inkState.drawingPayload
                    )
                    descriptor = updated
                    persistDescriptor(updated)
                }
                recognizedTextPageID = page.id.rawValue
                recognizedTextDraft = recognized
                showsRecognizedTextSheet = true
                showTransientStatus(String(localized: "Recognized & indexed handwriting"))
            case .failure(let error):
                if error is CancellationError { return }
                showTransientStatus(String(localized: "Handwriting recognition failed"))
            }
        }
    }

    private func createMarkdownNoteFromOCR(
        draft: String,
        pageIndex: Int,
        expectedRoot: URL?
    ) {
        switch IPadHandwrittenOCRActionHelper.createLinkedMarkdownNote(
            draft: draft,
            pageIndex: pageIndex,
            sourceURL: url,
            expectedRoot: expectedRoot,
            workspace: workspace,
            foundation: foundation,
            appLock: appLock
        ) {
        case .created:
            showTransientStatus(String(localized: "Created linked Markdown note"))
        case .failed:
            showTransientStatus(String(localized: "Failed to create linked Markdown note"))
        case .skipped:
            break
        }
    }

    private func showTransientStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.18)) {
            statusMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            if statusMessage == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    statusMessage = nil
                }
            }
        }
    }

    private func copyCurrentPageImage() async {
        await runGuardedPageExport { page, pageNodes, pageConnectors, payload, expectedURL, expectedGeneration, expectedRoot in
            let image = await IPadHandwrittenCompositeRenderer.renderCompositePageImage(
                page: page, payload: payload, nodes: pageNodes, connectors: pageConnectors
            )
            guard canCommitAsyncAction(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            platform.copyImage(image)
            showTransientStatus(String(localized: "Copied image to clipboard"))
        }
    }

    private func copyDiagramAsMermaid() {
        guard !isCurrentNoteProtected else { return }
        let nodes = activePageNodes
        guard !nodes.isEmpty else { return }
        platform.copyText(LeafspanDiagramExporter.mermaid(nodes: nodes, connectors: activePageConnectors))
        showTransientStatus(String(localized: "Copied Mermaid flowchart"))
    }

    private func exportCurrentPagePNG() async {
        let pageNumber = currentPageIndex + 1
        await runGuardedPageExport { page, pageNodes, pageConnectors, payload, expectedURL, expectedGeneration, expectedRoot in
            do {
                let tempURL = try await IPadHandwrittenCompositeRenderer.writeCompositePagePNG(
                    page: page, payload: payload, nodes: pageNodes, connectors: pageConnectors,
                    noteURL: expectedURL, pageNumber: pageNumber
                )
                guard canCommitAsyncAction(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return
                }
                platform.share(url: tempURL)
            } catch is CancellationError {
                return
            } catch {
                guard canCommitAsyncAction(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
                showTransientStatus(String(localized: "Could not create export file."))
            }
        }
    }

    private func runGuardedPageExport(
        _ operation: @escaping @MainActor (
            _ page: LeafspanInkPageDescriptor,
            _ pageNodes: [LeafspanCanvasNode],
            _ pageConnectors: [LeafspanCanvasConnector],
            _ payload: Data,
            _ expectedURL: URL,
            _ expectedGeneration: Int,
            _ expectedRoot: URL?
        ) async -> Void
    ) async {
        guard IPadHandwrittenAsyncActionPolicy.canStartPageExport(
            isProtected: isCurrentNoteProtected,
            isExporting: isExporting,
            suppressDisappearSave: suppressDisappearSave,
            hasLoadedPage: loadedLayer != nil,
            hasPageLoadError: pageLoadErrorMessage != nil,
            hasValidPage: descriptor.map { currentPageIndex < $0.pages.count } ?? false
        ), let descriptor else { return }
        let expectedURL = url
        let expectedGeneration = packageGeneration
        let expectedRoot = workspace.root?.standardizedFileURL
        let page = descriptor.pages[currentPageIndex]
        let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
        isExporting = true
        let task = Task { @MainActor in
            defer {
                if packageGeneration == expectedGeneration, LeafspanWorkspacePathUtilities.isSamePath(url, expectedURL) {
                    isExporting = false
                    exportTask = nil
                }
            }
            let payload = await inkState.serializedDrawingPayload() ?? inkState.drawingPayload
            guard canCommitAsyncAction(expectedURL: expectedURL, expectedGeneration: expectedGeneration, expectedRoot: expectedRoot) else { return }
            await operation(page, pageNodes, pageConnectors, payload, expectedURL, expectedGeneration, expectedRoot)
        }
        exportTask = task
        await task.value
    }

    private var pagesPopover: some View {
        IPadHandwrittenPagesSheet(
            pages: descriptor?.pages ?? [],
            currentPageIndex: currentPageIndex,
            isReadOnly: isReadOnly,
            onSelectPage: { index in
                pagesFollowUp.cancelPending()
                currentPageIndex = index
                showsPagesPopover = false
            },
            onMovePage: { from, to in
                movePage(from: from, to: to)
            },
            onDuplicatePage: { index in
                duplicatePage(at: index)
            },
            onDeletePage: { index in
                pagesFollowUp.requestDeletePage(
                    at: index,
                    isCompact: horizontalSizeClass == .compact,
                    dismissPages: { showsPagesPopover = false },
                    presentConfirmation: { activePageConfirmation = $0 }
                )
            },
            onAddPage: {
                pagesFollowUp.cancelPending()
                showsPagesPopover = false
                showsInsertPageSheet = true
            },
            onDone: {
                pagesFollowUp.cancelPending()
                showsPagesPopover = false
            }
        ) { page, _, isCurrent in
            IPadHandwrittenPageThumb(
                documentPath: url.standardizedFileURL.path,
                store: store,
                page: page,
                layer: descriptor?.layers.first { $0.pageID == page.id },
                livePayload: isCurrent ? inkState.drawingPayload : nil,
                nodes: descriptor?.nodes.filter { $0.pageID == page.id } ?? [],
                connectors: descriptor?.connectors.filter { $0.pageID == page.id } ?? [],
                isCurrent: isCurrent
            )
        }
    }

    private func movePage(from sourceIndex: Int, to destinationIndex: Int) {
        guard var current = descriptor,
              current.pages.indices.contains(sourceIndex),
              current.pages.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let currentID: LeafspanInkPageID? = current.pages.indices.contains(currentPageIndex)
            ? current.pages[currentPageIndex].id
            : nil
        let moved = current.pages.remove(at: sourceIndex)
        current.pages.insert(moved, at: destinationIndex)
        audioTimelineController.adjustMarkersForMovedPage(from: sourceIndex, to: destinationIndex)
        descriptor = current
        // One queued write with the loaded ink and the new page order, so an older
        // snapshot can no longer overwrite the order afterwards.
        saveTask?.cancel()
        if loadedLayer != nil {
            flushCurrentPageSync()
        } else {
            persistDescriptor(current)
        }
        // Stay on the same page (by ID); the canvas already holds its ink.
        if let currentID, let newIndex = current.pages.firstIndex(where: { $0.id == currentID }) {
            currentPageIndex = newIndex
        }
    }

    private func clearCurrentPage() {
        ocrTask?.cancel()
        ocrTask = nil
        backgroundOCRTask?.cancel()
        backgroundOCRTask = nil
        if IPadHandwrittenPageOCRLifecyclePolicy.shouldDiscardRecognizedSheetOnPageRemoval(
            recognizedTextPageID: recognizedTextPageID,
            removedPageID: currentPageID
        ) {
            ocrFollowUp.cancelPending()
            showsRecognizedTextSheet = false
            recognizedTextPageID = nil
            recognizedTextDraft = ""
        }

        let currentInk = inkState.drawingPayload
        let hasInk = !currentInk.isEmpty
        let hasDiagram = descriptor.map { current in
            current.nodes.contains(where: { $0.pageID == currentPageID })
                || current.connectors.contains(where: { $0.pageID == currentPageID })
        } ?? false

        if var current = descriptor {
            let clearedOCR = LeafspanDiagramMutator.clearPageOCR(forPageID: currentPageID, in: &current)
            if hasInk || hasDiagram || !clearedOCR.isEmpty {
                pageClearUndoStack.append(
                    IPadHandwrittenPageClearSnapshot(
                        inkPayload: currentInk,
                        diagram: IPadHandwrittenDiagramSnapshot(nodes: current.nodes, connectors: current.connectors),
                        ocrState: clearedOCR
                    )
                )
                if pageClearUndoStack.count > 20 { pageClearUndoStack.removeFirst(pageClearUndoStack.count - 20) }
                pageClearRedoStack.removeAll()
                diagramRedoStack.removeAll()
                editRedoOrder.removeAll()
                editUndoOrder.append(.pageClear)
                if editUndoOrder.count > 80 { editUndoOrder.removeFirst(editUndoOrder.count - 80) }
            }
            current.nodes.removeAll { $0.pageID == currentPageID }
            current.connectors.removeAll { $0.pageID == currentPageID }
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        }

        inkState.replaceDrawingPayload(Data(), clearsUndo: false)
        if let layer = loadedLayer {
            pagePayloadCache.set(Data(), for: layer.id)
        }
        IPadHandwrittenHaptics.destructiveConfirm()
        scheduleSave(payload: Data())
    }

    private func duplicatePage(at index: Int) {
        guard var current = descriptor, current.pages.indices.contains(index) else { return }
        let sourcePageID = current.pages[index].id
        let previousLayer = loadedLayer
        let previousPayload = inkState.drawingPayload
        guard let result = LeafspanDiagramMutator.duplicatePage(at: index, in: &current) else { return }
        audioTimelineController.adjustMarkersForInsertedPage(at: result.insertIndex)
        saveTask?.cancel()

        // The live canvas is the freshest copy of the source only when that page is the one loaded.
        let currentInk = (previousLayer?.pageID == sourcePageID) ? previousPayload : nil
        let sourceLayer = result.sourceLayer
        let newLayer = result.newLayer
        let snapshot = current
        descriptor = current
        showsPagesPopover = false

        enqueueStoreWrite(invalidating: url) { packageStore in
            if let previousLayer {
                try await packageStore.savePayload(previousPayload, for: previousLayer)
            }
            let payloadToCopy: Data
            if let currentInk {
                payloadToCopy = currentInk
            } else if let sourceLayer {
                payloadToCopy = try await packageStore.loadPayload(for: sourceLayer) ?? Data()
            } else {
                payloadToCopy = Data()
            }
            if !payloadToCopy.isEmpty {
                try await packageStore.savePayload(payloadToCopy, for: newLayer)
            }
            try await packageStore.saveDocument(snapshot)
        }
        // Move to the new page in the same update as the descriptor change, so the index
        // never points at a different page than the one shown. The load waits for the
        // queued copy above.
        if let previousPageID = previousLayer?.pageID {
            saveCurrentPageEditHistory(for: previousPageID)
        }
        loadedLayer = nil
        pagesFollowUp.cancelPending()
        showsPagesPopover = false
        showPage(at: result.insertIndex)
    }

    private func deletePage(at index: Int) {
        guard var current = descriptor, current.pages.indices.contains(index) else { return }
        let deletedPageID = current.pages[index].id
        let deletesCurrentPage = index == currentPageIndex
        let removedLayers = LeafspanDiagramMutator.deletePage(at: index, in: &current)
        guard !removedLayers.isEmpty else { return }
        audioTimelineController.adjustMarkersForDeletedPage(at: index, remainingPageCount: current.pages.count)
        // A pending debounced save must not run after the delete; the queued write below
        // saves the loaded ink instead (unless that page is the one being deleted).
        saveTask?.cancel()
        if deletesCurrentPage {
            ocrTask?.cancel()
            ocrTask = nil
            backgroundOCRTask?.cancel()
            backgroundOCRTask = nil
        }
        if IPadHandwrittenPageOCRLifecyclePolicy.shouldDiscardRecognizedSheetOnPageRemoval(
            recognizedTextPageID: recognizedTextPageID,
            removedPageID: deletedPageID
        ) {
            ocrFollowUp.cancelPending()
            showsRecognizedTextSheet = false
            recognizedTextPageID = nil
            recognizedTextDraft = ""
        }
        let flushLayer: LeafspanInkLayerDescriptor? = (loadedLayer?.pageID == deletedPageID) ? nil : loadedLayer
        let flushPayload = inkState.drawingPayload
        descriptor = current
        selectedNodeID = nil
        connectingFromNodeID = nil
        pageEditHistoryByID.removeValue(forKey: deletedPageID)
        for layer in removedLayers {
            pagePayloadCache.remove(layerID: layer.id)
        }
        IPadHandwrittenHaptics.destructiveConfirm()
        inkState.requestRemoveUndoScope(for: deletedPageID.rawValue)
        if deletesCurrentPage {
            resetEditHistory()
        }

        let snapshot = current
        enqueueStoreWrite(invalidating: url) { packageStore in
            if let flushLayer {
                try await packageStore.savePayload(flushPayload, for: flushLayer)
            }
            for layer in removedLayers {
                try await packageStore.deletePayload(for: layer)
            }
            try await packageStore.saveDocument(snapshot)
        }

        if deletesCurrentPage {
            // The page in the canvas is gone: show its neighbour.
            loadedLayer = nil
            showPage(at: min(index, current.pages.count - 1))
        } else if index < currentPageIndex {
            // Same page, one slot earlier; the canvas keeps its ink.
            currentPageIndex -= 1
        }
    }
}
