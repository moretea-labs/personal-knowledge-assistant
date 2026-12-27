import SwiftUI

struct LeafnoteCanvasNodeActionBar<PopoverContent: View>: View {
    let language: AppLanguage
    let hasAttachedArrows: Bool
    var pdfLinkPage: Int? = nil
    var onOpenPDFLink: (() -> Void)? = nil
    let isStylePopoverPresented: Binding<Bool>
    let onEditText: () -> Void
    let onAddNextStep: () -> Void
    let onDuplicate: () -> Void
    let onConnect: () -> Void
    let onDisconnect: () -> Void
    let onDelete: () -> Void
    @ViewBuilder let stylePopover: () -> PopoverContent

    var body: some View {
        HStack(spacing: 6) {
            if let pdfLinkPage, let onOpenPDFLink {
                Button(action: onOpenPDFLink) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.left.square")
                        Text("p.\(pdfLinkPage)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .help(language.text("Jump to PDF"))
                .accessibilityLabel(language.text("Jump to PDF"))
                .accessibilityIdentifier("leafspan.canvas.node.openPDFLink")
            }

            actionButton("pencil", label: "Edit text (Double-click)", id: "editText", action: onEditText)

            actionButton("paintpalette", label: "Shape & style", id: "style") {
                isStylePopoverPresented.wrappedValue.toggle()
            }
            .popover(isPresented: isStylePopoverPresented, arrowEdge: .top, content: stylePopover)

            actionButton("plus.circle", label: "Add connected next step (Tab)", id: "addNextStep", action: onAddNextStep)
            actionButton("plus.square.on.square", label: "Duplicate shape (⌘D)", id: "duplicate", action: onDuplicate)
            actionButton("arrow.right.circle", label: "Connect arrow to another shape", id: "connect", action: onConnect)

            if hasAttachedArrows {
                actionButton("link.badge.minus", label: "Disconnect arrows", id: "disconnect", action: onDisconnect)
            }

            Button(action: onDelete) {
                Image(systemName: "trash").foregroundStyle(.red)
            }
            .help(language.text("Delete shape (⌫)"))
            .accessibilityLabel(language.text("Delete shape (⌫)"))
            .accessibilityIdentifier("leafspan.canvas.node.delete")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    private func actionButton(
        _ systemName: String,
        label: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        let localized = language.text(label)
        return Button(action: action) {
            Image(systemName: systemName)
        }
        .help(localized)
        .accessibilityLabel(localized)
        .accessibilityIdentifier("leafspan.canvas.node.\(id)")
    }
}
