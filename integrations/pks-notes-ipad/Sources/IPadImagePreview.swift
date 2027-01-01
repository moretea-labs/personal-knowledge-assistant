import LeafspanShared
import PencilKit
import SwiftUI
import UIKit

struct LocalImagePreview: View {
    let url: URL
    var isActive: Bool = true

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject private var downloadTracker = IPadCloudDownloadTracker.shared
    @AppStorage("leafspan.ipad.fingerDraws") private var fingerDrawsPreference = false
    @State private var loadedImage: UIImage?
    @State private var didFail = false
    @State private var loadFailedIsCloudEvicted = false
    @State private var imageReloadToken = 0
    @State private var isSavingAnnotation = false
    @State private var confirmsDiscardAnnotation = false
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragDelta: CGSize = .zero

    @State private var isAnnotating = false
    @State private var drawing = PKDrawing()
    @State private var drawingSyncRevision = 0
    @State private var drawingHistory = LeafspanSnapshotUndoHistory<PKDrawing>(maxEntries: 25)
    @State private var inkToolKind = 0 // 0: pen, 1: marker, 2: eraser
    @State private var inkColorIndex = 0
    @State private var inkWidthTier = 0
    @State private var canvasSize: CGSize = .zero
    @State private var statusMessage: String?
    @State private var statusToastTask: Task<Void, Never>?
    @State private var saveTask: Task<Void, Never>?
    @StateObject private var annotationSession = IPadImageAnnotationSessionState()

    private var isContentProtected: Bool {
        appLock.isLocked || appLock.isNoteContentProtected(url)
    }

    private var effectiveScale: CGFloat {
        isAnnotating ? 1 : min(max(scale * pinchScale, 1), 4.5)
    }

    private var activeTool: PKTool {
        let palette: [UIColor] = [
            .systemRed,
            .systemYellow,
            .systemBlue,
            UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0)
        ]
        let color = palette[min(max(0, inkColorIndex), palette.count - 1)]
        switch inkToolKind {
        case 1:
            return PKInkingTool(.marker, color: color.withAlphaComponent(0.38), width: 16)
        case 2:
            return PKEraserTool(.vector)
        default:
            return PKInkingTool(.pen, color: color, width: inkWidthTier == 0 ? 3.5 : 7.0)
        }
    }

    var body: some View {
        ZStack {
            appearance.theme.canvas
                .ignoresSafeArea()

            if let image = loadedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if isAnnotating {
                            GeometryReader { geo in
                                IPadImageInkCanvas(
                                    drawing: $drawing,
                                    externalSyncRevision: drawingSyncRevision,
                                    tool: activeTool,
                                    drawingPolicy: IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(
                                        isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                                        fingerDraws: fingerDrawsPreference
                                    ),
                                    session: annotationSession,
                                    onStrokeCommitted: { previous, updated in
                                        drawingHistory.recordPrevious(previous, current: updated)
                                    }
                                )
                                .onAppear { canvasSize = geo.size }
                                .onChange(of: geo.size) { _, newSize in canvasSize = newSize }
                            }
                        }
                    }
                    .scaleEffect(effectiveScale)
                    .offset(
                        x: effectiveScale > 1.02 ? offset.width + dragDelta.width : 0,
                        y: effectiveScale > 1.02 ? offset.height + dragDelta.height : 0
                    )
                    .padding(20)
                    .gesture(
                        MagnificationGesture()
                            .updating($pinchScale) { value, state, _ in
                                if !isAnnotating { state = value }
                            }
                            .onEnded { value in
                                guard !isAnnotating else { return }
                                scale = min(max(scale * value, 1), 4.5)
                                if scale <= 1.02 {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        scale = 1
                                        offset = .zero
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .updating($dragDelta) { value, state, _ in
                                if !isAnnotating && scale > 1.02 {
                                    state = value.translation
                                }
                            }
                            .onEnded { value in
                                guard !isAnnotating, scale > 1.02 else { return }
                                offset.width += value.translation.width
                                offset.height += value.translation.height
                            }
                    )
                    .onTapGesture(count: 2) {
                        guard !isAnnotating else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            if scale > 1.1 {
                                scale = 1
                                offset = .zero
                            } else {
                                scale = 2.2
                            }
                        }
                    }
            } else if didFail {
                let presentation = IPadPDFLoadFailurePolicy.resolve(
                    isCloudEvicted: loadFailedIsCloudEvicted,
                    trackerState: downloadTracker.state(for: url)
                )
                ContentUnavailableView {
                    Label(presentation.title, systemImage: presentation.symbolName)
                } description: {
                    if let description = presentation.description {
                        Text(description)
                    }
                } actions: {
                    HStack(spacing: 10) {
                        if presentation.isDownloading {
                            ProgressView().controlSize(.small)
                        } else if presentation.showsDownloadButton {
                            Button(String(localized: "Download")) {
                                IPadCloudDownloadActions.triggerDownload(for: url) { result in
                                    if result.firstErrorMessage == nil {
                                        imageReloadToken &+= 1
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("leafspan.imagePreview.download")
                        }
                        Button(presentation.refreshButtonTitle) {
                            imageReloadToken &+= 1
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("leafspan.imagePreview.refresh")
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.regular)
            }

            if loadedImage != nil {
                VStack(spacing: 10) {
                    Spacer()

                    if let statusMessage {
                        IPadFloatingGlassPill(cornerRadius: 16) {
                            Text(statusMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if isAnnotating {
                        imageInkToolbar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        IPadFloatingGlassPill(cornerRadius: 20) {
                            HStack(spacing: 6) {
                                Button {
                                    guard LeafspanImageAnnotationSavePolicy.canBeginAnnotation(
                                        hasImage: loadedImage != nil,
                                        isContentProtected: isContentProtected
                                    ) else { return }
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                        scale = 1
                                        offset = .zero
                                        setExternalDrawing(PKDrawing())
                                        drawingHistory.reset()
                                        isAnnotating = true
                                    }
                                    if IPadImageAnnotationToolbarPolicy.showsFingerDrawToggle(
                                        isPhone: UIDevice.current.userInterfaceIdiom == .phone
                                    ), !fingerDrawsPreference {
                                        showToast(IPadImageAnnotationToolbarPolicy.fingerDrawStatusMessage(fingerDraws: false))
                                    }
                                } label: {
                                    Label(String(localized: "Annotate"), systemImage: "pencil.tip.crop.circle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityIdentifier("leafspan.imagePreview.annotate")

                                if effectiveScale > 1.05 {
                                    Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                                    Button {
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                            scale = 1
                                            offset = .zero
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text(IPadImageAnnotationToolbarPolicy.zoomPercentageText(effectiveScale: effectiveScale))
                                                .font(.caption.weight(.semibold).monospacedDigit())
                                            Image(systemName: "arrow.counterclockwise")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(appearance.theme.accent)
                                        .padding(.horizontal, 8)
                                        .frame(
                                            minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                            minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(String(localized: "Reset Zoom"))
                                    .accessibilityValue(IPadImageAnnotationToolbarPolicy.zoomPercentageText(effectiveScale: effectiveScale))
                                    .accessibilityAddTraits(.isButton)
                                    .conditionalKeyboardShortcut(isActive, "0", modifiers: .command)
                                    .accessibilityIdentifier("leafspan.imagePreview.resetZoom")
                                }

                                Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                                Button {
                                    if LeafspanImageAnnotationSavePolicy.canCopyImage(
                                        hasImage: loadedImage != nil,
                                        isContentProtected: isContentProtected
                                    ), let img = loadedImage {
                                        UIPasteboard.general.image = img
                                        showToast(String(localized: "Copied image"))
                                    }
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                        .frame(
                                            minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                            minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Copy Image"))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityIdentifier("leafspan.imagePreview.copy")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.bottom, 20)
                .padding(.horizontal, 16)
            }
        }
        .clipped()
        .confirmationDialog(
            String(localized: "Discard Annotations?"),
            isPresented: $confirmsDiscardAnnotation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Discard"), role: .destructive) {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    setExternalDrawing(PKDrawing())
                    drawingHistory.reset()
                    isAnnotating = false
                }
            }
            .accessibilityIdentifier("leafspan.imagePreview.discardConfirm")
            Button(String(localized: "Cancel"), role: .cancel) {}
                .accessibilityIdentifier("leafspan.imagePreview.discardCancel")
        }
        .onAppear {
            annotationSession.markAppeared()
        }
        .onDisappear {
            cancelActiveAnnotationWork(clearLoadedImage: false)
            annotationSession.markDisappeared()
            statusToastTask?.cancel()
            statusToastTask = nil
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            if isContentProtected { cancelActiveAnnotationWork(clearLoadedImage: true) }
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if isLocked || isContentProtected { cancelActiveAnnotationWork(clearLoadedImage: true) }
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            cancelActiveAnnotationWork(clearLoadedImage: false)
        }
        .task(id: "\(url.standardizedFileURL.path)#\(imageReloadToken)#\(isContentProtected)") {
            cancelActiveAnnotationWork(clearLoadedImage: true)
            _ = annotationSession.beginLoadGeneration()
            didFail = false
            loadFailedIsCloudEvicted = false
            scale = 1
            offset = .zero
            guard LeafspanImageAnnotationSavePolicy.canLoad(isContentProtected: isContentProtected) else { return }
            let targetURL = url
            let expectedRoot = workspace.root?.standardizedFileURL
            let (decoded, isEvicted) = await Task.detached(priority: .userInitiated) {
                let image = IPadCoordinatedFileReader.loadDownsampledImage(from: targetURL)
                let evicted = image == nil && IPadCoordinatedFileReader.isEvictedPlaceholder(at: targetURL)
                return (image, evicted)
            }.value
            guard !Task.isCancelled, !isContentProtected,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
            if let decoded {
                loadedImage = decoded
            } else {
                loadFailedIsCloudEvicted = isEvicted
                didFail = true
            }
        }
    }

    private var imageInkToolbar: some View {
        let swatches: [(idx: Int, preview: Color, label: String)] = [
            (0, .red, String(localized: "Red")),
            (1, .yellow, String(localized: "Yellow")),
            (2, .blue, String(localized: "Blue")),
            (3, Color(red: 0.12, green: 0.15, blue: 0.20), String(localized: "Ink Black")),
        ]
        let canSave = !isContentProtected && IPadImageAnnotationToolbarPolicy.canSave(
            strokeCount: drawing.strokes.count,
            isSaving: isSavingAnnotation
        )
        return IPadFloatingGlassPill(cornerRadius: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    HStack(spacing: 0) {
                        toolButton(index: 0, icon: "pencil.tip", label: String(localized: "Pen"))
                        toolButton(index: 1, icon: "highlighter", label: String(localized: "Marker"))
                        toolButton(index: 2, icon: "eraser", label: String(localized: "Eraser"))
                    }

                    if IPadImageAnnotationToolbarPolicy.showsColorSwatches(toolKind: inkToolKind) {
                        Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                        HStack(spacing: 0) {
                            ForEach(swatches, id: \.idx) { swatch in
                                let isSelected = IPadImageAnnotationToolbarPolicy.isSwatchSelected(
                                    swatch.idx,
                                    activeColorIndex: inkColorIndex
                                )
                                Button {
                                    inkColorIndex = swatch.idx
                                } label: {
                                    Circle()
                                        .fill(swatch.preview)
                                        .frame(width: 20, height: 20)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(appearance.theme.accent, lineWidth: isSelected ? 2.2 : 0)
                                                .padding(-2.5)
                                        )
                                        .frame(
                                            minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                            minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(swatch.label)
                                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                                .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                                .accessibilityIdentifier("leafspan.imagePreview.ink.color.\(swatch.idx)")
                            }
                        }
                    }

                    if IPadImageAnnotationToolbarPolicy.showsStrokeWidthTiers(toolKind: inkToolKind) {
                        Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)
                        HStack(spacing: 0) {
                            ForEach(0..<2, id: \.self) { tier in
                                let isSelected = IPadImageAnnotationToolbarPolicy.isWidthTierSelected(
                                    tier,
                                    activeWidthTier: inkWidthTier
                                )
                                Button {
                                    inkWidthTier = tier
                                } label: {
                                    Circle()
                                        .fill(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                                        .frame(width: tier == 0 ? 6 : 10, height: tier == 0 ? 6 : 10)
                                        .frame(
                                            minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                            minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(tier == 0 ? String(localized: "Fine Stroke") : String(localized: "Bold Stroke"))
                                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                                .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                                .accessibilityIdentifier("leafspan.imagePreview.ink.width.\(tier)")
                            }
                        }
                    }

                    Rectangle().fill(appearance.theme.hairline).frame(width: 1, height: 18)

                    if IPadImageAnnotationToolbarPolicy.showsFingerDrawToggle(
                        isPhone: UIDevice.current.userInterfaceIdiom == .phone
                    ) {
                        fingerDrawButton
                    }

                    Button {
                        annotationSession.flushPendingDrawing()
                        if let prev = drawingHistory.popUndo(from: drawing, emptyFallback: PKDrawing()) {
                            setExternalDrawing(prev)
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(drawing.strokes.isEmpty && drawingHistory.isEmpty ? appearance.theme.mutedInk : appearance.theme.ink)
                            .frame(
                                minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(drawing.strokes.isEmpty && drawingHistory.isEmpty)
                    .accessibilityAddTraits(.isButton)
                    .conditionalKeyboardShortcut(isActive, "z", modifiers: .command)
                    .accessibilityLabel(String(localized: "Undo"))
                    .accessibilityIdentifier("leafspan.imagePreview.ink.undo")

                    Button {
                        annotationSession.flushPendingDrawing()
                        if drawing.strokes.isEmpty {
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                drawingHistory.reset()
                                isAnnotating = false
                            }
                        } else {
                            confirmsDiscardAnnotation = true
                        }
                    } label: {
                        Text(String(localized: "Cancel"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .padding(.horizontal, 8)
                            .frame(
                                minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSavingAnnotation)
                    .accessibilityAddTraits(.isButton)
                    .conditionalKeyboardShortcut(isActive, .escape, modifiers: [])
                    .accessibilityIdentifier("leafspan.imagePreview.ink.cancel")

                    Button {
                        saveAnnotatedImage()
                    } label: {
                        Text(String(localized: "Save"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(canSave ? Color.white : appearance.theme.mutedInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(canSave ? appearance.theme.accent : appearance.theme.surface)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(canSave ? Color.clear : appearance.theme.hairline, lineWidth: 0.75)
                            )
                            .frame(
                                minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                                minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSave)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("leafspan.imagePreview.ink.save")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
            }
            .scrollDisabled(horizontalSizeClass != .compact)
            .fixedSize(horizontal: horizontalSizeClass != .compact, vertical: true)
        }
    }

    private func toolButton(index: Int, icon: String, label: String) -> some View {
        let isSelected = IPadImageAnnotationToolbarPolicy.isToolSelected(index, activeToolKind: inkToolKind)
        return Button {
            inkToolKind = index
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                .frame(
                    minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                    minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.imagePreview.ink.tool.\(index)")
    }

    private var fingerDrawButton: some View {
        let isSelected = IPadImageAnnotationToolbarPolicy.isFingerDrawSelected(fingerDrawsPreference)
        return Button {
            fingerDrawsPreference.toggle()
            showToast(IPadImageAnnotationToolbarPolicy.fingerDrawStatusMessage(fingerDraws: fingerDrawsPreference))
        } label: {
            Image(systemName: isSelected ? "hand.draw.fill" : "hand.draw")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                .frame(width: 30, height: 30)
                .background(Circle().fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                .frame(
                    minWidth: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget,
                    minHeight: IPadImageAnnotationToolbarPolicy.minimumInteractiveTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Draw with Finger"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.imagePreview.ink.fingerDraw")
    }

    private func cancelActiveAnnotationWork(clearLoadedImage: Bool) {
        saveTask?.cancel()
        saveTask = nil
        annotationSession.cancelActiveSave()
        isSavingAnnotation = false
        confirmsDiscardAnnotation = false
        annotationSession.activeCoordinator?.cancelPendingWriteback()
        setExternalDrawing(PKDrawing())
        drawingHistory.reset()
        isAnnotating = false
        if clearLoadedImage {
            loadedImage = nil
        }
    }

    private func setExternalDrawing(_ next: PKDrawing) {
        drawing = next
        drawingSyncRevision &+= 1
    }

    private func saveAnnotatedImage() {
        annotationSession.flushPendingDrawing()
        let overlaySize = canvasSize
        let currentDrawing = drawing
        guard LeafspanImageAnnotationSavePolicy.canStartSave(
            isSaving: isSavingAnnotation,
            isContentProtected: isContentProtected,
            strokeCount: currentDrawing.strokes.count,
            overlaySize: overlaySize
        ) else {
            if currentDrawing.strokes.isEmpty { isAnnotating = false }
            return
        }
        let targetURL = url
        let expectedRoot = workspace.root?.standardizedFileURL
        let fallbackImage = loadedImage
        let tokens = annotationSession.beginSaveGeneration()
        saveTask?.cancel()
        isSavingAnnotation = true
        let ext = targetURL.pathExtension.lowercased()
        let writesAnnotatedCopy = (ext != "png" && ext != "jpg" && ext != "jpeg")
        let destinationURL = writesAnnotatedCopy
            ? Self.availableAnnotatedPNGCopyURL(nextTo: targetURL)
            : targetURL
        saveTask = Task { @MainActor in
            defer {
                if annotationSession.saveGeneration == tokens.saveGeneration {
                    isSavingAnnotation = false
                    saveTask = nil
                }
            }
            let renderResult = await Task.detached(priority: .userInitiated) { () -> (UIImage, Data)? in
                guard !Task.isCancelled else { return nil }
                let baseImage = (try? IPadCoordinatedFileReader.readData(from: targetURL)).flatMap { UIImage(data: $0) } ?? fallbackImage
                guard !Task.isCancelled, let baseImage else { return nil }
                return Self.renderAnnotatedImageData(
                    baseImage: baseImage,
                    drawing: currentDrawing,
                    overlaySize: overlaySize,
                    pathExtension: writesAnnotatedCopy ? "png" : targetURL.pathExtension
                )
            }.value
            let canCommit = LeafspanImageAnnotationSavePolicy.canCommitSave(
                isCancelled: Task.isCancelled,
                isSessionCurrent: annotationSession.isSaveCurrent(
                    loadGeneration: tokens.loadGeneration,
                    saveGeneration: tokens.saveGeneration
                ),
                isContentProtected: isContentProtected,
                expectedWorkspaceRoot: expectedRoot,
                currentWorkspaceRoot: workspace.root
            )
            guard canCommit else { return }
            guard let (rendered, data) = renderResult else {
                showToast(String(localized: "Failed to save annotated image"))
                return
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Self.writeCoordinatedImageData(
                        data,
                        to: destinationURL,
                        allowCreate: writesAnnotatedCopy
                    )
                }.value
                IPadShelfThumbnailCache.shared.invalidate(url: destinationURL)
                guard LeafspanImageAnnotationSavePolicy.canCommitSave(
                    isCancelled: Task.isCancelled,
                    isSessionCurrent: annotationSession.isSaveCurrent(
                        loadGeneration: tokens.loadGeneration,
                        saveGeneration: tokens.saveGeneration
                    ),
                    isContentProtected: isContentProtected,
                    expectedWorkspaceRoot: expectedRoot,
                    currentWorkspaceRoot: workspace.root
                ) else { return }
                if !writesAnnotatedCopy {
                    loadedImage = rendered
                } else {
                    workspace.registerCreatedDocument(at: destinationURL, kind: .image, selectImmediately: false)
                }
                setExternalDrawing(PKDrawing())
                drawingHistory.reset()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    isAnnotating = false
                }
                showToast(String(localized: "Saved annotated image"))
            } catch {
                guard annotationSession.isSaveCurrent(
                    loadGeneration: tokens.loadGeneration,
                    saveGeneration: tokens.saveGeneration
                ), !isContentProtected else { return }
                showToast(error.localizedDescription)
            }
        }
    }

    private nonisolated static func renderAnnotatedImageData(
        baseImage: UIImage,
        drawing: PKDrawing,
        overlaySize: CGSize,
        pathExtension: String
    ) -> (UIImage, Data)? {
        let targetSize = baseImage.size
        let baseScale = baseImage.scale
        guard targetSize.width.isFinite, targetSize.height.isFinite,
              targetSize.width > 0, targetSize.height > 0,
              baseScale.isFinite, baseScale > 0,
              overlaySize.width.isFinite, overlaySize.height.isFinite,
              overlaySize.width > 0, overlaySize.height > 0 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = baseScale
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { _ in
            baseImage.draw(in: CGRect(origin: .zero, size: targetSize))
            let rawScaleFactor = max(targetSize.width / overlaySize.width, targetSize.height / overlaySize.height)
            let scaleFactor = rawScaleFactor.isFinite && rawScaleFactor > 0 ? min(rawScaleFactor, 8.0) : 1.0
            let inkImage = drawing.image(
                from: CGRect(origin: .zero, size: overlaySize),
                scale: max(1.0, scaleFactor * baseScale)
            )
            inkImage.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        let ext = pathExtension.lowercased()
        let data: Data? = (ext == "jpg" || ext == "jpeg")
            ? rendered.jpegData(compressionQuality: 0.92)
            : rendered.pngData()
        guard let data else { return nil }
        return (rendered, data)
    }

    private nonisolated static func availableAnnotatedPNGCopyURL(
        nextTo url: URL,
        fileManager: FileManager = .default
    ) -> URL {
        let directory = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let base = directory.appendingPathComponent("\(stem) Annotated").appendingPathExtension("png")
        if !fileManager.fileExists(atPath: base.path) && !LeafspanPathSecurity.isSymbolicLink(at: base, fileManager: fileManager) {
            return base
        }
        var suffix = 2
        while true {
            let candidate = directory.appendingPathComponent("\(stem) Annotated \(suffix)").appendingPathExtension("png")
            if !fileManager.fileExists(atPath: candidate.path) && !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager) {
                return candidate
            }
            suffix += 1
        }
    }

    private nonisolated static func writeCoordinatedImageData(
        _ data: Data,
        to targetURL: URL,
        allowCreate: Bool = false
    ) throws {
        guard !LeafspanPathSecurity.isSymbolicLink(at: targetURL) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if !allowCreate && !FileManager.default.fileExists(atPath: targetURL.path) {
            throw CocoaError(.fileNoSuchFile)
        }
        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(
            data,
            to: targetURL,
            forceCoordination: true
        )
    }

    private func showToast(_ message: String) {
        statusToastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) {
            statusMessage = message
        }
        statusToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            if statusMessage == message {
                withAnimation(.easeInOut(duration: 0.2)) {
                    statusMessage = nil
                }
            }
        }
    }
}

