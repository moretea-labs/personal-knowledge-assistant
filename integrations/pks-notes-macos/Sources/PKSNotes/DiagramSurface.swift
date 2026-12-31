import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import LeafspanShared

/// Shared interaction surface for document-native diagrams.
///
/// Embedded diagrams deliberately yield scroll-wheel events to the Markdown reader.
/// The expanded surface switches the same renderer into an interactive viewport so
/// trackpad pan/magnification belongs to the diagram instead of the document.
struct LeafspanDiagramSurface: View {
    let source: String
    let theme: NotesTheme
    var isChinese: Bool = false
    var maxViewportHeight: CGFloat? = nil

    @Environment(\.notesLanguage) private var language
    @StateObject private var rendererController = LeafspanRichWebBlockController()
    @Environment(\.leafspanDiagramExpand) private var expandDiagram
    @State private var showingSource = false
    @State private var copiedSource = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if showingSource {
                    LeafspanDiagramSourceView(source: source, theme: theme)
                        .transition(.opacity)
                } else if let maxViewportHeight {
                    ScrollView(.vertical, showsIndicators: true) {
                        LeafspanRichWebBlockView(
                            kind: .mermaid,
                            source: source,
                            theme: theme,
                            interactionMode: .embedded,
                            controller: rendererController
                        )
                        .padding(.top, 18)
                    }
                    .frame(maxHeight: maxViewportHeight)
                    .transition(.opacity)
                } else {
                    LeafspanRichWebBlockView(
                        kind: .mermaid,
                        source: source,
                        theme: theme,
                        interactionMode: .embedded,
                        controller: rendererController
                    )
                    .padding(.top, 18)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                LeafspanExportFeedbackPill(
                    isExporting: rendererController.isExporting,
                    statusMessage: rendererController.statusMessage,
                    language: language
                )
                controls
            }
            .padding(.top, 4)
            .padding(.trailing, 4)
            .opacity(showingSource || rendererController.isExporting || rendererController.statusMessage != nil ? 1 : 0.76)
        }
        .frame(maxWidth: .infinity)
        .background(theme.canvas)
        .contentShape(Rectangle())
        .task(id: copiedSource) {
            guard copiedSource else { return }
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            copiedSource = false
        }
        .alert(
            LeafspanDiagramCopy.actionFailed(language),
            isPresented: errorBinding
        ) {
            Button(LeafspanDiagramCopy.ok(language), role: .cancel) {
                rendererController.errorMessage = nil
            }
        } message: {
            Text(rendererController.errorMessage ?? "")
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            Menu {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showingSource.toggle()
                    }
                } label: {
                    Label(
                        showingSource
                            ? LeafspanDiagramCopy.showDiagram(language)
                            : LeafspanDiagramCopy.showSource(language),
                        systemImage: showingSource ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right"
                    )
                }

                Button {
                    copySource()
                } label: {
                    Label(
                        copiedSource
                            ? LeafspanDiagramCopy.sourceCopied(language)
                            : LeafspanDiagramCopy.copyAsCode(language),
                        systemImage: copiedSource ? "checkmark" : "doc.on.doc"
                    )
                }

                Button {
                    NotificationCenter.default.post(
                        name: .leafspanConvertMermaidToCanvas,
                        object: source
                    )
                } label: {
                    Label(
                        LeafspanDiagramCopy.convertToWhiteboard(language),
                        systemImage: "arrow.triangle.swap"
                    )
                }

                Divider()

                Button {
                    rendererController.copyRenderedImage()
                } label: {
                    Label(LeafspanDiagramCopy.copyImage(language), systemImage: "photo.on.rectangle")
                }
                .disabled(showingSource || rendererController.isExporting)

                Button {
                    rendererController.exportPNG()
                } label: {
                    Label(LeafspanDiagramCopy.exportPNG(language), systemImage: "square.and.arrow.down")
                }
                .disabled(showingSource || rendererController.isExporting)

                Button {
                    rendererController.exportPDF()
                } label: {
                    Label(LeafspanDiagramCopy.exportPDF(language), systemImage: "doc")
                }
                .disabled(showingSource || rendererController.isExporting)

                Button {
                    rendererController.exportSVG()
                } label: {
                    Label(LeafspanDiagramCopy.exportSVG(language), systemImage: "curlybraces.square")
                }
                .disabled(showingSource || rendererController.isExporting)
            } label: {
                controlIcon("ellipsis")
                    .help(LeafspanDiagramCopy.diagramActions(language))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button {
                expandDiagram(source)
            } label: {
                controlIcon("arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.plain)
            .help(LeafspanDiagramCopy.expandInContentArea(language))
            .accessibilityLabel(LeafspanDiagramCopy.expandInContentArea(language))
            .accessibilityIdentifier("leafspan.diagram.expand")
        }
    }

    private func controlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(theme.ink.opacity(0.68))
            .frame(width: 24, height: 24)
            .background(theme.codeBackground.opacity(0.92), in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(theme.ink.opacity(0.12), lineWidth: 0.5)
                    .allowsHitTesting(false)
            )
            .contentShape(Circle())
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { rendererController.errorMessage != nil },
            set: { presented in
                if !presented {
                    rendererController.errorMessage = nil
                }
            }
        )
    }

    private func copySource() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        copiedSource = true
    }
}

struct LeafspanDiagramSourceView: View {
    let source: String
    let theme: NotesTheme

    var body: some View {
        ScrollView(.horizontal) {
            Text(source)
                .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.ink.opacity(0.82))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 40)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.codeBackground)
        )
    }
}

private struct LeafspanDiagramExpandKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var leafspanDiagramExpand: (String) -> Void {
        get { self[LeafspanDiagramExpandKey.self] }
        set { self[LeafspanDiagramExpandKey.self] = newValue }
    }
}

enum LeafspanDiagramEscapePolicy {
    static let escapeKeyCode: UInt16 = 53

    static func shouldDismiss(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        hasPresentedAlert: Bool
    ) -> Bool {
        guard !hasPresentedAlert, keyCode == escapeKeyCode else { return false }
        let significantModifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        return significantModifiers.isEmpty
    }
}

struct LeafspanDiagramExpandedView: View {
    let source: String
    let theme: NotesTheme
    var isChinese: Bool = false
    let onClose: () -> Void

    @Environment(\.notesLanguage) private var language
    @StateObject private var rendererController = LeafspanRichWebBlockController()
    @State private var showingSource = false
    @State private var copiedSource = false
    @State private var escapeKeyMonitor: Any?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                Group {
                    if showingSource {
                        LeafspanDiagramSourceView(source: source, theme: theme)
                            .padding(20)
                    } else {
                        LeafspanRichWebBlockView(
                            kind: .mermaid,
                            source: source,
                            theme: theme,
                            interactionMode: .interactive,
                            viewportHeight: max(320, proxy.size.height),
                            controller: rendererController
                        )
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }

            HStack(spacing: 5) {
                LeafspanExportFeedbackPill(
                    isExporting: rendererController.isExporting,
                    statusMessage: rendererController.statusMessage,
                    language: language
                )
                if !showingSource {
                    HStack(spacing: 2) {
                        Button {
                            rendererController.zoomOut()
                        } label: {
                            expandedControlIcon("minus.magnifyingglass")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("-", modifiers: [])
                        .help(LeafspanDiagramCopy.zoomOutShortcut(language))

                        Button {
                            rendererController.fitDiagramToViewport()
                        } label: {
                            expandedControlIcon("arrow.down.right.and.arrow.up.left")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("0", modifiers: [])
                        .help(LeafspanDiagramCopy.fitToWindowShortcut(language))

                        Button {
                            rendererController.zoomIn()
                        } label: {
                            expandedControlIcon("plus.magnifyingglass")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("=", modifiers: [])
                        .help(LeafspanDiagramCopy.zoomInShortcut(language))
                    }
                    .padding(.trailing, 4)
                }

                Menu {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showingSource.toggle()
                        }
                    } label: {
                        Label(
                            showingSource
                                ? LeafspanDiagramCopy.showDiagram(language)
                                : LeafspanDiagramCopy.showSource(language),
                            systemImage: showingSource ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right"
                        )
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copiedSource = true
                    } label: {
                        Label(
                            copiedSource
                                ? LeafspanDiagramCopy.sourceCopied(language)
                                : LeafspanDiagramCopy.copyAsCode(language),
                            systemImage: copiedSource ? "checkmark" : "doc.on.doc"
                        )
                    }

                    if !showingSource {
                        Divider()

                        Button {
                            rendererController.copyRenderedImage()
                        } label: {
                            Label(LeafspanDiagramCopy.copyImage(language), systemImage: "photo.on.rectangle")
                        }
                        .disabled(rendererController.isExporting)

                        Button {
                            rendererController.exportPNG()
                        } label: {
                            Label(LeafspanDiagramCopy.exportPNG(language), systemImage: "square.and.arrow.down")
                        }
                        .disabled(rendererController.isExporting)

                        Button {
                            rendererController.exportPDF()
                        } label: {
                            Label(LeafspanDiagramCopy.exportPDF(language), systemImage: "doc")
                        }
                        .disabled(rendererController.isExporting)

                        Button {
                            rendererController.exportSVG()
                        } label: {
                            Label(LeafspanDiagramCopy.exportSVG(language), systemImage: "curlybraces.square")
                        }
                        .disabled(rendererController.isExporting)

                        Button {
                            rendererController.zoomOut()
                        } label: {
                            Label(LeafspanDiagramCopy.zoomOut(language), systemImage: "minus.magnifyingglass")
                        }

                        Button {
                            rendererController.zoomIn()
                        } label: {
                            Label(LeafspanDiagramCopy.zoomIn(language), systemImage: "plus.magnifyingglass")
                        }

                        Button {
                            rendererController.fitDiagramToViewport()
                        } label: {
                            Label(LeafspanDiagramCopy.fitToWindow(language), systemImage: "arrow.down.right.and.arrow.up.left")
                        }

                        Button {
                            rendererController.resetZoom()
                        } label: {
                            Label(LeafspanDiagramCopy.actualSize(language), systemImage: "1.magnifyingglass")
                        }
                    }
                } label: {
                    expandedControlIcon("ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Button {
                    onClose()
                } label: {
                    expandedControlIcon("xmark")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(LeafspanDiagramCopy.close(language))
            }
            .padding(.top, 12)
            .padding(.trailing, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .ignoresSafeArea()
        .task(id: copiedSource) {
            guard copiedSource else { return }
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            copiedSource = false
        }
        .onAppear {
            guard escapeKeyMonitor == nil else { return }
            escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard LeafspanDiagramEscapePolicy.shouldDismiss(
                    keyCode: event.keyCode,
                    modifierFlags: event.modifierFlags,
                    hasPresentedAlert: rendererController.errorMessage != nil
                ) else {
                    return event
                }
                onClose()
                return nil
            }
        }
        .onDisappear {
            if let monitor = escapeKeyMonitor {
                NSEvent.removeMonitor(monitor)
                escapeKeyMonitor = nil
            }
        }
        .onExitCommand {
            onClose()
        }
        .alert(
            LeafspanDiagramCopy.actionFailed(language),
            isPresented: Binding(
                get: { rendererController.errorMessage != nil },
                set: { presented in
                    if !presented {
                        rendererController.errorMessage = nil
                    }
                }
            )
        ) {
            Button(LeafspanDiagramCopy.ok(language), role: .cancel) {
                rendererController.errorMessage = nil
            }
        } message: {
            Text(rendererController.errorMessage ?? "")
        }
    }

    private func expandedControlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(theme.ink.opacity(0.74))
            .frame(width: 30, height: 30)
            .background(.ultraThinMaterial, in: Circle())
            .contentShape(Circle())
    }
}

final class LeafspanRichWebBlockController: ObservableObject {
    @Published var errorMessage: String?
    @Published var isExporting = false
    @Published var statusMessage: String?

    private weak var webView: WKWebView?
    private var statusClearTask: Task<Void, Never>?

    func flashStatus(_ text: String) {
        statusClearTask?.cancel()
        statusMessage = text
        statusClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2_200))
            guard !Task.isCancelled else { return }
            if self?.statusMessage == text {
                self?.statusMessage = nil
            }
        }
    }

    func attach(_ webView: WKWebView) {
        self.webView = webView
    }

    func detach(_ webView: WKWebView) {
        if self.webView === webView {
            self.webView = nil
        }
    }

    func resetZoom() {
        guard let webView else { return }
        webView.evaluateJavaScript("""
            (() => {
              if (window.__leafspanCanvas) {
                window.__leafspanCanvas.resetZoom();
                return true;
              }
              return false;
            })()
            """) { [weak webView] value, _ in
                guard let webView, (value as? Bool) != true else { return }
                DispatchQueue.main.async {
                    let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
                    webView.setMagnification(1, centeredAt: center)
                    webView.evaluateJavaScript("window.scrollTo(0, 0)")
                }
            }
    }

    func zoomIn() {
        adjustZoom(multiplier: 1.2)
    }

    func zoomOut() {
        adjustZoom(multiplier: 1 / 1.2)
    }

    func fitDiagramToViewport() {
        guard let webView else { return }
        webView.evaluateJavaScript("""
            (() => {
              if (window.__leafspanCanvas) {
                window.__leafspanCanvas.fitToViewport();
                return { handled: true };
              }
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const box = svg.getBoundingClientRect();
              return { handled: false, width: box.width, height: box.height };
            })()
            """) { [weak webView] value, _ in
                guard let webView,
                      let metrics = value as? [String: Any] else { return }
                if (metrics["handled"] as? Bool) == true { return }
                guard let width = metrics["width"] as? Double,
                      let height = metrics["height"] as? Double,
                      width > 1,
                      height > 1 else { return }

                DispatchQueue.main.async {
                    let usableWidth = max(1, webView.bounds.width - 72)
                    let usableHeight = max(1, webView.bounds.height - 72)
                    let scale = min(usableWidth / width, usableHeight / height)
                    let fitted = min(1.8, max(0.35, scale))
                    let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
                    webView.setMagnification(fitted, centeredAt: center)
                    webView.evaluateJavaScript("window.scrollTo(0, 0)")
                }
            }
    }

    private func adjustZoom(multiplier: CGFloat) {
        guard let webView else { return }
        let action = multiplier >= 1 ? "zoomIn" : "zoomOut"
        webView.evaluateJavaScript("""
            (() => {
              if (window.__leafspanCanvas) {
                window.__leafspanCanvas.\(action)();
                return true;
              }
              return false;
            })()
            """) { [weak webView] value, _ in
                guard let webView, (value as? Bool) != true else { return }
                DispatchQueue.main.async {
                    let next = min(3, max(0.35, webView.magnification * multiplier))
                    let center = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
                    webView.setMagnification(next, centeredAt: center)
                }
            }
    }

    func copyRenderedImage() {
        guard !isExporting else { return }
        isExporting = true
        snapshotDiagramPNG { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExporting = false
                switch result {
                case .success(let data):
                    NSPasteboard.general.clearContents()
                    if !NSPasteboard.general.setData(data, forType: .png) {
                        self.errorMessage = LeafspanDiagramCopy.couldNotCopyRenderedDiagram(.current)
                    } else {
                        self.flashStatus(LeafspanDiagramCopy.copiedImage(.current))
                    }
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportPNG() {
        guard !isExporting else { return }
        isExporting = true
        snapshotDiagramPNG { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExporting = false
                switch result {
                case .success(let data):
                    self.save(
                        data: data,
                        suggestedName: "Leafspan Diagram.png",
                        contentType: .png
                    )
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportPDF() {
        guard !isExporting else { return }
        isExporting = true
        diagramPDFData { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExporting = false
                switch result {
                case .success(let data):
                    self.save(
                        data: data,
                        suggestedName: "Leafspan Diagram.pdf",
                        contentType: .pdf
                    )
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportSVG() {
        guard !isExporting else { return }
        isExporting = true
        styledSVGData { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isExporting = false
                switch result {
                case .success(let data):
                    self.save(
                        data: data,
                        suggestedName: "Leafspan Diagram.svg",
                        contentType: .svg
                    )
                case .failure(let error):
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// PNG/PDF export share one geometry authority based on the already-rendered
    /// SVG bounds. This prevents format-specific crop/padding drift.
    private func diagramContentRect(
        completion: @escaping (Result<CGRect, Error>) -> Void
    ) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript("""
            (() => {
              if (window.__leafspanCanvas && window.__leafspanCanvas.getContentRect) {
                return window.__leafspanCanvas.getContentRect();
              }
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const rect = svg.getBoundingClientRect();
              return {
                x: rect.left + window.scrollX,
                y: rect.top + window.scrollY,
                width: rect.width,
                height: rect.height
              };
            })()
            """) { value, error in
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let metrics = value as? [String: Any],
                      let x = metrics["x"] as? Double,
                      let y = metrics["y"] as? Double,
                      let width = metrics["width"] as? Double,
                      let height = metrics["height"] as? Double,
                      width > 1,
                      height > 1 else {
                    completion(.failure(DiagramExportError.diagramBoundsUnavailable))
                    return
                }

                let padding: CGFloat = 8
                completion(.success(CGRect(
                    x: max(0, CGFloat(x) - padding),
                    y: max(0, CGFloat(y) - padding),
                    width: CGFloat(width) + padding * 2,
                    height: CGFloat(height) + padding * 2
                ).integral))
            }
    }

    /// PNG snapshots WebKit's already-painted result, preserving the exact text
    /// shaping, colors and line styles visible in the reader.
    private func snapshotDiagramPNG(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        diagramContentRect { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let rect):
                let configuration = WKSnapshotConfiguration()
                configuration.rect = rect
                configuration.afterScreenUpdates = true

                webView.takeSnapshot(with: configuration) { image, snapshotError in
                    if let snapshotError {
                        completion(.failure(snapshotError))
                        return
                    }
                    guard let image,
                          let tiff = image.tiffRepresentation,
                          let bitmap = NSBitmapImageRep(data: tiff),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        completion(.failure(DiagramExportError.pngEncodingFailed))
                        return
                    }
                    completion(.success(png))
                }
            }
        }
    }

    /// PDF uses the same live WebKit content and exact diagram crop as PNG while
    /// preserving vector/text output whenever WebKit can represent it.
    private func diagramPDFData(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        diagramContentRect { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let rect):
                let configuration = WKPDFConfiguration()
                configuration.rect = rect
                webView.createPDF(configuration: configuration, completionHandler: completion)
            }
        }
    }

    /// SVG export serializes the already-rendered Mermaid DOM and delegates
    /// standalone styling to LeafspanShared, the same authority used by display.
    private func styledSVGData(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webView else {
            completion(.failure(DiagramExportError.rendererUnavailable))
            return
        }

        webView.evaluateJavaScript("""
            (() => {
              const svg = document.querySelector('#root svg');
              if (!svg) return null;
              const bodyStyle = getComputedStyle(document.body);
              return {
                svg: svg.outerHTML,
                background: bodyStyle.backgroundColor || '#ffffff',
                ink: bodyStyle.color || '#22262C'
              };
            })()
            """) { value, error in
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let payload = value as? [String: Any],
                      let svg = payload["svg"] as? String,
                      !svg.isEmpty else {
                    completion(.failure(DiagramExportError.svgUnavailable))
                    return
                }
                let background = (payload["background"] as? String)
                    .flatMap { $0.isEmpty ? nil : $0 } ?? "#ffffff"
                let ink = (payload["ink"] as? String)
                    .flatMap { $0.isEmpty ? nil : $0 } ?? "#22262C"
                guard let data = LeafspanDiagramExport.selfContainedSVGData(
                    svg: svg,
                    background: background,
                    inkColor: ink
                ) else {
                    completion(.failure(DiagramExportError.svgUnavailable))
                    return
                }
                completion(.success(data))
            }
    }

    private func save(data: Data, suggestedName: String, contentType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: url)
            flashStatus(LeafspanDiagramCopy.exported(.current, filename: url.lastPathComponent))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

enum DiagramExportError: LocalizedError {
    case rendererUnavailable
    case diagramBoundsUnavailable
    case pngEncodingFailed
    case svgUnavailable

    var errorDescription: String? {
        localizedDescription(language: .current)
    }

    func localizedDescription(language: AppLanguage) -> String {
        switch self {
        case .rendererUnavailable:
            return language.localized(
                en: "The diagram renderer is not available yet.",
                zh: "图表渲染器尚未就绪。",
                ja: "図のレンダラーがまだ準備できていません。"
            )
        case .diagramBoundsUnavailable:
            return language.localized(
                en: "The rendered diagram bounds are not available yet.",
                zh: "渲染后的图表边界尚不可用。",
                ja: "レンダリングされた図の境界がまだ利用できません。"
            )
        case .pngEncodingFailed:
            return language.localized(
                en: "The rendered diagram could not be encoded as PNG.",
                zh: "无法将渲染后的图表编码为 PNG。",
                ja: "レンダリングされた図を PNG にエンコードできませんでした。"
            )
        case .svgUnavailable:
            return language.localized(
                en: "The rendered SVG is not available yet.",
                zh: "渲染后的 SVG 尚不可用。",
                ja: "レンダリングされた SVG がまだ利用できません。"
            )
        }
    }
}

struct LeafspanExportFeedbackPill: View {
    let isExporting: Bool
    let statusMessage: String?
    let language: AppLanguage

    var body: some View {
        if isExporting {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text(LeafspanDiagramCopy.exporting(language))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            .accessibilityIdentifier("pks-export-progress-pill")
            .transition(.opacity)
        } else if let statusMessage {
            Text(statusMessage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                .accessibilityIdentifier("pks-export-status-pill")
                .transition(.opacity)
        }
    }
}
