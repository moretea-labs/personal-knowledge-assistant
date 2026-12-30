import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

@MainActor
final class IPadPDFExportSheetController: ObservableObject {
    @Published private(set) var isWorking = false
    @Published private(set) var statusMessage: String?
    @Published var errorMessage: String?
    @Published var shareRequest: IPadShareRequest?

    private var activeTask: Task<Void, Never>?
    private var activeGeneration: UInt64 = 0

    func clearError() {
        errorMessage = nil
    }

    func cancelActiveWork() {
        activeGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        isWorking = false
    }

    func runShare(
        isProtected: @escaping @MainActor () -> Bool,
        onProtected: @escaping @MainActor () -> Void,
        export: @escaping @MainActor () async throws -> URL
    ) {
        startExport(isProtected: isProtected, onProtected: onProtected, export: export) { [weak self] outputURL in
            self?.shareRequest = IPadShareRequest(items: [outputURL])
        }
    }

    func runPrint(
        jobName: String,
        isProtected: @escaping @MainActor () -> Bool,
        onProtected: @escaping @MainActor () -> Void,
        export: @escaping @MainActor () async throws -> URL,
        presentPrint: @escaping @MainActor (URL, String, @escaping (Bool, Error?) -> Void) -> Bool = {
            IPadPDFExportService.presentPrint(url: $0, jobName: $1, completion: $2)
        },
        onStatus: ((String) -> Void)? = nil
    ) {
        startExport(isProtected: isProtected, onProtected: onProtected, export: export) { [weak self] outputURL in
            guard let self else { return }
            let presented = presentPrint(outputURL, jobName) { [weak self] completed, error in
                let apply = {
                    guard let self else { return }
                    if let error {
                        self.errorMessage = error.localizedDescription
                        onStatus?(error.localizedDescription)
                    } else if completed {
                        let message = String(localized: "Print job sent.")
                        self.statusMessage = message
                        onStatus?(message)
                    }
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated(apply)
                } else {
                    Task { @MainActor in apply() }
                }
            }
            if !presented {
                self.errorMessage = String(localized: "Printing is unavailable on this device.")
            }
        }
    }

    private func startExport(
        isProtected: @escaping @MainActor () -> Bool,
        onProtected: @escaping @MainActor () -> Void,
        export: @escaping @MainActor () async throws -> URL,
        onReady: @escaping @MainActor (URL) -> Void
    ) {
        cancelActiveWork()
        errorMessage = nil
        statusMessage = nil
        guard !isProtected() else {
            onProtected()
            return
        }
        isWorking = true
        let generation = activeGeneration

        activeTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.activeGeneration == generation {
                    self.isWorking = false
                    self.activeTask = nil
                }
            }
            do {
                let outputURL = try await export()
                guard !Task.isCancelled, let self, self.activeGeneration == generation else { return }
                guard !isProtected() else {
                    onProtected()
                    return
                }
                self.isWorking = false
                onReady(outputURL)
            } catch is CancellationError {
                if let self, self.activeGeneration == generation, isProtected() {
                    onProtected()
                }
                return
            } catch {
                guard !Task.isCancelled, let self, self.activeGeneration == generation else { return }
                guard !isProtected() else {
                    onProtected()
                    return
                }
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

private struct IPadPDFExportPageRangeSection: View {
    @Binding var scope: IPadPDFExportPageScope
    @Binding var customRangeText: String
    let currentPage: Int
    let pageCount: Int
    let theme: IPadActiveTheme
    let accessibilityPrefix: String
    let onClearError: () -> Void

    var body: some View {
        Section {
            Picker(String(localized: "Pages"), selection: $scope) {
                ForEach(IPadPDFExportPageScope.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .accessibilityIdentifier("\(accessibilityPrefix).scope")

            if scope == .currentPage {
                LabeledContent(String(localized: "Selected Page")) {
                    Text("\(min(max(1, currentPage), max(1, pageCount))) / \(max(1, pageCount))")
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
                    onClearError()
                }
                .accessibilityIdentifier("\(accessibilityPrefix).range")
            }
        } header: {
            Text(String(localized: "Page Range"))
        }
    }
}

private struct IPadPDFExportActionsAndFeedbackSections: View {
    let errorMessage: String?
    let statusMessage: String?
    let isWorking: Bool
    let theme: IPadActiveTheme
    let accessibilityPrefix: String
    let onShare: () -> Void
    let onPrint: () -> Void

    var body: some View {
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
            Button(action: onShare) {
                HStack {
                    Label(String(localized: "Export & Share PDF"), systemImage: "square.and.arrow.up")
                    if isWorking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isWorking)
            .accessibilityIdentifier("\(accessibilityPrefix).shareButton")

            Button(action: onPrint) {
                Label(String(localized: "Print with AirPrint"), systemImage: "printer")
            }
            .disabled(isWorking)
            .accessibilityIdentifier("\(accessibilityPrefix).printButton")
        }
    }
}

struct IPadPDFExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: IPadAppLockController

    let document: PDFDocument
    let pdfURL: URL
    let currentPage: Int
    let theme: IPadActiveTheme
    let onStatus: (String) -> Void

    @State private var mode: IPadPDFExportMode = .flattened
    @State private var scope: IPadPDFExportPageScope = .allPages
    @State private var customRangeText: String = ""
    @State private var includeAnnotations = true
    @StateObject private var controller = IPadPDFExportSheetController()

    private var baseName: String {
        pdfURL.deletingPathExtension().lastPathComponent
    }

    private var isProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            pdfURL,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if isProtectionActive {
                    IPadLockedNoteGateView(document: LeafspanDocument(url: pdfURL, kind: .pdf))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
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

                        IPadPDFExportPageRangeSection(
                            scope: $scope,
                            customRangeText: $customRangeText,
                            currentPage: currentPage,
                            pageCount: document.pageCount,
                            theme: theme,
                            accessibilityPrefix: "leafspan.pdf.export",
                            onClearError: { controller.clearError() }
                        )

                        IPadPDFExportActionsAndFeedbackSections(
                            errorMessage: controller.errorMessage,
                            statusMessage: controller.statusMessage,
                            isWorking: controller.isWorking,
                            theme: theme,
                            accessibilityPrefix: "leafspan.pdf.export",
                            onShare: {
                                controller.runShare(
                                    isProtected: { isProtectionActive },
                                    onProtected: { dismiss() },
                                    export: { try await buildExportURL() }
                                )
                            },
                            onPrint: {
                                controller.runPrint(
                                    jobName: baseName,
                                    isProtected: { isProtectionActive },
                                    onProtected: { dismiss() },
                                    export: { try await buildExportURL() },
                                    onStatus: onStatus
                                )
                            }
                        )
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
                    .accessibilityIdentifier("leafspan.pdf.export.done")
                }
            }
            .sheet(item: $controller.shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onAppear {
                if customRangeText.isEmpty {
                    let clamped = min(max(1, currentPage), max(1, document.pageCount))
                    customRangeText = "\(clamped)"
                }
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

    private func buildExportURL() async throws -> URL {
        guard !isProtectionActive else {
            throw CancellationError()
        }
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
            try Task.checkCancellation()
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
}

enum IPadHandwrittenPDFExportLoader {
    static func exportPDF(
        descriptor snapshot: LeafspanInkDocumentDescriptor,
        noteURL: URL,
        baseName: String,
        scope: IPadPDFExportPageScope,
        currentPageIndex: Int,
        customRangeText: String,
        includePaperTemplate: Bool,
        currentDrawingPayload: Data,
        backgroundColor: IPadPDFExportService.HandwrittenPageColor,
        patternColor: IPadPDFExportService.HandwrittenPageColor,
        store: LeafspanInkPackageStore,
        outputDirectory: URL? = nil,
        canExport: @MainActor () -> Bool = { true },
        flushPendingEdits: @MainActor (LeafspanDocument) async -> Void = {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: $0)
        }
    ) async throws -> URL {
        guard await canExport() else { throw CancellationError() }
        let targetDoc = LeafspanDocument(url: noteURL, kind: .handwritten)
        await flushPendingEdits(targetDoc)
        try Task.checkCancellation()
        guard await canExport() else { throw CancellationError() }

        let activeDescriptor = try await loadActiveDescriptor(store: store, fallback: snapshot)
        let selectedIndices = try IPadPDFExportService.resolvePageIndices(
            scope: scope,
            currentPage: currentPageIndex + 1,
            customRangeText: customRangeText,
            pageCount: activeDescriptor.pages.count
        )
        let customBackgroundPDFData = try await loadCustomBackgroundPDF(
            includePaperTemplate: includePaperTemplate,
            descriptor: activeDescriptor,
            store: store
        )
        let exportInputs = try await buildPageInputs(
            selectedIndices: selectedIndices,
            activeDescriptor: activeDescriptor,
            snapshot: snapshot,
            currentPageIndex: currentPageIndex,
            currentDrawingPayload: currentDrawingPayload,
            backgroundColor: backgroundColor,
            patternColor: patternColor,
            customBackgroundPDFData: customBackgroundPDFData,
            store: store
        )
        try Task.checkCancellation()
        guard await canExport() else { throw CancellationError() }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try IPadPDFExportService.exportNotebookPDF(
                pages: exportInputs,
                baseName: baseName,
                scope: .allPages,
                currentPage: 1,
                includePaperTemplate: includePaperTemplate,
                outputDirectory: outputDirectory
            )
        }.value
    }

    private static func loadActiveDescriptor(
        store: LeafspanInkPackageStore,
        fallback: LeafspanInkDocumentDescriptor
    ) async throws -> LeafspanInkDocumentDescriptor {
        do {
            return try await store.loadDocument() ?? fallback
        } catch let failure as LeafspanInkPackageStore.Failure where failure == .cloudPlaceholderEvicted {
            throw IPadPDFExportError.cloudUnavailable
        }
    }

    private static func loadCustomBackgroundPDF(
        includePaperTemplate: Bool,
        descriptor: LeafspanInkDocumentDescriptor,
        store: LeafspanInkPackageStore
    ) async throws -> Data? {
        guard includePaperTemplate && descriptor.customPaperTemplateName != nil else { return nil }
        do {
            return try await store.loadBackgroundTemplatePDF()
        } catch let failure as LeafspanInkPackageStore.Failure where failure == .cloudPlaceholderEvicted {
            throw IPadPDFExportError.cloudUnavailable
        } catch {
            return nil
        }
    }

    private static func buildPageInputs(
        selectedIndices: [Int],
        activeDescriptor: LeafspanInkDocumentDescriptor,
        snapshot: LeafspanInkDocumentDescriptor,
        currentPageIndex: Int,
        currentDrawingPayload: Data,
        backgroundColor: IPadPDFExportService.HandwrittenPageColor,
        patternColor: IPadPDFExportService.HandwrittenPageColor,
        customBackgroundPDFData: Data?,
        store: LeafspanInkPackageStore
    ) async throws -> [IPadPDFExportService.HandwrittenPageInput] {
        let currentPageID = snapshot.pages.indices.contains(currentPageIndex)
            ? snapshot.pages[currentPageIndex].id
            : nil
        var inputs: [IPadPDFExportService.HandwrittenPageInput] = []
        inputs.reserveCapacity(selectedIndices.count)
        for idx in selectedIndices {
            try Task.checkCancellation()
            let page = activeDescriptor.pages[idx]
            let payload: Data
            if idx == currentPageIndex && page.id == currentPageID && !currentDrawingPayload.isEmpty {
                payload = currentDrawingPayload
            } else if let layer = activeDescriptor.layers.first(where: { $0.pageID == page.id }) {
                do {
                    payload = try await store.loadPayload(for: layer) ?? Data()
                } catch let failure as LeafspanInkPackageStore.Failure where failure == .cloudPlaceholderEvicted {
                    throw IPadPDFExportError.cloudUnavailable
                }
            } else {
                payload = Data()
            }
            inputs.append(
                IPadPDFExportService.HandwrittenPageInput(
                    size: CGSize(
                        width: page.coordinateSpace.canvasSize.width,
                        height: page.coordinateSpace.canvasSize.height
                    ),
                    template: page.paperTemplate ?? activeDescriptor.paperTemplate,
                    backgroundColor: backgroundColor,
                    patternColor: patternColor,
                    drawingPayload: payload,
                    nodes: activeDescriptor.nodes.filter { $0.pageID == page.id },
                    connectors: activeDescriptor.connectors.filter { $0.pageID == page.id },
                    customBackgroundPDFData: customBackgroundPDFData
                )
            )
        }
        return inputs
    }
}

struct IPadHandwrittenPDFExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: IPadAppLockController

    let descriptor: LeafspanInkDocumentDescriptor
    let noteURL: URL
    let baseName: String
    let currentPageIndex: Int
    let currentDrawingPayload: Data
    let store: LeafspanInkPackageStore
    let theme: IPadActiveTheme
    let onStatus: (String) -> Void

    @State private var scope: IPadPDFExportPageScope = .allPages
    @State private var customRangeText: String = ""
    @State private var includePaperTemplate = true
    @StateObject private var controller = IPadPDFExportSheetController()

    private var pageCount: Int {
        max(1, descriptor.pages.count)
    }

    private var isProtectionActive: Bool {
        IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            noteURL,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if isProtectionActive {
                    IPadLockedNoteGateView(document: LeafspanDocument(url: noteURL, kind: .handwritten))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Form {
                        Section {
                            Toggle(String(localized: "Paper Template"), isOn: $includePaperTemplate)
                                .accessibilityIdentifier("leafspan.handwritten.export.includePaper")
                        } header: {
                            Text(String(localized: "Export Format"))
                        }

                        IPadPDFExportPageRangeSection(
                            scope: $scope,
                            customRangeText: $customRangeText,
                            currentPage: currentPageIndex + 1,
                            pageCount: pageCount,
                            theme: theme,
                            accessibilityPrefix: "leafspan.handwritten.export",
                            onClearError: { controller.clearError() }
                        )

                        IPadPDFExportActionsAndFeedbackSections(
                            errorMessage: controller.errorMessage,
                            statusMessage: controller.statusMessage,
                            isWorking: controller.isWorking,
                            theme: theme,
                            accessibilityPrefix: "leafspan.handwritten.export",
                            onShare: {
                                controller.runShare(
                                    isProtected: { isProtectionActive },
                                    onProtected: { dismiss() },
                                    export: { try await buildExportURL() }
                                )
                            },
                            onPrint: {
                                controller.runPrint(
                                    jobName: baseName,
                                    isProtected: { isProtectionActive },
                                    onProtected: { dismiss() },
                                    export: { try await buildExportURL() },
                                    onStatus: onStatus
                                )
                            }
                        )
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
                    .accessibilityIdentifier("leafspan.handwritten.export.done")
                }
            }
            .sheet(item: $controller.shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onAppear {
                if customRangeText.isEmpty {
                    let clamped = min(max(1, currentPageIndex + 1), pageCount)
                    customRangeText = "\(clamped)"
                }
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

    private func buildExportURL() async throws -> URL {
        guard !isProtectionActive else {
            throw CancellationError()
        }
        let bgColor = IPadPDFExportService.HandwrittenPageColor(
            uiColor: UIColor(descriptor.paperColorStyle.canvasColor(for: theme))
        )
        let patColor = IPadPDFExportService.HandwrittenPageColor(
            uiColor: UIColor(descriptor.paperColorStyle.patternColor(for: theme))
        )
        return try await IPadHandwrittenPDFExportLoader.exportPDF(
            descriptor: descriptor,
            noteURL: noteURL,
            baseName: baseName,
            scope: scope,
            currentPageIndex: currentPageIndex,
            customRangeText: customRangeText,
            includePaperTemplate: includePaperTemplate,
            currentDrawingPayload: currentDrawingPayload,
            backgroundColor: bgColor,
            patternColor: patColor,
            store: store,
            canExport: { !isProtectionActive }
        )
    }
}
