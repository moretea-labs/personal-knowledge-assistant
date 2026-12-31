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
    @StateObject private var controller = IPadPDFExportSheetController()

    private var documentTitle: String {
        document.url.deletingPathExtension().lastPathComponent
    }

    private var isProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            document.url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if isProtectionActive {
                    IPadLockedNoteGateView(document: document)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Form {
                        Section {
                            Picker(String(localized: "Format"), selection: $format) {
                                ForEach(IPadMarkdownExportFormat.allCases) { item in
                                    Text(item.title).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            .onChange(of: format) { _, _ in
                                controller.clearError()
                            }
                            .accessibilityIdentifier("leafspan.markdown.export.format")

                            Text(format.subtitle)
                                .font(.footnote)
                                .foregroundStyle(theme.mutedInk)

                            Toggle(String(localized: "Dark Appearance"), isOn: $useDarkAppearance)
                                .onChange(of: useDarkAppearance) { _, _ in
                                    controller.clearError()
                                }
                                .accessibilityIdentifier("leafspan.markdown.export.darkAppearance")
                        } header: {
                            Text(String(localized: "Export Format"))
                        }

                        if let errorMessage = controller.errorMessage {
                            Section {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                            }
                        } else if let statusMessage = controller.statusMessage {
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
                                    if controller.isWorking {
                                        Spacer()
                                        ProgressView()
                                    }
                                }
                            }
                            .disabled(controller.isWorking)
                            .accessibilityIdentifier("leafspan.markdown.export.shareButton")

                            Button {
                                runPrint()
                            } label: {
                                Label(String(localized: "Print with AirPrint"), systemImage: "printer")
                            }
                            .disabled(controller.isWorking)
                            .accessibilityIdentifier("leafspan.markdown.export.printButton")
                        }
                    }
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
            .sheet(item: $controller.shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                if isProtectionActive {
                    controller.cancelActiveWork()
                    dismiss()
                }
            }
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    controller.cancelActiveWork()
                    dismiss()
                }
            }
            .onDisappear {
                controller.cancelActiveWork()
            }
        }
    }

    private func buildExportURL(for selectedFormat: IPadMarkdownExportFormat) async throws -> URL {
        let targetDocument = document
        let sourceURL = targetDocument.url
        guard !isProtectionActive else {
            throw CancellationError()
        }
        let isDark = useDarkAppearance
        let activeCommunityTheme = communityTheme ?? theme.sharedExportTheme()
        let title = documentTitle
        let markdown = try await IPadMarkdownExportService.loadFreshMarkdownForExport(document: targetDocument)
        try Task.checkCancellation()
        guard !isProtectionActive else {
            throw CancellationError()
        }
        switch selectedFormat {
        case .html:
            return try await Task.detached(priority: .userInitiated) {
                try IPadMarkdownExportService.exportHTML(
                    markdown: markdown,
                    title: title,
                    sourceURL: sourceURL,
                    theme: activeCommunityTheme,
                    isDark: isDark
                )
            }.value
        case .pdf:
            return try await IPadMarkdownExportService.shared.exportPDF(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: activeCommunityTheme,
                isDark: isDark
            )
        case .png:
            return try await IPadMarkdownExportService.shared.exportLongImagePNG(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: activeCommunityTheme,
                isDark: isDark
            )
        }
    }

    private func runExportAndShare() {
        let selectedFormat = format
        controller.runShare(
            isProtected: { isProtectionActive },
            onProtected: { dismiss() },
            export: { try await buildExportURL(for: selectedFormat) }
        )
    }

    private func runPrint() {
        let title = documentTitle
        controller.runPrint(
            jobName: title,
            isProtected: { isProtectionActive },
            onProtected: { dismiss() },
            export: { try await buildExportURL(for: .pdf) }
        )
    }
}
