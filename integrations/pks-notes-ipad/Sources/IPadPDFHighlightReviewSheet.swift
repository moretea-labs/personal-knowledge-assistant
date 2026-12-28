import SwiftUI
import LeafspanShared

typealias IPadPDFHighlightReviewCardContent = LeafspanPDFHighlightReviewCardContent

struct IPadPDFHighlightReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let entries: [LeafspanPDFHighlightDigestEntry]
    let theme: IPadActiveTheme
    @Binding var session: LeafspanPDFHighlightReviewSession
    let onJumpToPage: (Int) -> Void

    init(
        title: String,
        entries: [LeafspanPDFHighlightDigestEntry],
        theme: IPadActiveTheme,
        session: Binding<LeafspanPDFHighlightReviewSession>,
        onJumpToPage: @escaping (Int) -> Void
    ) {
        self.title = title
        self.entries = entries
        self.theme = theme
        self._session = session
        self.onJumpToPage = onJumpToPage
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                progressHeader

                if session.isComplete {
                    completionView
                } else if let card = session.currentCard {
                    let cardContent = IPadPDFHighlightReviewCardContent(entry: card)
                    flashcardView(for: card, content: cardContent)
                    actionBar(for: card)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas)
            .navigationTitle(String(localized: "Study Review"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !session.isComplete && (session.reviewedCount > 0 || session.requeuedCount > 0) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(String(localized: "Restart")) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                session.restart()
                            }
                        }
                        .accessibilityIdentifier("leafspan.pdf.review.toolbarRestart")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) { dismiss() }
                        .accessibilityIdentifier("leafspan.pdf.review.done")
                }
            }
        }
        .onAppear {
            session.reconciled(with: entries)
        }
        .onChange(of: entries) { _, nextEntries in
            session.reconciled(with: nextEntries)
        }
    }

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondaryInk)
                    .lineLimit(1)
                Spacer()
                Text("\(session.reviewedCount) / \(session.totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.mutedInk)
            }
            ProgressView(value: session.progressFraction)
                .tint(theme.accent)
        }
    }

    private func flashcardView(
        for card: LeafspanPDFHighlightDigestEntry,
        content: IPadPDFHighlightReviewCardContent
    ) -> some View {
        Button {
            guard content.canRevealNote else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                session.toggleReveal()
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text(String(format: String(localized: "Page %d"), card.pageNumber))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.selectionFill, in: Capsule())
                        .foregroundStyle(theme.accent)
                    if content.isNoteOnly {
                        Text(String(localized: "Note"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryInk)
                    }
                    Spacer()
                    if content.canRevealNote {
                        Text(session.isRevealed ? String(localized: "Tap to hide note") : String(localized: "Tap to reveal note"))
                            .font(.caption2)
                            .foregroundStyle(theme.mutedInk)
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(content.primaryText)
                            .font(.body)
                            .foregroundStyle(theme.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if session.isRevealed, let note = content.revealedNoteText {
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(localized: "Note"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                                Text(note)
                                    .font(.subheadline)
                                    .foregroundStyle(theme.secondaryInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityIdentifier("leafspan.pdf.review.card")
    }

    private func actionBar(for card: LeafspanPDFHighlightDigestEntry) -> some View {
        HStack(spacing: 12) {
            Button {
                let page = card.pageNumber
                dismiss()
                onJumpToPage(page)
            } label: {
                Label(String(localized: "Jump"), systemImage: "arrow.up.right.square")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("j", modifiers: [])
            .accessibilityIdentifier("leafspan.pdf.review.jump")

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.markAgain()
                }
            } label: {
                Text(String(localized: "Again"))
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 72)
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("1", modifiers: [])
            .accessibilityIdentifier("leafspan.pdf.review.again")

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    session.markGotIt()
                }
            } label: {
                Text(String(localized: "Got It"))
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 72)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.accent)
            .keyboardShortcut("2", modifiers: [])
            .accessibilityIdentifier("leafspan.pdf.review.gotIt")
        }
    }

    private var completionView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(theme.accent)
            Text(String(localized: "Review Complete"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.ink)
            Text(
                String(
                    format: String(localized: "Reviewed %lld items (%lld repeated)."),
                    Int64(session.reviewedCount),
                    Int64(session.requeuedCount)
                )
            )
                .font(.subheadline)
                .foregroundStyle(theme.secondaryInk)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(String(localized: "Review Again")) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        session.restart()
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("leafspan.pdf.review.restart")

                Button(String(localized: "Done")) {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.accent)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
