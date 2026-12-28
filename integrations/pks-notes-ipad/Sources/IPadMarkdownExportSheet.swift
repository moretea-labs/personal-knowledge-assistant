import LeafspanShared
import SwiftUI

struct IPadMarkdownExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: IPadAppLockController

    let document: LeafspanDocument
    let communityTheme: LeafspanCommunityTheme?
    let theme: IPadActiveTheme

    @State private var format: IPadMarkdownExportFormat = .pdf
    @State private var useDarkAppearance = false
    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var shareRequest: IPadShareRequest?
    @State private var activeTask: Task<Void, Never>?

    private var documentTitle: String {
        document.url.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "Format"), selection: $format) {
                        ForEach(IPadMarkdownExportFormat.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("leafspan.markdown.export.format")

                    Text(format.subtitle)
                        .font(.footnote)
                        .foregroundStyle(theme.mutedInk)

                    Toggle(String(localized: "Dark Appearance"), isOn: $useDarkAppearance)
                        .accessibilityIdentifier("leafspan.markdown.export.darkAppearance")
                } header: {
                    Text(String(localized: "Export Format"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } else if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(theme.mutedInk)
                    }
                }

                Section {
                    Button {
                        runExportAndShare()
                    } label: {
                        HStack {
                            Label(
                                format.shareActionTitle,
                                systemImage: "square.and.arrow.up"
                            )
                            if isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.markdown.export.shareButton")

                    Button {
                        runPrint()
                    } label: {
                        Label(String(localized: "Print with AirPrint"), systemImage: "printer")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.markdown.export.printButton")
                }
            }
            .navigationTitle(String(localized: "Export & Print"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.markdown.export.done")
                }
            }
            .sheet(item: $shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onDisappear {
                activeTask?.cancel()
                activeTask = nil
            }
        }
    }

    private nonisolated static func loadMarkdownText(from url: URL) throws -> String {
        let state = try IPadCoordinatedFileReader.loadMarkdown(from: url)
        return state.draft
    }

    private func runExportAndShare() {
        activeTask?.cancel()
        errorMessage = nil
        statusMessage = nil
        isWorking = true
        let selectedFormat = format
        let isDark = useDarkAppearance
        let activeCommunityTheme = communityTheme
        let sourceURL = document.url
        let title = documentTitle

        activeTask = Task {
            defer { activeTask = nil }
            do {
                let markdown = try await Task.detached(priority: .userInitiated) {
                    try Self.loadMarkdownText(from: sourceURL)
                }.value
                try Task.checkCancellation()
                let outputURL: URL
                switch selectedFormat {
                case .html:
                    outputURL = try await Task.detached(priority: .userInitiated) {
                        try IPadMarkdownExportService.exportHTML(
                            markdown: markdown,
                            title: title,
                            sourceURL: sourceURL,
                            theme: activeCommunityTheme,
                            isDark: isDark
                        )
                    }.value
                case .pdf:
                    outputURL = try await IPadMarkdownExportService.shared.exportPDF(
                        markdown: markdown,
                        title: title,
                        sourceURL: sourceURL,
                        theme: activeCommunityTheme,
                        isDark: isDark
                    )
                case .png:
                    outputURL = try await IPadMarkdownExportService.shared.exportLongImagePNG(
                        markdown: markdown,
                        title: title,
                        sourceURL: sourceURL,
                        theme: activeCommunityTheme,
                        isDark: isDark
                    )
                }
                guard !Task.isCancelled else { return }
                guard !appLock.isNoteContentProtected(sourceURL) else {
                    isWorking = false
                    dismiss()
                    return
                }
                isWorking = false
                shareRequest = IPadShareRequest(items: [outputURL])
            } catch is CancellationError {
                isWorking = false
            } catch {
                guard !Task.isCancelled else { return }
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func runPrint() {
        activeTask?.cancel()
        errorMessage = nil
        statusMessage = nil
        isWorking = true
        let isDark = useDarkAppearance
        let activeCommunityTheme = communityTheme
        let sourceURL = document.url
        let title = documentTitle

        activeTask = Task {
            defer { activeTask = nil }
            do {
                let markdown = try await Task.detached(priority: .userInitiated) {
                    try Self.loadMarkdownText(from: sourceURL)
                }.value
                try Task.checkCancellation()
                let outputURL = try await IPadMarkdownExportService.shared.exportPDF(
                    markdown: markdown,
                    title: title,
                    sourceURL: sourceURL,
                    theme: activeCommunityTheme,
                    isDark: isDark
                )
                guard !Task.isCancelled else { return }
                guard !appLock.isNoteContentProtected(sourceURL) else {
                    isWorking = false
                    dismiss()
                    return
                }
                isWorking = false
                let presented = IPadPDFExportService.presentPrint(
                    url: outputURL,
                    jobName: title
                ) { completed, error in
                    if let error {
                        errorMessage = error.localizedDescription
                    } else if completed {
                        statusMessage = String(localized: "Print job sent.")
                    }
                }
                if !presented {
                    errorMessage = String(localized: "Printing is unavailable on this device.")
                }
            } catch is CancellationError {
                isWorking = false
            } catch {
                guard !Task.isCancelled else { return }
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
