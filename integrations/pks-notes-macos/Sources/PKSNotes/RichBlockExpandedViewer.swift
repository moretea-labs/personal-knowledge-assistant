import AppKit
import LeafspanShared
import MarkdownUI
import SwiftUI

/// Unified payload for fullscreen content-area inspection of rich Markdown blocks
/// (Mermaid diagrams, multi-line LaTeX math, wide tables, and inline local images).
enum LeafspanExpandedRichBlock: Equatable {
    case mermaid(source: String)
    case math(source: String)
    case table(markdown: String)
    case image(url: URL, title: String)

    var accessibilityIdentifier: String {
        switch self {
        case .mermaid:
            return "pks-diagram-content-expanded"
        case .math, .table, .image:
            return "pks-rich-block-content-expanded"
        }
    }
}

/// Pure zoom clamping & step policy shared by expanded rich-block viewers (table & image).
enum LeafspanRichBlockZoomPolicy {
    static let tableMinZoom: CGFloat = 0.5
    static let tableMaxZoom: CGFloat = 2.5
    static let imageMinZoom: CGFloat = 0.15
    static let imageMaxZoom: CGFloat = 6.0
    static let stepFactor: CGFloat = 1.2

    static func zoomIn(_ current: CGFloat, max maxZoom: CGFloat) -> CGFloat {
        min(maxZoom, max(0.1, current * stepFactor))
    }

    static func zoomOut(_ current: CGFloat, min minZoom: CGFloat) -> CGFloat {
        max(minZoom, current / stepFactor)
    }

    static func clamp(_ value: CGFloat, min minZoom: CGFloat, max maxZoom: CGFloat) -> CGFloat {
        Swift.min(maxZoom, Swift.max(minZoom, value))
    }

    static func pinchZoom(
        baseScale: CGFloat,
        magnification: CGFloat,
        min minZoom: CGFloat,
        max maxZoom: CGFloat
    ) -> CGFloat {
        guard baseScale.isFinite, baseScale > 0, magnification.isFinite, magnification > 0 else {
            return clamp(baseScale.isFinite ? baseScale : 1.0, min: minZoom, max: maxZoom)
        }
        return clamp(baseScale * magnification, min: minZoom, max: maxZoom)
    }

    static func fitScale(content: CGSize, viewport: CGSize, padding: CGFloat = 72) -> CGFloat {
        guard content.width > 1, content.height > 1 else { return 1 }
        let usableW = max(1, viewport.width - padding)
        let usableH = max(1, viewport.height - padding)
        return clamp(min(usableW / content.width, usableH / content.height), min: imageMinZoom, max: 1.5)
    }
}

private struct LeafspanRichBlockExpandKey: EnvironmentKey {
    static let defaultValue: (LeafspanExpandedRichBlock) -> Void = { _ in }
}

private struct LeafspanInsideExpandedRichBlockKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var leafspanRichBlockExpand: (LeafspanExpandedRichBlock) -> Void {
        get { self[LeafspanRichBlockExpandKey.self] }
        set { self[LeafspanRichBlockExpandKey.self] = newValue }
    }

    var leafspanInsideExpandedRichBlock: Bool {
        get { self[LeafspanInsideExpandedRichBlockKey.self] }
        set { self[LeafspanInsideExpandedRichBlockKey.self] = newValue }
    }
}

/// Wraps a MarkdownUI table block with horizontal scroll and an unobtrusive expand button
/// so wide tables can open in the unified pan/zoom viewer without leaving the document.
struct LeafspanExpandableTableBlock: View {
    let configuration: BlockConfiguration
    let theme: NotesTheme

    @Environment(\.notesLanguage) private var language
    @Environment(\.leafspanRichBlockExpand) private var expandRichBlock
    @Environment(\.leafspanInsideExpandedRichBlock) private var insideExpandedRichBlock
    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal) {
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .markdownTableBorderStyle(.init(color: theme.ink.opacity(0.14)))
                    .markdownTableBackgroundStyle(.alternatingRows(theme.canvas, theme.codeBackground))
            }
            .scrollIndicators(.automatic)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            if !insideExpandedRichBlock {
                Button {
                    expandRichBlock(.table(markdown: configuration.content.renderMarkdown()))
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.ink.opacity(0.74))
                        .frame(width: 26, height: 26)
                        .background(.ultraThinMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.top, 5)
                .padding(.trailing, 5)
                .opacity(isHovering ? 1 : 0.45)
                .help(language.localized(en: "Expand table", zh: "展开查看宽表格", ja: "ワイドテーブルを展開"))
                .accessibilityLabel(language.localized(en: "Expand table", zh: "展开查看宽表格", ja: "ワイドテーブルを展開"))
                .accessibilityIdentifier("leafspan.table.expand")
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

/// Compact expand button used inside Live Editor rich-block cards for math, tables, and local images.
struct LiveRichBlockExpandButton: View {
    let kind: LeafspanLiveRichBlockKind
    let rawSource: String
    let currentNoteURL: URL?
    let workspaceRoot: URL?
    let theme: NotesTheme
    let isChinese: Bool

    @Environment(\.notesLanguage) private var language
    @Environment(\.leafspanRichBlockExpand) private var expandRichBlock

    private var payload: LeafspanExpandedRichBlock? {
        switch kind {
        case .math(let source):
            return .math(source: source)
        case .table:
            return .table(markdown: rawSource)
        case .image(let alt, let path):
            guard let currentNoteURL, let workspaceRoot,
                  let localURL = LocalMarkdownImageProvider.resolveLocalPath(path, from: currentNoteURL, in: workspaceRoot) else {
                return nil
            }
            return .image(url: localURL, title: alt.isEmpty ? localURL.lastPathComponent : alt)
        case .mermaid, .leafnoteEmbed:
            return nil
        }
    }

    var body: some View {
        if let payload {
            Button {
                expandRichBlock(payload)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.ink.opacity(0.65))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.9)))
            }
            .buttonStyle(.plain)
            .help(language.localized(en: "Expand in content area", zh: "在内容区展开", ja: "コンテンツエリアで展開"))
            .accessibilityLabel(language.localized(en: "Expand in content area", zh: "在内容区展开", ja: "コンテンツエリアで展開"))
            .accessibilityIdentifier("leafspan.liveRichBlock.expand")
        }
    }
}

/// Unified fullscreen viewer dispatching Mermaid, LaTeX math, wide tables, and inline images.
struct LeafspanRichBlockExpandedView: View {
    let block: LeafspanExpandedRichBlock
    let theme: NotesTheme
    let isChinese: Bool
    let onClose: () -> Void

    var body: some View {
        switch block {
        case .mermaid(let source):
            LeafspanDiagramExpandedView(
                source: source,
                theme: theme,
                isChinese: isChinese,
                onClose: onClose
            )
        case .math(let source):
            LeafspanMathExpandedView(
                source: source,
                theme: theme,
                isChinese: isChinese,
                onClose: onClose
            )
        case .table(let markdown):
            LeafspanTableExpandedView(
                markdown: markdown,
                theme: theme,
                isChinese: isChinese,
                onClose: onClose
            )
        case .image(let url, let title):
            LeafspanImageExpandedView(
                url: url,
                title: title,
                theme: theme,
                isChinese: isChinese,
                onClose: onClose
            )
        }
    }
}

/// Shared floating circular button style for all expanded rich-block toolbars.
private struct ExpandedToolbarIcon: View {
    let systemName: String
    let theme: NotesTheme

    var body: some View {
        Image(systemName: systemName)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(theme.ink.opacity(0.74))
            .frame(width: 30, height: 30)
            .background(.ultraThinMaterial, in: Circle())
            .contentShape(Circle())
    }
}

/// Reusable Escape-key dismiss modifier matching `LeafspanDiagramEscapePolicy`.
private struct ExpandedEscapeDismissModifier: ViewModifier {
    let hasPresentedAlert: Bool
    let onClose: () -> Void
    @State private var escapeKeyMonitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard escapeKeyMonitor == nil else { return }
                escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard LeafspanDiagramEscapePolicy.shouldDismiss(
                        keyCode: event.keyCode,
                        modifierFlags: event.modifierFlags,
                        hasPresentedAlert: hasPresentedAlert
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
    }
}

// MARK: - Math Expanded Viewer

private struct LeafspanMathExpandedView: View {
    let source: String
    let theme: NotesTheme
    let isChinese: Bool
    @Environment(\.notesLanguage) private var language
    let onClose: () -> Void

    @StateObject private var rendererController = LeafspanRichWebBlockController()
    @State private var showingSource = false
    @State private var copiedSource = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                Group {
                    if showingSource {
                        LeafspanDiagramSourceView(source: source, theme: theme)
                            .padding(20)
                    } else {
                        LeafspanRichWebBlockView(
                            kind: .math,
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
                if !showingSource {
                    HStack(spacing: 2) {
                        Button { rendererController.zoomOut() } label: {
                            ExpandedToolbarIcon(systemName: "minus.magnifyingglass", theme: theme)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("-", modifiers: [])
                        .help(language.localized(en: "Zoom out (-)", zh: "缩小 (-)", ja: "縮小 (-)"))

                        Button { rendererController.fitDiagramToViewport() } label: {
                            ExpandedToolbarIcon(systemName: "arrow.down.right.and.arrow.up.left", theme: theme)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("0", modifiers: [])
                        .help(language.localized(en: "Fit to window (0)", zh: "居中适配窗口 (0)", ja: "ウィンドウに合わせる (0)"))

                        Button { rendererController.zoomIn() } label: {
                            ExpandedToolbarIcon(systemName: "plus.magnifyingglass", theme: theme)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("=", modifiers: [])
                        .help(language.localized(en: "Zoom in (+)", zh: "放大 (+)", ja: "拡大 (+)"))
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
                                ? (language.localized(en: "Show formula", zh: "显示公式", ja: "数式を表示"))
                                : (language.localized(en: "Show LaTeX source", zh: "显示 LaTeX 源码", ja: "LaTeX ソースを表示")),
                            systemImage: showingSource ? "function" : "chevron.left.forwardslash.chevron.right"
                        )
                    }

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copiedSource = true
                    } label: {
                        Label(
                            copiedSource
                                ? (language.localized(en: "Source copied", zh: "已复制源码", ja: "ソースをコピーしました"))
                                : (language.localized(en: "Copy LaTeX", zh: "复制 LaTeX", ja: "LaTeX をコピー")),
                            systemImage: copiedSource ? "checkmark" : "doc.on.doc"
                        )
                    }

                    if !showingSource {
                        Divider()
                        Button { rendererController.copyRenderedImage() } label: {
                            Label(language.localized(en: "Copy image", zh: "复制图片", ja: "画像をコピー"), systemImage: "photo.on.rectangle")
                        }
                        .disabled(rendererController.isExporting)
                        Button { rendererController.exportPNG() } label: {
                            Label(language.localized(en: "Export PNG", zh: "导出 PNG", ja: "PNG を書き出す"), systemImage: "square.and.arrow.down")
                        }
                        .disabled(rendererController.isExporting)
                        Button { rendererController.exportPDF() } label: {
                            Label(language.localized(en: "Export PDF", zh: "导出 PDF", ja: "PDF を書き出す"), systemImage: "doc")
                        }
                        .disabled(rendererController.isExporting)
                        Button { rendererController.resetZoom() } label: {
                            Label(language.localized(en: "Actual size", zh: "实际大小", ja: "実際のサイズ"), systemImage: "1.magnifyingglass")
                        }
                    }
                } label: {
                    ExpandedToolbarIcon(systemName: "ellipsis", theme: theme)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Button(action: onClose) {
                    ExpandedToolbarIcon(systemName: "xmark", theme: theme)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(language.localized(en: "Close", zh: "关闭", ja: "閉じる"))
            }
            .overlay(alignment: .leading) {
                LeafspanExportFeedbackPill(
                    isExporting: rendererController.isExporting,
                    statusMessage: rendererController.statusMessage,
                    language: language
                )
                .offset(x: -132)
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
        .modifier(ExpandedEscapeDismissModifier(
            hasPresentedAlert: rendererController.errorMessage != nil,
            onClose: onClose
        ))
        .alert(
            language.localized(en: "Action failed", zh: "操作失败", ja: "操作に失敗しました"),
            isPresented: Binding(
                get: { rendererController.errorMessage != nil },
                set: { if !$0 { rendererController.errorMessage = nil } }
            )
        ) {
            Button(language.localized(en: "OK", zh: "好", ja: "OK"), role: .cancel) {
                rendererController.errorMessage = nil
            }
        } message: {
            Text(rendererController.errorMessage ?? "")
        }
    }
}

// MARK: - Wide Table Expanded Viewer

private struct LeafspanTableExpandedView: View {
    let markdown: String
    let theme: NotesTheme
    let isChinese: Bool
    @Environment(\.notesLanguage) private var language
    let onClose: () -> Void

    @State private var zoomScale: CGFloat = 1.0
    @State private var pinchBaseScale: CGFloat? = nil
    @State private var copiedMarkdown = false

    private var zoomPercent: Int {
        Int((zoomScale * 100).rounded())
    }

    var body: some View {
        let scaledBodySize = theme.typography.bodySize * zoomScale
        let fontAdjustment = Double(scaledBodySize - theme.typography.bodySize)
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    Markdown(MarkdownContent(markdown))
                        .markdownTheme(Theme.pksReading(theme, fontAdjustment: fontAdjustment, lineAdjustment: 0))
                        .font(.system(size: scaledBodySize, design: theme.typography.design))
                        .environment(\.leafspanInsideExpandedRichBlock, true)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(56)
                        .frame(
                            minWidth: proxy.size.width,
                            minHeight: proxy.size.height,
                            alignment: .center
                        )
                }
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let base = pinchBaseScale ?? zoomScale
                            if pinchBaseScale == nil { pinchBaseScale = base }
                            zoomScale = LeafspanRichBlockZoomPolicy.pinchZoom(
                                baseScale: base,
                                magnification: value.magnification,
                                min: LeafspanRichBlockZoomPolicy.tableMinZoom,
                                max: LeafspanRichBlockZoomPolicy.tableMaxZoom
                            )
                        }
                        .onEnded { _ in
                            pinchBaseScale = nil
                        }
                )
                .onTapGesture(count: 2) {
                    resetView()
                }
            }

            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    Button {
                        zoomScale = LeafspanRichBlockZoomPolicy.zoomOut(
                            zoomScale,
                            min: LeafspanRichBlockZoomPolicy.tableMinZoom
                        )
                    } label: {
                        ExpandedToolbarIcon(systemName: "minus.magnifyingglass", theme: theme)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("-", modifiers: [])
                    .help(language.localized(en: "Zoom out (-)", zh: "缩小 (-)", ja: "縮小 (-)"))

                    Button { resetView() } label: {
                        Text("\(zoomPercent)%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.ink.opacity(0.76))
                            .frame(minWidth: 44, minHeight: 30)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("0", modifiers: [])
                    .help(language.localized(en: "Reset zoom & center (0)", zh: "重置缩放与居中 (0)", ja: "ズームをリセットして中央揃え (0)"))

                    Button {
                        zoomScale = LeafspanRichBlockZoomPolicy.zoomIn(
                            zoomScale,
                            max: LeafspanRichBlockZoomPolicy.tableMaxZoom
                        )
                    } label: {
                        ExpandedToolbarIcon(systemName: "plus.magnifyingglass", theme: theme)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("=", modifiers: [])
                    .help(language.localized(en: "Zoom in (+)", zh: "放大 (+)", ja: "拡大 (+)"))
                }
                .padding(.trailing, 4)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown, forType: .string)
                    copiedMarkdown = true
                } label: {
                    ExpandedToolbarIcon(
                        systemName: copiedMarkdown ? "checkmark" : "doc.on.doc",
                        theme: theme
                    )
                }
                .buttonStyle(.plain)
                .help(language.localized(en: "Copy Markdown table", zh: "复制 Markdown 表格", ja: "Markdown テーブルをコピー"))

                Button(action: onClose) {
                    ExpandedToolbarIcon(systemName: "xmark", theme: theme)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(language.localized(en: "Close", zh: "关闭", ja: "閉じる"))
            }
            .padding(.top, 12)
            .padding(.trailing, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .ignoresSafeArea()
        .task(id: copiedMarkdown) {
            guard copiedMarkdown else { return }
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            copiedMarkdown = false
        }
        .modifier(ExpandedEscapeDismissModifier(hasPresentedAlert: false, onClose: onClose))
    }

    private func resetView() {
        withAnimation(.easeOut(duration: 0.16)) {
            pinchBaseScale = nil
            zoomScale = 1.0
        }
    }
}

// MARK: - Inline Image Expanded Viewer

private struct LeafspanImageExpandedView: View {
    let url: URL
    let title: String
    let theme: NotesTheme
    let isChinese: Bool
    @Environment(\.notesLanguage) private var language
    let onClose: () -> Void

    @State private var image: NSImage?
    @State private var loadFailed = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var pinchBaseScale: CGFloat? = nil
    @State private var isFitted = true
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var copiedImage = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { proxy in
                ZStack {
                    if let image {
                        let fitScale = LeafspanRichBlockZoomPolicy.fitScale(
                            content: image.size,
                            viewport: proxy.size
                        )
                        let activeScale = isFitted ? fitScale : zoomScale
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(
                                width: max(1, image.size.width * activeScale),
                                height: max(1, image.size.height * activeScale)
                            )
                            .offset(panOffset)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { value in
                                        if !isDragging {
                                            isDragging = true
                                            dragStartOffset = panOffset
                                        }
                                        panOffset = CGSize(
                                            width: dragStartOffset.width + value.translation.width,
                                            height: dragStartOffset.height + value.translation.height
                                        )
                                    }
                                    .onEnded { _ in
                                        isDragging = false
                                    }
                            )
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        let base = pinchBaseScale ?? activeScale
                                        if pinchBaseScale == nil { pinchBaseScale = base }
                                        isFitted = false
                                        zoomScale = LeafspanRichBlockZoomPolicy.pinchZoom(
                                            baseScale: base,
                                            magnification: value.magnification,
                                            min: LeafspanRichBlockZoomPolicy.imageMinZoom,
                                            max: LeafspanRichBlockZoomPolicy.imageMaxZoom
                                        )
                                    }
                                    .onEnded { _ in
                                        pinchBaseScale = nil
                                    }
                            )
                            .onTapGesture(count: 2) {
                                fitToWindow()
                            }
                    } else if loadFailed {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(.secondary)
                            Text(language.localized(en: "Could not load full-resolution image", zh: "无法加载原图", ja: "高解像度画像を読み込めませんでした"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView()
                            .controlSize(.regular)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .overlay(alignment: .topTrailing) {
                    toolbar(viewport: proxy.size)
                        .padding(.top, 12)
                        .padding(.trailing, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .ignoresSafeArea()
        .task(id: url) {
            image = nil
            loadFailed = false
            let result = await ImageDocumentLoading.load(url.standardizedFileURL)
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let loaded):
                image = loaded
            case .failure:
                loadFailed = true
            }
        }
        .task(id: copiedImage) {
            guard copiedImage else { return }
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled else { return }
            copiedImage = false
        }
        .modifier(ExpandedEscapeDismissModifier(hasPresentedAlert: false, onClose: onClose))
    }

    @ViewBuilder
    private func toolbar(viewport: CGSize) -> some View {
        let fitScale = image.map {
            LeafspanRichBlockZoomPolicy.fitScale(content: $0.size, viewport: viewport)
        } ?? 1.0
        let currentScale = isFitted ? fitScale : zoomScale

        HStack(spacing: 5) {
            if image != nil {
                HStack(spacing: 2) {
                    Button {
                        zoomScale = LeafspanRichBlockZoomPolicy.zoomOut(
                            currentScale,
                            min: LeafspanRichBlockZoomPolicy.imageMinZoom
                        )
                        isFitted = false
                    } label: {
                        ExpandedToolbarIcon(systemName: "minus.magnifyingglass", theme: theme)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("-", modifiers: [])
                    .help(language.localized(en: "Zoom out (-)", zh: "缩小 (-)", ja: "縮小 (-)"))

                    Button { fitToWindow() } label: {
                        ExpandedToolbarIcon(systemName: "arrow.down.right.and.arrow.up.left", theme: theme)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("0", modifiers: [])
                    .help(language.localized(en: "Fit to window (0)", zh: "居中适配窗口 (0)", ja: "ウィンドウに合わせる (0)"))

                    Button {
                        zoomScale = LeafspanRichBlockZoomPolicy.zoomIn(
                            currentScale,
                            max: LeafspanRichBlockZoomPolicy.imageMaxZoom
                        )
                        isFitted = false
                    } label: {
                        ExpandedToolbarIcon(systemName: "plus.magnifyingglass", theme: theme)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("=", modifiers: [])
                    .help(language.localized(en: "Zoom in (+)", zh: "放大 (+)", ja: "拡大 (+)"))
                }
                .padding(.trailing, 4)

                Button {
                    if let image, let tiff = image.tiffRepresentation {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setData(tiff, forType: .tiff)
                        copiedImage = true
                    }
                } label: {
                    ExpandedToolbarIcon(
                        systemName: copiedImage ? "checkmark" : "photo.on.rectangle",
                        theme: theme
                    )
                }
                .buttonStyle(.plain)
                .help(language.localized(en: "Copy image", zh: "复制图片", ja: "画像をコピー"))
            }

            Button(action: onClose) {
                ExpandedToolbarIcon(systemName: "xmark", theme: theme)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(language.localized(en: "Close", zh: "关闭", ja: "閉じる"))
        }
    }

    private func fitToWindow() {
        withAnimation(.easeOut(duration: 0.16)) {
            pinchBaseScale = nil
            isFitted = true
            zoomScale = 1.0
            panOffset = .zero
        }
    }
}
