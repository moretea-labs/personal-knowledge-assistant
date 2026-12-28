import LeafspanShared
import PDFKit
import PencilKit
import UniformTypeIdentifiers
import Vision
import SwiftUI
import UIKit

enum IPadHandwrittenHaptics {
    @MainActor static func selectionChanged() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    @MainActor static func pageTurn() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    @MainActor static func undoRedo() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    @MainActor static func destructiveConfirm() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }
}

struct IPadInkPagePayloadCache {
    let maxEntries: Int
    private var payloads: [LeafspanInkLayerID: Data] = [:]
    private var order: [LeafspanInkLayerID] = []

    init(maxEntries: Int = 6) {
        self.maxEntries = max(1, maxEntries)
    }

    func contains(layerID: LeafspanInkLayerID) -> Bool {
        payloads[layerID] != nil
    }

    mutating func payload(for layerID: LeafspanInkLayerID) -> Data? {
        guard let value = payloads[layerID] else { return nil }
        touch(layerID)
        return value
    }

    mutating func set(_ payload: Data, for layerID: LeafspanInkLayerID) {
        payloads[layerID] = payload
        touch(layerID)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            payloads.removeValue(forKey: evicted)
        }
    }

    mutating func remove(layerID: LeafspanInkLayerID) {
        payloads.removeValue(forKey: layerID)
        order.removeAll { $0 == layerID }
    }

    mutating func removeAll() {
        payloads.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ layerID: LeafspanInkLayerID) {
        order.removeAll { $0 == layerID }
        order.append(layerID)
    }

    static func neighborIndices(around currentIndex: Int, pageCount: Int) -> [Int] {
        guard pageCount > 0 else { return [] }
        return [currentIndex - 1, currentIndex + 1].filter { $0 >= 0 && $0 < pageCount }
    }
}

enum IPadInkPagePayloadLoadResult: Equatable {
    case loaded(Data)
    case failed(message: String, isCloudEvicted: Bool)
}

enum IPadInkPagePayloadLoader {
    static func fetchPayload(
        load: () async throws -> Data?
    ) async -> IPadInkPagePayloadLoadResult {
        do {
            let payload = try await load() ?? Data()
            return .loaded(payload)
        } catch let failure as LeafspanInkPackageStore.Failure where failure == .cloudPlaceholderEvicted {
            return .failed(
                message: String(localized: "This page's ink is stored in iCloud and not yet downloaded."),
                isCloudEvicted: true
            )
        } catch {
            return .failed(
                message: error.localizedDescription,
                isCloudEvicted: false
            )
        }
    }

    static func shouldClearIntegrityReport(
        currentReport: LeafspanInkPackageIntegrityReport?,
        reverifiedReport: LeafspanInkPackageIntegrityReport?
    ) -> Bool {
        guard currentReport != nil, let reverifiedReport else { return false }
        return reverifiedReport.isComplete
    }
}

enum IPadHandwrittenPageTurnAction: Equatable {
    case none
    case previousPage(targetIndex: Int)
    case nextPage(targetIndex: Int)
    case appendNewPage
}

enum IPadHandwrittenPageTurnPolicy {
    static let swipeDistanceThreshold: CGFloat = 72
    static let predictedSwipeThreshold: CGFloat = 140
    static let pullToAddDistanceThreshold: CGFloat = 96

    static func resolveHorizontalSwipe(
        translationX: CGFloat,
        translationY: CGFloat,
        predictedTranslationX: CGFloat,
        currentIndex: Int,
        pageCount: Int,
        canAppendPage: Bool,
        isInfiniteCanvas: Bool
    ) -> IPadHandwrittenPageTurnAction {
        guard !isInfiniteCanvas, pageCount > 0 else { return .none }
        let absX = abs(translationX)
        let absY = abs(translationY)
        guard absX > absY * 1.35 else { return .none }
        let qualifiesLeft = translationX <= -swipeDistanceThreshold || predictedTranslationX <= -predictedSwipeThreshold
        let qualifiesRight = translationX >= swipeDistanceThreshold || predictedTranslationX >= predictedSwipeThreshold
        if qualifiesRight {
            return currentIndex > 0 ? .previousPage(targetIndex: currentIndex - 1) : .none
        }
        if qualifiesLeft {
            if currentIndex + 1 < pageCount {
                return .nextPage(targetIndex: currentIndex + 1)
            }
            if canAppendPage && (translationX <= -pullToAddDistanceThreshold || predictedTranslationX <= -predictedSwipeThreshold) {
                return .appendNewPage
            }
        }
        return .none
    }

    static func edgePullProgress(
        translationX: CGFloat,
        translationY: CGFloat,
        currentIndex: Int,
        pageCount: Int,
        canAppendPage: Bool,
        isInfiniteCanvas: Bool
    ) -> Double {
        guard !isInfiniteCanvas,
              canAppendPage,
              pageCount > 0,
              currentIndex == pageCount - 1,
              translationX < 0,
              abs(translationX) > abs(translationY) * 1.25 else {
            return 0
        }
        return min(1, max(0, Double(-translationX / pullToAddDistanceThreshold)))
    }
}

private extension LeafspanInkPaperTemplate {
    var localizedTitle: String {
        switch self {
        case .dotGrid: String(localized: "Dot Grid")
        case .lined: String(localized: "Lined")
        case .grid: String(localized: "Grid")
        case .cornell: String(localized: "Cornell")
        case .blank: String(localized: "Blank")
        }
    }

    var symbolName: String {
        switch self {
        case .dotGrid: "circle.grid.3x3"
        case .lined: "line.3.horizontal"
        case .grid: "squareshape.split.3x3"
        case .cornell: "rectangle.split.2x1"
        case .blank: "rectangle"
        }
    }
}

extension LeafspanInkPaperColorStyle {
    var localizedTitle: String {
        switch self {
        case .theme: String(localized: "Theme")
        case .ivory: String(localized: "Ivory")
        case .white: String(localized: "White")
        case .coolGray: String(localized: "Cool Gray")
        case .dark: String(localized: "Dark")
        }
    }

    func canvasColor(for theme: IPadActiveTheme) -> Color {
        switch self {
        case .theme: theme.canvas
        case .ivory: Color(red: 0.985, green: 0.968, blue: 0.925)
        case .white: Color.white
        case .coolGray: Color(red: 0.945, green: 0.953, blue: 0.965)
        case .dark: Color(red: 0.118, green: 0.125, blue: 0.141)
        }
    }

    func patternColor(for theme: IPadActiveTheme) -> Color {
        switch self {
        case .theme: theme.hairline.opacity(0.9)
        case .ivory: Color(red: 0.56, green: 0.50, blue: 0.40).opacity(0.28)
        case .white: Color.black.opacity(0.14)
        case .coolGray: Color(red: 0.35, green: 0.40, blue: 0.48).opacity(0.22)
        case .dark: Color.white.opacity(0.16)
        }
    }

    var swatchSymbolName: String {
        self == .theme ? "circle.lefthalf.filled" : "circle.fill"
    }
}

struct IPadHandwrittenNoteView: View {
    let url: URL
    var initialPage: Int? = nil
    var insertionRequest: Binding<String?>? = nil
    var onOpenLink: ((URL) -> Bool)? = nil
    var isActive: Bool = true
    var onActivate: (() -> Void)? = nil

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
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
    @State private var statusMessage: String?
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
    private struct DiagramSnapshot {
        let nodes: [LeafspanCanvasNode]
        let connectors: [LeafspanCanvasConnector]
    }
    private struct PageClearSnapshot {
        let inkPayload: Data
        let diagram: DiagramSnapshot
    }
    private enum EditHistorySource { case ink, diagram, pageClear }
    @State private var diagramUndoStack: [DiagramSnapshot] = []
    @State private var diagramRedoStack: [DiagramSnapshot] = []
    @State private var pageClearUndoStack: [PageClearSnapshot] = []
    @State private var pageClearRedoStack: [PageClearSnapshot] = []
    @State private var editUndoOrder: [EditHistorySource] = []
    @State private var editRedoOrder: [EditHistorySource] = []
    private struct PageEditHistory {
        var diagramUndoStack: [DiagramSnapshot] = []
        var diagramRedoStack: [DiagramSnapshot] = []
        var pageClearUndoStack: [PageClearSnapshot] = []
        var pageClearRedoStack: [PageClearSnapshot] = []
        var editUndoOrder: [EditHistorySource] = []
        var editRedoOrder: [EditHistorySource] = []
    }
    @State private var pageEditHistoryByID: [LeafspanInkPageID: PageEditHistory] = [:]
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

    private static func inkSwatchLabel(for name: String) -> String {
        switch name {
        case "Ink": return String(localized: "Ink Black")
        case "Blue": return String(localized: "Blue")
        case "Emerald": return String(localized: "Green")
        case "Amber": return String(localized: "Orange")
        case "Crimson": return String(localized: "Red")
        case "Violet": return String(localized: "Violet")
        default: return name
        }
    }

    private static func inkStrokeLabel(for tier: Int) -> String {
        switch tier {
        case 0: return String(localized: "Fine Stroke")
        case 1: return String(localized: "Medium Stroke")
        default: return String(localized: "Bold Stroke")
        }
    }

    private var inkSwatches: [(name: String, color: LeafspanInkColor, display: Color)] {
        let primaryInk: LeafspanInkColor = colorScheme == .dark
            ? LeafspanInkColor(red: 0.92, green: 0.93, blue: 0.95)
            : LeafspanInkColor(red: 0.14, green: 0.16, blue: 0.20)
        return [
            ("Ink", primaryInk, Color(red: primaryInk.red, green: primaryInk.green, blue: primaryInk.blue)),
            ("Blue", LeafspanInkColor(red: 0.18, green: 0.36, blue: 0.58), Color(red: 0.18, green: 0.36, blue: 0.58)),
            ("Emerald", LeafspanInkColor(red: 0.16, green: 0.52, blue: 0.41), Color(red: 0.16, green: 0.52, blue: 0.41)),
            ("Amber", LeafspanInkColor(red: 0.78, green: 0.44, blue: 0.16), Color(red: 0.78, green: 0.44, blue: 0.16)),
            ("Crimson", LeafspanInkColor(red: 0.76, green: 0.25, blue: 0.25), Color(red: 0.76, green: 0.25, blue: 0.25)),
            ("Violet", LeafspanInkColor(red: 0.44, green: 0.32, blue: 0.72), Color(red: 0.44, green: 0.32, blue: 0.72)),
        ]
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
        guard let desc = descriptor else { return "A4" }
        if desc.canvasMode == .infinite {
            return String(localized: "Infinite")
        }
        let sizeTag: String
        switch desc.paperPreset {
        case .a4: sizeTag = "A4"
        case .a3: sizeTag = "A3"
        case .b5: sizeTag = "B5"
        case .widescreen16x9: sizeTag = "16:9"
        case .infinite: return String(localized: "Infinite")
        }
        if horizontalSizeClass == .compact { return sizeTag }
        let orientTag = desc.orientation == .landscape ? String(localized: "Landscape") : String(localized: "Portrait")
        return "\(sizeTag) · \(orientTag)"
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
                pencilSqueezeRadialOverlay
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
                    if let statusMessage {
                        IPadFloatingGlassPill(cornerRadius: 14) {
                            Text(statusMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .padding(.top, 4)
                        .transition(.opacity)
                    }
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

                    if let statusMessage {
                        IPadFloatingGlassPill(cornerRadius: 14) {
                            Text(statusMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .padding(.top, 4)
                        .transition(.opacity)
                    }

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
                onRetryPage: {
                    pageLoadTask?.cancel()
                    pageLoadTask = Task { await loadPagePayload(at: currentPageIndex) }
                },
                onDownloadPage: {
                    IPadCloudDownloadActions.triggerDownload(for: url)
                    pageLoadTask?.cancel()
                    pageLoadTask = Task { await loadPagePayload(at: currentPageIndex) }
                }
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
            programmaticInkResetTask?.cancel()
            programmaticInkResetTask = nil
            audioTimelineController.stopAll()
            flushCurrentPageSync()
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
                flushCurrentPageSync()
            }
        }

        .modifier(
            IPadHandwrittenPageConfirmationModifier(
                activeConfirmation: $activePageConfirmation,
                onClearPage: clearCurrentPage,
                onDeletePage: deletePage(at:)
            )
        )
        .sheet(item: $editingNode) { node in
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            shapeChoicePill(.rectangle, symbol: "rectangle", label: String(localized: "Process"))
                            shapeChoicePill(.rounded, symbol: "capsule", label: String(localized: "Start / End"))
                            shapeChoicePill(.diamond, symbol: "diamond", label: String(localized: "Decision"))
                            shapeChoicePill(.ellipse, symbol: "oval", label: String(localized: "Ellipse"))
                            shapeChoicePill(.text, symbol: "textformat", label: String(localized: "Text Box"))
                            shapeChoicePill(.sticky, symbol: "note.text", label: String(localized: "Sticky Note"))
                        }
                    }

                    HStack(spacing: 10) {
                        if editingNodeShape != .text {
                            Picker(String(localized: "Fill Style"), selection: $editingNodeFillStyle) {
                                Text(String(localized: "Hachure")).tag(LeafspanCanvasFillStyle.hachure)
                                Text(String(localized: "Cross-Hatch")).tag(LeafspanCanvasFillStyle.crossHatch)
                                Text(String(localized: "Solid")).tag(LeafspanCanvasFillStyle.solid)
                            }
                            .pickerStyle(.segmented)
                        }

                        Picker(String(localized: "Font Style"), selection: $editingNodeFontFamily) {
                            Text(String(localized: "Handwritten")).tag(LeafspanCanvasFontFamily.handwritten)
                            Text(String(localized: "Sans")).tag(LeafspanCanvasFontFamily.sans)
                            Text(String(localized: "Code")).tag(LeafspanCanvasFontFamily.code)
                        }
                        .pickerStyle(.segmented)
                    }

                    if editingNodeShape != .text {
                        Picker(String(localized: "Sloppiness"), selection: $editingNodeRoughness) {
                            Text(String(localized: "Architect")).tag(0.35)
                            Text(String(localized: "Artist")).tag(1.0)
                            Text(String(localized: "Cartoonist")).tag(1.65)
                        }
                        .pickerStyle(.segmented)
                    }

                    TextEditor(text: $editingNodeTitle)
                        .font(LeafspanSketchFont.swiftUIFont(for: editingNodeFontFamily, size: 17, bold: false))
                        .foregroundStyle(appearance.theme.ink)
                        .scrollContentBackground(.hidden)
                        .padding(12)
                        .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text(String(localized: "Supports multiple lines — node size expands automatically to fit."))
                        .font(.caption)
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                .padding(16)
                .background(appearance.theme.canvas)
                .navigationTitle(String(localized: "Edit Shape"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) {
                            editingNode = nil
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save")) {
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
                        .fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingProPaywall) {
            IPadProPaywallView(highlightedFeature: .whiteboardStudio)
                .environmentObject(purchases)
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showingPDFExportSheet) {
            if let descriptor {
                IPadHandwrittenPDFExportSheet(
                    descriptor: descriptor,
                    baseName: url.deletingPathExtension().lastPathComponent,
                    currentPageIndex: currentPageIndex,
                    currentDrawingPayload: inkState.drawingPayload,
                    store: store,
                    theme: appearance.theme,
                    onStatus: { message in
                        showTransientStatus(message)
                    }
                )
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
                    ocrFollowUp.requestCreateLinkedNote(
                        draft: recognizedTextDraft,
                        pageIndex: currentPageIndex,
                        dismissSheet: { showsRecognizedTextSheet = false },
                        perform: { request in
                            createMarkdownNoteFromOCR(
                                draft: request.draft,
                                pageIndex: request.pageIndex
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
                    if let pageKey = recognizedTextPageID, var updated = descriptor {
                        updated.recognizedTextByPage[pageKey] = recognizedTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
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
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(String(localized: "Arrow Style"), selection: $editingConnectorStyle) {
                        Text(String(localized: "Curved Arrow")).tag(LeafspanCanvasConnectorStyle.curved)
                        Text(String(localized: "Straight Arrow")).tag(LeafspanCanvasConnectorStyle.straight)
                        Text(String(localized: "Dashed Arrow")).tag(LeafspanCanvasConnectorStyle.dashed)
                    }
                    .pickerStyle(.segmented)

                    Picker(String(localized: "Font Style"), selection: $editingConnectorFontFamily) {
                        Text(String(localized: "Handwritten")).tag(LeafspanCanvasFontFamily.handwritten)
                        Text(String(localized: "Sans")).tag(LeafspanCanvasFontFamily.sans)
                        Text(String(localized: "Code")).tag(LeafspanCanvasFontFamily.code)
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        TextField(String(localized: "Condition or label (e.g. Yes / No)"), text: $editingConnectorLabel)
                            .font(LeafspanSketchFont.swiftUIFont(for: editingConnectorFontFamily, size: 15, bold: false))
                            .textFieldStyle(.plain)
                        if !editingConnectorLabel.isEmpty {
                            Button {
                                editingConnectorLabel = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "Clear Label"))
                        }
                    }
                    .padding(12)
                    .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack(spacing: 8) {
                        ForEach([String(localized: "Yes"), String(localized: "No")], id: \.self) { preset in
                            Button(preset) {
                                editingConnectorLabel = preset
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(appearance.theme.surface, in: Capsule())
                            .foregroundStyle(appearance.theme.ink)
                            .buttonStyle(.plain)
                        }
                        Button {
                            reverseConnector(conn.id)
                            showTransientStatus(String(localized: "Arrow direction reversed"))
                        } label: {
                            Label(String(localized: "Reverse"), systemImage: "arrow.left.arrow.right")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(appearance.theme.surface, in: Capsule())
                                .foregroundStyle(appearance.theme.ink)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button(role: .destructive) {
                            deleteConnector(conn.id)
                            editingConnector = nil
                            showTransientStatus(String(localized: "Arrow deleted"))
                        } label: {
                            Label(String(localized: "Delete Arrow"), systemImage: "trash")
                                .font(.caption.weight(.medium))
                        }
                    }
                    Spacer()
                }
                .padding(16)
                .background(appearance.theme.canvas)
                .navigationTitle(String(localized: "Edit Arrow"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { editingConnector = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Save")) {
                            updateConnector(
                                conn.id,
                                label: editingConnectorLabel,
                                style: editingConnectorStyle,
                                fontFamily: editingConnectorFontFamily
                            )
                            editingConnector = nil
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.height(310)])
        }
    }

    private var topToolDock: some View {
        IPadFloatingGlassPill(cornerRadius: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: IPadHandwrittenDockLayoutPolicy.topToolSpacing(isCompact: horizontalSizeClass == .compact)) {
                toolButton(.pen, symbol: "pencil.tip", label: String(localized: "Pen"))
                toolButton(.highlighter, symbol: "highlighter", label: String(localized: "Highlighter"))
                toolButton(.eraser, symbol: "eraser", label: String(localized: "Eraser"))
                toolButton(.lasso, symbol: "lasso", label: String(localized: "Lasso"))

                Button {
                    isLaserPointerMode = false
                    isShapeSelectMode.toggle()
                    if !isShapeSelectMode {
                        selectedNodeID = nil
                        connectingFromNodeID = nil
                    }
                } label: {
                    Image(systemName: isShapeSelectMode ? "cursorarrow.rays" : "cursorarrow")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(isShapeSelectMode ? appearance.theme.accent : appearance.theme.ink)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isShapeSelectMode ? appearance.theme.selectionFill : Color.clear)
                        )
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Select Shapes"))
                .accessibilityAddTraits(isShapeSelectMode ? .isSelected : []).accessibilityRemoveTraits(isShapeSelectMode ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.selectShapes")

                Button {
                    isLaserPointerMode.toggle()
                    if isLaserPointerMode {
                        isShapeSelectMode = false
                        selectedNodeID = nil
                        connectingFromNodeID = nil
                        showTransientStatus(String(localized: "Laser pointer · Traces fade automatically"))
                    }
                    IPadHandwrittenHaptics.selectionChanged()
                } label: {
                    Image(systemName: "laser.burst")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(isLaserPointerMode ? Color(red: 1.0, green: 0.24, blue: 0.22) : appearance.theme.ink)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isLaserPointerMode ? Color(red: 1.0, green: 0.24, blue: 0.22).opacity(0.14) : Color.clear)
                        )
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Laser Pointer"))
                .accessibilityAddTraits(isLaserPointerMode ? .isSelected : []).accessibilityRemoveTraits(isLaserPointerMode ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.laserPointer")

                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        showAudioTimelineBar.toggle()
                    }
                    IPadHandwrittenHaptics.selectionChanged()
                } label: {
                    Image(systemName: audioTimelineController.isRecording ? "waveform.badge.mic" : "waveform")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(
                            audioTimelineController.isRecording
                                ? Color.red
                                : (showAudioTimelineBar ? appearance.theme.accent : appearance.theme.ink)
                        )
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    audioTimelineController.isRecording
                                        ? Color.red.opacity(0.14)
                                        : (showAudioTimelineBar ? appearance.theme.selectionFill : Color.clear)
                                )
                        )
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Audio Timeline"))
                .accessibilityAddTraits(showAudioTimelineBar ? .isSelected : []).accessibilityRemoveTraits(showAudioTimelineBar ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.audioToggle")

                Menu {
                    Button { addFlowchartNode(shape: .rectangle, defaultTitle: String(localized: "Process")) } label: {
                        Label(String(localized: "Process"), systemImage: "rectangle")
                    }
                    Button { addFlowchartNode(shape: .rounded, defaultTitle: String(localized: "Start / End")) } label: {
                        Label(String(localized: "Start / End"), systemImage: "capsule")
                    }
                    Button { addFlowchartNode(shape: .diamond, defaultTitle: String(localized: "Decision")) } label: {
                        Label(String(localized: "Decision"), systemImage: "diamond")
                    }
                    Button { addFlowchartNode(shape: .ellipse, defaultTitle: String(localized: "Ellipse")) } label: {
                        Label(String(localized: "Ellipse"), systemImage: "oval")
                    }
                    Button { addFlowchartNode(shape: .text, defaultTitle: String(localized: "Text Box")) } label: {
                        Label(String(localized: "Text Box"), systemImage: "textformat")
                    }
                    Button { addFlowchartNode(shape: .sticky, defaultTitle: String(localized: "Sticky Note")) } label: {
                        Label(String(localized: "Sticky Note"), systemImage: "note.text")
                    }
                    if activePageNodes.count >= 2 {
                        Divider()
                        Button { autoArrangeDiagramVertically() } label: {
                            Label(String(localized: "Auto-Arrange Flowchart"), systemImage: "rectangle.3.group")
                        }
                        Button { alignDiagramCenterX() } label: {
                            Label(String(localized: "Align Center Column"), systemImage: "align.horizontal.center")
                        }
                    }
                } label: {
                    Image(systemName: "square.on.circle")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(appearance.theme.ink)
                        .handwrittenDockTarget()
                }
                .accessibilityLabel(String(localized: "Shapes"))
                .accessibilityIdentifier("leafspan.handwritten.shapes")

                if !isShapeSelectMode && !isLaserPointerMode {
                    brushPresetStrip
                }

                if !isShapeSelectMode && !isLaserPointerMode && inkState.tool.kind == .eraser {
                    dividerBar
                    HStack(spacing: 3) {
                        eraserModeChip(
                            title: String(localized: "Stroke"),
                            active: !inkState.usesPixelEraser,
                            identifier: "leafspan.handwritten.eraser.stroke"
                        ) {
                            inkState.usesPixelEraser = false
                            showTransientStatus(String(localized: "Stroke eraser · Removes whole strokes"))
                        }
                        eraserModeChip(
                            title: String(localized: "Precision"),
                            active: inkState.usesPixelEraser,
                            identifier: "leafspan.handwritten.eraser.precision"
                        ) {
                            inkState.usesPixelEraser = true
                            showTransientStatus(String(localized: "Precision eraser · Erases by pixel"))
                        }
                        eraserModeChip(
                            title: String(localized: "Auto-Return"),
                            active: inkState.autoReturnFromEraser,
                            identifier: "leafspan.handwritten.eraser.autoReturn"
                        ) {
                            inkState.autoReturnFromEraser.toggle()
                            showTransientStatus(
                                inkState.autoReturnFromEraser
                                    ? String(localized: "Auto-return enabled · Switches back after erasing")
                                    : String(localized: "Auto-return disabled · Stays on eraser")
                            )
                        }
                    }
                    .padding(.horizontal, 2)
                }

                if !isShapeSelectMode && !isLaserPointerMode && inkState.tool.kind == .pen {
                    dividerBar

                    HStack(spacing: 0) {
                        ForEach(LeafspanInkBrushStyle.allCases, id: \.self) { style in
                            let isSelected = inkState.tool.brushStyle == style
                            Button {
                                if inkState.tool.brushStyle != style {
                                    IPadHandwrittenHaptics.selectionChanged()
                                }
                                inkState.tool.brushStyle = style
                                applyToolSettings()
                                showTransientStatus(Self.inkBrushLabel(for: style))
                            } label: {
                                Image(systemName: style.systemImage)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                                    .frame(width: 32, height: 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isSelected ? appearance.theme.selectionFill : Color.clear)
                                    )
                                    .handwrittenDockTarget(minWidth: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Self.inkBrushLabel(for: style))
                            .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.handwritten.ink.brush.\(style.rawValue)")
                        }
                    }
                    .padding(.horizontal, 2)
                }

                if !isShapeSelectMode && !isLaserPointerMode && (inkState.tool.kind == .pen || inkState.tool.kind == .highlighter) {
                    dividerBar

                    HStack(spacing: 0) {
                        ForEach(Array(inkSwatches.enumerated()), id: \.offset) { idx, swatch in
                            let isSelected = selectedSwatchIndex == idx
                            Button {
                                selectedSwatchIndex = idx
                                applyToolSettings()
                            } label: {
                                Circle()
                                    .fill(swatch.display)
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(appearance.theme.canvas, lineWidth: isSelected ? 2 : 0)
                                    )
                                    .overlay(
                                        Circle()
                                            .strokeBorder(appearance.theme.accent, lineWidth: isSelected ? 1.8 : 0)
                                            .padding(-2.5)
                                    )
                                    .frame(
                                        minWidth: 34,
                                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Self.inkSwatchLabel(for: swatch.name))
                            .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.handwritten.ink.color.\(idx)")
                        }
                    }
                    .padding(.horizontal, 2)

                    dividerBar

                    HStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { tier in
                            let diameter: CGFloat = tier == 0 ? 5 : (tier == 1 ? 8 : 12)
                            let isSelected = strokeWidthTier == tier
                            Button {
                                strokeWidthTier = tier
                                applyToolSettings()
                            } label: {
                                Circle()
                                    .fill(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                                    .frame(width: diameter, height: diameter)
                                    .frame(
                                        minWidth: 34,
                                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Self.inkStrokeLabel(for: tier))
                            .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                            .accessibilityIdentifier("leafspan.handwritten.ink.width.\(tier)")
                        }
                    }

                    dividerBar

                    Button {
                        holdToSnapEnabled.toggle()
                        inkState.holdToSnapEnabled = holdToSnapEnabled
                        showTransientStatus(
                            holdToSnapEnabled
                                ? String(localized: "Hold-to-snap enabled · Pause to straighten shapes")
                                : String(localized: "Hold-to-snap disabled")
                        )
                    } label: {
                        Image(systemName: holdToSnapEnabled ? "scribble.variable" : "scribble")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(holdToSnapEnabled ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(holdToSnapEnabled ? appearance.theme.selectionFill : Color.clear)
                            )
                            .handwrittenDockTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Hold to Snap Shapes"))
                    .accessibilityAddTraits(holdToSnapEnabled ? .isSelected : []).accessibilityRemoveTraits(holdToSnapEnabled ? [] : .isSelected)
                    .accessibilityIdentifier("leafspan.handwritten.holdToSnap")
                }

                if UIDevice.current.userInterfaceIdiom != .phone {
                    dividerBar
                    Button {
                        inkState.inputPolicy.fingerDraws.toggle()
                        showTransientStatus(
                            inkState.inputPolicy.fingerDraws
                                ? String(localized: "Finger drawing enabled")
                                : String(localized: "Apple Pencil only · Finger scrolls")
                        )
                    } label: {
                        Image(systemName: inkState.inputPolicy.fingerDraws ? "hand.draw.fill" : "hand.draw")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(inkState.inputPolicy.fingerDraws ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 38, height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(inkState.inputPolicy.fingerDraws ? appearance.theme.selectionFill : Color.clear)
                            )
                            .handwrittenDockTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Draw with Finger"))
                    .accessibilityAddTraits(inkState.inputPolicy.fingerDraws ? .isSelected : []).accessibilityRemoveTraits(inkState.inputPolicy.fingerDraws ? [] : .isSelected)
                }

                dividerBar

                Button {
                    performUnifiedUndo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(canUndoAny ? appearance.theme.ink : appearance.theme.mutedInk)
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .disabled(!canUndoAny)
                .modifier(HandwrittenConditionalShortcut(enabled: isActive, key: "z", modifiers: .command))
                .accessibilityLabel(String(localized: "Undo"))
                .accessibilityIdentifier("leafspan.handwritten.undo")

                Button {
                    performUnifiedRedo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(canRedoAny ? appearance.theme.ink : appearance.theme.mutedInk)
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .disabled(!canRedoAny)
                .modifier(HandwrittenConditionalShortcut(enabled: isActive, key: "z", modifiers: [.command, .shift]))
                .accessibilityLabel(String(localized: "Redo"))
                .accessibilityIdentifier("leafspan.handwritten.redo")

                dividerBar

                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        hidesToolDocks = true
                    }
                    showTransientStatus(String(localized: "Toolbars hidden · Tap top-right to restore"))
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Hide Toolbars"))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 0)
            }
            .scrollDisabled(horizontalSizeClass != .compact)
            .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        }
    }

    private var bottomPageDock: some View {
        IPadFloatingGlassPill(cornerRadius: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if isInfiniteCanvas {
                    HStack(spacing: 6) {
                        Image(systemName: "infinity")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                        Text(String(localized: "Infinite Canvas"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                    }
                    .padding(.horizontal, 10)

                    dividerBar

                    Button {
                        inkState.centerViewport()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "scope")
                                .font(.system(size: 13.5, weight: .medium))
                            Text(String(localized: "Center"))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 10)
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.handwritten.centerViewport")
                } else {
                    Button {
                        currentPageIndex = max(0, currentPageIndex - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(currentPageIndex > 0 ? appearance.theme.ink : appearance.theme.mutedInk)
                        .handwrittenDockTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(currentPageIndex <= 0)
                    .accessibilityLabel(String(localized: "Previous Page"))
                    .accessibilityIdentifier("leafspan.handwritten.prevPage")

                    Button {
                        showsPagesPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(currentPageIndex + 1) / \(activePageCount)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(appearance.theme.mutedInk)
                        }
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 8)
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.handwritten.pages")
                    .popover(
                        isPresented: Binding(
                            get: {
                                IPadHandwrittenPagesFollowUpPolicy.presentationKind(
                                    isCompact: horizontalSizeClass == .compact
                                ) == .popover && showsPagesPopover
                            },
                            set: { showsPagesPopover = $0 }
                        )
                    ) {
                        pagesPopover
                    }
                    .sheet(isPresented: $showsInsertPageSheet) {
                        IPadInsertPageSheet(
                            currentPageNumber: currentPageIndex + 1,
                            totalPages: activePageCount,
                            defaultTemplate: activePagePaperTemplate,
                            onInsert: { position, template in
                                showsInsertPageSheet = false
                                insertNewPage(position: position, template: template)
                            },
                            onDuplicateCurrent: {
                                showsInsertPageSheet = false
                                duplicatePage(at: currentPageIndex)
                            },
                            onCancel: {
                                showsInsertPageSheet = false
                            }
                        )
                    }
                    .sheet(isPresented: $showsCoverPickerSheet) {
                        IPadNotebookCoverPickerSheet(
                            notebookTitle: url.deletingPathExtension().lastPathComponent,
                            currentStyle: descriptor?.coverStyle ?? .none,
                            onSelect: { style in
                                updateCoverStyle(style)
                                showsCoverPickerSheet = false
                            },
                            onCancel: {
                                showsCoverPickerSheet = false
                            }
                        )
                    }
                    .fileImporter(
                        isPresented: $showsTemplatePDFImporter,
                        allowedContentTypes: [.pdf],
                        allowsMultipleSelection: false
                    ) { result in
                        switch result {
                        case .success(let urls):
                            if let first = urls.first {
                                importCustomTemplatePDF(from: first)
                            }
                        case .failure:
                            showTransientStatus(String(localized: "Could not import PDF template."))
                        }
                    }
                    .sheet(
                        isPresented: Binding(
                            get: {
                                IPadHandwrittenPagesFollowUpPolicy.presentationKind(
                                    isCompact: horizontalSizeClass == .compact
                                ) == .sheet && showsPagesPopover
                            },
                            set: { showsPagesPopover = $0 }
                        ),
                        onDismiss: {
                            pagesFollowUp.handlePagesDismissed()
                        }
                    ) {
                        pagesPopover
                    }

                    Button {
                        currentPageIndex = min(activePageCount - 1, currentPageIndex + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(currentPageIndex + 1 < activePageCount ? appearance.theme.ink : appearance.theme.mutedInk)
                        .handwrittenDockTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(currentPageIndex + 1 >= activePageCount)
                    .accessibilityLabel(String(localized: "Next Page"))
                    .accessibilityIdentifier("leafspan.handwritten.nextPage")

                    if !isReadOnly {
                        dividerBar
                        Button {
                            showsInsertPageSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(horizontalSizeClass == .compact ? String(localized: "Page") : String(localized: "Add Page"))
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(appearance.theme.accent)
                            .padding(.horizontal, horizontalSizeClass == .compact ? 8 : 10)
                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.handwritten.addPage")
                    }
                }

                IPadZoomResetBadge(
                    viewport: inkState.viewport,
                    alwaysShow: isInfiniteCanvas,
                    onReset: { inkState.resetViewport() }
                )

                dividerBar
                if !isReadOnly {
                Menu {
                    Picker(
                        String(localized: "Paper"),
                        selection: Binding(
                            get: { activePagePaperTemplate },
                            set: { updatePaperStyle(template: $0, colorStyle: paperColorStyle, clearCustomTemplate: true) }
                        )
                    ) {
                        ForEach(LeafspanInkPaperTemplate.allCases) { template in
                            Label(template.localizedTitle, systemImage: template.symbolName)
                                .tag(template)
                        }
                    }

                    Menu(String(localized: "Paper Color")) {
                        ForEach(LeafspanInkPaperColorStyle.allCases) { style in
                            Button {
                                updatePaperStyle(template: paperTemplate, colorStyle: style, clearCustomTemplate: false)
                            } label: {
                                if paperColorStyle == style {
                                    Label(style.localizedTitle, systemImage: "checkmark")
                                } else {
                                    Text(style.localizedTitle)
                                }
                            }
                        }
                    }

                    if !isInfiniteCanvas {
                        Divider()
                        if let templateName = descriptor?.customPaperTemplateName {
                            Label(templateName, systemImage: "doc.richtext")
                            Button(role: .destructive) {
                                removeCustomTemplatePDF()
                            } label: {
                                Label(String(localized: "Remove PDF Template"), systemImage: "trash")
                            }
                            .accessibilityIdentifier("leafspan.handwritten.removePDFTemplate")
                        }
                        Button {
                            showsTemplatePDFImporter = true
                        } label: {
                            Label(String(localized: "Import PDF Template…"), systemImage: "doc.badge.plus")
                        }
                        .accessibilityIdentifier("leafspan.handwritten.importPDFTemplate")
                    }

                    Divider()
                    Button {
                        showsCoverPickerSheet = true
                    } label: {
                        Label(String(localized: "Notebook Cover"), systemImage: "book.closed")
                    }
                    .accessibilityIdentifier("leafspan.handwritten.notebookCover")

                    Button {
                        toggleCanvasMode()
                    } label: {
                        Label(
                            isInfiniteCanvas
                                ? String(localized: "Switch to Paged Notebook")
                                : String(localized: "Switch to Infinite Canvas"),
                            systemImage: isInfiniteCanvas ? "doc.on.doc" : "infinity"
                        )
                    }

                    if !isInfiniteCanvas {
                        Menu(String(localized: "Paper Size")) {
                            ForEach(LeafspanInkPaperPreset.pagedPresets, id: \.self) { preset in
                                Button {
                                    updatePaperFormat(preset: preset, orientation: descriptor?.orientation ?? .portrait)
                                } label: {
                                    if descriptor?.paperPreset == preset {
                                        Label(presetDisplayName(preset), systemImage: "checkmark")
                                    } else {
                                        Text(presetDisplayName(preset))
                                    }
                                }
                            }
                        }

                        Button {
                            let next: LeafspanInkPageOrientation = (descriptor?.orientation == .landscape) ? .portrait : .landscape
                            updatePaperFormat(preset: descriptor?.paperPreset ?? .a4, orientation: next)
                        } label: {
                            Label(
                                descriptor?.orientation == .landscape
                                    ? String(localized: "Portrait")
                                    : String(localized: "Landscape"),
                                systemImage: "rotate.right"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: paperTemplate.symbolName)
                            .font(.system(size: 13.5, weight: .medium))
                        if !isInfiniteCanvas {
                            Text(paperSizeLabel)
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(appearance.theme.ink)
                    .padding(.horizontal, 8)
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Paper"))
                dividerBar
                }

                Menu {
                    Button {
                        if purchases.allows(.whiteboardStudio) {
                            Task { await exportCurrentPagePNG() }
                        } else {
                            showingProPaywall = true
                        }
                    } label: {
                        Label(
                            LeafspanProAccess.menuTitle(
                                String(localized: "Export PNG"),
                                for: .whiteboardStudio,
                                unlocked: purchases.allows(.whiteboardStudio)
                            ),
                            systemImage: "photo"
                        )
                    }

                    Button {
                        if purchases.allows(.whiteboardStudio) {
                            showingPDFExportSheet = true
                        } else {
                            showingProPaywall = true
                        }
                    } label: {
                        Label(
                            LeafspanProAccess.menuTitle(
                                String(localized: "Export PDF"),
                                for: .whiteboardStudio,
                                unlocked: purchases.allows(.whiteboardStudio)
                            ),
                            systemImage: "doc.richtext"
                        )
                    }

                    Button {
                        Task { await copyCurrentPageImage() }
                    } label: {
                        Label(String(localized: "Copy Image"), systemImage: "doc.on.clipboard")
                    }

                    if !activePageNodes.isEmpty {
                        Button {
                            copyDiagramAsMermaid()
                        } label: {
                            Label(String(localized: "Copy as Mermaid"), systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }

                    Button {
                        if purchases.allows(.whiteboardStudio) {
                            recognizeCurrentPageHandwriting()
                        } else {
                            showingProPaywall = true
                        }
                    } label: {
                        Label(
                            LeafspanProAccess.menuTitle(
                                String(localized: "Recognize Handwriting"),
                                for: .whiteboardStudio,
                                unlocked: purchases.allows(.whiteboardStudio)
                            ),
                            systemImage: "text.viewfinder"
                        )
                    }

                    Button {
                        let embed = "![[\(url.lastPathComponent)]]"
                        platform.copyText(embed)
                        showTransientStatus(String(localized: "Copied Markdown Embed"))
                    } label: {
                        Label(String(localized: "Copy Markdown Embed"), systemImage: "link")
                    }

                    if !isReadOnly {
                        Divider()
                        Button(role: .destructive) {
                            activePageConfirmation = .clearPage
                        } label: {
                            Label(String(localized: "Clear Page"), systemImage: "eraser.line.dashed")
                        }
                        .accessibilityIdentifier("leafspan.handwritten.clearPage")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appearance.theme.ink)
                        .handwrittenDockTarget()
                }
                .disabled(isExporting)
                .accessibilityLabel(String(localized: "Share"))
                .accessibilityIdentifier("leafspan.handwritten.share")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 0)
            }
            .scrollDisabled(horizontalSizeClass != .compact)
            .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        }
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

    private func presetDisplayName(_ preset: LeafspanInkPaperPreset) -> String {
        switch preset {
        case .a4: return "A4"
        case .a3: return "A3"
        case .b5: return "B5"
        case .widescreen16x9: return "16:9"
        case .infinite: return String(localized: "Infinite")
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
            let packageStore = store
            Task { try? await packageStore.deleteBackgroundTemplatePDF() }
        }
        descriptor = current
        UserDefaults.standard.removeObject(forKey: paperPreferenceKey)
        persistDescriptor(current)
    }

    private func importCustomTemplatePDF(from sourceURL: URL) {
        let packageStore = store
        Task {
            let importResult: Result<(name: String, page: PDFPage), Error> = await Task.detached(priority: .userInitiated) {
                let accessed = sourceURL.startAccessingSecurityScopedResource()
                defer {
                    if accessed { sourceURL.stopAccessingSecurityScopedResource() }
                }
                do {
                    let data = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
                    guard data.count <= LeafspanInkPackageStore.maxBackgroundTemplateBytes else {
                        return .failure(LeafspanInkPackageStore.Failure.templateTooLarge)
                    }
                    guard let doc = PDFDocument(data: data), let page = doc.page(at: 0) else {
                        return .failure(LeafspanInkPackageStore.Failure.invalidTemplatePDF)
                    }
                    try await packageStore.saveBackgroundTemplatePDF(data)
                    return .success((name: sourceURL.lastPathComponent, page: page))
                } catch {
                    return .failure(error)
                }
            }.value

            switch importResult {
            case .success(let imported):
                guard var current = descriptor else { return }
                current.customPaperTemplateName = imported.name
                descriptor = current
                customTemplatePDFPage = imported.page
                persistDescriptor(current)
                showTransientStatus(String(localized: "Custom PDF Template"))
            case .failure(let error):
                if let failure = error as? LeafspanInkPackageStore.Failure, case .templateTooLarge = failure {
                    showTransientStatus(String(localized: "PDF template exceeds the 25 MB limit."))
                } else {
                    showTransientStatus(String(localized: "Could not import PDF template."))
                }
            }
        }
    }

    private func removeCustomTemplatePDF() {
        customTemplatePDFPage = nil
        let packageStore = store
        Task { try? await packageStore.deleteBackgroundTemplatePDF() }
        guard var current = descriptor else { return }
        guard current.customPaperTemplateName != nil else { return }
        current.customPaperTemplateName = nil
        descriptor = current
        persistDescriptor(current)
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
                coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: newSize)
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
        pageEditHistoryByID[pageID] = PageEditHistory(
            diagramUndoStack: diagramUndoStack,
            diagramRedoStack: diagramRedoStack,
            pageClearUndoStack: pageClearUndoStack,
            pageClearRedoStack: pageClearRedoStack,
            editUndoOrder: editUndoOrder,
            editRedoOrder: editRedoOrder
        )
    }

    private func restorePageEditHistory(for pageID: LeafspanInkPageID?) {
        let saved = pageID.flatMap { pageEditHistoryByID[$0] } ?? PageEditHistory()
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
        diagramUndoStack.append(DiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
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

    private func performUnifiedUndo() {
        guard loadedLayer != nil else { return }
        if let last = editUndoOrder.last {
            editUndoOrder.removeLast()
            switch last {
            case .pageClear:
                if let snap = pageClearUndoStack.popLast(), var current = descriptor {
                    let currentInk = inkState.drawingPayload
                    pageClearRedoStack.append(
                        PageClearSnapshot(
                            inkPayload: currentInk,
                            diagram: DiagramSnapshot(nodes: current.nodes, connectors: current.connectors)
                        )
                    )
                    editRedoOrder.append(.pageClear)
                    inkState.replaceDrawingPayload(snap.inkPayload, clearsUndo: false)
                    if let layer = loadedLayer {
                        pagePayloadCache.set(snap.inkPayload, for: layer.id)
                    }
                    scheduleSave(payload: snap.inkPayload)
                    current.nodes = snap.diagram.nodes
                    current.connectors = snap.diagram.connectors
                    descriptor = current
                    selectedNodeID = nil
                    connectingFromNodeID = nil
                    persistDescriptor(current)
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .diagram:
                if let snap = diagramUndoStack.popLast(), var current = descriptor {
                    diagramRedoStack.append(DiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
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
        if let snap = pageClearUndoStack.popLast(), var current = descriptor {
            let currentInk = inkState.drawingPayload
            pageClearRedoStack.append(
                PageClearSnapshot(
                    inkPayload: currentInk,
                    diagram: DiagramSnapshot(nodes: current.nodes, connectors: current.connectors)
                )
            )
            editRedoOrder.append(.pageClear)
            inkState.replaceDrawingPayload(snap.inkPayload, clearsUndo: false)
            scheduleSave(payload: snap.inkPayload)
            current.nodes = snap.diagram.nodes
            current.connectors = snap.diagram.connectors
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        } else if inkState.canUndo {
            editRedoOrder.append(.ink)
            beginProgrammaticInkUndoRedo()
            inkState.undo()
        } else if let snap = diagramUndoStack.popLast(), var current = descriptor {
            diagramRedoStack.append(DiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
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
                if let snap = pageClearRedoStack.popLast(), var current = descriptor {
                    let currentInk = inkState.drawingPayload
                    pageClearUndoStack.append(
                        PageClearSnapshot(
                            inkPayload: currentInk,
                            diagram: DiagramSnapshot(nodes: current.nodes, connectors: current.connectors)
                        )
                    )
                    editUndoOrder.append(.pageClear)
                    inkState.replaceDrawingPayload(snap.inkPayload, clearsUndo: false)
                    if let layer = loadedLayer {
                        pagePayloadCache.set(snap.inkPayload, for: layer.id)
                    }
                    scheduleSave(payload: snap.inkPayload)
                    current.nodes = snap.diagram.nodes
                    current.connectors = snap.diagram.connectors
                    descriptor = current
                    selectedNodeID = nil
                    connectingFromNodeID = nil
                    persistDescriptor(current)
                    IPadHandwrittenHaptics.undoRedo()
                    return
                }
            case .diagram:
                if let snap = diagramRedoStack.popLast(), var current = descriptor {
                    diagramUndoStack.append(DiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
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
        if let snap = pageClearRedoStack.popLast(), var current = descriptor {
            let currentInk = inkState.drawingPayload
            pageClearUndoStack.append(
                PageClearSnapshot(
                    inkPayload: currentInk,
                    diagram: DiagramSnapshot(nodes: current.nodes, connectors: current.connectors)
                )
            )
            editUndoOrder.append(.pageClear)
            inkState.replaceDrawingPayload(snap.inkPayload, clearsUndo: false)
            scheduleSave(payload: snap.inkPayload)
            current.nodes = snap.diagram.nodes
            current.connectors = snap.diagram.connectors
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        } else if inkState.canRedo {
            editUndoOrder.append(.ink)
            beginProgrammaticInkUndoRedo()
            inkState.redo()
        } else if let snap = diagramRedoStack.popLast(), var current = descriptor {
            diagramUndoStack.append(DiagramSnapshot(nodes: current.nodes, connectors: current.connectors))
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

    private func shapeChoicePill(_ shape: LeafspanCanvasNodeShape, symbol: String, label: String) -> some View {
        let active = editingNodeShape == shape
        return Button {
            editingNodeShape = shape
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(label)
                    .font(.caption.weight(active ? .semibold : .medium))
            }
            .foregroundStyle(active ? appearance.theme.accent : appearance.theme.secondaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(active ? appearance.theme.selectionFill : appearance.theme.surface)
            )
        }
        .buttonStyle(.plain)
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
        IPadInkPackageSaveCoordinator.shared.enqueueWrite(for: targetURL) { resolvedURL in
            try await write(LeafspanInkPackageStore(rootURL: resolvedURL))
        } onError: { error in
            showTransientStatus(error.localizedDescription)
        }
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

    private func eraserModeChip(title: String, active: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? appearance.theme.accent : appearance.theme.secondaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? appearance.theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget(minWidth: nil)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : []).accessibilityRemoveTraits(active ? [] : .isSelected)
        .accessibilityIdentifier(identifier)
    }

    private var infiniteCanvasMinimap: some View {
        let mapW: CGFloat = 124
        let mapH: CGFloat = 92
        let canvasW = max(1, activeCanvasSize.width)
        let canvasH = max(1, activeCanvasSize.height)
        let safeZoom = max(0.2, inkState.zoomScale)
        let visX = max(0, inkState.contentOffset.x / safeZoom)
        let visY = max(0, inkState.contentOffset.y / safeZoom)
        let visW = min(canvasW, inkState.viewportSize.width / safeZoom)
        let visH = min(canvasH, inkState.viewportSize.height / safeZoom)

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.canvas.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                )

            Canvas { ctx, size in
                let sx = size.width / canvasW
                let sy = size.height / canvasH
                for node in activePageNodes {
                    let rect = CGRect(
                        x: (CGFloat(node.x) - CGFloat(node.width) / 2) * sx,
                        y: (CGFloat(node.y) - CGFloat(node.height) / 2) * sy,
                        width: max(4, CGFloat(node.width) * sx),
                        height: max(3, CGFloat(node.height) * sy)
                    )
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(appearance.theme.accent.opacity(0.45)))
                }
                let vpRect = CGRect(
                    x: max(1, min(size.width - 8, visX * sx)),
                    y: max(1, min(size.height - 8, visY * sy)),
                    width: max(8, min(size.width - 2, visW * sx)),
                    height: max(6, min(size.height - 2, visH * sy))
                )
                ctx.fill(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent.opacity(0.14)))
                ctx.stroke(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent), lineWidth: 1.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(width: mapW, height: mapH)
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                    let nx = max(0, min(1, value.location.x / mapW))
                    let ny = max(0, min(1, value.location.y / mapH))
                    inkState.panToCanvasPoint(CGPoint(x: nx * canvasW, y: ny * canvasH))
                }
        )
        .accessibilityLabel(String(localized: "Canvas Minimap"))
    }

    private var dividerBar: some View {
        Rectangle()
            .fill(appearance.theme.hairline)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }

    private func toolButton(_ kind: LeafspanInkToolKind, symbol: String, label: String) -> some View {
        let selected = !isShapeSelectMode && !isLaserPointerMode && inkState.tool.kind == kind
        return Button {
            onActivate?()
            let didChangeTool = inkState.tool.kind != kind || isShapeSelectMode || isLaserPointerMode
            isShapeSelectMode = false
            isLaserPointerMode = false
            selectedNodeID = nil
            connectingFromNodeID = nil
            if didChangeTool {
                IPadHandwrittenHaptics.selectionChanged()
            }
            inkState.tool.kind = kind
            applyToolSettings()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? appearance.theme.accent : appearance.theme.ink)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? appearance.theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : []).accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: kind))
    }

    private static func inkBrushLabel(for style: LeafspanInkBrushStyle) -> String {
        switch style {
        case .ballpoint:
            return String(localized: "Ballpoint")
        case .fountainPen:
            return String(localized: "Fountain Pen")
        case .pencil:
            return String(localized: "Pencil")
        case .watercolor:
            return String(localized: "Watercolor")
        case .monoline:
            return String(localized: "Monoline")
        }
    }

    private var pencilSqueezeRadialOverlay: some View {
        GeometryReader { geo in
            let radius: CGFloat = 66
            let diameter: CGFloat = 44
            let padding: CGFloat = radius + diameter / 2 + 12
            let raw = inkState.pencilSqueezeLocation ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let centerX = min(max(raw.x, padding), max(padding, geo.size.width - padding))
            let centerY = min(max(raw.y, padding), max(padding, geo.size.height - padding))
            let items: [(id: String, symbol: String, label: String, selected: Bool, action: () -> Void)] = [
                ("pen", "pencil.tip", String(localized: "Pen"), inkState.tool.kind == .pen, {
                    inkState.tool.kind = .pen
                    applyToolSettings()
                }),
                ("highlighter", "highlighter", String(localized: "Highlighter"), inkState.tool.kind == .highlighter, {
                    inkState.tool.kind = .highlighter
                    applyToolSettings()
                }),
                ("eraser", "eraser", String(localized: "Eraser"), inkState.tool.kind == .eraser, {
                    inkState.tool.kind = .eraser
                    applyToolSettings()
                }),
                ("lasso", "lasso", String(localized: "Lasso"), inkState.tool.kind == .lasso, {
                    inkState.tool.kind = .lasso
                    applyToolSettings()
                }),
                ("undo", "arrow.uturn.backward", String(localized: "Undo"), false, {
                    if canUndoAny {
                        performUnifiedUndo()
                    }
                })
            ]

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        inkState.dismissPencilSqueezeRadial()
                    }

                ZStack {
                    Circle()
                        .fill(appearance.theme.canvas.opacity(0.92))
                        .frame(width: (radius + diameter / 2 + 8) * 2, height: (radius + diameter / 2 + 8) * 2)
                        .overlay(
                            Circle()
                                .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)

                    Button {
                        inkState.dismissPencilSqueezeRadial()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(appearance.theme.surface))
                            .frame(
                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Close"))

                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let angle = (-CGFloat.pi / 2) + (CGFloat(index) * (2 * .pi / CGFloat(items.count)))
                        Button {
                            IPadHandwrittenHaptics.selectionChanged()
                            isShapeSelectMode = false
                            isLaserPointerMode = false
                            item.action()
                            inkState.dismissPencilSqueezeRadial()
                        } label: {
                            Image(systemName: item.symbol)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(item.selected ? appearance.theme.accent : appearance.theme.ink)
                                .frame(width: diameter, height: diameter)
                                .background(
                                    Circle()
                                        .fill(item.selected ? appearance.theme.selectionFill : appearance.theme.surface)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(item.selected ? appearance.theme.accent : appearance.theme.hairline, lineWidth: item.selected ? 1.5 : 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.label)
                        .accessibilityIdentifier("leafspan.handwritten.radial.\(item.id)")
                        .offset(x: cos(angle) * radius, y: sin(angle) * radius)
                    }
                }
                .position(x: centerX, y: centerY)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(String(localized: "Quick Tools"))
                .accessibilityIdentifier("leafspan.handwritten.radialPalette")
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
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

    private var brushPresetStrip: some View {
        HStack(spacing: 0) {
            if !brushPresets.isEmpty || canSaveCurrentBrushPreset {
                dividerBar
            }
            ForEach(brushPresets) { preset in
                let safeIdx = min(max(preset.swatchIndex, 0), max(0, inkSwatches.count - 1))
                let swatch = inkSwatches[safeIdx]
                let isSelected = preset.matches(
                    kind: inkState.tool.kind,
                    brushStyle: inkState.tool.brushStyle,
                    swatchIndex: selectedSwatchIndex,
                    widthTier: strokeWidthTier
                )
                Button {
                    applyBrushPreset(preset)
                } label: {
                    ZStack {
                        Circle()
                            .fill(swatch.display.opacity(preset.kind == .highlighter ? 0.32 : 1.0))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isSelected ? appearance.theme.accent : swatch.display.opacity(0.65),
                                        lineWidth: isSelected ? 2 : 0.75
                                    )
                                    .padding(-2)
                            )
                        Image(systemName: preset.kind == .highlighter ? "highlighter" : preset.brushStyle.systemImage)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(preset.kind == .highlighter ? swatch.display : appearance.theme.canvas)
                    }
                    .frame(
                        minWidth: 32,
                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(brushPresetLabel(for: preset))
                .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.preset.\(preset.id)")
                .contextMenu {
                    Button(role: .destructive) {
                        deleteBrushPreset(id: preset.id)
                    } label: {
                        Label(String(localized: "Delete Preset"), systemImage: "trash")
                    }
                    if brushPresets != LeafspanInkBrushPreset.defaultPresets {
                        Button {
                            resetBrushPresets()
                        } label: {
                            Label(String(localized: "Reset Default Presets"), systemImage: "arrow.counterclockwise")
                        }
                    }
                }
            }

            if canSaveCurrentBrushPreset {
                Button {
                    saveCurrentBrushPreset()
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(
                            minWidth: 32,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Save Brush Preset"))
                .accessibilityIdentifier("leafspan.handwritten.preset.add")
            }
        }
        .padding(.horizontal, 2)
    }

    private func brushPresetLabel(for preset: LeafspanInkBrushPreset) -> String {
        let safeIdx = min(max(preset.swatchIndex, 0), max(0, inkSwatches.count - 1))
        let colorName = Self.inkSwatchLabel(for: inkSwatches[safeIdx].name)
        let widthName = Self.inkStrokeLabel(for: preset.widthTier)
        let toolName = preset.kind == .highlighter
            ? String(localized: "Highlighter")
            : Self.inkBrushLabel(for: preset.brushStyle)
        return "\(toolName) · \(colorName) · \(widthName)"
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
        showTransientStatus(brushPresetLabel(for: preset))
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
        pagePayloadCache.removeAll()
        loadedLayer = nil
        packageGeneration &+= 1

        resetEditHistory(clearAllPages: true)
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
        applyToolSettings()

        let packageStore = store
        do {
            await IPadInkPackageSaveCoordinator.shared.waitForPendingWrites(at: url)
            guard !Task.isCancelled else { return }
            if var existing = try await packageStore.loadDocument(), !existing.pages.isEmpty {
                if existing.paperTemplate == .dotGrid,
                   let savedRaw = UserDefaults.standard.string(forKey: paperPreferenceKey),
                   let legacyTemplate = LeafspanInkPaperTemplate(rawValue: savedRaw) {
                    if legacyTemplate != .dotGrid {
                        existing.paperTemplate = legacyTemplate
                        try? await packageStore.saveDocument(existing)
                    }
                    UserDefaults.standard.removeObject(forKey: paperPreferenceKey)
                }
                paperTemplate = existing.paperTemplate
                paperColorStyle = existing.paperColorStyle
                descriptor = existing
                if existing.customPaperTemplateName != nil,
                   let templateData = try? await packageStore.loadBackgroundTemplatePDF(),
                   let templateDoc = PDFDocument(data: templateData) {
                    customTemplatePDFPage = templateDoc.page(at: 0)
                } else {
                    customTemplatePDFPage = nil
                }
                if let report = try? await packageStore.verifyPackageIntegrity(),
                   !report.isComplete,
                   (!report.evictedLayerIDs.isEmpty || report.hasUnresolvedConflicts || LeafspanCloudFileInspector.isCloudBackedURL(url)) {
                    packageIntegrityReport = report
                    if !report.evictedLayerIDs.isEmpty {
                        IPadCloudDownloadActions.triggerDownload(for: url)
                    }
                } else {
                    packageIntegrityReport = nil
                }
            } else {
                let seed = IPadHandwrittenPageNavigationPolicy.makeDefaultDocumentDescriptor()
                try await packageStore.saveDocument(seed.descriptor)
                try await packageStore.savePayload(Data(), for: seed.initialLayer)
                paperTemplate = seed.descriptor.paperTemplate
                paperColorStyle = seed.descriptor.paperColorStyle
                descriptor = seed.descriptor
                packageIntegrityReport = nil
            }
            currentPageIndex = IPadHandwrittenPageNavigationPolicy.initialPageIndex(explicitPage: initialPage, sessionPage: workspace.document(at: url).flatMap { foundation.session(for: $0).viewport.page }, pageCount: descriptor?.pages.count ?? 1)
            await loadPagePayload(at: currentPageIndex)
            consumePendingInsertionIfReady()
        } catch {
            loadErrorMessage = error.localizedDescription
            statusMessage = error.localizedDescription
        }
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
        guard let layer = loadedLayer,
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
        guard let currentDesc = descriptor,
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
            guard !Task.isCancelled, packageGeneration == generation else { return }
            let worker = Task.detached(priority: .utility) { () -> String? in
                guard !Task.isCancelled,
                      let drawing = try? PKDrawing(data: payload),
                      !drawing.strokes.isEmpty,
                      let renderSpec = IPadHandwrittenOCRGeometry.renderSpec(
                        for: drawing.bounds,
                        maxPixelDimension: 1800
                      ) else {
                    return nil
                }
                let cgImage: CGImage? = autoreleasepool {
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = renderSpec.scale
                    let renderer = UIGraphicsImageRenderer(size: renderSpec.bounds.size, format: format)
                    let snapshot = renderer.image { ctx in
                        UIColor.white.setFill()
                        ctx.fill(CGRect(origin: .zero, size: renderSpec.bounds.size))
                        let inkImg = drawing.image(from: renderSpec.bounds, scale: renderSpec.scale)
                        inkImg.draw(in: CGRect(origin: .zero, size: renderSpec.bounds.size))
                    }
                    return snapshot.cgImage
                }
                guard !Task.isCancelled, let cgImage else { return nil }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US"]
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    guard !Task.isCancelled else { return nil }
                    let lines = (request.results ?? [])
                        .compactMap { $0.topCandidates(1).first?.string }
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    return lines.joined(separator: "\n")
                } catch {
                    return nil
                }
            }
            let recognized = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled,
                  packageGeneration == generation,
                  var latest = descriptor,
                  let recognized else { return }
            if recognized.isEmpty {
                latest.recognizedTextByPage.removeValue(forKey: pageKey)
            } else {
                latest.recognizedTextByPage[pageKey] = recognized
            }
            latest.ocrSourceHashesByPage[pageKey] = fingerprint
            descriptor = latest
            persistDescriptor(latest)
        }
    }

    private func recognizeCurrentPageHandwriting() {
        guard let currentDesc = descriptor,
              currentDesc.pages.indices.contains(currentPageIndex) else { return }
        let page = currentDesc.pages[currentPageIndex]
        let resolvedDrawing: PKDrawing?
        if let cached = inkState.liveDrawing {
            resolvedDrawing = cached
        } else {
            let payload = inkState.drawingPayload
            resolvedDrawing = payload.isEmpty ? nil : (try? PKDrawing(data: payload))
        }
        guard let drawing = resolvedDrawing,
              !drawing.strokes.isEmpty else {
            showTransientStatus(String(localized: "No handwriting strokes on this page"))
            return
        }
        let maxPixelDimension: CGFloat = 2400
        guard let renderSpec = IPadHandwrittenOCRGeometry.renderSpec(
            for: drawing.bounds,
            maxPixelDimension: maxPixelDimension
        ) else { return }
        let bounds = renderSpec.bounds
        let renderScale = renderSpec.scale
        showTransientStatus(String(localized: "Recognizing handwriting…"))

        ocrTask?.cancel()
        ocrTask = Task { @MainActor in
            let worker = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                let cgImage: CGImage? = autoreleasepool {
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = renderScale
                    let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
                    let snapshot = renderer.image { ctx in
                        UIColor.white.setFill()
                        ctx.fill(CGRect(origin: .zero, size: bounds.size))
                        let inkImg = drawing.image(from: bounds, scale: renderScale)
                        inkImg.draw(in: CGRect(origin: .zero, size: bounds.size))
                    }
                    return snapshot.cgImage
                }
                guard !Task.isCancelled else { return .failure(CancellationError()) }
                guard let cgImage else { return .success("") }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US"]
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    guard !Task.isCancelled else { return .failure(CancellationError()) }
                    let lines = (request.results ?? [])
                        .compactMap { $0.topCandidates(1).first?.string }
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    return .success(lines.joined(separator: "\n"))
                } catch {
                    return .failure(error)
                }
            }
            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, currentPageID == page.id else { return }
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

    private func createMarkdownNoteFromOCR(draft: String, pageIndex: Int) {
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let baseName = url.deletingPathExtension().lastPathComponent
        let markdown = LeafspanInkDocumentDescriptor.linkedOCRMarkdown(
            noteTitleBase: baseName, leafnoteFilename: url.lastPathComponent,
            pageIndex: pageIndex, recognizedText: cleaned
        )
        let isPrimary = workspace.selectedDocument?.url.standardizedFileURL == url.standardizedFileURL
        guard let created = workspace.createNewNote(
            title: baseName + " Notes", inDirectory: url.deletingLastPathComponent(),
            initialContent: markdown, selectImmediately: !isPrimary
        ) else {
            showTransientStatus(String(localized: "Failed to create linked Markdown note"))
            return
        }
        IPadShelfThumbnailCache.shared.invalidate(url: created.url)
        if isPrimary { foundation.activateCompanion(created) }
        showTransientStatus(String(localized: "Created linked Markdown note"))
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
        guard let descriptor, currentPageIndex < descriptor.pages.count else { return }
        isExporting = true
        defer { isExporting = false }
        let page = descriptor.pages[currentPageIndex]
        let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
        let image = await renderCompositePageImage(
            page: page,
            payload: inkState.drawingPayload,
            nodes: pageNodes,
            connectors: pageConnectors
        )
        platform.copyImage(image)
        showTransientStatus(String(localized: "Copied image to clipboard"))
    }

    private func copyDiagramAsMermaid() {
        let nodes = activePageNodes
        guard !nodes.isEmpty else { return }
        let mermaid = LeafspanDiagramExporter.mermaid(nodes: nodes, connectors: activePageConnectors)
        platform.copyText(mermaid)
        showTransientStatus(String(localized: "Copied Mermaid flowchart"))
    }

    private func exportCurrentPagePNG() async {
        guard let descriptor, currentPageIndex < descriptor.pages.count else { return }
        isExporting = true
        defer { isExporting = false }
        let page = descriptor.pages[currentPageIndex]
        let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
        let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
        let payload = inkState.drawingPayload
        do {
            let image = await renderCompositePageImage(
                page: page,
                payload: payload,
                nodes: pageNodes,
                connectors: pageConnectors
            )
            guard let data = image.pngData() else { return }
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-p\(currentPageIndex + 1).png")
            try data.write(to: tempURL, options: .atomic)
            platform.share(url: tempURL)
        } catch {
            statusMessage = error.localizedDescription
        }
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
        let currentInk = inkState.drawingPayload
        let hasInk = !currentInk.isEmpty
        let hasDiagram = descriptor.map { current in
            current.nodes.contains(where: { $0.pageID == currentPageID })
                || current.connectors.contains(where: { $0.pageID == currentPageID })
        } ?? false

        if (hasInk || hasDiagram), let current = descriptor {
            pageClearUndoStack.append(
                PageClearSnapshot(
                    inkPayload: currentInk,
                    diagram: DiagramSnapshot(nodes: current.nodes, connectors: current.connectors)
                )
            )
            if pageClearUndoStack.count > 20 { pageClearUndoStack.removeFirst(pageClearUndoStack.count - 20) }
            pageClearRedoStack.removeAll()
            diagramRedoStack.removeAll()
            editRedoOrder.removeAll()
            editUndoOrder.append(.pageClear)
            if editUndoOrder.count > 80 { editUndoOrder.removeFirst(editUndoOrder.count - 80) }
        }

        inkState.replaceDrawingPayload(Data(), clearsUndo: false)
        if let layer = loadedLayer {
            pagePayloadCache.set(Data(), for: layer.id)
        }
        IPadHandwrittenHaptics.destructiveConfirm()
        scheduleSave(payload: Data())
        if var current = descriptor {
            current.nodes.removeAll { $0.pageID == currentPageID }
            current.connectors.removeAll { $0.pageID == currentPageID }
            descriptor = current
            selectedNodeID = nil
            connectingFromNodeID = nil
            persistDescriptor(current)
        }
    }

    private func duplicatePage(at index: Int) {
        guard var current = descriptor, current.pages.indices.contains(index) else { return }
        let sourcePageID = current.pages[index].id
        let previousLayer = loadedLayer
        let previousPayload = inkState.drawingPayload
        guard let result = LeafspanDiagramMutator.duplicatePage(at: index, in: &current) else { return }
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
        // A pending debounced save must not run after the delete; the queued write below
        // saves the loaded ink instead (unless that page is the one being deleted).
        saveTask?.cancel()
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

    private func renderCompositePageImage(
        page: LeafspanInkPageDescriptor,
        payload: Data,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) async -> UIImage {
        let size = CGSize(
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        let inkRenderer = IPadPencilKitInkPreviewRenderer()
        let inkImage: UIImage?
        if !payload.isEmpty,
           let pngData = try? await inkRenderer.render(
               payload: payload,
               format: .pencilKitDrawingV1,
               page: page,
               output: .png
           ) {
            inkImage = UIImage(data: pngData)
        } else {
            inkImage = nil
        }

        return await Task.detached(priority: .userInitiated) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = size.width > 2000 ? 1.0 : 2.0
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            return renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))

                if let inkImage {
                    inkImage.draw(in: CGRect(origin: .zero, size: size))
                }

                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: nodes,
                    connectors: connectors,
                    in: ctx.cgContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
            }
        }.value
    }
}

private final class IPadPageThumbMemoryCache: @unchecked Sendable {
    static let shared = IPadPageThumbMemoryCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.cache.removeAllObjects()
        }
    }

    func object(forKey key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func setObject(_ img: UIImage, forKey key: String) {
        let pixelCost = Int(img.size.width * img.scale * img.size.height * img.scale * 4)
        cache.setObject(img, forKey: key as NSString, cost: max(1, pixelCost))
    }
}

private struct IPadHandwrittenPageThumb: View {
    let documentPath: String
    let store: LeafspanInkPackageStore
    let page: LeafspanInkPageDescriptor
    let layer: LeafspanInkLayerDescriptor?
    let livePayload: Data?
    let nodes: [LeafspanCanvasNode]
    let connectors: [LeafspanCanvasConnector]
    let isCurrent: Bool

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var image: UIImage?

    private var cacheKey: String {
        let payloadLen = livePayload?.count ?? -1
        var hasher = Hasher()
        for n in nodes {
            hasher.combine(n.id)
            hasher.combine(n.title)
            hasher.combine(n.shape.rawValue)
            hasher.combine(n.x.isFinite ? n.x.rounded() : 0)
            hasher.combine(n.y.isFinite ? n.y.rounded() : 0)
            hasher.combine(n.width.isFinite ? n.width.rounded() : 0)
            hasher.combine(n.height.isFinite ? n.height.rounded() : 0)
            hasher.combine(n.fillColorHex)
            hasher.combine(n.effectiveFillStyle.rawValue)
            hasher.combine(n.effectiveFontFamily.rawValue)
        }
        for c in connectors {
            hasher.combine(c.id)
            hasher.combine(c.fromNodeID)
            hasher.combine(c.toNodeID)
            hasher.combine(c.label)
            hasher.combine(c.style.rawValue)
        }
        return "\(documentPath)|\(page.id.rawValue)|\(payloadLen)|\(hasher.finalize())"
    }

    var body: some View {
        let activeImage = image ?? IPadPageThumbMemoryCache.shared.object(forKey: cacheKey)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)

            if let activeImage {
                Image(uiImage: activeImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                Image(systemName: "doc")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(appearance.theme.mutedInk.opacity(0.6))
            }
        }
        .aspectRatio(
            max(0.55, min(1.8, CGFloat(page.coordinateSpace.canvasSize.width / max(1, page.coordinateSpace.canvasSize.height)))),
            contentMode: .fit
        )
        .frame(maxWidth: .infinity)
        .frame(height: 156)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isCurrent ? appearance.theme.accent : appearance.theme.hairline, lineWidth: isCurrent ? 2.2 : 0.8)
        )
        .shadow(color: .black.opacity(isCurrent ? 0.1 : 0.04), radius: isCurrent ? 6 : 3, y: 2)
        .task(id: cacheKey) {
            if let cached = IPadPageThumbMemoryCache.shared.object(forKey: cacheKey) {
                image = cached
                return
            }
            let payload: Data
            if let livePayload {
                payload = livePayload
            } else if let layer {
                payload = (try? await store.loadPayload(for: layer)) ?? Data()
            } else {
                payload = Data()
            }
            guard !Task.isCancelled else { return }
            let pageCopy = page
            let nodesCopy = nodes
            let connsCopy = connectors
            let rendered: UIImage? = await Task.detached(priority: .utility) {
                let drawing = !payload.isEmpty ? (try? PKDrawing(data: payload)) : nil
                let hasInk = drawing.map { !$0.bounds.isEmpty } ?? false
                guard hasInk || !nodesCopy.isEmpty else { return nil }
                let canvasW = max(320, CGFloat(pageCopy.coordinateSpace.canvasSize.width))
                let canvasH = max(320, CGFloat(pageCopy.coordinateSpace.canvasSize.height))
                let targetW: CGFloat = 180
                let scale = targetW / canvasW
                let targetSize = CGSize(width: targetW, height: max(110, min(260, canvasH * scale)))

                let renderer = UIGraphicsImageRenderer(size: targetSize)
                return renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: targetSize))
                    if let drawing, hasInk {
                        let inkThumb = drawing.image(from: CGRect(origin: .zero, size: CGSize(width: canvasW, height: canvasH)), scale: max(0.5, scale * 2.0))
                        inkThumb.draw(in: CGRect(origin: .zero, size: targetSize))
                    }
                    if !nodesCopy.isEmpty {
                        LeafspanSketchCGContextRenderer.drawDiagram(
                            nodes: nodesCopy,
                            connectors: connsCopy,
                            in: ctx.cgContext,
                            scale: scale,
                            originOffset: .zero,
                            compactThumbnail: true
                        )
                    }
                }
            }.value
            if !Task.isCancelled, let rendered {
                IPadPageThumbMemoryCache.shared.setObject(rendered, forKey: cacheKey)
                image = rendered
            }
        }
    }
}

private struct IPadZoomResetBadge: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let alwaysShow: Bool
    let onReset: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let isZoomed = abs(viewport.zoomScale - 1.0) > 0.03
        if alwaysShow || isZoomed {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(width: 1, height: 20)
                    .padding(.horizontal, 3)

                Button(action: onReset) {
                    Text("\(Int(round(viewport.zoomScale * 100)))%")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isZoomed ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .handwrittenDockTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Reset Zoom"))
                .accessibilityIdentifier("leafspan.handwritten.zoomReset")
            }
        }
    }
}

private struct IPadInfiniteCanvasMinimap: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let canvasSize: CGSize
    let nodes: [LeafspanCanvasNode]
    let onJumpTo: (CGPoint) -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let mapW: CGFloat = 124
        let mapH: CGFloat = 92
        let canvasW = max(1, canvasSize.width)
        let canvasH = max(1, canvasSize.height)
        let safeZoom = max(0.2, viewport.zoomScale)
        let visX = max(0, viewport.contentOffset.x / safeZoom)
        let visY = max(0, viewport.contentOffset.y / safeZoom)
        let visW = min(canvasW, viewport.viewportSize.width / safeZoom)
        let visH = min(canvasH, viewport.viewportSize.height / safeZoom)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.canvas.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                )

            Canvas { ctx, size in
                let sx = size.width / canvasW
                let sy = size.height / canvasH
                for node in nodes {
                    let rect = CGRect(
                        x: (CGFloat(node.x) - CGFloat(node.width) / 2) * sx,
                        y: (CGFloat(node.y) - CGFloat(node.height) / 2) * sy,
                        width: max(4, CGFloat(node.width) * sx),
                        height: max(3, CGFloat(node.height) * sy)
                    )
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(appearance.theme.accent.opacity(0.45)))
                }
                let vpRect = CGRect(
                    x: max(1, min(size.width - 8, visX * sx)),
                    y: max(1, min(size.height - 8, visY * sy)),
                    width: max(8, min(size.width - 2, visW * sx)),
                    height: max(6, min(size.height - 2, visH * sy))
                )
                ctx.fill(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent.opacity(0.14)))
                ctx.stroke(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(appearance.theme.accent), lineWidth: 1.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(width: mapW, height: mapH)
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                    let nx = max(0, min(1, value.location.x / mapW))
                    let ny = max(0, min(1, value.location.y / mapH))
                    onJumpTo(CGPoint(x: nx * canvasW, y: ny * canvasH))
                }
        )
        .accessibilityLabel(String(localized: "Canvas Minimap"))
    }
}

private struct IPadHandwrittenPaperLayer: View {
    @ObservedObject var viewport: IPadCanvasViewportState
    let canvasSize: CGSize
    let isInfiniteCanvas: Bool
    let paperTemplate: LeafspanInkPaperTemplate
    let paperColorStyle: LeafspanInkPaperColorStyle
    let customTemplatePDFPage: PDFPage?

    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        Canvas { context, size in
            let zoom = viewport.zoomScale
            let offset = viewport.contentOffset
            let patternColor = paperColorStyle.patternColor(for: appearance.theme)

            if isInfiniteCanvas {
                let clampedZoom = max(0.35, min(3.5, zoom))
                drawPaperPattern(
                    in: &context,
                    rect: CGRect(origin: .zero, size: size),
                    zoom: clampedZoom,
                    phaseOffset: offset,
                    isInfinite: true,
                    template: paperTemplate,
                    color: patternColor
                )
            } else {
                let pageRect = CGRect(
                    x: -offset.x,
                    y: -offset.y,
                    width: canvasSize.width * zoom,
                    height: canvasSize.height * zoom
                )
                let sheetPath = Path(roundedRect: pageRect, cornerRadius: 8 * zoom)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: Color.black.opacity(0.08), radius: 14, y: 4))
                    layer.fill(sheetPath, with: .color(paperColorStyle.canvasColor(for: appearance.theme)))
                }
                context.stroke(sheetPath, with: .color(appearance.theme.hairline.opacity(1.2)), lineWidth: 1)
                context.clip(to: sheetPath)
                if let pdfPage = customTemplatePDFPage, let cgPage = pdfPage.pageRef {
                    let mediaBox = cgPage.getBoxRect(.mediaBox)
                    if mediaBox.width > 0, mediaBox.height > 0, pageRect.width > 0, pageRect.height > 0 {
                        let fitScale = min(pageRect.width / mediaBox.width, pageRect.height / mediaBox.height)
                        let drawWidth = mediaBox.width * fitScale
                        let drawHeight = mediaBox.height * fitScale
                        let drawX = pageRect.minX + (pageRect.width - drawWidth) * 0.5
                        let drawY = pageRect.minY + (pageRect.height - drawHeight) * 0.5
                        context.withCGContext { cg in
                            cg.saveGState()
                            cg.translateBy(x: drawX, y: drawY + drawHeight)
                            cg.scaleBy(x: fitScale, y: -fitScale)
                            cg.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
                            cg.drawPDFPage(cgPage)
                            cg.restoreGState()
                        }
                    }
                } else {
                    drawPaperPattern(
                        in: &context,
                        rect: pageRect,
                        zoom: zoom,
                        phaseOffset: .zero,
                        isInfinite: false,
                        template: paperTemplate,
                        color: patternColor
                    )
                }
            }
        }
    }

    private func drawPaperPattern(
        in context: inout GraphicsContext,
        rect: CGRect,
        zoom: CGFloat,
        phaseOffset: CGPoint,
        isInfinite: Bool,
        template: LeafspanInkPaperTemplate,
        color: Color
    ) {
        func phase(_ value: CGFloat, step: CGFloat) -> CGFloat {
            let rem = (-value).truncatingRemainder(dividingBy: step)
            return rem < 0 ? rem + step : rem
        }

        switch template {
        case .blank:
            break
        case .dotGrid:
            let step = max(16, 28 * zoom)
            let dotR = max(0.85, min(1.8, 1.0 * zoom))
            let startX = isInfinite ? phase(phaseOffset.x, step: step) : rect.minX + step
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step
            var dots = Path()
            var y = startY
            while y < rect.maxY {
                var x = startX
                while x < rect.maxX {
                    dots.addEllipse(in: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2))
                    x += step
                }
                y += step
            }
            context.fill(dots, with: .color(color))
        case .lined:
            let step = max(16, 34 * zoom)
            let insetX: CGFloat = isInfinite ? 0 : 20 * zoom
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step * 1.6
            let endY = isInfinite ? rect.maxY : rect.maxY - step * 0.5
            var lines = Path()
            var y = startY
            while y < endY {
                lines.move(to: CGPoint(x: rect.minX + insetX, y: y))
                lines.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.stroke(lines, with: .color(color), lineWidth: 0.75)
        case .grid:
            let step = max(16, 28 * zoom)
            let startX = isInfinite ? phase(phaseOffset.x, step: step) : rect.minX + step
            let startY = isInfinite ? phase(phaseOffset.y, step: step) : rect.minY + step
            var grid = Path()
            var x = startX
            while x < rect.maxX {
                grid.move(to: CGPoint(x: x, y: rect.minY))
                grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = startY
            while y < rect.maxY {
                grid.move(to: CGPoint(x: rect.minX, y: y))
                grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            context.stroke(grid, with: .color(color.opacity(0.75)), lineWidth: 0.6)
        case .cornell:
            let step = max(16, 32 * zoom)
            let headerY = isInfinite ? rect.minY + max(48, 72 * zoom) : rect.minY + rect.height * 0.10
            let summaryY = isInfinite ? rect.maxY - max(64, 110 * zoom) : rect.maxY - rect.height * 0.16
            let cueX = isInfinite ? rect.minX + max(120, 200 * zoom) : rect.minX + rect.width * 0.28
            let insetX: CGFloat = isInfinite ? 0 : 20 * zoom

            var ruled = Path()
            var y = headerY + step
            while y < summaryY - step * 0.3 {
                ruled.move(to: CGPoint(x: rect.minX + insetX, y: y))
                ruled.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.stroke(ruled, with: .color(color.opacity(0.8)), lineWidth: 0.7)

            var structure = Path()
            structure.move(to: CGPoint(x: rect.minX + insetX, y: headerY))
            structure.addLine(to: CGPoint(x: rect.maxX - insetX, y: headerY))
            structure.move(to: CGPoint(x: rect.minX + insetX, y: summaryY))
            structure.addLine(to: CGPoint(x: rect.maxX - insetX, y: summaryY))
            structure.move(to: CGPoint(x: cueX, y: headerY))
            structure.addLine(to: CGPoint(x: cueX, y: summaryY))
            context.stroke(structure, with: .color(color.opacity(1.25)), lineWidth: 1.15)
        }
    }
}

private struct HandwrittenConditionalShortcut: ViewModifier {
    let enabled: Bool
    let key: KeyEquivalent
    let modifiers: EventModifiers

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}
