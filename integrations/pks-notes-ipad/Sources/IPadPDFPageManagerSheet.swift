import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

enum IPadPDFPageMutationPolicy {
    static func canMutatePages(isLocked: Bool, pageCount: Int) -> Bool {
        !isLocked && pageCount > 0
    }

    static func canMutatePages(
        isLocked: Bool,
        pageCount: Int,
        isContentProtected: Bool,
        isExtracting: Bool
    ) -> Bool {
        !isLocked && pageCount > 0 && !isContentProtected && !isExtracting
    }

    static func canDeletePage(isLocked: Bool, pageCount: Int) -> Bool {
        !isLocked && pageCount > 1
    }

    static func canDeletePage(
        isLocked: Bool,
        pageCount: Int,
        isContentProtected: Bool,
        isExtracting: Bool
    ) -> Bool {
        !isLocked && pageCount > 1 && !isContentProtected && !isExtracting
    }

    static func canCompleteExtraction(
        isCancelled: Bool,
        isAppLocked: Bool = false,
        isContentProtected: Bool,
        expectedRoot: URL?,
        currentRoot: URL?
    ) -> Bool {
        guard !isCancelled, !isAppLocked, !isContentProtected else { return false }
        if let expectedRoot {
            return LeafspanWorkspacePathUtilities.isSamePath(currentRoot, expectedRoot)
        }
        return true
    }

    @MainActor
    static func registerExtractedPDF(
        at extractedURL: URL,
        sourceURL: URL,
        appLock: IPadAppLockController,
        workspace: IPadWorkspaceCoordinator,
        expectedRoot: URL? = nil
    ) {
        appLock.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: extractedURL)
        if let expectedRoot,
           !LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
            return
        }
        workspace.registerCreatedDocument(at: extractedURL, kind: .pdf, selectImmediately: false)
        workspace.refresh()
    }
}

enum IPadPDFPageManagerTab: String, CaseIterable, Identifiable {
    case pages
    case bookmarks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pages: return String(localized: "Pages")
        case .bookmarks: return String(localized: "Bookmarks")
        }
    }
}

struct IPadPDFPageManagerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let document: PDFDocument
    let pdfURL: URL
    @Binding var currentPage: Int
    @Binding var bookmarks: [LeafspanPDFBookmark]
    let theme: IPadActiveTheme
    let onDocumentMutated: (_ newCurrentPage: Int, _ status: String) -> Void
    let onExtractedPDF: (_ extractedURL: URL, _ pageCount: Int) -> Void
    let onStatus: (String) -> Void
    var isContentProtected: () -> Bool = { false }

    @State private var selectedTab: IPadPDFPageManagerTab = .pages
    @State private var pageCount: Int = 0
    @State private var thumbnailRevision: UInt64 = 0
    @State private var thumbnailCache: [String: UIImage] = [:]
    @State private var isSelectingPages = false
    @State private var selectedPages: Set<Int> = []
    @State private var isExtracting = false
    @State private var extractionTask: Task<Void, Never>?
    @State private var statusBanner: String?
    @State private var statusTask: Task<Void, Never>?
    @State private var extractionErrorMessage: String?
    @State private var editingBookmark: LeafspanPDFBookmark?
    @State private var editingBookmarkLabel = ""
    @State private var pendingDeletePage: Int?

    private var canMutatePages: Bool {
        IPadPDFPageMutationPolicy.canMutatePages(
            isLocked: document.isLocked,
            pageCount: pageCount,
            isContentProtected: isContentProtected(),
            isExtracting: isExtracting
        )
    }

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 14)
    ]

    private var bookmarkedSet: Set<Int> {
        Set(bookmarks.map(\.pageNumber))
    }

    private var isCurrentPageBookmarked: Bool {
        bookmarkedSet.contains(currentPage)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $selectedTab) {
                    ForEach(IPadPDFPageManagerTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("leafspan.pdf.pageManager.tab")

                Divider()

                if document.isLocked {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                        Text(String(localized: "This PDF is locked and cannot be modified."))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryInk)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(theme.surface.opacity(0.75))
                    .accessibilityIdentifier("leafspan.pdf.pageManager.lockedBanner")
                }

                Group {
                    switch selectedTab {
                    case .pages:
                        pagesGridContent
                    case .bookmarks:
                        bookmarksListContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(theme.canvas)
            .navigationTitle(String(localized: "Pages & Bookmarks"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectedTab == .pages {
                        Button(isSelectingPages ? String(localized: "Cancel") : String(localized: "Select")) {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isSelectingPages.toggle()
                                if !isSelectingPages { selectedPages.removeAll() }
                            }
                        }
                        .disabled(!canMutatePages)
                        .accessibilityIdentifier("leafspan.pdf.pageManager.selectToggle")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        toggleBookmark(for: currentPage)
                    } label: {
                        Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(isCurrentPageBookmarked ? theme.accent : theme.ink)
                    }
                    .disabled(isContentProtected())
                    .accessibilityLabel(
                        isCurrentPageBookmarked
                            ? String(localized: "Remove Bookmark")
                            : String(localized: "Bookmark Current Page")
                    )
                    .accessibilityIdentifier("leafspan.pdf.pageManager.bookmarkCurrent")

                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .accessibilityIdentifier("leafspan.pdf.pageManager.done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selectedTab == .pages && isSelectingPages && !selectedPages.isEmpty {
                    HStack(spacing: 12) {
                        Text(String(format: String(localized: "%lld selected"), Int64(selectedPages.count)))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.ink)
                        Spacer()
                        Button {
                            extractPages(Array(selectedPages).sorted())
                        } label: {
                            if isExtracting {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.horizontal, 12)
                            } else {
                                Label(String(localized: "Extract PDF"), systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .disabled(isExtracting)
                        .accessibilityIdentifier("leafspan.pdf.pageManager.extractSelected")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) { Divider() }
                }
            }
            .alert(
                String(localized: "Edit Bookmark Label"),
                isPresented: Binding(
                    get: { editingBookmark != nil },
                    set: { if !$0 { editingBookmark = nil } }
                )
            ) {
                TextField(String(localized: "Optional label"), text: $editingBookmarkLabel)
                Button(String(localized: "Cancel"), role: .cancel) {
                    editingBookmark = nil
                }
                Button(String(localized: "Save")) {
                    if !isContentProtected(), let target = editingBookmark {
                        bookmarks = LeafspanPDFPageOperations.updateBookmarkLabel(
                            bookmarks,
                            page: target.pageNumber,
                            label: editingBookmarkLabel
                        )
                        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
                    }
                    editingBookmark = nil
                }
            }
            .alert(
                String(format: String(localized: "Delete Page %lld?"), Int64(pendingDeletePage ?? 1)),
                isPresented: Binding(
                    get: { pendingDeletePage != nil },
                    set: { if !$0 { pendingDeletePage = nil } }
                )
            ) {
                if let pageToDelete = pendingDeletePage {
                    Button(String(localized: "Delete Page"), role: .destructive) {
                        pendingDeletePage = nil
                        deletePage(pageToDelete)
                    }
                    .accessibilityIdentifier("leafspan.pdf.pageManager.confirmDelete")
                }
                Button(String(localized: "Cancel"), role: .cancel) {
                    pendingDeletePage = nil
                }
            } message: {
                Text(String(localized: "This permanently removes the page from the PDF."))
            }
            .alert(
                String(localized: "Action Failed"),
                isPresented: Binding(
                    get: { extractionErrorMessage != nil },
                    set: { if !$0 { extractionErrorMessage = nil } }
                )
            ) {
                Button(String(localized: "OK"), role: .cancel) {
                    extractionErrorMessage = nil
                }
            } message: {
                Text(extractionErrorMessage ?? "")
            }
            .overlay(alignment: .bottom) {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.ink)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).fill(theme.surface))
                        .overlay(Capsule(style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                        .padding(.horizontal, 16)
                        .padding(.bottom, (selectedTab == .pages && isSelectingPages && !selectedPages.isEmpty) ? 68 : 16)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityIdentifier("leafspan.pdf.pageManager.statusBanner")
                }
            }
            .onAppear {
                pageCount = max(0, document.pageCount)
            }
            .onDisappear {
                statusTask?.cancel()
                statusTask = nil
                extractionTask?.cancel()
                extractionTask = nil
                isExtracting = false
            }
        }
        .adaptivePopoverFrame(width: 480, height: 560)
        .presentationDetents([.medium, .large])
    }

    private var pagesGridContent: some View {
        ScrollView {
            if pageCount > 0 {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(1...pageCount, id: \.self) { pageNumber in
                        pageThumbnailCell(pageNumber: pageNumber)
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func pageThumbnailCell(pageNumber: Int) -> some View {
        let isCurrent = pageNumber == currentPage
        let isBookmarked = bookmarkedSet.contains(pageNumber)
        let isSelected = selectedPages.contains(pageNumber)
        let cacheKey = "\(thumbnailRevision)#\(pageNumber)"

        Button {
            if isSelectingPages {
                if isSelected {
                    selectedPages.remove(pageNumber)
                } else {
                    selectedPages.insert(pageNumber)
                }
            } else {
                currentPage = pageNumber
                dismiss()
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image = thumbnailCache[cacheKey] {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.surface)
                                .aspectRatio(0.74, contentMode: .fit)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 158)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                (isSelectingPages ? isSelected : isCurrent) ? theme.accent : theme.ink.opacity(0.14),
                                lineWidth: (isSelectingPages ? isSelected : isCurrent) ? 2.2 : 0.75
                            )
                    )

                    if isSelectingPages {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(isSelected ? theme.accent : theme.mutedInk)
                            .background(Circle().fill(theme.canvas.opacity(0.88)))
                            .padding(6)
                    } else if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(5)
                            .background(Circle().fill(theme.canvas.opacity(0.92)))
                            .padding(5)
                    }
                }

                Text("\(pageNumber)")
                    .font(.caption.monospacedDigit().weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? theme.accent : theme.mutedInk)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.pdf.pageManager.page.\(pageNumber)")
        .task(id: cacheKey) {
            guard thumbnailCache[cacheKey] == nil else { return }
            let idx = pageNumber - 1
            guard let page = document.page(at: idx) else { return }
            let rendered = page.thumbnail(of: CGSize(width: 240, height: 320), for: .cropBox)
            guard !Task.isCancelled else { return }
            thumbnailCache[cacheKey] = rendered
        }
        .contextMenu {
            pageContextMenu(for: pageNumber, isBookmarked: isBookmarked)
        }
    }

    @ViewBuilder
    private func pageContextMenu(for pageNumber: Int, isBookmarked: Bool) -> some View {
        Button {
            toggleBookmark(for: pageNumber)
        } label: {
            Label(
                isBookmarked ? String(localized: "Remove Bookmark") : String(localized: "Add Bookmark"),
                systemImage: isBookmarked ? "bookmark.slash" : "bookmark"
            )
        }
        .disabled(isContentProtected())
        if canMutatePages {
            Divider()
            Button {
                rotatePage(pageNumber, clockwise: true)
            } label: {
                Label(String(localized: "Rotate Right"), systemImage: "rotate.right")
            }
            Button {
                rotatePage(pageNumber, clockwise: false)
            } label: {
                Label(String(localized: "Rotate Left"), systemImage: "rotate.left")
            }
            Button {
                insertBlankPage(after: pageNumber)
            } label: {
                Label(String(localized: "Insert Blank Page After"), systemImage: "doc.badge.plus")
            }
            if pageNumber > 1 {
                Button {
                    movePage(from: pageNumber, to: pageNumber - 1)
                } label: {
                    Label(String(localized: "Move Earlier"), systemImage: "arrow.left")
                }
            }
            if pageNumber < pageCount {
                Button {
                    movePage(from: pageNumber, to: pageNumber + 1)
                } label: {
                    Label(String(localized: "Move Later"), systemImage: "arrow.right")
                }
            }
            Divider()
            Button {
                extractPages([pageNumber])
            } label: {
                Label(String(localized: "Extract Page as PDF"), systemImage: "square.and.arrow.up")
            }
            if IPadPDFPageMutationPolicy.canDeletePage(
                isLocked: document.isLocked,
                pageCount: pageCount,
                isContentProtected: isContentProtected(),
                isExtracting: isExtracting
            ) {
                Button(role: .destructive) {
                    pendingDeletePage = pageNumber
                } label: {
                    Label(String(localized: "Delete Page"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var bookmarksListContent: some View {
        if bookmarks.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "bookmark")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(theme.mutedInk)
                Text(String(localized: "No bookmarks yet"))
                    .font(.headline)
                    .foregroundStyle(theme.ink)
                Button {
                    toggleBookmark(for: currentPage)
                } label: {
                    Label(
                        String(format: String(localized: "Bookmark Page %lld"), Int64(currentPage)),
                        systemImage: "bookmark.fill"
                    )
                }
                .buttonStyle(.bordered)
                .tint(theme.accent)
                .disabled(isContentProtected())
                .accessibilityIdentifier("leafspan.pdf.pageManager.emptyBookmarkButton")
                Spacer()
            }
            .padding(24)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(bookmarks) { bookmark in
                        HStack(spacing: 12) {
                            Button {
                                currentPage = min(max(1, bookmark.pageNumber), max(1, pageCount))
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(theme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(
                                            bookmark.label
                                                ?? String(format: String(localized: "Page %lld"), Int64(bookmark.pageNumber))
                                        )
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(theme.ink)
                                        .lineLimit(1)
                                        if bookmark.label != nil {
                                            Text(String(format: String(localized: "Page %lld"), Int64(bookmark.pageNumber)))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(theme.mutedInk)
                                        }
                                    }
                                    Spacer()
                                    if bookmark.pageNumber == currentPage {
                                        Text(String(localized: "Current"))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(theme.accent)
                                    }
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Menu {
                                Button {
                                    editingBookmarkLabel = bookmark.label ?? ""
                                    editingBookmark = bookmark
                                } label: {
                                    Label(String(localized: "Rename"), systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    toggleBookmark(for: bookmark.pageNumber)
                                } label: {
                                    Label(String(localized: "Remove Bookmark"), systemImage: "bookmark.slash")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(theme.mutedInk)
                                    .frame(
                                        minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                        minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                        }
                        .background(theme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityIdentifier("leafspan.pdf.bookmark.item.\(bookmark.pageNumber)")
                    }
                }
                .padding(16)
            }
        }
    }

    private func toggleBookmark(for pageNumber: Int) {
        guard !isContentProtected() else { return }
        bookmarks = LeafspanPDFPageOperations.toggleBookmark(bookmarks, page: pageNumber)
        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
        let added = bookmarkedSet.contains(pageNumber)
        let message = added
            ? String(format: String(localized: "Bookmarked page %lld"), Int64(pageNumber))
            : String(format: String(localized: "Removed bookmark on page %lld"), Int64(pageNumber))
        showInSheetStatus(message)
        onStatus(message)
    }

    private func rotatePage(_ pageNumber: Int, clockwise: Bool) {
        guard canMutatePages, !isContentProtected(), !isExtracting,
              LeafspanPDFPageOperations.rotatePage(document, at: pageNumber - 1, clockwise: clockwise) else { return }
        invalidateThumbnails()
        let message = clockwise
            ? String(format: String(localized: "Rotated page %lld right"), Int64(pageNumber))
            : String(format: String(localized: "Rotated page %lld left"), Int64(pageNumber))
        showInSheetStatus(message)
        onDocumentMutated(currentPage, message)
    }

    private func insertBlankPage(after pageNumber: Int) {
        guard canMutatePages, !isContentProtected(), !isExtracting,
              let insertedPage = LeafspanPDFPageOperations.insertBlankPage(in: document, after: pageNumber - 1) else {
            return
        }
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterInsert(in: bookmarks, afterOneBasedPage: pageNumber)
        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
        pageCount = max(1, document.pageCount)
        selectedPages.removeAll()
        invalidateThumbnails()
        currentPage = insertedPage
        let message = String(format: String(localized: "Inserted blank page at %lld"), Int64(insertedPage))
        showInSheetStatus(message)
        onDocumentMutated(insertedPage, message)
    }

    private func movePage(from sourcePage: Int, to targetPage: Int) {
        guard canMutatePages, !isContentProtected(), !isExtracting,
              LeafspanPDFPageOperations.movePage(in: document, from: sourcePage - 1, to: targetPage - 1) else {
            return
        }
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterMove(
            in: bookmarks,
            fromOneBasedPage: sourcePage,
            toOneBasedPage: targetPage
        )
        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
        selectedPages.removeAll()
        invalidateThumbnails()
        let nextCurrent = LeafspanPDFPageOperations.pageNumberAfterMove(
            currentPage,
            fromOneBasedPage: sourcePage,
            toOneBasedPage: targetPage
        )
        currentPage = nextCurrent
        let message = String(format: String(localized: "Moved page %lld to %lld"), Int64(sourcePage), Int64(targetPage))
        showInSheetStatus(message)
        onDocumentMutated(nextCurrent, message)
    }

    private func deletePage(_ pageNumber: Int) {
        guard canMutatePages, !isContentProtected(), !isExtracting,
              LeafspanPDFPageOperations.deletePage(in: document, at: pageNumber - 1) else { return }
        bookmarks = LeafspanPDFPageOperations.bookmarksAfterDelete(in: bookmarks, deletedOneBasedPage: pageNumber)
        LeafspanPDFBookmarkStore.shared.saveBookmarks(bookmarks, for: pdfURL)
        pageCount = max(1, document.pageCount)
        selectedPages.removeAll()
        invalidateThumbnails()
        let nextCurrent = LeafspanPDFPageOperations.pageNumberAfterDelete(
            currentPage,
            deletedOneBasedPage: pageNumber,
            remainingPageCount: pageCount
        )
        currentPage = nextCurrent
        let message = String(format: String(localized: "Deleted page %lld"), Int64(pageNumber))
        showInSheetStatus(message)
        onDocumentMutated(nextCurrent, message)
    }

    private func extractPages(_ pages: [Int]) {
        guard canMutatePages, !isContentProtected(), !isExtracting else {
            extractionErrorMessage = String(localized: "Could not extract selected pages")
            return
        }
        guard let pdfData = LeafspanPDFPageOperations.extractedPDFData(from: document, oneBasedPages: pages) else {
            extractionErrorMessage = String(localized: "Could not extract selected pages")
            return
        }
        isExtracting = true
        let sourceURL = pdfURL
        let extractedCount = Set(pages.filter { $0 >= 1 && $0 <= document.pageCount }).count
        extractionTask?.cancel()
        extractionTask = Task {
            let targetURL = await Task.detached(priority: .userInitiated) {
                LeafspanPDFPageOperations.extractPagesToUniqueSibling(
                    pdfData: pdfData,
                    nextTo: sourceURL,
                    pages: pages
                )
            }.value
            guard !Task.isCancelled else {
                if let targetURL {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: targetURL)
                }
                return
            }
            extractionTask = nil
            isExtracting = false
            guard !isContentProtected() else {
                if let targetURL {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: targetURL)
                }
                return
            }
            guard let targetURL else {
                extractionErrorMessage = String(localized: "Could not extract selected pages")
                return
            }
            onExtractedPDF(targetURL, extractedCount)
            guard !isContentProtected() else { return }
            isSelectingPages = false
            selectedPages.removeAll()
            let message = String(
                format: String(localized: "Extracted %lld pages to %@"),
                Int64(extractedCount),
                targetURL.lastPathComponent
            )
            showInSheetStatus(message)
        }
    }

    private func showInSheetStatus(_ message: String) {
        statusTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            statusBanner = message
        }
        statusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusBanner == message {
                    statusBanner = nil
                }
            }
        }
    }

    private func invalidateThumbnails() {
        thumbnailRevision &+= 1
        thumbnailCache.removeAll()
    }
}
