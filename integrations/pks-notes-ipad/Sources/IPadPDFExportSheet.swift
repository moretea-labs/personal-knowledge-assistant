import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

struct IPadPDFExportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let document: PDFDocument
    let pdfURL: URL
    let currentPage: Int
    let theme: IPadActiveTheme
    let onStatus: (String) -> Void

    @State private var mode: IPadPDFExportMode = .flattened
    @State private var scope: IPadPDFExportPageScope = .allPages
    @State private var customRangeText: String = ""
    @State private var includeAnnotations = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var shareRequest: IPadShareRequest?

    private var baseName: String {
        pdfURL.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(String(localized: "Format"), selection: $mode) {
                        ForEach(IPadPDFExportMode.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .accessibilityIdentifier("leafspan.pdf.export.mode")

                    Text(mode.subtitle)
                        .font(.footnote)
                        .foregroundStyle(theme.mutedInk)

                    Toggle(String(localized: "Include Annotations"), isOn: $includeAnnotations)
                        .accessibilityIdentifier("leafspan.pdf.export.includeAnnotations")
                } header: {
                    Text(String(localized: "Export Format"))
                }

                Section {
                    Picker(String(localized: "Pages"), selection: $scope) {
                        ForEach(IPadPDFExportPageScope.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .accessibilityIdentifier("leafspan.pdf.export.scope")

                    if scope == .currentPage {
                        LabeledContent(String(localized: "Selected Page")) {
                            Text("\(min(max(1, currentPage), max(1, document.pageCount))) / \(max(1, document.pageCount))")
                                .foregroundStyle(theme.mutedInk)
                        }
                    } else if scope == .customRange {
                        TextField(
                            String(localized: "e.g. 1-3, 5 or 2"),
                            text: $customRangeText
                        )
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: customRangeText) { _, _ in
                            errorMessage = nil
                        }
                        .accessibilityIdentifier("leafspan.pdf.export.range")
                    }
                } header: {
                    Text(String(localized: "Page Range"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        runExportAndShare()
                    } label: {
                        HStack {
                            Label(String(localized: "Export & Share PDF"), systemImage: "square.and.arrow.up")
                            if isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.pdf.export.shareButton")

                    Button {
                        runPrint()
                    } label: {
                        Label(String(localized: "Print with AirPrint"), systemImage: "printer")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.pdf.export.printButton")
                }
            }
            .navigationTitle(String(localized: "Export & Print"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.pdf.export.done")
                }
            }
            .sheet(item: $shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onAppear {
                if customRangeText.isEmpty {
                    let clamped = min(max(1, currentPage), max(1, document.pageCount))
                    customRangeText = "\(clamped)"
                }
            }
        }
    }

    private func buildExportURL() async throws -> URL {
        // Snapshot the document bytes on the main actor so the detached export worker
        // never reads a live PDFDocument concurrently mutated by the viewer.
        guard let snapshotData = document.dataRepresentation() else {
            throw IPadPDFExportError.invalidDocument
        }
        let name = baseName
        let selectedMode = mode
        let selectedScope = scope
        let page = currentPage
        let range = customRangeText
        let annotationsIncluded = includeAnnotations
        return try await Task.detached(priority: .userInitiated) {
            guard let snapshotDocument = PDFDocument(data: snapshotData) else {
                throw IPadPDFExportError.invalidDocument
            }
            return try IPadPDFExportService.exportPDF(
                document: snapshotDocument,
                baseName: name,
                mode: selectedMode,
                scope: selectedScope,
                currentPage: page,
                customRangeText: range,
                includeAnnotations: annotationsIncluded
            )
        }.value
    }

    private func runExportAndShare() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                let outputURL = try await buildExportURL()
                isWorking = false
                shareRequest = IPadShareRequest(items: [outputURL])
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func runPrint() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                let outputURL = try await buildExportURL()
                isWorking = false
                let presented = IPadPDFExportService.presentPrint(
                    url: outputURL,
                    jobName: baseName
                ) { completed, error in
                    if let error {
                        onStatus(error.localizedDescription)
                    } else if completed {
                        onStatus(String(localized: "Print job sent."))
                    }
                }
                if !presented {
                    errorMessage = String(localized: "Printing is unavailable on this device.")
                }
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct IPadHandwrittenPDFExportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let descriptor: LeafspanInkDocumentDescriptor
    let baseName: String
    let currentPageIndex: Int
    let currentDrawingPayload: Data
    let store: LeafspanInkPackageStore
    let theme: IPadActiveTheme
    let onStatus: (String) -> Void

    @State private var scope: IPadPDFExportPageScope = .allPages
    @State private var customRangeText: String = ""
    @State private var includePaperTemplate = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var shareRequest: IPadShareRequest?

    private var pageCount: Int {
        max(1, descriptor.pages.count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(String(localized: "Paper Template"), isOn: $includePaperTemplate)
                        .accessibilityIdentifier("leafspan.handwritten.export.includePaper")
                } header: {
                    Text(String(localized: "Export Format"))
                }

                Section {
                    Picker(String(localized: "Pages"), selection: $scope) {
                        ForEach(IPadPDFExportPageScope.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .accessibilityIdentifier("leafspan.handwritten.export.scope")

                    if scope == .currentPage {
                        LabeledContent(String(localized: "Selected Page")) {
                            Text("\(min(max(1, currentPageIndex + 1), pageCount)) / \(pageCount)")
                                .foregroundStyle(theme.mutedInk)
                        }
                    } else if scope == .customRange {
                        TextField(
                            String(localized: "e.g. 1-3, 5 or 2"),
                            text: $customRangeText
                        )
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: customRangeText) { _, _ in
                            errorMessage = nil
                        }
                        .accessibilityIdentifier("leafspan.handwritten.export.range")
                    }
                } header: {
                    Text(String(localized: "Page Range"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        runExportAndShare()
                    } label: {
                        HStack {
                            Label(String(localized: "Export & Share PDF"), systemImage: "square.and.arrow.up")
                            if isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.handwritten.export.shareButton")

                    Button {
                        runPrint()
                    } label: {
                        Label(String(localized: "Print with AirPrint"), systemImage: "printer")
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("leafspan.handwritten.export.printButton")
                }
            }
            .navigationTitle(String(localized: "Export & Print"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.handwritten.export.done")
                }
            }
            .sheet(item: $shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onAppear {
                if customRangeText.isEmpty {
                    let clamped = min(max(1, currentPageIndex + 1), pageCount)
                    customRangeText = "\(clamped)"
                }
            }
        }
    }

    private func buildExportURL() async throws -> URL {
        let selectedScope = scope
        let currentPage = currentPageIndex + 1
        let range = customRangeText
        let includePaper = includePaperTemplate
        let name = baseName
        let snapshot = descriptor
        let currentIdx = currentPageIndex
        let currentPayload = currentDrawingPayload
        let packageStore = store

        let selectedIndices = try IPadPDFExportService.resolvePageIndices(
            scope: selectedScope,
            currentPage: currentPage,
            customRangeText: range,
            pageCount: snapshot.pages.count
        )
        let bgColor = IPadPDFExportService.HandwrittenPageColor(
            uiColor: UIColor(snapshot.paperColorStyle.canvasColor(for: theme))
        )
        let patColor = IPadPDFExportService.HandwrittenPageColor(
            uiColor: UIColor(snapshot.paperColorStyle.patternColor(for: theme))
        )

        let customBackgroundPDFData: Data?
        if includePaper && snapshot.customPaperTemplateName != nil {
            customBackgroundPDFData = try? await packageStore.loadBackgroundTemplatePDF()
        } else {
            customBackgroundPDFData = nil
        }

        var inputs: [IPadPDFExportService.HandwrittenPageInput] = []
        inputs.reserveCapacity(selectedIndices.count)
        for idx in selectedIndices {
            let page = snapshot.pages[idx]
            let payload: Data
            if idx == currentIdx {
                payload = currentPayload
            } else if let layer = snapshot.layers.first(where: { $0.pageID == page.id }) {
                payload = (try? await packageStore.loadPayload(for: layer)) ?? Data()
            } else {
                payload = Data()
            }
            let size = CGSize(
                width: page.coordinateSpace.canvasSize.width,
                height: page.coordinateSpace.canvasSize.height
            )
            inputs.append(
                IPadPDFExportService.HandwrittenPageInput(
                    size: size,
                    template: page.paperTemplate ?? snapshot.paperTemplate,
                    backgroundColor: bgColor,
                    patternColor: patColor,
                    drawingPayload: payload,
                    nodes: snapshot.nodes.filter { $0.pageID == page.id },
                    connectors: snapshot.connectors.filter { $0.pageID == page.id },
                    customBackgroundPDFData: customBackgroundPDFData
                )
            )
        }

        let exportInputs = inputs
        return try await Task.detached(priority: .userInitiated) {
            try IPadPDFExportService.exportNotebookPDF(
                pages: exportInputs,
                baseName: name,
                scope: .allPages,
                currentPage: 1,
                includePaperTemplate: includePaper
            )
        }.value
    }

    private func runExportAndShare() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                let outputURL = try await buildExportURL()
                isWorking = false
                shareRequest = IPadShareRequest(items: [outputURL])
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func runPrint() {
        errorMessage = nil
        isWorking = true
        Task {
            do {
                let outputURL = try await buildExportURL()
                isWorking = false
                let presented = IPadPDFExportService.presentPrint(
                    url: outputURL,
                    jobName: baseName
                ) { completed, error in
                    if let error {
                        onStatus(error.localizedDescription)
                    } else if completed {
                        onStatus(String(localized: "Print job sent."))
                    }
                }
                if !presented {
                    errorMessage = String(localized: "Printing is unavailable on this device.")
                }
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
