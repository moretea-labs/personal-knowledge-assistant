import LeafspanShared
import PDFKit
import SwiftUI

struct IPadDocumentInfoView: View {
    let document: LeafspanDocument
    let workspaceRoot: URL?
    let onSelectBacklink: (LeafspanDocument) -> Void
    var onOpenBacklinkInSplit: ((LeafspanDocument) -> Void)? = nil

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appLock: IPadAppLockController

    @State private var backlinks: [LeafspanDocument] = []
    @State private var isLoadingBacklinks = true
    @State private var outlinks = LeafspanOutlinkScanResult()
    @State private var isLoadingOutlinks = true
    @Environment(\.openURL) private var openURL
    @State private var copiedPath = false
    @State private var showVersionHistory = false
    @State private var versionHistoryBanner: String?
    @State private var metadataReloadToken = 0
    @State private var sizeText = "—"
    @State private var modifiedText = "—"
    @State private var extraMetrics: [(label: String, value: String)] = []

    private var relativePath: String {
        IPadDocumentInfoMetadataLoader.relativePath(of: document.url, in: workspaceRoot)
    }

    private var isContentProtected: Bool {
        appLock.isNoteContentProtected(document.url)
    }

    var body: some View {
        Group {
            if isContentProtected {
                IPadLockedNoteGateView(document: document)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                infoContent
            }
        }
        .background(appearance.theme.canvas)
        .sheet(isPresented: $showVersionHistory) {
            if let root = workspaceRoot {
                IPadVersionHistorySheet(
                    document: document,
                    workspaceRoot: root,
                    onRestored: { message in
                        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, root) else { return }
                        versionHistoryBanner = message
                        metadataReloadToken &+= 1
                        workspace.refresh(selecting: workspace.selectedDocument?.url)
                    }
                )
                .environmentObject(workspace)
                .environmentObject(appearance)
                .environmentObject(appLock)
            }
        }
        .task(id: "\(document.id)#\(metadataReloadToken)#\(isContentProtected)") {
            guard IPadDocumentInfoProtectionPolicy.shouldLoadDetails(isContentProtected: isContentProtected) else {
                sizeText = "—"
                modifiedText = "—"
                extraMetrics = []
                backlinks = []
                outlinks = LeafspanOutlinkScanResult()
                isLoadingBacklinks = false
                isLoadingOutlinks = false
                showVersionHistory = false
                return
            }
            isLoadingBacklinks = true
            let expectedRoot = workspace.root?.standardizedFileURL
            let targetURL = document.url
            let targetKind = document.kind
            let meta = await IPadDocumentInfoMetadataLoader.loadMetadata(
                for: targetURL,
                kind: targetKind
            )
            guard !Task.isCancelled,
                  !isContentProtected,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
            sizeText = meta.0
            modifiedText = meta.1
            extraMetrics = meta.2
            isLoadingOutlinks = true
            async let loadedBacklinks = workspace.backlinks(for: document)
            async let loadedOutlinks = workspace.outlinks(for: document)
            let resolvedBacklinks = await loadedBacklinks
            let resolvedOutlinks = await loadedOutlinks
            guard !Task.isCancelled,
                  !isContentProtected,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
            backlinks = resolvedBacklinks
            outlinks = resolvedOutlinks
            isLoadingBacklinks = false
            isLoadingOutlinks = false
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
            metadataReloadToken &+= 1
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            if let root = workspaceRoot,
               !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, root) {
                showVersionHistory = false
                versionHistoryBanner = nil
            }
            metadataReloadToken &+= 1
        }
    }

    private var infoContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: document.kind.iPadSymbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                        .frame(width: 40, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(appearance.theme.surface)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.name)
                            .font(.headline)
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(2)
                        Text(relativePath)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .lineLimit(2)
                    }
                }

                VStack(spacing: 0) {
                    infoRow(label: String(localized: "Size"), value: sizeText)
                    Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                    infoRow(label: String(localized: "Modified"), value: modifiedText)
                    ForEach(Array(extraMetrics.enumerated()), id: \.offset) { _, metric in
                        Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                        infoRow(label: metric.label, value: metric.value)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(appearance.theme.surface)
                )

                Button {
                    platform.copyText(relativePath)
                    copiedPath = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.2))
                        copiedPath = false
                    }
                } label: {
                    Label(
                        copiedPath ? String(localized: "Copied") : String(localized: "Copy Path"),
                        systemImage: copiedPath ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("leafspan.docInfo.copyPath")

                if workspaceRoot != nil, document.kind.supportsVersionHistory {
                    Button {
                        showVersionHistory = true
                    } label: {
                        Label(
                            String(localized: "Version History"),
                            systemImage: "clock.arrow.circlepath"
                        )
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("leafspan.docInfo.versionHistory")
                }

                if let versionHistoryBanner {
                    Text(versionHistoryBanner)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.accent)
                }

                if document.kind == .markdown {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(String(localized: "Outgoing Links"))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(appearance.theme.secondaryInk)
                            Spacer()
                            if !isLoadingOutlinks {
                                Text("\(outlinks.documents.count + outlinks.webLinks.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                        }

                        if isLoadingOutlinks {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        } else if outlinks.isEmpty {
                            Text(String(localized: "No outgoing links in this note."))
                                .font(.footnote)
                                .foregroundStyle(appearance.theme.mutedInk)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(outlinks.documents) { linkDoc in
                                    HStack(spacing: 8) {
                                        Button {
                                            onSelectBacklink(linkDoc)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: linkDoc.kind.iPadSymbolName)
                                                    .font(.subheadline)
                                                    .foregroundStyle(linkDoc.kind.iPadTint(theme: appearance.theme))
                                                Text(linkDoc.name)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(appearance.theme.ink)
                                                    .lineLimit(1)
                                                Spacer(minLength: 0)
                                            }
                                            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("leafspan.docInfo.outlink.\(linkDoc.url.lastPathComponent)")

                                        if appLock.isNoteContentProtected(linkDoc.url) {
                                            Image(systemName: "lock.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                                .frame(
                                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                                )
                                                .accessibilityLabel(String(localized: "Locked"))
                                        } else if let onOpenBacklinkInSplit,
                                                  canOpenInSplit(linkDoc) {
                                            Button {
                                                onOpenBacklinkInSplit(linkDoc)
                                            } label: {
                                                Image(systemName: "rectangle.split.2x1")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(appearance.theme.secondaryInk)
                                                    .frame(
                                                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                                                    )
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(String(localized: "Open in Split View"))
                                            .accessibilityIdentifier("leafspan.docInfo.outlinkSplit.\(linkDoc.url.lastPathComponent)")
                                        }
                                    }
                                    .padding(.leading, 12)
                                    .padding(.trailing, 4)
                                    .padding(.vertical, 2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                }

                                ForEach(outlinks.webLinks) { webLink in
                                    Button {
                                        openURL(webLink.url)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "globe")
                                                .font(.subheadline)
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(webLink.label)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(appearance.theme.ink)
                                                    .lineLimit(1)
                                                Text(webLink.host)
                                                    .font(.caption2)
                                                    .foregroundStyle(appearance.theme.mutedInk)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: "arrow.up.right")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(appearance.theme.mutedInk)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(String(localized: "Backlinks"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        Spacer()
                        if !isLoadingBacklinks {
                            Text("\(backlinks.count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(appearance.theme.mutedInk)
                        }
                    }

                    if isLoadingBacklinks {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    } else if backlinks.isEmpty {
                        Text(String(localized: "No backlinks found in this workspace."))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(backlinks) { linkDoc in
                                HStack(spacing: 8) {
                                    Button {
                                        onSelectBacklink(linkDoc)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "arrow.turn.down.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                            Text(linkDoc.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(appearance.theme.ink)
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("leafspan.docInfo.backlink.\(linkDoc.url.lastPathComponent)")

                                    if appLock.isNoteContentProtected(linkDoc.url) {
                                        Image(systemName: "lock.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(appearance.theme.accent)
                                            .frame(
                                                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                            )
                                            .accessibilityLabel(String(localized: "Locked"))
                                    } else if let onOpenBacklinkInSplit,
                                              canOpenInSplit(linkDoc) {
                                        Button {
                                            onOpenBacklinkInSplit(linkDoc)
                                        } label: {
                                            Image(systemName: "rectangle.split.2x1")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                                .frame(
                                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                                )
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Open in Split View"))
                                        .accessibilityIdentifier("leafspan.docInfo.backlinkSplit.\(linkDoc.url.lastPathComponent)")
                                    }
                                }
                                .padding(.leading, 12)
                                .padding(.trailing, 4)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(appearance.theme.surface)
                                )
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func canOpenInSplit(_ target: LeafspanDocument) -> Bool {
        IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: target.url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        )
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(appearance.theme.ink)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct IPadCompanionDocumentPicker: View {
    enum KindFilter: String, CaseIterable, Identifiable {
        case all, notes, handwritten, pdfs
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: String(localized: "All Files")
            case .notes: String(localized: "Notes")
            case .handwritten: String(localized: "Handwritten")
            case .pdfs: String(localized: "PDFs")
            }
        }
    }

    let documents: [LeafspanDocument]
    let onSelect: (LeafspanDocument) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var query = ""
    @State private var selectedKind: KindFilter = .all
    @State private var visibleLimit = 30

    private var filtered: [LeafspanDocument] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return documents.filter { doc in
            switch selectedKind {
            case .all: break
            case .notes: guard doc.kind == .markdown else { return false }
            case .handwritten: guard doc.kind == .handwritten else { return false }
            case .pdfs: guard doc.kind == .pdf else { return false }
            }
            if q.isEmpty { return true }
            return doc.name.localizedCaseInsensitiveContains(q)
                || doc.url.lastPathComponent.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let allMatches = filtered
        let slice = allMatches.prefix(visibleLimit)
        let prefetchIdx = max(0, slice.count - 5)
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(KindFilter.allCases) { kind in
                            let isSelected = selectedKind == kind
                            Button {
                                selectedKind = kind
                                visibleLimit = 30
                            } label: {
                                Text(kind.title)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? appearance.theme.accent : appearance.theme.surface)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                List {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, doc in
                        Button {
                            onSelect(doc)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: doc.kind.iPadSymbolName)
                                    .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appearance.theme.ink)
                                    Text(doc.url.deletingLastPathComponent().lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(appearance.theme.mutedInk)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.companionPicker.item.\(doc.url.lastPathComponent)")
                        .listRowBackground(appearance.theme.canvas)
                        .onAppear {
                            if idx >= prefetchIdx && visibleLimit < allMatches.count {
                                visibleLimit = min(allMatches.count, visibleLimit + 30)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Choose Companion"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query)
            .onChange(of: query) { _, _ in
                visibleLimit = 30
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("leafspan.companionPicker.cancel")
                }
            }
        }
    }
}


enum IPadDocumentInfoProtectionPolicy {
    static func shouldLoadDetails(isContentProtected: Bool) -> Bool {
        !isContentProtected
    }
}

enum IPadDocumentInfoMetadataLoader {
    static func relativePath(of documentURL: URL, in workspaceRoot: URL?) -> String {
        guard let workspaceRoot else { return documentURL.lastPathComponent }
        let stdRoot = workspaceRoot.standardizedFileURL.path
        let stdDoc = documentURL.standardizedFileURL.path
        if let stripped = stripRootPrefix(stdRoot, from: stdDoc) {
            return stripped
        }
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalDoc = documentURL.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
        return stripRootPrefix(canonicalRoot, from: canonicalDoc) ?? documentURL.lastPathComponent
    }

    private static func stripRootPrefix(_ rootPath: String, from docPath: String) -> String? {
        let prefix = rootPath == "/" ? "/" : (rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        guard docPath.hasPrefix(prefix) else { return nil }
        let rel = String(docPath.dropFirst(prefix.count))
        return rel.isEmpty ? nil : rel
    }

    static func loadMetadata(
        for targetURL: URL,
        kind targetKind: LeafspanDocumentKind
    ) async -> (size: String, modified: String, metrics: [(String, String)]) {
        await Task.detached(priority: .utility) { () -> (String, String, [(String, String)]) in
            let target = targetURL.standardizedFileURL
            guard !isSymbolicLink(target) else {
                return ("—", "—", [])
            }

            let fm = FileManager.default
            let attrs = try? fm.attributesOfItem(atPath: target.path)
            let modified = (attrs?[.modificationDate] as? Date)
                .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—"

            guard !isEvictedOrDataless(target) else {
                return ("—", modified, [])
            }

            var totalBytes: Int64? = attrs?[.size] as? Int64
            if targetKind == .handwritten {
                let bundleSum = leafspanBundleByteSize(at: target)
                if bundleSum > 0 { totalBytes = bundleSum }
            }
            let size = totalBytes.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
            } ?? "—"

            let metrics: [(String, String)]
            switch targetKind {
            case .markdown:
                guard isRegularNonSymlinkFile(target) else {
                    metrics = []
                    break
                }
                metrics = markdownMetrics(at: target)
            case .handwritten:
                if let desc = await loadInkDescriptor(at: target) {
                    metrics = inkMetrics(from: desc)
                } else {
                    metrics = []
                }
            case .pdf:
                if isRegularNonSymlinkFile(target),
                   !isEvictedOrDataless(target),
                   let pdf = PDFDocument(url: target),
                   !pdf.isLocked,
                   pdf.pageCount > 0 {
                    metrics = [(String(localized: "Pages"), "\(pdf.pageCount)")]
                } else {
                    metrics = []
                }
            default:
                metrics = []
            }
            return (size, modified, metrics)
        }.value
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.standardizedFileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private static func isRegularNonSymlinkFile(_ url: URL) -> Bool {
        guard let values = try? url.standardizedFileURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private static func isEvictedOrDataless(_ url: URL) -> Bool {
        LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url)
            || LeafspanCloudFileInspector.isDataless(url)
    }

    private static func markdownMetrics(at targetURL: URL) -> [(String, String)] {
        guard isRegularNonSymlinkFile(targetURL),
              !isEvictedOrDataless(targetURL),
              let loaded = try? IPadCoordinatedFileReader.loadMarkdown(from: targetURL) else {
            return []
        }
        let text = loaded.draft
        let cjkCount = text.unicodeScalars.filter {
            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
        }.count
        let latinWords = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { $0.value < 0x3000 } }
            .count
        let totalUnits = cjkCount + latinWords
        let minutes = max(1, Int(ceil(Double(totalUnits) / 260.0)))
        return [
            (String(localized: "Words"), "\(totalUnits)"),
            (String(localized: "Reading Time"), String(format: String(localized: "~%d min"), minutes))
        ]
    }

    static func loadInkDescriptor(at packageURL: URL) async -> LeafspanInkDocumentDescriptor? {
        let package = packageURL.standardizedFileURL
        guard !isSymbolicLink(package),
              !isEvictedOrDataless(package) else {
            return nil
        }
        do {
            if let descriptor = try await LeafspanInkPackageStore(rootURL: package).loadDocument() {
                return descriptor
            }
        } catch LeafspanInkPackageStore.Failure.cloudPlaceholderEvicted {
            return nil
        } catch {
            // Fall through only for legacy non-manifest packages.
        }
        let legacyURL = package.appendingPathComponent("document.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: legacyURL.path),
              case .success(let validatedLegacy) = LeafspanPathSecurity.validateContainedURL(
                legacyURL,
                in: package,
                allowSymlinks: false
              ),
              isRegularNonSymlinkFile(validatedLegacy),
              !isEvictedOrDataless(validatedLegacy),
              let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedLegacy),
              let descriptor = try? JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data) else {
            return nil
        }
        return descriptor
    }

    static func inkMetrics(from desc: LeafspanInkDocumentDescriptor) -> [(String, String)] {
        var metrics: [(String, String)] = []
        if desc.canvasMode == .infinite {
            metrics.append((String(localized: "Canvas"), String(localized: "Infinite Canvas")))
        } else {
            metrics.append((String(localized: "Pages"), "\(desc.pages.count)"))
        }
        if !desc.nodes.isEmpty {
            metrics.append((String(localized: "Shapes"), "\(desc.nodes.count)"))
        }
        let hasOCR = desc.recognizedTextByPage.values.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if hasOCR {
            metrics.append((String(localized: "Handwriting OCR"), String(localized: "Indexed")))
        }
        return metrics
    }
}

private func leafspanBundleByteSize(at url: URL) -> Int64 {
    let package = url.standardizedFileURL
    guard (try? package.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
          let enumerator = FileManager.default.enumerator(
            at: package,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
          ) else {
        return 0
    }
    var sum: Int64 = 0
    for case let fileURL as URL in enumerator {
        guard let values = try? fileURL.resourceValues(
            forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else {
            continue
        }
        if values.isSymbolicLink == true {
            enumerator.skipDescendants()
            continue
        }
        guard values.isRegularFile == true,
              !LeafspanCloudFileInspector.isDataless(fileURL),
              let size = values.fileSize else {
            continue
        }
        sum += Int64(size)
    }
    return sum
}
