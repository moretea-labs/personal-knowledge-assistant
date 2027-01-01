import LeafspanShared
import SwiftUI
import UIKit

struct IPadHandwrittenTopToolDock: View {
    @ObservedObject var inkState: IPadInkHostState
    @ObservedObject var audioTimelineController: IPadAudioTimelineController
    let theme: IPadActiveTheme
    let isCompact: Bool
    let isActive: Bool
    @Binding var isShapeSelectMode: Bool
    @Binding var isLaserPointerMode: Bool
    @Binding var showAudioTimelineBar: Bool
    @Binding var selectedNodeID: String?
    @Binding var connectingFromNodeID: String?
    @Binding var selectedSwatchIndex: Int
    @Binding var strokeWidthTier: Int
    @Binding var holdToSnapEnabled: Bool
    @Binding var hidesToolDocks: Bool
    let activePageNodeCount: Int
    var currentPageAudioMarkerCount: Int = 0
    let brushPresets: [LeafspanInkBrushPreset]
    let inkSwatches: [(name: String, color: LeafspanInkColor, display: Color)]
    let canSaveCurrentBrushPreset: Bool
    let canUndoAny: Bool
    let canRedoAny: Bool
    let onActivate: (() -> Void)?
    let onApplyToolSettings: () -> Void
    let onAddFlowchartNode: (LeafspanCanvasNodeShape, String) -> Void
    let onAutoArrangeDiagramVertically: () -> Void
    let onAlignDiagramCenterX: () -> Void
    let onApplyBrushPreset: (LeafspanInkBrushPreset) -> Void
    let onSaveCurrentBrushPreset: () -> Void
    let onDeleteBrushPreset: (String) -> Void
    let onResetBrushPresets: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onStatus: (String) -> Void

    var body: some View {
        IPadFloatingGlassPill(cornerRadius: 20) {
            ViewThatFits(in: .horizontal) {
                dockContent
                ScrollView(.horizontal, showsIndicators: false) {
                    dockContent
                }
            }
        }
    }

    private var dockContent: some View {
        HStack(spacing: IPadHandwrittenDockLayoutPolicy.topToolSpacing(isCompact: isCompact)) {
            primaryToolButtons
            shapesMenu

            if !isShapeSelectMode && !isLaserPointerMode {
                brushPresetStrip
            }

            if !isShapeSelectMode && !isLaserPointerMode && inkState.tool.kind == .eraser {
                dividerBar
                eraserControls
            }

            if !isShapeSelectMode && !isLaserPointerMode && inkState.tool.kind == .pen {
                dividerBar
                penBrushStylePicker
            }

            if !isShapeSelectMode && !isLaserPointerMode && (inkState.tool.kind == .pen || inkState.tool.kind == .highlighter) {
                colorAndStrokeControls
            }

            if UIDevice.current.userInterfaceIdiom != .phone {
                dividerBar
                fingerDrawButton
            }

            dividerBar
            undoRedoControls
            dividerBar
            hideToolbarsButton
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 0)
    }

    @ViewBuilder
    private var primaryToolButtons: some View {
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
                .foregroundStyle(isShapeSelectMode ? theme.accent : theme.ink)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isShapeSelectMode ? theme.selectionFill : Color.clear)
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
                onStatus(String(localized: "Laser pointer · Traces fade automatically"))
            }
            IPadHandwrittenHaptics.selectionChanged()
        } label: {
            Image(systemName: "laser.burst")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(isLaserPointerMode ? Color(red: 1.0, green: 0.24, blue: 0.22) : theme.ink)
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
                        : (showAudioTimelineBar ? theme.accent : theme.ink)
                )
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            audioTimelineController.isRecording
                                ? Color.red.opacity(0.14)
                                : (showAudioTimelineBar ? theme.selectionFill : Color.clear)
                        )
                )
                .overlay(alignment: .topTrailing) {
                    if !showAudioTimelineBar && !audioTimelineController.isRecording && currentPageAudioMarkerCount > 0 {
                        Text("\(min(currentPageAudioMarkerCount, 99))")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(theme.accent))
                            .offset(x: 2, y: -2)
                    }
                }
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Audio Timeline"))
        .accessibilityAddTraits(showAudioTimelineBar ? .isSelected : []).accessibilityRemoveTraits(showAudioTimelineBar ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.handwritten.audioToggle")
    }

    private var shapesMenu: some View {
        Menu {
            Button { onAddFlowchartNode(.rectangle, String(localized: "Process")) } label: {
                Label(String(localized: "Process"), systemImage: "rectangle")
            }
            Button { onAddFlowchartNode(.rounded, String(localized: "Start / End")) } label: {
                Label(String(localized: "Start / End"), systemImage: "capsule")
            }
            Button { onAddFlowchartNode(.diamond, String(localized: "Decision")) } label: {
                Label(String(localized: "Decision"), systemImage: "diamond")
            }
            Button { onAddFlowchartNode(.parallelogram, String(localized: "Input / Output")) } label: {
                Label(String(localized: "Input / Output"), systemImage: "trapezoid.and.line.horizontal")
            }
            Button { onAddFlowchartNode(.database, String(localized: "Database")) } label: {
                Label(String(localized: "Database"), systemImage: "cylinder")
            }
            Button { onAddFlowchartNode(.document, String(localized: "Document")) } label: {
                Label(String(localized: "Document"), systemImage: "doc.text")
            }
            Button { onAddFlowchartNode(.subprocess, String(localized: "Subprocess")) } label: {
                Label(String(localized: "Subprocess"), systemImage: "rectangle.split.3x1")
            }
            Button { onAddFlowchartNode(.hexagon, String(localized: "Preparation")) } label: {
                Label(String(localized: "Preparation"), systemImage: "hexagon")
            }
            Button { onAddFlowchartNode(.ellipse, String(localized: "Ellipse")) } label: {
                Label(String(localized: "Ellipse"), systemImage: "oval")
            }
            Button { onAddFlowchartNode(.sticky, String(localized: "Sticky Note")) } label: {
                Label(String(localized: "Sticky Note"), systemImage: "note.text")
            }
            Button { onAddFlowchartNode(.text, String(localized: "Text Box")) } label: {
                Label(String(localized: "Text Box"), systemImage: "textformat")
            }
            if activePageNodeCount >= 2 {
                Divider()
                Button(action: onAutoArrangeDiagramVertically) {
                    Label(String(localized: "Auto-Arrange Flowchart"), systemImage: "rectangle.3.group")
                }
                Button(action: onAlignDiagramCenterX) {
                    Label(String(localized: "Align Center Column"), systemImage: "align.horizontal.center")
                }
            }
        } label: {
            Image(systemName: "square.on.circle")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(theme.ink)
                .handwrittenDockTarget()
        }
        .accessibilityLabel(String(localized: "Shapes"))
        .accessibilityIdentifier("leafspan.handwritten.shapes")
    }

    private var eraserControls: some View {
        HStack(spacing: 3) {
            eraserModeChip(
                title: String(localized: "Stroke"),
                active: !inkState.usesPixelEraser,
                identifier: "leafspan.handwritten.eraser.stroke"
            ) {
                inkState.usesPixelEraser = false
                onStatus(String(localized: "Stroke eraser · Removes whole strokes"))
            }
            eraserModeChip(
                title: String(localized: "Precision"),
                active: inkState.usesPixelEraser,
                identifier: "leafspan.handwritten.eraser.precision"
            ) {
                inkState.usesPixelEraser = true
                onStatus(String(localized: "Precision eraser · Erases by pixel"))
            }
            eraserModeChip(
                title: String(localized: "Auto-Return"),
                active: inkState.autoReturnFromEraser,
                identifier: "leafspan.handwritten.eraser.autoReturn"
            ) {
                inkState.autoReturnFromEraser.toggle()
                onStatus(
                    inkState.autoReturnFromEraser
                        ? String(localized: "Auto-return enabled · Switches back after erasing")
                        : String(localized: "Auto-return disabled · Stays on eraser")
                )
            }
        }
        .padding(.horizontal, 2)
    }

    private var penBrushStylePicker: some View {
        HStack(spacing: 0) {
            ForEach(LeafspanInkBrushStyle.allCases, id: \.self) { style in
                let isSelected = inkState.tool.brushStyle == style
                Button {
                    if inkState.tool.brushStyle != style {
                        IPadHandwrittenHaptics.selectionChanged()
                    }
                    inkState.tool.brushStyle = style
                    onApplyToolSettings()
                    onStatus(IPadHandwrittenToolStyleHelper.inkBrushLabel(for: style))
                } label: {
                    Image(systemName: style.systemImage)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? theme.accent : theme.secondaryInk)
                        .frame(width: 32, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? theme.selectionFill : Color.clear)
                        )
                        .handwrittenDockTarget(minWidth: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IPadHandwrittenToolStyleHelper.inkBrushLabel(for: style))
                .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.ink.brush.\(style.rawValue)")
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var colorAndStrokeControls: some View {
        dividerBar

        HStack(spacing: 0) {
            ForEach(Array(inkSwatches.enumerated()), id: \.offset) { idx, swatch in
                let isSelected = selectedSwatchIndex == idx
                Button {
                    selectedSwatchIndex = idx
                    onApplyToolSettings()
                } label: {
                    Circle()
                        .fill(swatch.display)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(theme.canvas, lineWidth: isSelected ? 2 : 0)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(theme.accent, lineWidth: isSelected ? 1.8 : 0)
                                .padding(-2.5)
                        )
                        .frame(
                            minWidth: 34,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IPadHandwrittenToolStyleHelper.inkSwatchLabel(for: swatch.name))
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
                    onApplyToolSettings()
                } label: {
                    Circle()
                        .fill(isSelected ? theme.accent : theme.secondaryInk)
                        .frame(width: diameter, height: diameter)
                        .frame(
                            minWidth: 34,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IPadHandwrittenToolStyleHelper.inkStrokeLabel(for: tier))
                .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.ink.width.\(tier)")
            }
        }

        dividerBar

        Button {
            holdToSnapEnabled.toggle()
            inkState.holdToSnapEnabled = holdToSnapEnabled
            onStatus(
                holdToSnapEnabled
                    ? String(localized: "Hold-to-snap enabled · Pause to straighten shapes")
                    : String(localized: "Hold-to-snap disabled")
            )
        } label: {
            Image(systemName: holdToSnapEnabled ? "scribble.variable" : "scribble")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(holdToSnapEnabled ? theme.accent : theme.secondaryInk)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(holdToSnapEnabled ? theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Hold to Snap Shapes"))
        .accessibilityAddTraits(holdToSnapEnabled ? .isSelected : []).accessibilityRemoveTraits(holdToSnapEnabled ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.handwritten.holdToSnap")
    }

    private var fingerDrawButton: some View {
        Button {
            inkState.inputPolicy.fingerDraws.toggle()
            onStatus(
                inkState.inputPolicy.fingerDraws
                    ? String(localized: "Finger drawing enabled")
                    : String(localized: "Apple Pencil only · Finger scrolls")
            )
        } label: {
            Image(systemName: inkState.inputPolicy.fingerDraws ? "hand.draw.fill" : "hand.draw")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(inkState.inputPolicy.fingerDraws ? theme.accent : theme.secondaryInk)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(inkState.inputPolicy.fingerDraws ? theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Draw with Finger"))
        .accessibilityAddTraits(inkState.inputPolicy.fingerDraws ? .isSelected : []).accessibilityRemoveTraits(inkState.inputPolicy.fingerDraws ? [] : .isSelected)
    }

    @ViewBuilder
    private var undoRedoControls: some View {
        Button(action: onUndo) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(canUndoAny ? theme.ink : theme.mutedInk)
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .disabled(!canUndoAny)
        .modifier(HandwrittenConditionalShortcut(enabled: isActive, key: "z", modifiers: .command))
        .accessibilityLabel(String(localized: "Undo"))
        .accessibilityIdentifier("leafspan.handwritten.undo")

        Button(action: onRedo) {
            Image(systemName: "arrow.uturn.forward")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(canRedoAny ? theme.ink : theme.mutedInk)
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .disabled(!canRedoAny)
        .modifier(HandwrittenConditionalShortcut(enabled: isActive, key: "z", modifiers: [.command, .shift]))
        .accessibilityLabel(String(localized: "Redo"))
        .accessibilityIdentifier("leafspan.handwritten.redo")
    }

    private var hideToolbarsButton: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                hidesToolDocks = true
            }
            onStatus(String(localized: "Toolbars hidden · Tap top-right to restore"))
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondaryInk)
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Hide Toolbars"))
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
                    onApplyBrushPreset(preset)
                } label: {
                    ZStack {
                        Circle()
                            .fill(swatch.display.opacity(preset.kind == .highlighter ? 0.32 : 1.0))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isSelected ? theme.accent : swatch.display.opacity(0.65),
                                        lineWidth: isSelected ? 2 : 0.75
                                    )
                                    .padding(-2)
                            )
                        Image(systemName: preset.kind == .highlighter ? "highlighter" : preset.brushStyle.systemImage)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(preset.kind == .highlighter ? swatch.display : theme.canvas)
                    }
                    .frame(
                        minWidth: 32,
                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IPadHandwrittenToolStyleHelper.brushPresetLabel(for: preset, swatches: inkSwatches))
                .accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.handwritten.preset.\(preset.id)")
                .contextMenu {
                    Button(role: .destructive) {
                        onDeleteBrushPreset(preset.id)
                    } label: {
                        Label(String(localized: "Delete Preset"), systemImage: "trash")
                    }
                    if brushPresets != LeafspanInkBrushPreset.defaultPresets {
                        Button(action: onResetBrushPresets) {
                            Label(String(localized: "Reset Default Presets"), systemImage: "arrow.counterclockwise")
                        }
                    }
                }
            }

            if canSaveCurrentBrushPreset {
                Button(action: onSaveCurrentBrushPreset) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.secondaryInk)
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
            onApplyToolSettings()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? theme.accent : theme.ink)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : []).accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier(IPadHandwrittenDockLayoutPolicy.toolAccessibilityIdentifier(for: kind))
    }

    private func eraserModeChip(title: String, active: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? theme.accent : theme.secondaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? theme.selectionFill : Color.clear)
                )
                .handwrittenDockTarget(minWidth: nil)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : []).accessibilityRemoveTraits(active ? [] : .isSelected)
        .accessibilityIdentifier(identifier)
    }

    private var dividerBar: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 2)
    }
}
