import AppKit
import LeafspanShared
import SwiftUI

/// Compact inline action buttons for macOS Live Editor rich-block headers:
/// Collapse/Expand toggle, Copy Source (with timed checkmark confirmation), and Duplicate Block.
struct MacLiveRichBlockActionButtons: View {
    let rawSource: String
    let isEditingSource: Bool
    @Binding var isCollapsed: Bool
    let theme: NotesTheme
    let language: AppLanguage
    let onDuplicate: (() -> Void)?

    @State private var didCopySource: Bool = false
    @State private var copyFeedbackToken: Int = 0

    var body: some View {
        HStack(spacing: 5) {
            if !isEditingSource {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rawSource, forType: .string)
                    didCopySource = true
                    copyFeedbackToken &+= 1
                } label: {
                    Image(systemName: didCopySource ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(didCopySource ? theme.linkColor : theme.ink.opacity(0.65))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .help(didCopySource ? MacLiveRichBlockCopy.copied(language) : MacLiveRichBlockCopy.copySource(language))
                .accessibilityLabel(didCopySource ? MacLiveRichBlockCopy.copied(language) : MacLiveRichBlockCopy.copySource(language))
                .accessibilityIdentifier("leafspan.liveRichBlock.copy")

                if let onDuplicate {
                    Button {
                        onDuplicate()
                    } label: {
                        Image(systemName: "plus.square.on.square")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.ink.opacity(0.65))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.9)))
                    }
                    .buttonStyle(.plain)
                    .help(MacLiveRichBlockCopy.duplicateBlock(language))
                    .accessibilityLabel(MacLiveRichBlockCopy.duplicateBlock(language))
                    .accessibilityIdentifier("leafspan.liveRichBlock.duplicate")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.ink.opacity(0.65))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(theme.codeBackground.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? MacLiveRichBlockCopy.expandBlock(language) : MacLiveRichBlockCopy.collapseBlock(language))
                .accessibilityLabel(isCollapsed ? MacLiveRichBlockCopy.expandBlock(language) : MacLiveRichBlockCopy.collapseBlock(language))
                .accessibilityIdentifier("leafspan.liveRichBlock.collapse")
            }
        }
        .task(id: copyFeedbackToken) {
            guard copyFeedbackToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            didCopySource = false
        }
    }
}
