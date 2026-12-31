import LeafspanShared
import SwiftUI
import UIKit

struct IPadCodeBlockCard: View {
    let language: String
    let code: String

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "TEXT" : language.uppercased())
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(appearance.theme.canvas.opacity(0.65))
                    )

                Spacer(minLength: 8)

                Button {
                    platform.copyText(code)
                    withAnimation(.easeInOut(duration: 0.16)) {
                        copied = true
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.easeInOut(duration: 0.16)) {
                            copied = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? String(localized: "Copied") : String(localized: "Copy"))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(copied ? appearance.theme.accent : appearance.theme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(appearance.theme.hairline.opacity(0.45))

            ScrollView(.horizontal, showsIndicators: false) {
                let codePointSize = IPadEditorialMarkdownReader.codeBlockFontSize(
                    bodyPointSize: appearance.readingScale.bodyPointSize,
                    codeBlockScale: appearance.theme.codeBlockScale
                )
                Text(IPadCodeSyntaxHighlighter.highlight(code, language: language, theme: appearance.theme))
                    .font(
                        appearance.theme.codeFontName.map { Font.custom($0, size: codePointSize) }
                            ?? .system(size: codePointSize, design: .monospaced)
                    )
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(appearance.theme.codePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: appearance.theme.codeCorner, style: .continuous)
                .fill(appearance.theme.codeBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: appearance.theme.codeCorner, style: .continuous)
                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: appearance.theme.codeCorner, style: .continuous))
    }
}

struct IPadMarkdownTableCard: View {
    let headers: [String]
    let rows: [[String]]

    @EnvironmentObject private var appearance: IPadAppearanceStore

    private func inlineCell(_ source: String, isHeader: Bool) -> AttributedString {
        IPadEditorialMarkdownReader.buildInlineAttributed(
            source,
            accentColor: appearance.theme.accent,
            linkColor: appearance.theme.linkColor,
            linkUnderlinePolicy: appearance.theme.linkUnderlinePolicy,
            inlineCodeColor: appearance.theme.inlineCodeColor,
            codeBackgroundColor: appearance.theme.codeBackground,
            codeFontName: appearance.theme.codeFontName,
            codeFontSize: IPadEditorialMarkdownReader.inlineCodeFontSize(
                bodyPointSize: max(13, appearance.readingScale.bodyPointSize - 2),
                inlineCodeScale: appearance.theme.inlineCodeScale
            ),
            isHeading: isHeader
        )
    }

    var body: some View {
        let cellTracking = appearance.theme.bodyLetterSpacing * appearance.readingScale.bodyPointSize
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        Text(inlineCell(header, isHeader: true))
                            .font(.subheadline.weight(.semibold))
                            .tracking(cellTracking)
                            .foregroundStyle(appearance.theme.ink)
                            .textSelection(.enabled)
                            .frame(minWidth: 96, maxWidth: 260, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                }
                .background(appearance.theme.tableHeaderBackground)

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Divider()
                        .overlay(appearance.theme.tableBorderColor)
                        .gridCellUnsizedAxes(.horizontal)

                    GridRow {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let value = colIndex < row.count ? row[colIndex] : ""
                            Text(inlineCell(value, isHeader: false))
                                .font(.subheadline)
                                .tracking(cellTracking)
                                .foregroundStyle(appearance.theme.ink)
                                .textSelection(.enabled)
                                .frame(minWidth: 96, maxWidth: 260, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                        }
                    }
                    .background(rowIndex.isMultiple(of: 2) ? Color.clear : appearance.theme.tableStripeBackground)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(appearance.theme.tableBorderColor, lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct IPadCalloutCard: View {
    let kind: IPadCalloutKind
    let bodyText: String
    let attributed: AttributedString
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        let tint = kind.tint(theme: appearance.theme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: kind.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(kind.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
            }
            if !bodyText.isEmpty {
                Text(attributed)
                    .font(appearance.bodyFont())
                    .tracking(appearance.theme.bodyLetterSpacing * appearance.readingScale.bodyPointSize)
                    .foregroundStyle(appearance.theme.ink)
                    .lineSpacing(appearance.readingScale.lineSpacing - 1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.08)))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(tint.opacity(0.85))
                .frame(width: 3.5)
                .padding(.vertical, 8)
                .padding(.leading, 4)
        }
    }
}

struct IPadInlineLeafnoteCard: View {
    let target: String
    let caption: String?
    let pageAnchor: String?
    let sourceURL: URL?
    let onOpen: ((LeafspanDocument) -> Void)?
    let onSplit: ((LeafspanDocument) -> Void)?

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appLock: IPadAppLockController
    @State private var previewImage: UIImage?
    @State private var refreshRevision = 0

    private var resolvedDocument: LeafspanDocument? {
        workspace.resolveLeafnoteDocument(target: target, relativeTo: sourceURL)
    }

    private var isContentProtected: Bool {
        resolvedDocument.map { appLock.isNoteContentProtected($0.url) } ?? false
    }

    private var displayTitle: String {
        if let caption, !caption.isEmpty { return caption }
        if let doc = resolvedDocument { return doc.name }
        return LeafspanMarkdownAttachmentDestination.decodedDisplayFileName(target, strippingExtension: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(appearance.theme.selectionFill)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)

                    if let pageAnchor, !pageAnchor.isEmpty {
                        Text(pageAnchor)
                            .font(.caption2)
                            .foregroundStyle(appearance.theme.mutedInk)
                    }
                }

                Spacer(minLength: 8)

                if let doc = resolvedDocument {
                    if let onSplit {
                        Button {
                            onSplit(doc)
                        } label: {
                            Label(String(localized: "Split Edit"), systemImage: "rectangle.split.2x1")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule(style: .continuous).fill(appearance.theme.canvas))
                                .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.editorial.sketchCard.split")
                    }

                    if let onOpen {
                        Button {
                            onOpen(doc)
                        } label: {
                            Text(String(localized: "Open"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.editorial.sketchCard.open")
                    }
                } else {
                    Button {
                        IPadMarkdownPreviewActionRouter.createLinkedSketchFromEmbed(
                            target: target,
                            sourceURL: sourceURL,
                            workspace: workspace,
                            appLock: appLock,
                            onOpen: onOpen,
                            onSplit: onSplit
                        )
                    } label: {
                        Label(String(localized: "Create Sketch"), systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle()
                .fill(appearance.theme.hairline)
                .frame(height: 0.5)

            let activePreview = isContentProtected
                ? nil
                : (previewImage ?? resolvedDocument.flatMap { IPadShelfThumbnailCache.shared.cachedImage(for: $0.url) })
            Group {
                if isContentProtected {
                    IPadLockedEmbedPlaceholder(
                        iconSize: 20,
                        minHeight: 96,
                        accessibilityID: "leafspan.editorial.sketchCard.locked"
                    )
                    .background(appearance.theme.canvas.opacity(0.65))
                } else if let activePreview {
                    Image(uiImage: activePreview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 280)
                        .padding(12)
                        .background(appearance.theme.canvas)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(appearance.theme.mutedInk)
                        Text(resolvedDocument != nil
                             ? String(localized: "Handwritten Note")
                             : target)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, minHeight: 88)
                    .background(appearance.theme.canvas.opacity(0.65))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if let doc = resolvedDocument {
                    onOpen?(doc)
                }
            }
            .accessibilityAddTraits(.isButton)
        }
        .background(appearance.theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
        )
        .hoverEffect(.highlight)
        .contextMenu {
            if let doc = resolvedDocument {
                if let onSplit {
                    Button { onSplit(doc) } label: {
                        Label(String(localized: "Split Edit"), systemImage: "rectangle.split.2x1")
                    }
                    .accessibilityIdentifier("leafspan.editorial.sketchCard.context.split")
                }
                if let onOpen {
                    Button { onOpen(doc) } label: {
                        Label(String(localized: "Open"), systemImage: "arrow.up.right.square")
                    }
                    .accessibilityIdentifier("leafspan.editorial.sketchCard.context.open")
                }
                Button {
                    UIPasteboard.general.string = "![[\(doc.url.lastPathComponent)]]"
                } label: {
                    Label(String(localized: "Copy Markdown Embed"), systemImage: "link")
                }
                .accessibilityIdentifier("leafspan.editorial.sketchCard.context.copyEmbed")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanThumbnailDidInvalidate)) { note in
            if let path = note.object as? String,
               path == resolvedDocument?.url.standardizedFileURL.path {
                refreshRevision &+= 1
            }
        }
        .task(id: "\(resolvedDocument?.url.standardizedFileURL.path ?? "")#\(refreshRevision)#\(isContentProtected)") {
            guard let doc = resolvedDocument, !isContentProtected else {
                previewImage = nil
                return
            }
            if let cached = IPadShelfThumbnailCache.shared.cachedImage(for: doc.url) {
                previewImage = cached
            } else {
                let loaded = await IPadShelfThumbnailCache.shared.loadThumbnail(for: doc)
                if !Task.isCancelled && !appLock.isNoteContentProtected(doc.url) {
                    previewImage = loaded
                }
            }
        }
    }
}
