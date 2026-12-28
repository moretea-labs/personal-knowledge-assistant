import LeafspanShared
import PencilKit
import SwiftUI
import UIKit

enum IPadImageAnnotationToolbarPolicy {
    static let minimumInteractiveTarget: CGFloat = LeafspanDesignMetrics.minimumInteractiveTarget

    static func canSave(strokeCount: Int, isSaving: Bool) -> Bool {
        !isSaving && strokeCount > 0
    }

    static func showsColorSwatches(toolKind: Int) -> Bool {
        toolKind != 2
    }

    static func showsStrokeWidthTiers(toolKind: Int) -> Bool {
        toolKind == 0
    }

    static func isToolSelected(_ index: Int, activeToolKind: Int) -> Bool {
        index == activeToolKind
    }

    static func isSwatchSelected(_ index: Int, activeColorIndex: Int) -> Bool {
        index == activeColorIndex
    }

    static func isWidthTierSelected(_ tier: Int, activeWidthTier: Int) -> Bool {
        tier == activeWidthTier
    }

    static func showsFingerDrawToggle(isPhone: Bool) -> Bool {
        !isPhone
    }

    static func isFingerDrawSelected(_ fingerDraws: Bool) -> Bool {
        fingerDraws
    }

    static func fingerDrawStatusMessage(fingerDraws: Bool) -> String {
        fingerDraws
            ? String(localized: "Finger drawing enabled")
            : String(localized: "Apple Pencil only · Finger scrolls")
    }

    static func zoomPercentageText(effectiveScale: CGFloat) -> String {
        "\(Int(round(effectiveScale * 100)))%"
    }
}

struct LocalImagePreview: View {
    let url: URL
    var isActive: Bool = true

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("leafspan.ipad.fingerDraws") private var fingerDrawsPreference = false
    @State private var loadedImage: UIImage?
    @State private var didFail = false
    @State private var imageReloadToken = 0
    @State private var isSavingAnnotation = false
    @State private var confirmsDiscardAnnotation = false
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragDelta: CGSize = .zero

    @State private var isAnnotating = false
    @State private var drawing = PKDrawing()
    @State private var drawingHistory = LeafspanSnapshotUndoHistory<PKDrawing>(maxEntries: 25)
    @State private var inkToolKind = 0 // 0: pen, 1: marker, 2: eraser
    @State private var inkColorIndex = 0
    @State private var inkWidthTier = 0
    @State private var canvasSize: CGSize = .zero
    @State private var statusMessage: String?
    @State private var statusToastTask: Task<Void, Never>?
    @StateObject private var annotationSession = IPadImageAnnotationSessionState()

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
                                    tool: activeTool,
                                    drawingPolicy: IPadPencilKitInkCanvas.effectiveImageAnnotationDrawingPolicy(
                                        isPhone: UIDevice.current.userInterfaceIdiom == .phone,
                                        fingerDraws: fingerDrawsPreference
                                    ),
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
                ContentUnavailableView {
                    Label(
                        String(localized: "Unable to Open Document"),
                        systemImage: "exclamationmark.triangle"
                    )
                } description: {
                    EmptyView()
                } actions: {
                    Button(String(localized: "Refresh")) {
                        imageReloadToken &+= 1
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("leafspan.imagePreview.refresh")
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
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                        scale = 1
                                        offset = .zero
                                        drawing = PKDrawing()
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
                                    if let img = loadedImage {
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
                    drawing = PKDrawing()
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
            annotationSession.markDisappeared()
            statusToastTask?.cancel()
            statusToastTask = nil
        }
        .task(id: "\(url.standardizedFileURL.path)#\(imageReloadToken)") {
            _ = annotationSession.beginLoadGeneration()
            loadedImage = nil
            didFail = false
            scale = 1
            offset = .zero
            isSavingAnnotation = false
            isAnnotating = false
            drawing = PKDrawing()
            drawingHistory.reset()
            let targetURL = url
            let decoded = await Task.detached(priority: .userInitiated) {
                IPadCoordinatedFileReader.loadDownsampledImage(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded {
                loadedImage = decoded
            } else {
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
        let canSave = IPadImageAnnotationToolbarPolicy.canSave(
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
                        if let prev = drawingHistory.popUndo(from: drawing, emptyFallback: PKDrawing()) {
                            drawing = prev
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

    private func saveAnnotatedImage() {
        guard !isSavingAnnotation else { return }
        let targetURL = url
        let expectedGeneration = annotationSession.generation
        let currentDrawing = drawing
        let overlaySize = canvasSize
        let fallbackImage = loadedImage
        guard !currentDrawing.strokes.isEmpty, overlaySize.width > 1, overlaySize.height > 1 else {
            isAnnotating = false
            return
        }
        isSavingAnnotation = true
        Task.detached(priority: .userInitiated) {
            let baseImage = (try? IPadCoordinatedFileReader.readData(from: targetURL)).flatMap { UIImage(data: $0) } ?? fallbackImage
            guard let baseImage,
                  let (rendered, data) = Self.renderAnnotatedImageData(
                    baseImage: baseImage,
                    drawing: currentDrawing,
                    overlaySize: overlaySize,
                    pathExtension: targetURL.pathExtension
                  ) else {
                await MainActor.run {
                    guard annotationSession.isCurrent(expectedGeneration) else { return }
                    isSavingAnnotation = false
                    showToast(String(localized: "Failed to save annotated image"))
                }
                return
            }
            do {
                try Self.writeCoordinatedImageData(data, to: targetURL)
                await MainActor.run {
                    IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
                    guard annotationSession.isCurrent(expectedGeneration) else { return }
                    isSavingAnnotation = false
                    loadedImage = rendered
                    drawing = PKDrawing()
                    drawingHistory.reset()
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        isAnnotating = false
                    }
                    showToast(String(localized: "Saved annotated image"))
                }
            } catch {
                await MainActor.run {
                    guard annotationSession.isCurrent(expectedGeneration) else { return }
                    isSavingAnnotation = false
                    showToast(error.localizedDescription)
                }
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

    private nonisolated static func writeCoordinatedImageData(_ data: Data, to targetURL: URL) throws {
        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }
        var coordinationError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let writeError { throw writeError }
        if let coordinationError { throw coordinationError }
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

@MainActor
final class IPadImageAnnotationSessionState: ObservableObject {
    private(set) var generation: Int = 0
    private(set) var isMounted: Bool = true

    @discardableResult
    func beginLoadGeneration() -> Int {
        isMounted = true
        generation &+= 1
        return generation
    }

    func markAppeared() {
        isMounted = true
    }

    func markDisappeared() {
        isMounted = false
    }

    func isCurrent(_ expectedGeneration: Int) -> Bool {
        isMounted && generation == expectedGeneration
    }
}

struct IPadImageInkCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let tool: PKTool
    var drawingPolicy: PKCanvasViewDrawingPolicy = .anyInput
    let onStrokeCommitted: (PKDrawing, PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing, onStrokeCommitted: onStrokeCommitted)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = LeafspanPKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = drawingPolicy
        canvas.tool = tool
        Self.syncCanvas(canvas, drawing: drawing, coordinator: context.coordinator)
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        context.coordinator.onStrokeCommitted = onStrokeCommitted
        if canvas.drawingPolicy != drawingPolicy {
            canvas.drawingPolicy = drawingPolicy
        }
        canvas.tool = tool
        Self.syncCanvas(canvas, drawing: drawing, coordinator: context.coordinator)
    }

    static func syncCanvas(_ canvas: PKCanvasView, drawing: PKDrawing, coordinator: Coordinator) {
        if canvas.drawing != drawing {
            coordinator.isSyncing = true
            canvas.drawing = drawing
            canvas.undoManager?.removeAllActions()
            coordinator.lastKnownDrawing = drawing
            coordinator.isSyncing = false
        } else if coordinator.lastKnownDrawing != drawing {
            coordinator.lastKnownDrawing = drawing
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        var onStrokeCommitted: (PKDrawing, PKDrawing) -> Void
        var isSyncing = false
        var lastKnownDrawing: PKDrawing

        init(drawing: Binding<PKDrawing>, onStrokeCommitted: @escaping (PKDrawing, PKDrawing) -> Void) {
            self.drawing = drawing
            self.onStrokeCommitted = onStrokeCommitted
            self.lastKnownDrawing = drawing.wrappedValue
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSyncing else { return }
            let previous = lastKnownDrawing
            let updated = canvasView.drawing
            guard updated != previous else { return }
            lastKnownDrawing = updated
            DispatchQueue.main.async {
                self.onStrokeCommitted(previous, updated)
                self.drawing.wrappedValue = updated
            }
        }
    }
}

