import Foundation
import StoreKit
import SwiftUI

/// Pro capabilities unlocked by the single non-consumable Universal Purchase
/// (`com.moretea.pks.notes.pro`) across both macOS and iPadOS.
///
/// Product contract:
/// - Reading, searching, and editing existing canonical Markdown/PDF files are always free.
/// - Basic Apple Pencil note viewing/writing stays free so users are never locked out of
///   their own notes.
/// - Pro unlocks power workflows: Mind Maps & interchange, Backlinks/Relationships,
///   Whiteboard Studio (Excalidraw creation/export & handwriting OCR), PDF study export,
///   and additional embedded PKS search libraries.
public enum LeafspanProFeature: String, CaseIterable, Identifiable, Hashable, Sendable {
    case mindMap
    case relationships
    case whiteboardStudio
    case pdfStudyExport
    case indexedLibraries

    public var id: String { rawValue }
}

public struct LeafspanProBenefit: Identifiable, Equatable, Sendable {
    public let id: String
    public let feature: LeafspanProFeature
    public let symbol: String
    public let titleEN: String
    public let titleZH: String
    public let detailEN: String
    public let detailZH: String

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func detail(chinese: Bool) -> String {
        chinese ? detailZH : detailEN
    }
}

public enum LeafspanProAccess {
    public static let productID = "com.moretea.pks.notes.pro"

    public static func allows(
        _ feature: LeafspanProFeature,
        unlocked: Bool,
        isLocalQA: Bool = false
    ) -> Bool {
        _ = feature
        return unlocked || isLocalQA
    }

    public static func shouldShowProBadge(
        for feature: LeafspanProFeature,
        unlocked: Bool,
        isLocalQA: Bool = false
    ) -> Bool {
        !allows(feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    public static let benefits: [LeafspanProBenefit] = [
        LeafspanProBenefit(
            id: "mindMap",
            feature: .mindMap,
            symbol: "point.3.connected.trianglepath.dotted",
            titleEN: "Editable Mind Maps & Interchange",
            titleZH: "可编辑思维导图与导入导出",
            detailEN: "Create, edit, and import/export MindNode, XMind, and OPML outlines.",
            detailZH: "创建与编辑思维导图，支持 MindNode、XMind 与 OPML 导入导出。"
        ),
        LeafspanProBenefit(
            id: "relationships",
            feature: .relationships,
            symbol: "link",
            titleEN: "Backlinks & Knowledge Relationships",
            titleZH: "反向链接与关联知识网络",
            detailEN: "Inspect incoming backlinks, outgoing references, and related notes.",
            detailZH: "查看双向反链、引用关系与相关知识推荐。"
        ),
        LeafspanProBenefit(
            id: "whiteboardStudio",
            feature: .whiteboardStudio,
            symbol: "pencil.and.scribble",
            titleEN: "Whiteboard Flowcharts, OCR & Export",
            titleZH: "流程图白板、手写 OCR 与导出",
            detailEN: "Create Excalidraw-style whiteboards, convert handwriting to Markdown, and export PNG/PDF.",
            detailZH: "新建手绘风流程图白板、手写识别转笔记并导出高清 PNG/PDF。"
        ),
        LeafspanProBenefit(
            id: "pdfStudyExport",
            feature: .pdfStudyExport,
            symbol: "doc.text.magnifyingglass",
            titleEN: "PDF Study Highlights Export",
            titleZH: "PDF 批注汇总导出",
            detailEN: "Compile PDF highlights and study annotations into linked Markdown notes.",
            detailZH: "一键将 PDF 高亮与学习批注汇总导出为带页码引用的 Markdown 笔记。"
        ),
        LeafspanProBenefit(
            id: "indexedLibraries",
            feature: .indexedLibraries,
            symbol: "folder.badge.magnifyingglass",
            titleEN: "Additional Indexed Libraries",
            titleZH: "扩展本地知识库全文索引",
            detailEN: "Index extra local folders into embedded full-text global search on Mac.",
            detailZH: "在 Mac 端将更多本地资料目录纳入嵌入式全文全局检索。"
        )
    ]
}

@MainActor
public final class LeafspanProPurchases: ObservableObject {
    @Published public private(set) var product: Product?
    @Published public private(set) var unlocked = false
    @Published public private(set) var busy = false
    @Published public private(set) var message: String?

    public let isLocalQA: Bool
    private var updates: Task<Void, Never>?

    public init(isLocalQA: Bool = false) {
        self.isLocalQA = isLocalQA
    }

    deinit {
        updates?.cancel()
    }

    public func allows(_ feature: LeafspanProFeature) -> Bool {
        LeafspanProAccess.allows(feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    public func shouldShowProBadge(for feature: LeafspanProFeature) -> Bool {
        LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    public func start() async {
        guard !isLocalQA, updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, !Task.isCancelled else { return }
                if case .verified(let transaction) = result {
                    await self.refreshEntitlement()
                    await transaction.finish()
                } else {
                    self.message = "A transaction could not be verified."
                }
            }
        }
        await refreshEntitlement()
        await loadProduct()
    }

    public func loadProduct() async {
        guard !isLocalQA else { return }
        do {
            product = try await Product.products(for: [LeafspanProAccess.productID]).first {
                $0.id == LeafspanProAccess.productID && $0.type == .nonConsumable
            }
            if product == nil {
                message = "Pro is not available in this App Store storefront yet."
            } else {
                message = nil
            }
        } catch {
            message = "Unable to load Pro from the App Store. Please try again later."
        }
    }

    public func refreshEntitlement() async {
        var verified = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  Self.isActiveProTransaction(transaction) else { continue }
            verified = true
        }
        if !verified,
           let latest = await Transaction.latest(for: LeafspanProAccess.productID),
           case .verified(let transaction) = latest,
           Self.isActiveProTransaction(transaction) {
            verified = true
        }
        unlocked = verified
    }

    private static func isActiveProTransaction(_ transaction: StoreKit.Transaction) -> Bool {
        guard transaction.productID == LeafspanProAccess.productID,
              transaction.productType == .nonConsumable,
              !transaction.isUpgraded,
              transaction.revocationDate == nil else {
            return false
        }
        if let expirationDate = transaction.expirationDate, expirationDate <= Date() {
            return false
        }
        return true
    }

    public func purchase() async {
        guard !isLocalQA, !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        if product == nil { await loadProduct() }
        guard let product else { return }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await refreshEntitlement()
                await transaction.finish()
                message = unlocked ? "Pro is unlocked." : "Purchase is being processed."
            case .success(.unverified):
                message = "Purchase verification failed. Pro remains locked."
            case .pending:
                message = "Purchase pending approval. Pro will unlock after verification."
            case .userCancelled:
                message = "Purchase cancelled."
            @unknown default:
                message = "Unexpected App Store purchase result."
            }
        } catch {
            message = "Purchase failed. Your notes were not changed."
        }
    }

    public func restore() async {
        guard !isLocalQA, !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            message = unlocked ? "Pro purchase restored." : "No Pro purchase found for this Apple Account."
        } catch {
            message = "Could not restore purchases. Try again when online."
        }
    }
}

/// Subtle, restrained `PRO` capsule badge shown on gated actions only while Pro is locked.
public struct LeafspanProBadge: View {
    public var compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        Text("PRO")
            .font(.system(size: compact ? 8.5 : 9.5, weight: .bold, design: .rounded))
            .tracking(0.4)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, compact ? 4.5 : 5.5)
            .padding(.vertical, compact ? 1.5 : 2)
            .background(
                Capsule()
                    .fill(Color.accentColor.opacity(0.14))
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.75)
            )
            .accessibilityLabel("Pro")
    }
}
