import AppKit
import LeafspanShared
import PDFKit
import SwiftUI

struct MacPDFExportSheet: View {
    let documentTitle: String
    let pageCount: Int
    let currentPage: Int
    let language: AppLanguage
    let onExport: (LeafspanPDFExportMode, LeafspanPDFExportPageScope, String, Bool) -> Void
    let onPrint: (LeafspanPDFExportPageScope, String, Bool) -> Void
    let onCancel: () -> Void

    @State private var mode: LeafspanPDFExportMode = .flattened
    @State private var scope: LeafspanPDFExportPageScope = .allPages
    @State private var customRangeText: String = ""
    @State private var includeAnnotations: Bool = true

    private var isCustomRangeValid: Bool {
        guard scope == .customRange else { return true }
        return LeafspanPDFExportEngine.parsePageIndices(customRangeText, pageCount: pageCount) != nil
    }

    private var modeSubtitle: String {
        switch mode {
        case .flattened: MacPDFExportCopy.flattenedSubtitle(language)
        case .editable: MacPDFExportCopy.editableSubtitle(language)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(MacPDFExportCopy.exportCenterTitle(language))
                    .font(.title3.weight(.semibold))
                Text(documentTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(MacPDFExportCopy.formatLabel(language))
                    .font(.subheadline.weight(.medium))
                Picker(MacPDFExportCopy.formatLabel(language), selection: $mode) {
                    Text(MacPDFExportCopy.flattenedTitle(language)).tag(LeafspanPDFExportMode.flattened)
                    Text(MacPDFExportCopy.editableTitle(language)).tag(LeafspanPDFExportMode.editable)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("pks-pdf-export-mode")

                Text(modeSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(MacPDFExportCopy.pageScopeLabel(language))
                    .font(.subheadline.weight(.medium))
                Picker(MacPDFExportCopy.pageScopeLabel(language), selection: $scope) {
                    Text(MacPDFExportCopy.allPagesTitle(language, pageCount: max(1, pageCount)))
                        .tag(LeafspanPDFExportPageScope.allPages)
                    Text(MacPDFExportCopy.currentPageTitle(language, currentPage: min(max(1, currentPage), max(1, pageCount))))
                        .tag(LeafspanPDFExportPageScope.currentPage)
                    Text(MacPDFExportCopy.customRangeTitle(language))
                        .tag(LeafspanPDFExportPageScope.customRange)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("pks-pdf-export-scope")

                if scope == .customRange {
                    TextField(MacPDFExportCopy.customRangePlaceholder(language), text: $customRangeText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("pks-pdf-export-range")

                    if !customRangeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isCustomRangeValid {
                        Text(MacPDFExportCopy.invalidRangeHint(language, pageCount: max(1, pageCount)))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Toggle(isOn: $includeAnnotations) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MacPDFExportCopy.includeAnnotationsTitle(language))
                        .font(.subheadline.weight(.medium))
                    Text(MacPDFExportCopy.includeAnnotationsHint(language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .accessibilityIdentifier("pks-pdf-export-include-annotations")

            Divider()

            HStack(spacing: 10) {
                Button(MacPDFExportCopy.printAction(language)) {
                    onPrint(scope, customRangeText, includeAnnotations)
                }
                .disabled(!isCustomRangeValid)
                .accessibilityIdentifier("pks-pdf-export-print")

                Spacer()

                Button(MacPDFExportCopy.cancelAction(language), role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pks-pdf-export-cancel")

                Button(MacPDFExportCopy.exportAction(language)) {
                    onExport(mode, scope, customRangeText, includeAnnotations)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isCustomRangeValid)
                .accessibilityIdentifier("pks-pdf-export-confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
        .accessibilityIdentifier("pks-pdf-export-sheet")
    }
}

struct PDFToolbarIconLabel: View {
    @State private var isHovered = false
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .modifier(LeafspanChromeIconLabel(
                hovered: isHovered,
                target: LeafspanRawTokens.Control.smallTarget,
                cornerRadius: LeafspanRawTokens.Radius.smallControl
            ))
            .onHover { isHovered = $0 }
    }
}

struct MacPDFExportToolbarButton: View {
    @State private var isHovered = false
    let language: AppLanguage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up")
                .modifier(LeafspanChromeIconLabel(
                    hovered: isHovered,
                    target: LeafspanRawTokens.Control.smallTarget,
                    cornerRadius: LeafspanRawTokens.Radius.smallControl
                ))
                .onHover { isHovered = $0 }
        }
        .buttonStyle(.plain)
        .help(MacPDFExportCopy.toolbarHelp(language))
        .accessibilityLabel(MacPDFExportCopy.exportCenterTitle(language))
        .accessibilityIdentifier("pks-pdf-export")
    }
}

struct MacPDFExportPresenter: ViewModifier {
    let url: URL
    let document: PDFDocument?
    let currentPageIndex: Int
    let isActive: Bool
    let isInKeyWindow: Bool
    let language: AppLanguage
    @Binding var isPresented: Bool
    @Binding var statusToast: String?

    private var documentTitle: String {
        url.deletingPathExtension().lastPathComponent
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.showPDFExportCenter)) { _ in
                guard isActive, isInKeyWindow, document != nil else { return }
                isPresented = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NotesMenuEvent.printPDF)) { _ in
                guard isActive, isInKeyWindow, let document else { return }
                triggerPrint(document: document, scope: .allPages, customRangeText: "", includeAnnotations: true)
            }
            .sheet(isPresented: $isPresented) {
                if let document {
                    MacPDFExportSheet(
                        documentTitle: documentTitle,
                        pageCount: document.pageCount,
                        currentPage: currentPageIndex + 1,
                        language: language,
                        onExport: { mode, scope, rangeText, includeAnnotations in
                            isPresented = false
                            MacPDFDocumentExporter.shared.exportPDF(
                                document: document,
                                baseName: documentTitle,
                                mode: mode,
                                scope: scope,
                                currentPage: currentPageIndex + 1,
                                customRangeText: rangeText,
                                includeAnnotations: includeAnnotations,
                                language: language,
                                onStart: {
                                    showToast(MacPDFExportCopy.exportingStatus(language))
                                }
                            ) { result in
                                switch result {
                                case .success(let outURL):
                                    showToast(MacPDFExportCopy.exportedStatus(filename: outURL.lastPathComponent, language: language))
                                case .failure(let error):
                                    if !(error is CancellationError) {
                                        showToast(MacPDFExportCopy.exportFailedStatus(
                                            message: MacPDFExportCopy.localizedError(error, language: language),
                                            language: language
                                        ))
                                    }
                                }
                            }
                        },
                        onPrint: { scope, rangeText, includeAnnotations in
                            isPresented = false
                            triggerPrint(
                                document: document,
                                scope: scope,
                                customRangeText: rangeText,
                                includeAnnotations: includeAnnotations
                            )
                        },
                        onCancel: {
                            isPresented = false
                        }
                    )
                }
            }
    }

    private func triggerPrint(
        document: PDFDocument,
        scope: LeafspanPDFExportPageScope,
        customRangeText: String,
        includeAnnotations: Bool
    ) {
        MacPDFDocumentExporter.shared.printPDF(
            document: document,
            baseName: documentTitle,
            scope: scope,
            currentPage: currentPageIndex + 1,
            customRangeText: customRangeText,
            includeAnnotations: includeAnnotations
        ) { result in
            if case .failure(let error) = result, !(error is CancellationError) {
                showToast(MacPDFExportCopy.printFailedStatus(
                    message: MacPDFExportCopy.localizedError(error, language: language),
                    language: language
                ))
            }
        }
    }

    private func showToast(_ message: String) {
        statusToast = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            if statusToast == message {
                statusToast = nil
            }
        }
    }
}
