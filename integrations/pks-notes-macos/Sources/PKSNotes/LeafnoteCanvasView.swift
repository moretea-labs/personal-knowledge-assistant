import AppKit
import LeafspanShared
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS reader and mouse/keyboard vector whiteboard editor for `.leafnote` packages.
///
/// Shares the exact `LeafspanInkDocumentDescriptor` schema with Leafspan iPad so
/// Apple Pencil sketches and Excalidraw-style vector diagrams stay 100% synced across devices.
struct LeafnoteCanvasView: View {
    let url: URL
    var targetPage: Int? = nil
    var navigationSequence: UInt64 = 0
    var proUnlocked: Bool = true
    var onRequestPro: (() -> Void)? = nil

    @State private var descriptor: LeafspanInkDocumentDescriptor?
    @State private var currentPageIndex = 0
    @State private var inkImage: NSImage?
    @State private var zoomScale: CGFloat = 0.85
    @State private var isEditingVectors = false
    @State private var selectedNodeID: String?
    @State private var connectingFromNodeID: String?
    @State private var pendingConnectorStyle: LeafspanCanvasConnectorStyle = .curved
    @State private var dragOffsets: [String: CGSize] = [:]
    @State private var editingNode: LeafspanCanvasNode?
    @State private var editingTitle = ""
    @State private var editingShape: LeafspanCanvasNodeShape = .rectangle
    @State private var editingFillHex: String?
    @State private var editingStrokeHex: String?
    @State private var editingFillStyle: LeafspanCanvasFillStyle = .hachure
    @State private var editingFontFamily: LeafspanCanvasFontFamily = .handwritten
    @State private var editingConnector: LeafspanCanvasConnector?
    @State private var editingConnectorLabel = ""
    @State private var editingConnectorStyle: LeafspanCanvasConnectorStyle = .curved
    @State private var editingConnectorFont: LeafspanCanvasFontFamily = .handwritten
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var statusBanner: String?
    @State private var undoStack: [([LeafspanCanvasNode], [LeafspanCanvasConnector])] = []
    @State private var redoStack: [([LeafspanCanvasNode], [LeafspanCanvasConnector])] = []
    /// Tail of the serial save queue; each `persist` waits for the previous write.
    @State private var persistTask: Task<Void, Never>?

    private var store: LeafspanInkPackageStore {
        LeafspanInkPackageStore(rootURL: url)
    }

    private var activePage: LeafspanInkPageDescriptor? {
        guard let descriptor, descriptor.pages.indices.contains(currentPageIndex) else { return nil }
        return descriptor.pages[currentPageIndex]
    }

    private var activePageID: LeafspanInkPageID {
        activePage?.id ?? LeafspanInkPageID(rawValue: "page-1")
    }

    private var canvasSize: CGSize {
        if let size = activePage?.coordinateSpace.canvasSize {
            return CGSize(width: max(320, size.width), height: max(320, size.height))
        }
        return CGSize(width: 840, height: 1188)
    }

    private var activeNodes: [LeafspanCanvasNode] {
        (descriptor?.nodes ?? []).filter { $0.pageID == activePageID }
    }

    private var activeConnectors: [LeafspanCanvasConnector] {
        (descriptor?.connectors ?? []).filter { $0.pageID == activePageID }
    }

    private var pageCount: Int {
        max(1, descriptor?.pages.count ?? 1)
    }

    private var modeLabel: String {
        guard let descriptor else { return "A4" }
        if descriptor.canvasMode == .infinite {
            return "Infinite Canvas"
        }
        let preset: String = switch descriptor.paperPreset {
        case .a4: "A4"
        case .a3: "A3"
        case .b5: "B5"
        case .widescreen16x9: "16:9"
        case .infinite: "Infinite"
        }
        return "\(preset) · \(descriptor.orientation == .landscape ? "Landscape" : "Portrait")"
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if let saveError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Failed to save whiteboard: \(saveError)")
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        self.saveError = nil
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                Divider()
            }

            if let loadError {
                ContentUnavailableView(
                    "Unable to Open Leafnote",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        // Paper / whiteboard sheet
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            )

                        // PencilKit ink layer rendered natively on macOS
                        if let inkImage {
                            Image(nsImage: inkImage)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: canvasSize.width * zoomScale, height: canvasSize.height * zoomScale)
                                .allowsHitTesting(false)
                        }

                        // Vector flowchart connectors
                        connectorCanvas
                            .allowsHitTesting(false)

                        if isEditingVectors {
                            connectorHitHandles
                        }

                        // Vector flowchart nodes
                        ForEach(activeNodes) { node in
                            nodeLayer(for: node)
                        }
                    }
                    .frame(
                        width: canvasSize.width * zoomScale,
                        height: canvasSize.height * zoomScale
                    )
                    .padding(36)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
        .task(id: url) {
            await loadPackage()
        }
        .onChange(of: navigationSequence) { _, _ in
            applyRequestedTargetPage()
        }
        .onChange(of: currentPageIndex) { _, newIdx in
            Task { await loadInkForPage(at: newIdx) }
        }
        .sheet(item: $editingNode) { node in
            VStack(alignment: .leading, spacing: 14) {
                Text("Edit Shape")
                    .font(.headline)

                TextEditor(text: $editingTitle)
                    .font(.body)
                    .frame(width: 320, height: 84)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))

                HStack(spacing: 6) {
                    ForEach([LeafspanCanvasNodeShape.rectangle, .rounded, .diamond, .ellipse, .sticky, .text], id: \.self) { shape in
                        let selected = editingShape == shape
                        Button {
                            editingShape = shape
                        } label: {
                            Text(shape.rawValue.capitalized)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 10) {
                    ForEach(LeafspanDiagramPalette.swatches) { swatch in
                        let selected = editingFillHex == swatch.fillHex
                        Button {
                            editingFillHex = swatch.fillHex
                            editingStrokeHex = swatch.strokeHex
                        } label: {
                            Circle()
                                .fill(swatch.previewColor)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: selected ? 2.5 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.id.capitalized)
                    }
                }

                HStack(spacing: 8) {
                    Text("Fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    ForEach(LeafspanCanvasFillStyle.allCases, id: \.self) { style in
                        let selected = editingFillStyle == style
                        Button {
                            editingFillStyle = style
                        } label: {
                            Text(fillStyleLabel(style))
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Text("Font")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    ForEach(LeafspanCanvasFontFamily.allCases, id: \.self) { font in
                        let selected = editingFontFamily == font
                        Button {
                            editingFontFamily = font
                        } label: {
                            Text(fontFamilyLabel(font))
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Spacer()
                    Button("Cancel") { editingNode = nil }
                    Button("Save") {
                        updateNode(
                            node.id,
                            title: editingTitle,
                            shape: editingShape,
                            fillHex: editingFillHex,
                            strokeHex: editingStrokeHex,
                            fillStyle: editingFillStyle,
                            fontFamily: editingFontFamily
                        )
                        editingNode = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .onAppear {
                editingShape = node.shape
                editingFillHex = node.fillColorHex
                editingStrokeHex = node.strokeColorHex
                editingFillStyle = node.effectiveFillStyle
                editingFontFamily = node.effectiveFontFamily
            }
        }
        .sheet(item: $editingConnector) { conn in
            VStack(alignment: .leading, spacing: 14) {
                Text("Edit Connector")
                    .font(.headline)

                TextField("Label (optional)", text: $editingConnectorLabel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)

                HStack(spacing: 8) {
                    Text("Style")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .leading)
                    ForEach(LeafspanCanvasConnectorStyle.allCases, id: \.self) { style in
                        let selected = editingConnectorStyle == style
                        Button {
                            editingConnectorStyle = style
                        } label: {
                            Text(style.rawValue.capitalized)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Text("Font")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .leading)
                    ForEach(LeafspanCanvasFontFamily.allCases, id: \.self) { font in
                        let selected = editingConnectorFont == font
                        Button {
                            editingConnectorFont = font
                        } label: {
                            Text(fontFamilyLabel(font))
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack {
                    Button("Reverse") {
                        reverseConnector(conn.id)
                        editingConnector = nil
                    }
                    Button("Delete", role: .destructive) {
                        deleteConnector(conn.id)
                        editingConnector = nil
                    }
                    Spacer()
                    Button("Cancel") { editingConnector = nil }
                    Button("Save") {
                        updateConnector(
                            conn.id,
                            label: editingConnectorLabel,
                            style: editingConnectorStyle,
                            fontFamily: editingConnectorFont
                        )
                        editingConnector = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .onAppear {
                editingConnectorLabel = conn.label ?? ""
                editingConnectorStyle = conn.style
                editingConnectorFont = conn.effectiveFontFamily
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "pencil.and.scribble")
                .foregroundStyle(Color.accentColor)
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Text(modeLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            Spacer()

            if descriptor?.canvasMode != .infinite && (pageCount > 1 || isEditingVectors) {
                HStack(spacing: 4) {
                    if pageCount > 1 {
                        Button { currentPageIndex = max(0, currentPageIndex - 1) } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(currentPageIndex <= 0)
                        Text("\(currentPageIndex + 1) / \(pageCount)")
                            .font(.caption.monospacedDigit())
                            .frame(minWidth: 42)
                        Button { currentPageIndex = min(pageCount - 1, currentPageIndex + 1) } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(currentPageIndex + 1 >= pageCount)
                    }

                    if isEditingVectors {
                        Menu {
                            Button("Add Page") {
                                Task { await addNewPage() }
                            }
                            Button("Duplicate Current Page") {
                                Task { await duplicateCurrentPage() }
                            }
                            if pageCount > 1 {
                                Divider()
                                Button("Delete Current Page", role: .destructive) {
                                    Task { await deleteCurrentPage() }
                                }
                            }
                        } label: {
                            Image(systemName: "doc.badge.plus")
                                .font(.caption.weight(.medium))
                        }
                        .menuStyle(.borderlessButton)
                        .help("Manage whiteboard pages")
                    }
                }
                .buttonStyle(.borderless)
            }

            if isEditingVectors {
                Menu {
                    Button("Process Box") { addNode(shape: .rectangle, title: "Process") }
                    Button("Start / End") { addNode(shape: .rounded, title: "Start") }
                    Button("Decision") { addNode(shape: .diamond, title: "Decision?") }
                    Button("Ellipse") { addNode(shape: .ellipse, title: "Concept") }
                    Button("Text Box") { addNode(shape: .text, title: "Note") }
                    Button("Sticky Note") { addNode(shape: .sticky, title: "Idea") }
                } label: {
                    Label("Add Shape", systemImage: "square.on.circle")
                        .font(.caption.weight(.medium))
                }
                .menuStyle(.borderlessButton)
            }

            if isEditingVectors {
                HStack(spacing: 2) {
                    Button {
                        performUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(undoStack.isEmpty)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("Undo shape edit (⌘Z)")

                    Button {
                        performRedo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(redoStack.isEmpty)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .help("Redo shape edit (⇧⌘Z)")
                }
                .buttonStyle(.borderless)
            }

            if isEditingVectors && activeNodes.count >= 2 {
                Button {
                    autoArrangeFlowchart()
                } label: {
                    Label("Arrange", systemImage: "rectangle.3.group")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .help("Auto-arrange flowchart nodes into clean layers")
            }

            if !activeNodes.isEmpty {
                Button {
                    copyAsMermaid()
                } label: {
                    Label("Mermaid", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderless)
                .help("Copy flowchart as Mermaid Markdown")
            }

            Button {
                let embed = "![[\(url.lastPathComponent)]]"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(embed, forType: .string)
                flashStatus("Copied ![[\(url.lastPathComponent)]]")
            } label: {
                Label("Embed", systemImage: "link")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.borderless)
            .help("Copy Markdown embed link (![[...leafnote]])")

            Menu {
                Button("Export PNG…") {
                    if proUnlocked {
                        Task { await exportPNG() }
                    } else {
                        onRequestPro?()
                    }
                }
                Button("Export PDF…") {
                    if proUnlocked {
                        Task { await exportPDF() }
                    } else {
                        onRequestPro?()
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                    if !proUnlocked {
                        LeafspanProBadge(compact: true)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .help("Export whiteboard as PNG or PDF")

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    .transition(.opacity)
            }

            Picker("", selection: $isEditingVectors) {
                Text("Read").tag(false)
                Text("Edit Shapes").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 156)

            HStack(spacing: 4) {
                Button { zoomScale = max(0.3, zoomScale - 0.15) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                Button {
                    zoomScale = 1.0
                } label: {
                    Text("\(Int(round(zoomScale * 100)))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 40)
                }
                .keyboardShortcut("0", modifiers: .command)
                .help("Reset zoom to 100% (⌘0)")
                Button { zoomScale = min(2.5, zoomScale + 0.15) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var connectorCanvas: some View {
        Canvas { context, _ in
            let nodesByID = Dictionary(uniqueKeysWithValues: activeNodes.map { ($0.id, $0) })
            for conn in activeConnectors {
                guard let from = nodesByID[conn.fromNodeID],
                      let to = nodesByID[conn.toNodeID] else { continue }
                let c1 = nodeCenter(from)
                let c2 = nodeCenter(to)
                let s1 = CGSize(width: from.width * zoomScale, height: from.height * zoomScale)
                let s2 = CGSize(width: to.width * zoomScale, height: to.height * zoomScale)
                let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
                let sketch = LeafspanSketchGeometry.connectorSketch(
                    from: start,
                    to: end,
                    style: conn.style,
                    seed: conn.id,
                    roughness: max(0.7, min(1.3, zoomScale)),
                    arrowLength: max(8, 10 * zoomScale)
                )

                let style: StrokeStyle = conn.style == .dashed
                    ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5])
                    : StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                context.stroke(Path(sketch.curve.cgPath()), with: .color(.accentColor.opacity(0.85)), style: style)
                context.stroke(
                    Path(sketch.arrowhead.cgPath()),
                    with: .color(.accentColor),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
                if let label = conn.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                    let resolved = context.resolve(
                        Text(label)
                            .font(LeafspanSketchFont.swiftUIFont(for: conn.effectiveFontFamily, size: max(10, 12 * zoomScale), bold: false))
                            .foregroundStyle(Color.primary)
                    )
                    let textSize = resolved.measure(in: CGSize(width: 180, height: 40))
                    let pillRect = CGRect(x: mid.x - textSize.width / 2 - 7, y: mid.y - textSize.height / 2 - 3, width: textSize.width + 14, height: textSize.height + 6)
                    let pillPath = Path(roundedRect: pillRect, cornerRadius: pillRect.height / 2)
                    context.fill(pillPath, with: .color(Color(nsColor: .windowBackgroundColor)))
                    context.stroke(pillPath, with: .color(Color.primary.opacity(0.18)), lineWidth: 0.8)
                    context.draw(resolved, at: mid, anchor: .center)
                }
            }
        }
    }

    private var connectorHitHandles: some View {
        let nodesByID = Dictionary(uniqueKeysWithValues: activeNodes.map { ($0.id, $0) })
        return ZStack(alignment: .topLeading) {
            ForEach(activeConnectors) { conn in
                if let from = nodesByID[conn.fromNodeID],
                   let to = nodesByID[conn.toNodeID] {
                    let c1 = nodeCenter(from)
                    let c2 = nodeCenter(to)
                    let s1 = CGSize(width: from.width * zoomScale, height: from.height * zoomScale)
                    let s2 = CGSize(width: to.width * zoomScale, height: to.height * zoomScale)
                    let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                    let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
                    let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                    Button {
                        editingConnector = conn
                    } label: {
                        Circle()
                            .fill(Color.accentColor.opacity(0.18))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Edit, reverse, or delete connector")
                    .position(x: mid.x, y: mid.y)
                }
            }
        }
    }

    private func fillStyleLabel(_ style: LeafspanCanvasFillStyle) -> String {
        switch style {
        case .hachure: "Hachure"
        case .crossHatch: "Cross-Hatch"
        case .solid: "Solid"
        }
    }

    private func fontFamilyLabel(_ font: LeafspanCanvasFontFamily) -> String {
        switch font {
        case .handwritten: "Handwritten"
        case .sans: "Sans"
        case .code: "Code"
        }
    }

    private func nodeLayer(for node: LeafspanCanvasNode) -> some View {
        let isSelected = selectedNodeID == node.id && isEditingVectors
        let isSource = connectingFromNodeID == node.id && isEditingVectors
        let pos = nodeCenter(node)
        let w = CGFloat(node.width) * zoomScale
        let h = CGFloat(node.height) * zoomScale
        let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
        let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
        let border: Color = isSource ? .orange : (isSelected ? .accentColor : (stroke ?? Color.primary.opacity(0.24)))
        let fillStyle = node.effectiveFillStyle
        let roughness = CGFloat(node.effectiveRoughness)

        return ZStack {
            let lw: CGFloat = isSelected ? 2.0 : 1.45
            if node.shape == .text {
                RoundedRectangle(cornerRadius: 6 * zoomScale)
                    .fill(fill?.opacity(0.55) ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 6 * zoomScale).strokeBorder(isSelected ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                let washFill = fill ?? (node.shape == .sticky ? Color.yellow.opacity(0.24) : (node.shape == .rounded ? Color.accentColor.opacity(0.10) : Color(nsColor: .windowBackgroundColor)))
                Group {
                    switch node.shape {
                    case .rectangle, .sticky:
                        RoundedRectangle(cornerRadius: 10 * zoomScale, style: .continuous)
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .rounded:
                        Capsule()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .ellipse:
                        Ellipse()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .diamond:
                        LeafspanDiamondShape()
                            .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                    case .text:
                        Color.clear
                    }
                }
                if fillStyle == .hachure || fillStyle == .crossHatch {
                    LeafspanSketchHachureShape(
                        shape: node.shape,
                        seed: node.id,
                        crossHatch: fillStyle == .crossHatch,
                        roughness: roughness
                    )
                    .stroke(
                        (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
                        style: StrokeStyle(lineWidth: max(1.0, 1.3 * zoomScale), lineCap: .round)
                    )
                }
                let outlineStroke = node.shape == .sticky && stroke == nil && !isSelected && !isSource ? Color.orange.opacity(0.55) : border
                LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                    .stroke(outlineStroke, style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                    .stroke(outlineStroke.opacity(0.6), style: StrokeStyle(lineWidth: max(0.9, lw * 0.78), lineCap: .round, lineJoin: .round))
            }

            Text(node.title)
                .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: max(10, 14 * zoomScale), bold: node.shape != .text))
                .foregroundStyle(fillStyle == .solid && fill != nil ? Color(red: 0.14, green: 0.16, blue: 0.20) : Color.primary)
                .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                .lineLimit(nil)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, (node.shape == .diamond ? 22 : 12) * zoomScale)
                .padding(.vertical, 8 * zoomScale)
        }
        .frame(width: w, height: h)
        .overlay(alignment: .top) {
            if isSelected {
                let hasAttachedArrows = activeConnectors.contains { $0.fromNodeID == node.id || $0.toNodeID == node.id }
                HStack(spacing: 6) {
                    Button {
                        editingTitle = node.title
                        editingNode = node
                    } label: { Image(systemName: "pencil") }
                    .help("Edit shape")
                    Button {
                        addConnectedStep(from: node)
                    } label: { Image(systemName: "plus.circle") }
                    .help("Add connected next step")
                    Button {
                        duplicateNode(node)
                    } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplicate shape")
                    Button {
                        connectingFromNodeID = (connectingFromNodeID == node.id) ? nil : node.id
                    } label: { Image(systemName: "arrow.right.circle") }
                    .help("Connect arrow to another shape")
                    if hasAttachedArrows {
                        Button {
                            disconnectArrows(for: node.id)
                        } label: { Image(systemName: "link.badge.minus") }
                        .help("Disconnect arrows")
                    }
                    Button {
                        deleteNode(node.id)
                    } label: { Image(systemName: "trash").foregroundStyle(.red) }
                    .help("Delete shape")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .offset(y: -34)
            }
        }
        .position(x: pos.x, y: pos.y)
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { val in
                    guard isEditingVectors else { return }
                    dragOffsets[node.id] = val.translation
                }
                .onEnded { val in
                    guard isEditingVectors else { return }
                    let finalPt = CGPoint(
                        x: CGFloat(node.x) + val.translation.width / max(0.25, zoomScale),
                        y: CGFloat(node.y) + val.translation.height / max(0.25, zoomScale)
                    )
                    dragOffsets[node.id] = nil
                    moveNode(node.id, to: finalPt)
                }
        )
        .onTapGesture(count: 2) {
            guard isEditingVectors else { return }
            editingTitle = node.title
            editingNode = node
        }
        .onTapGesture {
            guard isEditingVectors else { return }
            handleNodeTap(node.id)
        }
        .zIndex(isSelected ? 10 : 1)
    }

    private func nodeCenter(_ node: LeafspanCanvasNode) -> CGPoint {
        let offset = dragOffsets[node.id] ?? .zero
        return CGPoint(
            x: CGFloat(node.x) * zoomScale + offset.width,
            y: CGFloat(node.y) * zoomScale + offset.height
        )
    }

    private func copyAsMermaid() {
        let nodes = activeNodes
        guard !nodes.isEmpty else { return }
        let mermaid = LeafspanDiagramExporter.mermaid(nodes: nodes, connectors: activeConnectors)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(mermaid, forType: .string)
    }

    // MARK: - Persistence & Loading

    private func loadPackage() async {
        loadError = nil
        saveError = nil
        selectedNodeID = nil
        connectingFromNodeID = nil
        undoStack.removeAll()
        redoStack.removeAll()
        do {
            let loaded = try await store.loadDocument()
            descriptor = loaded
            let requestedIndex = resolvedTargetPageIndex(for: loaded)
            currentPageIndex = requestedIndex
            await loadInkForPage(at: requestedIndex)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func resolvedTargetPageIndex(for document: LeafspanInkDocumentDescriptor?) -> Int {
        guard let document, !document.pages.isEmpty, let targetPage else { return 0 }
        return max(0, min(document.pages.count - 1, targetPage - 1))
    }

    private func applyRequestedTargetPage() {
        guard let descriptor, !descriptor.pages.isEmpty, let targetPage else { return }
        let clamped = max(0, min(descriptor.pages.count - 1, targetPage - 1))
        if currentPageIndex != clamped {
            currentPageIndex = clamped
        }
    }

    private func loadInkForPage(at index: Int) async {
        guard let descriptor, descriptor.pages.indices.contains(index) else {
            inkImage = nil
            return
        }
        let page = descriptor.pages[index]
        guard let layer = descriptor.layers.first(where: { $0.pageID == page.id }),
              let payload = try? await store.loadPayload(for: layer),
              let drawing = try? PKDrawing(data: payload),
              !drawing.bounds.isEmpty else {
            inkImage = nil
            return
        }
        let rect = CGRect(
            x: 0,
            y: 0,
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        inkImage = drawing.image(from: rect, scale: 1.5)
    }

    private func addNode(shape: LeafspanCanvasNodeShape, title: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        let count = activeNodes.count
        let node = LeafspanDiagramMutator.addNode(
            to: &current,
            pageID: activePageID,
            shape: shape,
            title: title,
            x: 240 + Double((count % 3) * 190),
            y: 180 + Double((count / 3) * 110)
        )
        descriptor = current
        selectedNodeID = node.id
        persist(current)
    }

    private func handleNodeTap(_ id: String) {
        if let srcID = connectingFromNodeID, srcID != id {
            guard let original = descriptor else { return }
            var updated = original
            if LeafspanDiagramMutator.connectNodes(
                in: &updated,
                pageID: activePageID,
                from: srcID,
                to: id,
                style: pendingConnectorStyle
            ) != nil {
                pushUndoSnapshot(original)
                descriptor = updated
                persist(updated)
            }
            connectingFromNodeID = nil
            selectedNodeID = id
        } else {
            selectedNodeID = (selectedNodeID == id) ? nil : id
            connectingFromNodeID = nil
        }
    }

    private func moveNode(_ id: String, to pt: CGPoint) {
        guard var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        current.nodes[idx].x = max(60, Double(pt.x))
        current.nodes[idx].y = max(60, Double(pt.y))
        descriptor = current
        persist(current)
    }

    private func updateNode(
        _ id: String,
        title: String,
        shape: LeafspanCanvasNodeShape,
        fillHex: String?,
        strokeHex: String?,
        fillStyle: LeafspanCanvasFillStyle,
        fontFamily: LeafspanCanvasFontFamily
    ) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              var current = descriptor,
              let idx = current.nodes.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        current.nodes[idx].title = cleaned
        current.nodes[idx].shape = shape
        current.nodes[idx].fillColorHex = fillHex
        current.nodes[idx].strokeColorHex = strokeHex
        current.nodes[idx].fillStyle = fillStyle
        current.nodes[idx].fontFamily = fontFamily
        descriptor = current
        persist(current)
    }

    private func duplicateNode(_ source: LeafspanCanvasNode) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        let clone = LeafspanDiagramMutator.duplicateNode(source, in: &current)
        descriptor = current
        selectedNodeID = clone.id
        persist(current)
        flashStatus("Duplicated shape")
    }

    private func updateConnector(
        _ id: String,
        label: String,
        style: LeafspanCanvasConnectorStyle,
        fontFamily: LeafspanCanvasFontFamily
    ) {
        guard var current = descriptor,
              let idx = current.connectors.firstIndex(where: { $0.id == id }) else { return }
        pushUndoSnapshot(current)
        let cleaned = label.trimmingCharacters(in: .whitespacesAndNewlines)
        current.connectors[idx].label = cleaned.isEmpty ? nil : cleaned
        current.connectors[idx].style = style
        current.connectors[idx].fontFamily = fontFamily
        descriptor = current
        persist(current)
        flashStatus("Updated connector")
    }

    private func reverseConnector(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.reverseConnector(id, in: &current)
        descriptor = current
        persist(current)
        flashStatus("Reversed connector")
    }

    private func deleteConnector(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        current.connectors.removeAll { $0.id == id }
        descriptor = current
        persist(current)
        flashStatus("Deleted connector")
    }

    @MainActor
    private func addNewPage() async {
        guard var current = descriptor else { return }
        do {
            let addedIndex = try await LeafnotePageOperations.addPage(to: &current, store: store)
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            // Apply the new page to the latest descriptor: shape edits made while the store
            // was writing must not be rolled back by the copy taken before the await.
            var latest = descriptor ?? current
            let newIndex = LeafnotePageOperations.mergeInsertedPage(
                current.pages[addedIndex].id,
                from: current,
                into: &latest,
                after: nil
            ) ?? addedIndex
            descriptor = latest
            persist(latest)
            currentPageIndex = newIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            saveError = nil
            await loadInkForPage(at: newIndex)
            flashStatus("Added page \(newIndex + 1)")
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor
    private func duplicateCurrentPage() async {
        guard var current = descriptor else { return }
        let sourcePageID = activePage?.id
        do {
            guard let insertIndex = try await LeafnotePageOperations.duplicatePage(
                at: currentPageIndex,
                in: &current,
                store: store
            ) else { return }
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            // Apply the duplicated page to the latest descriptor instead of writing back
            // the copy taken before the await.
            var latest = descriptor ?? current
            let newIndex = LeafnotePageOperations.mergeInsertedPage(
                current.pages[insertIndex].id,
                from: current,
                into: &latest,
                after: sourcePageID
            ) ?? insertIndex
            descriptor = latest
            persist(latest)
            currentPageIndex = newIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            saveError = nil
            await loadInkForPage(at: newIndex)
            flashStatus("Duplicated page")
        } catch {
            saveError = error.localizedDescription
        }
    }

    @MainActor
    private func deleteCurrentPage() async {
        guard var current = descriptor, current.pages.count > 1,
              let deletedPageID = activePage?.id else { return }
        do {
            guard let deletedNextIndex = try await LeafnotePageOperations.deletePage(
                at: currentPageIndex,
                in: &current,
                store: store
            ) else { return }
            LeafspanWorkspaceSearchCache.shared.invalidate(path: url.standardizedFileURL.path)
            // Remove the page from the latest descriptor instead of writing back the copy
            // taken before the await.
            var latest = descriptor ?? current
            let nextIndex = LeafnotePageOperations.mergeDeletedPage(deletedPageID, into: &latest)
                ?? max(0, min(deletedNextIndex, latest.pages.count - 1))
            descriptor = latest
            persist(latest)
            currentPageIndex = nextIndex
            selectedNodeID = nil
            connectingFromNodeID = nil
            undoStack.removeAll()
            redoStack.removeAll()
            saveError = nil
            await loadInkForPage(at: nextIndex)
            flashStatus("Deleted page")
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func deleteNode(_ id: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.deleteNode(id, in: &current)
        descriptor = current
        if selectedNodeID == id { selectedNodeID = nil }
        persist(current)
    }

    private func addConnectedStep(from source: LeafspanCanvasNode) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        let created = LeafspanDiagramMutator.addConnectedStep(
            from: source,
            in: &current,
            nextTitle: "Next Step",
            connectorStyle: pendingConnectorStyle,
            canvasSize: CGSize(width: canvasSize.width, height: canvasSize.height),
            isInfinite: current.canvasMode == .infinite
        )
        descriptor = current
        selectedNodeID = created.node.id
        persist(current)
    }

    private func disconnectArrows(for nodeID: String) {
        guard var current = descriptor else { return }
        pushUndoSnapshot(current)
        LeafspanDiagramMutator.disconnectNode(nodeID, in: &current)
        descriptor = current
        persist(current)
        flashStatus("Disconnected arrows")
    }

    private func pushUndoSnapshot(_ current: LeafspanInkDocumentDescriptor) {
        undoStack.append((current.nodes, current.connectors))
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    private func performUndo() {
        guard var current = descriptor, let previous = undoStack.popLast() else { return }
        redoStack.append((current.nodes, current.connectors))
        current.nodes = previous.0
        current.connectors = previous.1
        descriptor = current
        persist(current)
        flashStatus("Undo")
    }

    private func performRedo() {
        guard var current = descriptor, let next = redoStack.popLast() else { return }
        undoStack.append((current.nodes, current.connectors))
        current.nodes = next.0
        current.connectors = next.1
        descriptor = current
        persist(current)
        flashStatus("Redo")
    }

    private func flashStatus(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if statusBanner == text {
                statusBanner = nil
            }
        }
    }

    private func autoArrangeFlowchart() {
        guard let current = descriptor else { return }
        var draft = current
        let arranged = LeafspanDiagramLayoutEngine.autoArrangeVertically(
            in: &draft,
            pageID: activePageID,
            canvasSize: CGSize(width: canvasSize.width, height: canvasSize.height),
            isInfinite: current.canvasMode == .infinite
        )
        guard arranged >= 2 else { return }
        pushUndoSnapshot(current)
        descriptor = draft
        persist(draft)
        flashStatus("Arranged \(arranged) nodes")
    }

    private func persist(_ updated: LeafspanInkDocumentDescriptor) {
        let targetStore = store
        let packageURL = url
        let previous = persistTask
        persistTask = Task {
            // Wait for the previous save so writes land in the order they were requested.
            _ = await previous?.value
            do {
                try await targetStore.saveDocument(updated)
                LeafspanWorkspaceSearchCache.shared.invalidate(path: packageURL.standardizedFileURL.path)
                await MainActor.run {
                    if saveError != nil {
                        saveError = nil
                    }
                }
            } catch {
                await MainActor.run {
                    saveError = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func exportPNG() async {
        guard let page = activePage else { return }
        let pageInk = await renderInkImage(for: page)
        guard let data = LeafnoteCanvasExporter.pngData(
            page: page,
            inkImage: pageInk,
            nodes: activeNodes,
            connectors: activeConnectors
        ) else {
            flashStatus("Export failed")
            return
        }
        presentSavePanel(
            data: data,
            suggestedFilename: url.deletingPathExtension().lastPathComponent + ".png",
            contentType: .png
        )
    }

    @MainActor
    private func exportPDF() async {
        guard let descriptor, !descriptor.pages.isEmpty else { return }
        var pageInputs: [(page: LeafspanInkPageDescriptor, inkImage: NSImage?, nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector])] = []
        for page in descriptor.pages {
            let pageInk = await renderInkImage(for: page)
            let pageNodes = descriptor.nodes.filter { $0.pageID == page.id }
            let pageConnectors = descriptor.connectors.filter { $0.pageID == page.id }
            pageInputs.append((page, pageInk, pageNodes, pageConnectors))
        }
        guard let data = LeafnoteCanvasExporter.pdfData(pages: pageInputs) else {
            flashStatus("Export failed")
            return
        }
        presentSavePanel(
            data: data,
            suggestedFilename: url.deletingPathExtension().lastPathComponent + ".pdf",
            contentType: .pdf
        )
    }

    private func renderInkImage(for page: LeafspanInkPageDescriptor) async -> NSImage? {
        guard let descriptor,
              let layer = descriptor.layers.first(where: { $0.pageID == page.id }),
              let payload = try? await store.loadPayload(for: layer),
              let drawing = try? PKDrawing(data: payload),
              !drawing.bounds.isEmpty else {
            return nil
        }
        let rect = CGRect(
            x: 0,
            y: 0,
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        return drawing.image(from: rect, scale: 2.0)
    }

    @MainActor
    private func presentSavePanel(data: Data, suggestedFilename: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try data.write(to: destination, options: .atomic)
            flashStatus("Exported \(destination.lastPathComponent)")
        } catch {
            flashStatus(error.localizedDescription)
        }
    }
}

@MainActor
enum LeafnoteCanvasExporter {
    static func pngData(
        page: LeafspanInkPageDescriptor,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> Data? {
        let size = CGSize(
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        let view = exportSurface(size: size, inkImage: inkImage, nodes: nodes, connectors: connectors)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func pdfData(
        pages: [(page: LeafspanInkPageDescriptor, inkImage: NSImage?, nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector])]
    ) -> Data? {
        guard !pages.isEmpty else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var initialBox = CGRect(
            origin: .zero,
            size: CGSize(
                width: max(320, pages[0].page.coordinateSpace.canvasSize.width),
                height: max(320, pages[0].page.coordinateSpace.canvasSize.height)
            )
        )
        guard let ctx = CGContext(consumer: consumer, mediaBox: &initialBox, nil) else { return nil }

        for entry in pages {
            let size = CGSize(
                width: max(320, entry.page.coordinateSpace.canvasSize.width),
                height: max(320, entry.page.coordinateSpace.canvasSize.height)
            )
            var mediaBox = CGRect(origin: .zero, size: size)
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size) as CFData
            ctx.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            let view = exportSurface(size: size, inkImage: entry.inkImage, nodes: entry.nodes, connectors: entry.connectors)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            renderer.render { _, draw in
                draw(ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    @ViewBuilder
    private static func exportSurface(
        size: CGSize,
        inkImage: NSImage?,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white
            if let inkImage {
                Image(nsImage: inkImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
            Canvas { context, _ in
                let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
                for conn in connectors {
                    guard let from = nodesByID[conn.fromNodeID],
                          let to = nodesByID[conn.toNodeID] else { continue }
                    let c1 = CGPoint(x: from.x + from.width * 0.5, y: from.y + from.height * 0.5)
                    let c2 = CGPoint(x: to.x + to.width * 0.5, y: to.y + to.height * 0.5)
                    let s1 = CGSize(width: from.width, height: from.height)
                    let s2 = CGSize(width: to.width, height: to.height)
                    let start = LeafspanDiagramLayoutEngine.edgeAnchor(center: c1, size: s1, shape: from.shape, toward: c2)
                    let end = LeafspanDiagramLayoutEngine.edgeAnchor(center: c2, size: s2, shape: to.shape, toward: c1)
                    let sketch = LeafspanSketchGeometry.connectorSketch(
                        from: start,
                        to: end,
                        style: conn.style,
                        seed: conn.id,
                        roughness: 1.0,
                        arrowLength: 10
                    )
                    let strokeStyle: StrokeStyle = conn.style == .dashed
                        ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5])
                        : StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    context.stroke(Path(sketch.curve.cgPath()), with: .color(.accentColor.opacity(0.85)), style: strokeStyle)
                    context.stroke(Path(sketch.arrowhead.cgPath()), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: size.width, height: size.height)

            ForEach(nodes) { node in
                let fill = LeafspanDiagramPalette.color(fromHex: node.fillColorHex)
                let stroke = LeafspanDiagramPalette.color(fromHex: node.strokeColorHex)
                let fillStyle = node.effectiveFillStyle
                let roughness = CGFloat(node.effectiveRoughness)
                let washFill = fill ?? (node.shape == .sticky ? Color(red: 1.0, green: 0.96, blue: 0.72) : Color(red: 0.97, green: 0.97, blue: 0.98))
                let outlineStroke = stroke ?? (node.shape == .sticky ? Color.orange.opacity(0.65) : Color(white: 0.22))
                ZStack {
                    if node.shape != .text {
                        Group {
                            switch node.shape {
                            case .rectangle, .sticky:
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .rounded:
                                Capsule()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .ellipse:
                                Ellipse()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .diamond:
                                LeafspanDiamondShape()
                                    .fill(fillStyle == .solid ? washFill : washFill.opacity(0.45))
                            case .text:
                                Color.clear
                            }
                        }
                        if fillStyle == .hachure || fillStyle == .crossHatch {
                            LeafspanSketchHachureShape(
                                shape: node.shape,
                                seed: node.id,
                                crossHatch: fillStyle == .crossHatch,
                                roughness: roughness
                            )
                            .stroke(
                                (fill ?? Color.accentColor.opacity(0.25)).opacity(0.68),
                                style: StrokeStyle(lineWidth: 1.3, lineCap: .round)
                            )
                        }
                        LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 0, roughness: roughness)
                            .stroke(outlineStroke, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        LeafspanSketchOutlineShape(shape: node.shape, seed: node.id, pass: 1, roughness: roughness)
                            .stroke(outlineStroke.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    }
                    Text(node.title.isEmpty ? "Node" : node.title)
                        .font(LeafspanSketchFont.swiftUIFont(for: node.effectiveFontFamily, size: 13, bold: node.shape != .text))
                        .foregroundStyle(Color(white: 0.12))
                        .multilineTextAlignment(node.shape == .sticky ? .leading : .center)
                        .padding(.horizontal, node.shape == .diamond ? 20 : 10)
                        .padding(.vertical, 6)
                }
                .frame(width: node.width, height: node.height)
                .position(x: node.x + node.width * 0.5, y: node.y + node.height * 0.5)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

enum LeafnotePageOperations {
    @discardableResult
    static func addPage(
        to descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int {
        let baseSize = descriptor.pages.last?.coordinateSpace.canvasSize
            ?? descriptor.paperPreset.canvasSize(orientation: descriptor.orientation)
        let newPageID = LeafspanInkPageID(rawValue: "page-\(descriptor.pages.count + 1)-\(UUID().uuidString.prefix(6))")
        let newLayerID = LeafspanInkLayerID(rawValue: "layer-\(newPageID.rawValue)")
        let newPage = LeafspanInkPageDescriptor(
            id: newPageID,
            coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: baseSize)
        )
        let newLayer = LeafspanInkLayerDescriptor(id: newLayerID, pageID: newPageID)
        descriptor.pages.append(newPage)
        descriptor.layers.append(newLayer)
        try await store.saveDocument(descriptor)
        return descriptor.pages.count - 1
    }

    @discardableResult
    static func duplicatePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard let result = LeafspanDiagramMutator.duplicatePage(at: index, in: &descriptor) else {
            return nil
        }
        if let sourceLayer = result.sourceLayer,
           let payload = try await store.loadPayload(for: sourceLayer) {
            try await store.savePayload(payload, for: result.newLayer)
        }
        try await store.saveDocument(descriptor)
        return result.insertIndex
    }

    @discardableResult
    static func deletePage(
        at index: Int,
        in descriptor: inout LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Int? {
        guard descriptor.pages.count > 1, descriptor.pages.indices.contains(index) else {
            return nil
        }
        let removedLayers = LeafspanDiagramMutator.deletePage(at: index, in: &descriptor)
        try await store.saveDocument(descriptor)
        for layer in removedLayers {
            try? await store.deletePayload(for: layer)
        }
        return min(index, descriptor.pages.count - 1)
    }

    /// Re-applies a page that `updated` gained (added or duplicated) onto `latest`, a newer
    /// copy of the document that may hold shape edits made while the page operation was
    /// awaiting the store. The page goes right after `anchorPageID` (or at the end) and
    /// brings its layers, nodes, connectors and recognized text along.
    /// Returns the page's index in `latest`, or nil if `updated` has no such page.
    @discardableResult
    static func mergeInsertedPage(
        _ pageID: LeafspanInkPageID,
        from updated: LeafspanInkDocumentDescriptor,
        into latest: inout LeafspanInkDocumentDescriptor,
        after anchorPageID: LeafspanInkPageID?
    ) -> Int? {
        if let existing = latest.pages.firstIndex(where: { $0.id == pageID }) {
            return existing
        }
        guard let page = updated.pages.first(where: { $0.id == pageID }) else { return nil }
        let insertIndex: Int
        if let anchorPageID,
           let anchorIndex = latest.pages.firstIndex(where: { $0.id == anchorPageID }) {
            insertIndex = anchorIndex + 1
        } else {
            insertIndex = latest.pages.count
        }
        latest.pages.insert(page, at: insertIndex)
        latest.layers.append(contentsOf: updated.layers.filter { $0.pageID == pageID })
        latest.nodes.append(contentsOf: updated.nodes.filter { $0.pageID == pageID })
        latest.connectors.append(contentsOf: updated.connectors.filter { $0.pageID == pageID })
        if let text = updated.recognizedTextByPage[pageID.rawValue] {
            latest.recognizedTextByPage[pageID.rawValue] = text
        }
        return insertIndex
    }

    /// Removes `pageID` (and its layers, nodes and connectors) from `latest`.
    /// Returns the index of the page to show next, or nil if `latest` has no such page.
    @discardableResult
    static func mergeDeletedPage(
        _ pageID: LeafspanInkPageID,
        into latest: inout LeafspanInkDocumentDescriptor
    ) -> Int? {
        guard let index = latest.pages.firstIndex(where: { $0.id == pageID }) else { return nil }
        _ = LeafspanDiagramMutator.deletePage(at: index, in: &latest)
        return max(0, min(index, latest.pages.count - 1))
    }
}
