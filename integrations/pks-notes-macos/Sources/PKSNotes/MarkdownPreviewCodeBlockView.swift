import AppKit
import Foundation
import SwiftUI
import MarkdownUI
import LeafspanShared

struct LeafspanCodeBlockView: View {
    let configuration: CodeBlockConfiguration
    let theme: NotesTheme
    let codePadding: CGFloat
    let codeCorner: CGFloat

    @Environment(\.notesLanguage) private var language
    @Environment(\.leafspanRichBlockExpand) private var expandRichBlock
    @State private var copied = false
    @State private var showingSource = false

    private var richKind: LeafspanRichBlockKind? {
        LeafspanRichBlockKind.detect(language: configuration.language)
    }

    private var languageLabel: String {
        if let richKind {
            return richKind == .mermaid ? "MERMAID" : "LATEX"
        }
        let raw = (configuration.language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "CODE" : raw.uppercased()
    }

    var body: some View {
        let isChinese = language.resolved == .simplifiedChinese

        Group {
            if richKind == .mermaid, LeafspanRichRenderAssets.directoryURL != nil {
                LeafspanDiagramSurface(
                    source: configuration.content,
                    theme: theme,
                    isChinese: isChinese
                )
            } else {
                standardCodeBlock(isChinese: isChinese)
            }
        }
    }

    private func standardCodeBlock(isChinese: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(languageLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.ink.opacity(0.52))
                Spacer(minLength: 8)

                if richKind == .math, LeafspanRichRenderAssets.directoryURL != nil {
                    mathHeaderControls(isChinese: isChinese)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(configuration.content, forType: .string)
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 10.5, weight: .regular))
                        Text(copied
                             ? (isChinese ? "已复制" : "Copied")
                             : (isChinese ? "复制" : "Copy"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? theme.chromeAccent : theme.ink.opacity(0.62))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.ink.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(theme.ink.opacity(0.032))

            Rectangle()
                .fill(theme.ink.opacity(0.07))
                .frame(height: 0.5)

            if richKind == .math,
               !showingSource,
               LeafspanRichRenderAssets.directoryURL != nil {
                LeafspanRichWebBlockView(
                    kind: .math,
                    source: configuration.content,
                    theme: theme
                )
            } else {
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .relativeLineSpacing(.em(0.24))
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(theme.codeBlockScale))
                        }
                        .padding(codePadding)
                }
            }
        }
        .background(theme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: max(8, codeCorner), style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: max(8, codeCorner), style: .continuous)
                .strokeBorder(theme.ink.opacity(0.09), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func mathHeaderControls(isChinese: Bool) -> some View {
        if !showingSource {
            Button {
                expandRichBlock(.math(source: configuration.content))
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.ink.opacity(0.65))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(theme.ink.opacity(0.05), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(isChinese ? "在内容区展开公式" : "Expand formula")
            .accessibilityLabel(isChinese ? "在内容区展开公式" : "Expand formula")
            .accessibilityIdentifier("leafspan.math.expand")
        }

        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                showingSource.toggle()
            }
        } label: {
            Text(showingSource
                 ? (isChinese ? "公式" : "Math")
                 : (isChinese ? "源码" : "Source"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.ink.opacity(0.65))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(theme.ink.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
