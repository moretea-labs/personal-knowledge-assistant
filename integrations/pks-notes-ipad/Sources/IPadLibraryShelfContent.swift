import LeafspanShared
import SwiftUI

/// Scrollable grid/list shelf content with pagination and pull-to-refresh for `IPadLibraryHubView`.
struct IPadLibraryShelfContent<ContextMenuContent: View>: View {
    let visibleItems: ArraySlice<LeafspanDocument>
    let hasMoreItems: Bool
    let visibleCount: Int
    let totalCount: Int
    let displayMode: IPadLibraryDisplayMode
    let isCompact: Bool
    let isSelecting: Bool
    let selectedDocumentIDs: Set<String>
    let navigationScopeKey: String

    let onTapItem: (LeafspanDocument) -> Void
    let onDropURLsToFolder: ([URL], LeafspanDocument) -> Bool
    let onLoadMore: () -> Void
    let onRefresh: () -> Void
    @ViewBuilder let contextMenuContent: (LeafspanDocument) -> ContextMenuContent

    private var activeGridColumns: [GridItem] {
        if isCompact {
            [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        } else {
            [GridItem(.adaptive(minimum: 164, maximum: 204), spacing: 18)]
        }
    }

    var body: some View {
        let slice = visibleItems
        let prefetchIndex = max(0, slice.count - 6)
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id("shelf-top-anchor")

                if displayMode == .grid {
                    let folders = slice.filter { $0.kind == .folder }
                    let files = slice.filter { $0.kind != .folder }
                    VStack(alignment: .leading, spacing: 14) {
                        if !folders.isEmpty {
                            LazyVGrid(columns: activeGridColumns, alignment: .leading, spacing: 10) {
                                ForEach(Array(folders.enumerated()), id: \.element.id) { _, item in
                                    IPadLibraryCompactFolderCard(
                                        item: item,
                                        isSelecting: isSelecting,
                                        isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
                                        onTap: { onTapItem(item) },
                                        onDropURLs: { urls in
                                            onDropURLsToFolder(urls, item)
                                        },
                                        contextMenuContent: { contextMenuContent(item) }
                                    )
                                }
                            }
                        }
                        if !files.isEmpty {
                            LazyVGrid(columns: activeGridColumns, alignment: .leading, spacing: isCompact ? 16 : 20) {
                                ForEach(Array(files.enumerated()), id: \.element.id) { idx, item in
                                    IPadLibraryShelfCard(
                                        item: item,
                                        isSelecting: isSelecting,
                                        isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
                                        onTap: { onTapItem(item) },
                                        contextMenuContent: { contextMenuContent(item) }
                                    )
                                    .onAppear {
                                        if idx >= max(0, files.count - 6) {
                                            onLoadMore()
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, isCompact ? 16 : 26)
                    .padding(.top, isCompact ? 14 : 22)
                    .padding(.bottom, hasMoreItems ? 14 : (isCompact ? 88 : 40))
                } else {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(slice.enumerated()), id: \.element.id) { idx, item in
                            IPadLibraryShelfListRow(
                                item: item,
                                isSelecting: isSelecting,
                                isSelected: isSelecting && selectedDocumentIDs.contains(item.id),
                                onTap: { onTapItem(item) },
                                onDropURLs: item.kind == .folder ? { urls in
                                    onDropURLsToFolder(urls, item)
                                } : nil,
                                contextMenuContent: { contextMenuContent(item) }
                            )
                            .onAppear {
                                if idx >= prefetchIndex {
                                    onLoadMore()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, isCompact ? 14 : 22)
                    .padding(.top, isCompact ? 10 : 14)
                    .padding(.bottom, hasMoreItems ? 14 : (isCompact ? 88 : 40))
                }

                if hasMoreItems {
                    IPadLibraryPaginationFooter(
                        visibleCount: visibleCount,
                        totalCount: totalCount,
                        onLoadMore: onLoadMore
                    )
                    .onAppear {
                        onLoadMore()
                    }
                }
            }
            .refreshable {
                onRefresh()
            }
            .onChange(of: navigationScopeKey) { _, _ in
                proxy.scrollTo("shelf-top-anchor", anchor: .top)
            }
        }
    }
}
