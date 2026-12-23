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
    public let badgeEN: String?
    public let badgeZH: String?

    public init(
        id: String,
        feature: LeafspanProFeature,
        symbol: String,
        titleEN: String,
        titleZH: String,
        detailEN: String,
        detailZH: String,
        badgeEN: String? = nil,
        badgeZH: String? = nil
    ) {
        self.id = id
        self.feature = feature
        self.symbol = symbol
        self.titleEN = titleEN
        self.titleZH = titleZH
        self.detailEN = detailEN
        self.detailZH = detailZH
        self.badgeEN = badgeEN
        self.badgeZH = badgeZH
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func detail(chinese: Bool) -> String {
        chinese ? detailZH : detailEN
    }

    public func badge(chinese: Bool) -> String? {
        chinese ? badgeZH : badgeEN
    }
}

public struct LeafspanProTrustHighlight: Identifiable, Equatable, Sendable {
    public let id: String
    public let symbol: String
    public let titleEN: String
    public let titleZH: String

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }
}

public struct LeafspanProComparisonRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let capabilityEN: String
    public let capabilityZH: String
    public let freeTierEN: String
    public let freeTierZH: String
    public let proTierEN: String
    public let proTierZH: String
    public let includedInFree: Bool

    public func capability(chinese: Bool) -> String { chinese ? capabilityZH : capabilityEN }
    public func freeTier(chinese: Bool) -> String { chinese ? freeTierZH : freeTierEN }
    public func proTier(chinese: Bool) -> String { chinese ? proTierZH : proTierEN }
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

    public static let trustHighlights: [LeafspanProTrustHighlight] = [
        LeafspanProTrustHighlight(
            id: "oneTime",
            symbol: "checkmark.seal.fill",
            titleEN: "One-Time Purchase",
            titleZH: "一次买断 · 绝无订阅"
        ),
        LeafspanProTrustHighlight(
            id: "universal",
            symbol: "macbook.and.ipad",
            titleEN: "Mac · iPad · iPhone",
            titleZH: "Mac · iPad · iPhone 三端共享"
        ),
        LeafspanProTrustHighlight(
            id: "localFirst",
            symbol: "folder.fill",
            titleEN: "100% Plain Local Files",
            titleZH: "原文件永久本地归属"
        )
    ]

    public static let benefits: [LeafspanProBenefit] = [
        LeafspanProBenefit(
            id: "whiteboardStudio",
            feature: .whiteboardStudio,
            symbol: "flowchart",
            titleEN: "Interactive Flowchart Canvas, Mermaid-to-Canvas & OCR",
            titleZH: "交互式流程图白板、Mermaid 转画布与手写 OCR",
            detailEN: "Convert Mermaid flowcharts into draggable .leafnote canvases in one click, recognize handwriting to Markdown, and export HD PNG/PDF.",
            detailZH: "一键将 Mermaid 流程图转为可拖拽交互式 .leafnote 画布，支持手写识别转 Markdown 与高清 PNG/PDF 导出。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增"
        ),
        LeafspanProBenefit(
            id: "relationships",
            feature: .relationships,
            symbol: "circle.hexagongrid",
            titleEN: "Backlinks, Local Knowledge Graph & Cross-Doc Linkage",
            titleZH: "双向反链、局部知识图谱与跨文档联编",
            detailEN: "Track cross-folder Markdown, .leafnote whiteboard, and PDF backlinks, inspect local graphs, and edit embedded canvases side by side.",
            detailZH: "自动追踪 Markdown、.leafnote 白板与 PDF 的跨文件夹反链、局部知识图谱与嵌入式白板分屏联编。",
            badgeEN: "v1.4 New",
            badgeZH: "v1.4 新增"
        ),
        LeafspanProBenefit(
            id: "mindMap",
            feature: .mindMap,
            symbol: "point.3.connected.trianglepath.dotted",
            titleEN: "Editable Mind Maps & Multi-Format Interchange",
            titleZH: "可编辑思维导图与多格式无损互通",
            detailEN: "Edit Markdown outlines directly on a live mind map canvas, and import/export MindNode, XMind, and OPML.",
            detailZH: "在思维导图画布上实时双向编辑 Markdown 大纲，支持 MindNode、XMind 与 OPML 导入导出。"
        ),
        LeafspanProBenefit(
            id: "pdfStudyExport",
            feature: .pdfStudyExport,
            symbol: "doc.text.magnifyingglass",
            titleEN: "PDF Box Excerpts, Mistake Organizer & Citation Export",
            titleZH: "PDF 框选公式摘录、错题本联动与批注汇总导出",
            detailEN: "Drag-box PDF formulas and problems with clickable [p.N] backlinks, collect items into Mistake Notes, and export all study highlights to Markdown.",
            detailZH: "框选 PDF 题目与公式生成可点击 [p.N] 回链、一键收集错题本，并将整份 PDF 批注汇总导出为结构化 Markdown。"
        ),
        LeafspanProBenefit(
            id: "indexedLibraries",
            feature: .indexedLibraries,
            symbol: "folder.badge.magnifyingglass",
            titleEN: "Multi-Folder Local Full-Text Search (Mac)",
            titleZH: "多目录扩展本地全文检索（Mac）",
            detailEN: "Index additional local folders into Leafspan's embedded instant full-text search on macOS.",
            detailZH: "在 Mac 端将更多本地资料库目录纳入嵌入式全文索引，毫秒级跨库检索。"
        )
    ]

    public static let tierComparisonRows: [LeafspanProComparisonRow] = [
        LeafspanProComparisonRow(
            id: "markdownWriting",
            capabilityEN: "Live WYSIWYG Markdown (callouts, footnotes, diagram zoom), Voice Quick Capture, /slash & YAML tags",
            capabilityZH: "所见即所得（提示框/脚注/图表缩放）、离线语音闪记、/斜杠命令与 YAML 标签",
            freeTierEN: "Free Forever",
            freeTierZH: "永久免费",
            proTierEN: "Included",
            proTierZH: "已包含",
            includedInFree: true
        ),
        LeafspanProComparisonRow(
            id: "localFiles",
            capabilityEN: "Native local / iCloud / File Provider storage, basic handwriting & PDF reading",
            capabilityZH: "本地 / iCloud / 系统云盘原文件读写、基础手写与 PDF 阅读",
            freeTierEN: "Free Forever",
            freeTierZH: "永久免费",
            proTierEN: "Included",
            proTierZH: "已包含",
            includedInFree: true
        ),
        LeafspanProComparisonRow(
            id: "flowchartStudio",
            capabilityEN: "Mermaid-to-Interactive Canvas, Whiteboard Studio, Handwriting OCR & Export",
            capabilityZH: "Mermaid 一键转交互式画布、流程图白板工作室、手写 OCR 与高清导出",
            freeTierEN: "—",
            freeTierZH: "—",
            proTierEN: "Pro",
            proTierZH: "Pro 解锁",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "knowledgeGraph",
            capabilityEN: "Backlinks, Local Knowledge Graph & Cross-Document .leafnote Split Editing",
            capabilityZH: "双向反链、局部知识图谱与跨文档 .leafnote 分屏联编",
            freeTierEN: "—",
            freeTierZH: "—",
            proTierEN: "Pro",
            proTierZH: "Pro 解锁",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "mindMapInterchange",
            capabilityEN: "Editable Mind Maps & MindNode / XMind / OPML Interchange",
            capabilityZH: "可编辑思维导图与 MindNode / XMind / OPML 互通",
            freeTierEN: "Preview",
            freeTierZH: "仅预览",
            proTierEN: "Full Edit",
            proTierZH: "完整编辑",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "pdfAndLibraries",
            capabilityEN: "PDF Box/Formula Excerpts, Mistake Organizer & Highlights Export",
            capabilityZH: "PDF 框选公式摘录、错题本联动与批注汇总导出",
            freeTierEN: "—",
            freeTierZH: "—",
            proTierEN: "Pro",
            proTierZH: "Pro 解锁",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "indexedLibraries",
            capabilityEN: "Multi-Folder Local Full-Text Search (Mac)",
            capabilityZH: "多目录扩展本地全文检索（Mac）",
            freeTierEN: "1 Workspace",
            freeTierZH: "当前库",
            proTierEN: "Unlimited",
            proTierZH: "多目录扩展",
            includedInFree: false
        )
    ]
}

public enum LeafspanProPurchaseStatusMessage: String, CaseIterable, Equatable, Sendable {
    case transactionUnverified = "A transaction could not be verified."
    case productUnavailable = "Pro is not available in this App Store storefront yet."
    case productLoadFailed = "Unable to load Pro from the App Store. Please try again later."
    case proUnlocked = "Pro is unlocked."
    case purchaseProcessing = "Purchase is being processed."
    case verificationFailed = "Purchase verification failed. Pro remains locked."
    case purchasePending = "Purchase pending approval. Pro will unlock after verification."
    case purchaseCancelled = "Purchase cancelled."
    case unexpectedPurchaseResult = "Unexpected App Store purchase result."
    case purchaseFailed = "Purchase failed. Your notes were not changed."
    case purchaseRestored = "Pro purchase restored."
    case noPurchaseFound = "No Pro purchase found for this Apple Account."
    case restoreFailed = "Could not restore purchases. Try again when online."

    public func localized(chinese: Bool) -> String {
        guard chinese else { return rawValue }
        switch self {
        case .transactionUnverified:
            return "交易无法验证。"
        case .productUnavailable:
            return "当前 App Store 商店暂未提供 Pro。"
        case .productLoadFailed:
            return "无法从 App Store 加载 Pro，请稍后重试。"
        case .proUnlocked:
            return "Pro 已解锁。"
        case .purchaseProcessing:
            return "购买正在处理中。"
        case .verificationFailed:
            return "购买验证失败，Pro 仍保持锁定。"
        case .purchasePending:
            return "购买正在等待批准，验证通过后将解锁 Pro。"
        case .purchaseCancelled:
            return "已取消购买。"
        case .unexpectedPurchaseResult:
            return "App Store 返回了未知的购买结果。"
        case .purchaseFailed:
            return "购买失败；你的笔记没有任何改动。"
        case .purchaseRestored:
            return "已恢复 Pro 购买。"
        case .noPurchaseFound:
            return "此 Apple 账户未找到 Pro 购买记录。"
        case .restoreFailed:
            return "无法恢复购买，请联网后重试。"
        }
    }
}

@MainActor
public final class LeafspanProPurchases: ObservableObject {
    enum PurchaseOutcome: Sendable {
        case verified(@Sendable () async -> Void)
        case unverified
        case pending
        case userCancelled
        case unknown
    }

    struct StoreBackend: Sendable {
        let observeUpdates: @MainActor @Sendable (
            _ onVerified: @escaping @MainActor @Sendable () async -> Void,
            _ onUnverified: @escaping @MainActor @Sendable () -> Void
        ) -> Task<Void, Never>
        let fetchProduct: @MainActor @Sendable () async throws -> Product?
        let checkEntitlement: @MainActor @Sendable () async -> Bool
        let purchaseProduct: @MainActor @Sendable (Product) async throws -> PurchaseOutcome
        let syncAppStore: @MainActor @Sendable () async throws -> Void

        static let live = StoreBackend(
            observeUpdates: { onVerified, onUnverified in
                Task {
                    for await result in Transaction.updates {
                        guard !Task.isCancelled else { return }
                        if case .verified(let transaction) = result {
                            await onVerified()
                            await transaction.finish()
                        } else {
                            onUnverified()
                        }
                    }
                }
            },
            fetchProduct: {
                try await Product.products(for: [LeafspanProAccess.productID]).first {
                    $0.id == LeafspanProAccess.productID && $0.type == .nonConsumable
                }
            },
            checkEntitlement: {
                var verified = false
                for await result in Transaction.currentEntitlements {
                    guard case .verified(let transaction) = result,
                          LeafspanProPurchases.isActiveProTransaction(transaction) else { continue }
                    verified = true
                }
                if !verified,
                   let latest = await Transaction.latest(for: LeafspanProAccess.productID),
                   case .verified(let transaction) = latest,
                   LeafspanProPurchases.isActiveProTransaction(transaction) {
                    verified = true
                }
                return verified
            },
            purchaseProduct: { product in
                switch try await product.purchase() {
                case .success(.verified(let transaction)):
                    return .verified { await transaction.finish() }
                case .success(.unverified):
                    return .unverified
                case .pending:
                    return .pending
                case .userCancelled:
                    return .userCancelled
                @unknown default:
                    return .unknown
                }
            },
            syncAppStore: {
                try await AppStore.sync()
            }
        )
    }

    @Published public private(set) var product: Product?
    @Published public private(set) var unlocked = false
    @Published public private(set) var busy = false
    @Published public private(set) var statusMessage: LeafspanProPurchaseStatusMessage?

    public var message: String? {
        statusMessage?.rawValue
    }

    public func localizedMessage(chinese: Bool) -> String? {
        statusMessage?.localized(chinese: chinese)
    }

    public let isLocalQA: Bool
    private let backend: StoreBackend
    private var updates: Task<Void, Never>?
    private var activeLoadProductTask: Task<Void, Never>?

    public convenience init(isLocalQA: Bool = false) {
        self.init(isLocalQA: isLocalQA, backend: .live)
    }

    init(isLocalQA: Bool = false, backend: StoreBackend) {
        self.isLocalQA = isLocalQA
        self.backend = backend
    }

    deinit {
        updates?.cancel()
        activeLoadProductTask?.cancel()
    }

    public func allows(_ feature: LeafspanProFeature) -> Bool {
        LeafspanProAccess.allows(feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    public func shouldShowProBadge(for feature: LeafspanProFeature) -> Bool {
        LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    public func start() async {
        guard !isLocalQA else { return }
        if updates == nil {
            updates = backend.observeUpdates(
                { [weak self] in
                    await self?.refreshEntitlement()
                },
                { [weak self] in
                    guard let self, !self.unlocked else { return }
                    self.statusMessage = .transactionUnverified
                }
            )
        }
        await refreshEntitlement()
        if !unlocked && product == nil {
            await loadProduct()
        }
    }

    public func loadProduct() async {
        guard !isLocalQA else { return }
        if let activeLoadProductTask {
            await activeLoadProductTask.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.backend.fetchProduct()
                self.product = loaded
                if self.unlocked {
                    if self.statusMessage == .productUnavailable || self.statusMessage == .productLoadFailed {
                        self.statusMessage = nil
                    }
                } else {
                    self.statusMessage = loaded == nil ? .productUnavailable : nil
                }
            } catch {
                if !self.unlocked {
                    self.statusMessage = .productLoadFailed
                }
            }
        }
        activeLoadProductTask = task
        await task.value
        activeLoadProductTask = nil
    }

    public func refreshEntitlement() async {
        let verified = await backend.checkEntitlement()
        unlocked = verified
        if verified {
            switch statusMessage {
            case .productUnavailable, .productLoadFailed, .transactionUnverified,
                 .verificationFailed, .purchasePending, .purchaseCancelled,
                 .unexpectedPurchaseResult, .purchaseFailed, .noPurchaseFound,
                 .restoreFailed:
                statusMessage = nil
            case .proUnlocked, .purchaseRestored, .purchaseProcessing, nil:
                break
            }
        } else {
            switch statusMessage {
            case .proUnlocked, .purchaseRestored, .purchaseProcessing:
                statusMessage = nil
            case .productUnavailable, .productLoadFailed, .transactionUnverified,
                 .verificationFailed, .purchasePending, .purchaseCancelled,
                 .unexpectedPurchaseResult, .purchaseFailed, .noPurchaseFound,
                 .restoreFailed, nil:
                break
            }
        }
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
        statusMessage = nil
        if product == nil { await loadProduct() }
        guard let product else { return }
        do {
            switch try await backend.purchaseProduct(product) {
            case .verified(let finish):
                await refreshEntitlement()
                await finish()
                statusMessage = unlocked ? .proUnlocked : .purchaseProcessing
            case .unverified:
                statusMessage = .verificationFailed
            case .pending:
                statusMessage = .purchasePending
            case .userCancelled:
                statusMessage = .purchaseCancelled
            case .unknown:
                statusMessage = .unexpectedPurchaseResult
            }
        } catch {
            statusMessage = .purchaseFailed
        }
    }

    public func restore() async {
        guard !isLocalQA, !busy else { return }
        busy = true
        defer { busy = false }
        statusMessage = nil
        do {
            try await backend.syncAppStore()
            await refreshEntitlement()
            statusMessage = unlocked ? .purchaseRestored : .noPurchaseFound
        } catch {
            statusMessage = .restoreFailed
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
