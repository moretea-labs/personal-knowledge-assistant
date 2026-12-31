import Combine
import Foundation
import StoreKit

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
    public let titleJA: String
    public let detailEN: String
    public let detailZH: String
    public let detailJA: String
    public let badgeEN: String?
    public let badgeZH: String?
    public let badgeJA: String?

    public init(
        id: String,
        feature: LeafspanProFeature,
        symbol: String,
        titleEN: String,
        titleZH: String,
        titleJA: String,
        detailEN: String,
        detailZH: String,
        detailJA: String,
        badgeEN: String? = nil,
        badgeZH: String? = nil,
        badgeJA: String? = nil
    ) {
        self.id = id
        self.feature = feature
        self.symbol = symbol
        self.titleEN = titleEN
        self.titleZH = titleZH
        self.titleJA = titleJA
        self.detailEN = detailEN
        self.detailZH = detailZH
        self.detailJA = detailJA
        self.badgeEN = badgeEN
        self.badgeZH = badgeZH
        self.badgeJA = badgeJA
    }

    public func title(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return titleEN
        case .simplifiedChinese: return titleZH
        case .japanese: return titleJA
        }
    }

    public func detail(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return detailEN
        case .simplifiedChinese: return detailZH
        case .japanese: return detailJA
        }
    }

    public func badge(language: LeafspanStudyLanguage) -> String? {
        switch language {
        case .english: return badgeEN
        case .simplifiedChinese: return badgeZH
        case .japanese: return badgeJA
        }
    }

    public func title(chinese: Bool) -> String {
        title(language: chinese ? .simplifiedChinese : .english)
    }

    public func detail(chinese: Bool) -> String {
        detail(language: chinese ? .simplifiedChinese : .english)
    }

    public func badge(chinese: Bool) -> String? {
        badge(language: chinese ? .simplifiedChinese : .english)
    }
}

public struct LeafspanProTrustHighlight: Identifiable, Equatable, Sendable {
    public let id: String
    public let symbol: String
    public let titleEN: String
    public let titleZH: String
    public let titleJA: String

    public func title(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return titleEN
        case .simplifiedChinese: return titleZH
        case .japanese: return titleJA
        }
    }

    public func title(chinese: Bool) -> String {
        title(language: chinese ? .simplifiedChinese : .english)
    }
}

public struct LeafspanProComparisonRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let capabilityEN: String
    public let capabilityZH: String
    public let capabilityJA: String
    public let freeTierEN: String
    public let freeTierZH: String
    public let freeTierJA: String
    public let proTierEN: String
    public let proTierZH: String
    public let proTierJA: String
    public let includedInFree: Bool

    public func capability(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return capabilityEN
        case .simplifiedChinese: return capabilityZH
        case .japanese: return capabilityJA
        }
    }

    public func freeTier(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return freeTierEN
        case .simplifiedChinese: return freeTierZH
        case .japanese: return freeTierJA
        }
    }

    public func proTier(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return proTierEN
        case .simplifiedChinese: return proTierZH
        case .japanese: return proTierJA
        }
    }

    public func capability(chinese: Bool) -> String { capability(language: chinese ? .simplifiedChinese : .english) }
    public func freeTier(chinese: Bool) -> String { freeTier(language: chinese ? .simplifiedChinese : .english) }
    public func proTier(chinese: Bool) -> String { proTier(language: chinese ? .simplifiedChinese : .english) }
}

public struct LeafspanProContextualPitch: Equatable, Sendable {
    public let feature: LeafspanProFeature
    public let symbol: String
    public let headlineEN: String
    public let headlineZH: String
    public let headlineJA: String
    public let bodyEN: String
    public let bodyZH: String
    public let bodyJA: String

    public func headline(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return headlineEN
        case .simplifiedChinese: return headlineZH
        case .japanese: return headlineJA
        }
    }

    public func body(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return bodyEN
        case .simplifiedChinese: return bodyZH
        case .japanese: return bodyJA
        }
    }

    public func headline(chinese: Bool) -> String { headline(language: chinese ? .simplifiedChinese : .english) }
    public func body(chinese: Bool) -> String { body(language: chinese ? .simplifiedChinese : .english) }
}

public enum LeafspanProCTAState: Equatable, Sendable {
    case localQA
    case unlocked
    case busy
    case loadingPrice
    case ready(displayPrice: String)
    case unavailable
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

    public static func menuTitle(
        _ baseTitle: String,
        for feature: LeafspanProFeature,
        unlocked: Bool,
        isLocalQA: Bool = false
    ) -> String {
        guard shouldShowProBadge(for: feature, unlocked: unlocked, isLocalQA: isLocalQA) else {
            return baseTitle
        }
        return "\(baseTitle) · Pro"
    }

    public static func ctaState(
        isLocalQA: Bool,
        unlocked: Bool,
        busy: Bool,
        isLoadingProduct: Bool,
        hasAttemptedProductLoad: Bool,
        displayPrice: String?
    ) -> LeafspanProCTAState {
        if isLocalQA { return .localQA }
        if unlocked { return .unlocked }
        if busy { return .busy }
        if let displayPrice, !displayPrice.isEmpty {
            return .ready(displayPrice: displayPrice)
        }
        if isLoadingProduct || !hasAttemptedProductLoad {
            return .loadingPrice
        }
        return .unavailable
    }

    public static func heroHeadline(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Pay once. Own Pro on Mac, iPad & iPhone."
        case .simplifiedChinese: return "一次买断，解锁三端完整知识工作室"
        case .japanese: return "買い切り1回で、Mac・iPad・iPhone の全 Pro 機能を開放。"
        }
    }

    public static func heroHeadline(chinese: Bool) -> String {
        heroHeadline(language: chinese ? .simplifiedChinese : .english)
    }

    public static func heroSubheadline(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "No subscriptions. No accounts. Your Markdown, PDF, and ink files stay in any folder you choose—never locked in."
        case .simplifiedChinese: return "无订阅、无账号绑定。您的 Markdown、PDF 与手写文件始终存于您自选的任意文件夹，零锁定自由读写。"
        case .japanese: return "サブスクなし・アカウント不要。Markdown・PDF・手書きファイルは常に任意のフォルダで自由に読み書きでき、ロックインされません。"
        }
    }

    public static let privacyPolicyURL = URL(string: "https://github.com/moretea-labs/personal-knowledge-assistant/blob/main/PRIVACY.md")!
    public static let supportURL = URL(string: "https://moretea-lab.tech/leafspan/support/")!

    public static func purchaseDisclosure(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Universal Purchase for Mac, iPad & iPhone. Supports App Store Family Sharing."
        case .simplifiedChinese: return "支持 Mac、iPad 与 iPhone 通用购买，并支持 App Store 家人共享。"
        case .japanese: return "Mac・iPad・iPhone 共通のユニバーサル購入対応。App Store のファミリー共有にも対応しています。"
        }
    }

    public static func privacyLinkTitle(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Privacy Policy"
        case .simplifiedChinese: return "隐私政策"
        case .japanese: return "プライバシーポリシー"
        }
    }

    public static func supportLinkTitle(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Support"
        case .simplifiedChinese: return "技术支持"
        case .japanese: return "サポート"
        }
    }

    public static func refreshEntitlementTitle(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Check Pro Status"
        case .simplifiedChinese: return "刷新权益状态"
        case .japanese: return "Pro 状態を再確認"
        }
    }

    public static func heroSubheadline(chinese: Bool) -> String {
        heroSubheadline(language: chinese ? .simplifiedChinese : .english)
    }

    public static func pricingReassurance(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "One-time purchase · No subscription · Works across Mac, iPad & iPhone"
        case .simplifiedChinese: return "一次性买断 · 绝无订阅 · Mac / iPad / iPhone 通用"
        case .japanese: return "買い切り · サブスクなし · Mac / iPad / iPhone 共通"
        }
    }

    public static func pricingReassurance(chinese: Bool) -> String {
        pricingReassurance(language: chinese ? .simplifiedChinese : .english)
    }

    public static func contextualPitch(for feature: LeafspanProFeature) -> LeafspanProContextualPitch {
        switch feature {
        case .mindMap:
            return LeafspanProContextualPitch(
                feature: .mindMap,
                symbol: "point.3.connected.trianglepath.dotted",
                headlineEN: "Unlock Editable Mind Maps",
                headlineZH: "解锁可编辑思维导图",
                headlineJA: "編集可能なマインドマップを解除",
                bodyEN: "Edit headings directly on an interactive mind map canvas and import/export MindNode, XMind & OPML — included with one-time Pro.",
                bodyZH: "在实时思维导图画布上直接编辑大纲，并无损导入导出 MindNode、XMind 与 OPML，一次买断永久使用。",
                bodyJA: "インタラクティブなマインドマップ上で見出しを直接編集し、MindNode・XMind・OPML を入出力できます（買い切り Pro に含まれます）。"
            )
        case .relationships:
            return LeafspanProContextualPitch(
                feature: .relationships,
                symbol: "circle.hexagongrid",
                headlineEN: "Unlock Backlinks & Knowledge Graph",
                headlineZH: "解锁双向反链与知识图谱",
                headlineJA: "バックリンク＆知識グラフを解除",
                bodyEN: "See every note, PDF, and whiteboard that links here, explore local graphs, and edit embedded canvases side by side.",
                bodyZH: "查看所有指向当前文档的笔记、白板与 PDF 反链，浏览局部知识图谱并分屏联编嵌入式白板。",
                bodyJA: "現在のドキュメントを参照するすべてのノート・PDF・ホワイトボードを一覧し、ローカルグラフ探索や埋め込みキャンバスの分割編集ができます。"
            )
        case .whiteboardStudio:
            return LeafspanProContextualPitch(
                feature: .whiteboardStudio,
                symbol: "flowchart",
                headlineEN: "Unlock Whiteboard Studio & OCR",
                headlineZH: "解锁流程图白板工作室与 OCR",
                headlineJA: "ホワイトボードスタジオ＆OCR を解除",
                bodyEN: "Convert Mermaid diagrams into draggable canvases in one click, recognize handwriting to Markdown, and export HD PNG/PDF.",
                bodyZH: "一键将 Mermaid 流程图转为可拖拽交互式画布，支持手写识别转 Markdown 与高清 PNG/PDF 导出。",
                bodyJA: "Mermaid 図をワンクリックで操作可能なキャンバスへ変換し、手書き文字の Markdown 認識や高精細 PNG/PDF 書き出しに対応します。"
            )
        case .pdfStudyExport:
            return LeafspanProContextualPitch(
                feature: .pdfStudyExport,
                symbol: "doc.text.magnifyingglass",
                headlineEN: "Unlock PDF Study Excerpts & Export",
                headlineZH: "解锁 PDF 框选摘录与批注导出",
                headlineJA: "PDF 学習抜粋＆注釈書き出しを解除",
                bodyEN: "Crop formulas or passages with clickable [p.N] backlinks, build review decks, and export all PDF highlights to Markdown.",
                bodyZH: "框选 PDF 公式与题目自动附带 [p.N] 回链，一键加入错题本，并将整份批注汇总导出为结构化 Markdown。",
                bodyJA: "数式や問題を囲んでクリック可能な [p.N] 逆リンク付きで抜粋し、復習ノートや PDF ハイライトの Markdown まとめ書き出しが行えます。"
            )
        case .indexedLibraries:
            return LeafspanProContextualPitch(
                feature: .indexedLibraries,
                symbol: "folder.badge.magnifyingglass",
                headlineEN: "Unlock Multi-Folder Full-Text Search",
                headlineZH: "解锁多目录离线全文检索",
                headlineJA: "複数フォルダの全文検索を解除",
                bodyEN: "Your active workspace is always free to search. Add unlimited extra folders on Mac to Leafspan's instant offline index.",
                bodyZH: "当前工作区始终免费搜索；升级 Pro 可在 Mac 端添加更多文件夹，实现毫秒级离线跨库全文检索。",
                bodyJA: "現在のワークスペース検索はずっと無料です。Pro では Mac 版で任意の追加フォルダをオフライン全文インデックスへ無制限に登録できます。"
            )
        }
    }

    public static func orderedBenefits(highlighting feature: LeafspanProFeature?) -> [LeafspanProBenefit] {
        guard let feature,
              let index = benefits.firstIndex(where: { $0.feature == feature }),
              index > 0 else {
            return benefits
        }
        var reordered = benefits
        let item = reordered.remove(at: index)
        reordered.insert(item, at: 0)
        return reordered
    }

    public static let trustHighlights: [LeafspanProTrustHighlight] = [
        LeafspanProTrustHighlight(
            id: "oneTime",
            symbol: "checkmark.seal.fill",
            titleEN: "Pay Once",
            titleZH: "一次买断",
            titleJA: "買い切り"
        ),
        LeafspanProTrustHighlight(
            id: "universal",
            symbol: "macbook.and.ipad",
            titleEN: "Mac · iPad · iPhone",
            titleZH: "三端通用",
            titleJA: "Mac・iPad・iPhone"
        ),
        LeafspanProTrustHighlight(
            id: "localFirst",
            symbol: "folder.fill",
            titleEN: "Zero Lock-In",
            titleZH: "任意文件夹零锁定",
            titleJA: "ロックインなし"
        )
    ]

    public static let benefits: [LeafspanProBenefit] = [
        LeafspanProBenefit(
            id: "mindMap",
            feature: .mindMap,
            symbol: "point.3.connected.trianglepath.dotted",
            titleEN: "Editable Mind Maps & Outline Sync",
            titleZH: "可编辑思维导图与多格式互通",
            titleJA: "編集可能なマインドマップ＆形式連携",
            detailEN: "Edit Markdown outlines directly on an interactive mind map canvas, with MindNode, XMind, and OPML import/export.",
            detailZH: "在思维导图画布上实时双向编辑 Markdown 大纲，支持 MindNode、XMind 与 OPML 导入导出。",
            detailJA: "マインドマップ上で Markdown アウトラインを直接双方向編集でき、MindNode・XMind・OPML の入出力に対応します。",
            badgeEN: "Popular",
            badgeZH: "热门",
            badgeJA: "人気"
        ),
        LeafspanProBenefit(
            id: "pdfStudyExport",
            feature: .pdfStudyExport,
            symbol: "doc.text.magnifyingglass",
            titleEN: "PDF Region Excerpts & Study Export",
            titleZH: "PDF 框选摘录、错题本与批注导出",
            titleJA: "PDF 範囲抜粋・復習ノート・注釈書き出し",
            detailEN: "Crop formulas and passages with clickable [p.N] backlinks, organize review decks, and export all PDF highlights to Markdown.",
            detailZH: "框选 PDF 题目与公式生成可点击 [p.N] 回链、一键收集错题本，并将整份 PDF 批注汇总导出为结构化 Markdown。",
            detailJA: "数式や問題を範囲選択してクリック可能な [p.N] 逆リンクを生成し、復習ノート整理や全ハイライトの Markdown 書き出しが行えます。"
        ),
        LeafspanProBenefit(
            id: "whiteboardStudio",
            feature: .whiteboardStudio,
            symbol: "flowchart",
            titleEN: "Whiteboard Studio, Diagrams & OCR",
            titleZH: "交互式流程图白板、Mermaid 转画布与 OCR",
            titleJA: "ホワイトボードスタジオ・図表変換・OCR",
            detailEN: "Convert Mermaid diagrams into draggable canvases in one click, recognize handwriting to Markdown, and export HD PNG/PDF.",
            detailZH: "一键将 Mermaid 流程图转为可拖拽交互式画布，支持手写识别转 Markdown 与高清 PNG/PDF 导出。",
            detailJA: "Mermaid 図をワンクリックで操作可能なホワイトボードへ変換し、手書きの Markdown 文字認識と高精細 PNG/PDF 書き出しに対応します。"
        ),
        LeafspanProBenefit(
            id: "relationships",
            feature: .relationships,
            symbol: "circle.hexagongrid",
            titleEN: "Backlinks & Local Knowledge Graph",
            titleZH: "双向反链、局部知识图谱与跨文档联编",
            titleJA: "バックリンク＆ローカル知識グラフ",
            detailEN: "Track cross-folder links across notes, whiteboards, and PDFs, explore local graphs, and edit embedded canvases side by side.",
            detailZH: "自动追踪 Markdown、白板与 PDF 的跨文件夹反链、局部知识图谱与嵌入式白板分屏联编。",
            detailJA: "フォルダを跨いだノート・ホワイトボード・PDF 間の参照、ローカルグラフ探索、埋め込みキャンバスの並列編集が行えます。"
        ),
        LeafspanProBenefit(
            id: "indexedLibraries",
            feature: .indexedLibraries,
            symbol: "folder.badge.magnifyingglass",
            titleEN: "Multi-Folder Full-Text Search (Mac)",
            titleZH: "多目录离线全文检索（Mac）",
            titleJA: "複数フォルダ全文検索（Mac）",
            detailEN: "Index additional folders into Leafspan's instant offline full-text and PDF search on macOS.",
            detailZH: "在 Mac 端将更多文件夹纳入嵌入式离线全文与 PDF 索引，毫秒级跨库检索。",
            detailJA: "macOS 版で追加フォルダを登録し、オフラインの全文・PDF 検索対象を瞬時に横断できます。"
        )
    ]

    public static let tierComparisonRows: [LeafspanProComparisonRow] = [
        LeafspanProComparisonRow(
            id: "markdownWriting",
            capabilityEN: "Live Markdown, Voice Notes, /Slash & Tags",
            capabilityZH: "所见即所得、离线语音闪记、/命令与标签",
            capabilityJA: "ライブ Markdown、音声メモ、/コマンド＆タグ",
            freeTierEN: "Free",
            freeTierZH: "免费",
            freeTierJA: "無料",
            proTierEN: "Included",
            proTierZH: "包含",
            proTierJA: "含む",
            includedInFree: true
        ),
        LeafspanProComparisonRow(
            id: "localFiles",
            capabilityEN: "Any Folder Files, PDF Reader & Basic Ink",
            capabilityZH: "任意文件夹原文件、PDF 精读与基础手写",
            capabilityJA: "任意フォルダのファイル、PDF 閲覧＆基本手書き",
            freeTierEN: "Free",
            freeTierZH: "免费",
            freeTierJA: "無料",
            proTierEN: "Included",
            proTierZH: "包含",
            proTierJA: "含む",
            includedInFree: true
        ),
        LeafspanProComparisonRow(
            id: "mindMapInterchange",
            capabilityEN: "Editable Mind Maps & MindNode / XMind / OPML",
            capabilityZH: "可编辑思维导图与 MindNode / XMind / OPML",
            capabilityJA: "編集可能なマインドマップ＆形式入出力",
            freeTierEN: "Preview",
            freeTierZH: "仅预览",
            freeTierJA: "プレビュー",
            proTierEN: "Full",
            proTierZH: "完整",
            proTierJA: "完全対応",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "pdfAndLibraries",
            capabilityEN: "PDF Region Excerpts, Review Deck & Export",
            capabilityZH: "PDF 框选公式摘录、错题本与批注导出",
            capabilityJA: "PDF 範囲抜粋、復習ノート＆注釈書き出し",
            freeTierEN: "—",
            freeTierZH: "—",
            freeTierJA: "—",
            proTierEN: "Pro",
            proTierZH: "Pro",
            proTierJA: "Pro",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "flowchartStudio",
            capabilityEN: "Whiteboard Studio, Diagram Canvas & OCR",
            capabilityZH: "流程图白板工作室、Mermaid 转画布与 OCR",
            capabilityJA: "ホワイトボードスタジオ、図表キャンバス＆OCR",
            freeTierEN: "—",
            freeTierZH: "—",
            freeTierJA: "—",
            proTierEN: "Pro",
            proTierZH: "Pro",
            proTierJA: "Pro",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "knowledgeGraph",
            capabilityEN: "Backlinks, Knowledge Graph & Split Canvas",
            capabilityZH: "双向反链、局部知识图谱与白板分屏联编",
            capabilityJA: "バックリンク、知識グラフ＆分割キャンバス",
            freeTierEN: "—",
            freeTierZH: "—",
            freeTierJA: "—",
            proTierEN: "Pro",
            proTierZH: "Pro",
            proTierJA: "Pro",
            includedInFree: false
        ),
        LeafspanProComparisonRow(
            id: "indexedLibraries",
            capabilityEN: "Multi-Folder Offline Search (Mac)",
            capabilityZH: "多目录扩展离线全文检索（Mac）",
            capabilityJA: "複数フォルダ オフライン全文検索（Mac）",
            freeTierEN: "1 Vault",
            freeTierZH: "当前库",
            freeTierJA: "1ライブラリ",
            proTierEN: "Unlimited",
            proTierZH: "无限制",
            proTierJA: "無制限",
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
    case restoreCancelled = "Restore cancelled."
    case noPurchaseFound = "No Pro purchase found for this Apple Account."
    case restoreFailed = "Could not restore purchases. Try again when online."
    case entitlementUpToDate = "Pro status is active on this device."
    case entitlementNotActive = "No active Pro entitlement found on this device. Try Restore Purchases if you bought Pro on another device."

    private static let translations: [Self: (zh: String, ja: String)] = [
        .transactionUnverified: ("交易无法验证。", "取引を検証できませんでした。"),
        .productUnavailable: ("当前 App Store 商店暂未提供 Pro。", "この App Store ではまだ Pro を利用できません。"),
        .productLoadFailed: ("无法从 App Store 加载 Pro，请稍后重试。", "App Store から Pro を読み込めませんでした。しばらくしてからもう一度お試しください。"),
        .proUnlocked: ("Pro 已解锁。", "Pro がロック解除されました。"),
        .purchaseProcessing: ("购买正在处理中。", "購入を処理しています。"),
        .verificationFailed: ("购买验证失败，Pro 仍保持锁定。", "購入の検証に失敗しました。Pro はロックされたままです。"),
        .purchasePending: ("购买正在等待批准，验证通过后将解锁 Pro。", "購入は承認待ちです。確認後に Pro がロック解除されます。"),
        .purchaseCancelled: ("已取消购买。", "購入がキャンセルされました。"),
        .unexpectedPurchaseResult: ("App Store 返回了未知的购买结果。", "App Store から予期しない購入結果が返されました。"),
        .purchaseFailed: ("购买失败；你的笔记没有任何改动。", "購入に失敗しました。ノートは変更されていません。"),
        .purchaseRestored: ("已恢复 Pro 购买。", "Pro の購入を復元しました。"),
        .restoreCancelled: ("已取消恢复购买。", "購入の復元がキャンセルされました。"),
        .noPurchaseFound: ("此 Apple 账户未找到 Pro 购买记录。", "この Apple Account の Pro 購入履歴が見つかりません。"),
        .restoreFailed: ("无法恢复购买，请联网后重试。", "購入を復元できませんでした。オンラインで再試行してください。"),
        .entitlementUpToDate: ("当前设备已激活 Pro 权益。", "このデバイスで Pro の権利が有効です。"),
        .entitlementNotActive: ("当前设备未检测到有效 Pro 权益；如已在其他设备购买，请尝试「恢复购买」。", "このデバイスで有効な Pro の権利が見つかりませんでした。別のデバイスで購入済みの場合は「購入を復元」をお試しください。")
    ]

    public func localized(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english:
            return rawValue
        case .simplifiedChinese:
            return Self.translations[self]?.zh ?? rawValue
        case .japanese:
            return Self.translations[self]?.ja ?? rawValue
        }
    }

    public func localized(chinese: Bool) -> String {
        localized(language: chinese ? .simplifiedChinese : .english)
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
                        switch result {
                        case .verified(let transaction):
                            guard LeafspanProPurchases.shouldHandleTransactionUpdate(
                                productID: transaction.productID,
                                productType: transaction.productType
                            ) else {
                                continue
                            }
                            await onVerified()
                            await transaction.finish()
                        case .unverified(let transaction, _):
                            guard LeafspanProPurchases.shouldHandleTransactionUpdate(
                                productID: transaction.productID,
                                productType: transaction.productType
                            ) else {
                                continue
                            }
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
    @Published public private(set) var isLoadingProduct = false
    @Published public private(set) var hasAttemptedProductLoad = false
    @Published public private(set) var statusMessage: LeafspanProPurchaseStatusMessage?

    public var ctaState: LeafspanProCTAState {
        LeafspanProAccess.ctaState(
            isLocalQA: isLocalQA,
            unlocked: unlocked,
            busy: busy,
            isLoadingProduct: isLoadingProduct,
            hasAttemptedProductLoad: hasAttemptedProductLoad,
            displayPrice: product?.displayPrice
        )
    }

    public var message: String? {
        statusMessage?.rawValue
    }

    public func localizedMessage(language: LeafspanStudyLanguage) -> String? {
        statusMessage?.localized(language: language)
    }

    public func localizedMessage(chinese: Bool) -> String? {
        localizedMessage(language: chinese ? .simplifiedChinese : .english)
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
        isLoadingProduct = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isLoadingProduct = false
                self.hasAttemptedProductLoad = true
            }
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
                 .unexpectedPurchaseResult, .purchaseFailed, .restoreCancelled,
                 .noPurchaseFound, .restoreFailed, .entitlementNotActive:
                statusMessage = nil
            case .proUnlocked, .purchaseRestored, .purchaseProcessing, .entitlementUpToDate, nil:
                break
            }
        } else {
            switch statusMessage {
            case .proUnlocked, .purchaseRestored, .purchaseProcessing, .entitlementUpToDate:
                statusMessage = nil
            case .productUnavailable, .productLoadFailed, .transactionUnverified,
                 .verificationFailed, .purchasePending, .purchaseCancelled,
                 .unexpectedPurchaseResult, .purchaseFailed, .restoreCancelled,
                 .noPurchaseFound, .restoreFailed, .entitlementNotActive, nil:
                break
            }
        }
    }

    public func verifyEntitlementStatus() async {
        guard !isLocalQA, !busy else { return }
        busy = true
        defer { busy = false }
        statusMessage = nil
        await refreshEntitlement()
        statusMessage = unlocked ? .entitlementUpToDate : .entitlementNotActive
    }

    static func shouldHandleTransactionUpdate(
        productID: String,
        productType: Product.ProductType
    ) -> Bool {
        productID == LeafspanProAccess.productID && productType == .nonConsumable
    }

    static func isUserCancelledError(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let storeKitError = error as? StoreKitError, case .userCancelled = storeKitError {
            return true
        }
        return false
    }

    static func statusMessage(forPurchaseError error: Error) -> LeafspanProPurchaseStatusMessage {
        isUserCancelledError(error) ? .purchaseCancelled : .purchaseFailed
    }

    static func statusMessage(forRestoreError error: Error) -> LeafspanProPurchaseStatusMessage {
        isUserCancelledError(error) ? .restoreCancelled : .restoreFailed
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
            statusMessage = Self.statusMessage(forPurchaseError: error)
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
            statusMessage = Self.statusMessage(forRestoreError: error)
        }
    }
}
