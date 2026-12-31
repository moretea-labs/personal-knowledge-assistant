import Combine
import LeafspanShared
import StoreKit
import SwiftUI

enum ProAccess {
    static let productID = LeafspanProAccess.productID
    typealias Feature = LeafspanProFeature

    static var isLocalQA: Bool {
        #if LEAFSPAN_LOCAL_REVIEW
        // Explicit, separately compiled local review build of the single
        // installed app. The ordinary Release build never defines this flag.
        // This is feature access for QA, NOT a verified StoreKit entitlement.
        Bundle.main.bundleIdentifier == "com.moretea.pks.notes"
        #elseif DEBUG
        // Isolated fixture identity and explicit argument for DEBUG tests.
        Bundle.main.bundleIdentifier == "com.moretea.pks.notes.qa.fixture"
            && ProcessInfo.processInfo.arguments.contains("--pks-qa-pro")
        #else
        false
        #endif
    }

    static func allows(_ feature: Feature, unlocked: Bool) -> Bool {
        LeafspanProAccess.allows(feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }

    static func shouldShowBadge(for feature: Feature, unlocked: Bool) -> Bool {
        LeafspanProAccess.shouldShowProBadge(for: feature, unlocked: unlocked, isLocalQA: isLocalQA)
    }
}

@MainActor
final class ProPurchases: ObservableObject {
    @Published private(set) var product: Product?
    @Published private(set) var unlocked = false
    @Published private(set) var busy = false
    @Published private(set) var isLoadingProduct = false
    @Published private(set) var hasAttemptedProductLoad = false
    @Published private(set) var message: String?

    var ctaState: LeafspanProCTAState {
        LeafspanProAccess.ctaState(
            isLocalQA: ProAccess.isLocalQA,
            unlocked: unlocked,
            busy: busy,
            isLoadingProduct: isLoadingProduct,
            hasAttemptedProductLoad: hasAttemptedProductLoad,
            displayPrice: product?.displayPrice
        )
    }

    private let core: LeafspanProPurchases
    private var coreObserver: AnyCancellable?

    init() {
        let core = LeafspanProPurchases(isLocalQA: ProAccess.isLocalQA)
        self.core = core
        self.coreObserver = core.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.mirrorCoreState()
            }
        }
    }

    func allows(_ feature: ProAccess.Feature) -> Bool {
        ProAccess.allows(feature, unlocked: unlocked)
    }

    func shouldShowBadge(for feature: ProAccess.Feature) -> Bool {
        ProAccess.shouldShowBadge(for: feature, unlocked: unlocked)
    }

    func localizedMessage(language: LeafspanStudyLanguage) -> String? {
        core.localizedMessage(language: language)
    }

    private func mirrorCoreState() {
        product = core.product
        unlocked = core.unlocked
        busy = core.busy
        isLoadingProduct = core.isLoadingProduct
        hasAttemptedProductLoad = core.hasAttemptedProductLoad
        message = core.message
    }

    func start() async {
        await core.start()
        mirrorCoreState()
    }

    func loadProduct() async {
        await core.loadProduct()
        mirrorCoreState()
    }

    func refreshEntitlement() async {
        await core.refreshEntitlement()
        mirrorCoreState()
    }

    func verifyEntitlementStatus() async {
        busy = true
        await core.verifyEntitlementStatus()
        mirrorCoreState()
    }

    func purchase() async {
        busy = true
        await core.purchase()
        mirrorCoreState()
    }

    func restore() async {
        busy = true
        await core.restore()
        mirrorCoreState()
    }
}

struct ProSettingsView: View {
    var highlightedFeature: LeafspanProFeature? = nil
    var isEmbeddedInSettings: Bool = false

    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @Environment(\.dismiss) private var dismiss

    private var studyLanguage: LeafspanStudyLanguage {
        switch language.resolved {
        case .simplifiedChinese: return .simplifiedChinese
        case .japanese: return .japanese
        case .english, .system: return .english
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let highlightedFeature {
                        contextualSpotlightCard(for: highlightedFeature)
                    }
                    heroHeader
                    trustStrip
                    benefitsSection
                    comparisonSection
                }
                .padding(.horizontal, isEmbeddedInSettings ? 24 : 20)
                .padding(.vertical, 20)
            }
            Divider()
            purchaseFooter
                .padding(.horizontal, isEmbeddedInSettings ? 24 : 20)
                .padding(.vertical, 14)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(
            minWidth: isEmbeddedInSettings ? nil : 540,
            maxWidth: isEmbeddedInSettings ? .infinity : 600,
            minHeight: isEmbeddedInSettings ? nil : 580,
            maxHeight: isEmbeddedInSettings ? .infinity : 680
        )
        .task { await purchases.start() }
    }

    private func contextualSpotlightCard(for feature: LeafspanProFeature) -> some View {
        let pitch = LeafspanProAccess.contextualPitch(for: feature)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: pitch.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(pitch.headline(language: studyLanguage))
                        .font(.subheadline.weight(.bold))
                    LeafspanProBadge(compact: true)
                }
                Text(pitch.body(language: studyLanguage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
        )
        .accessibilityIdentifier("pks-pro-contextual-spotlight")
    }

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(language.text("Leafspan Pro"))
                            .font(.title3.weight(.bold))
                        if purchases.unlocked || ProAccess.isLocalQA {
                            LeafspanProBadge()
                        }
                    }
                    Text(LeafspanProAccess.heroHeadline(language: studyLanguage))
                        .font(.subheadline.weight(.semibold))
                    Text(LeafspanProAccess.heroSubheadline(language: studyLanguage))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !isEmbeddedInSettings {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(language.text("Close"))
                    .accessibilityLabel(language.text("Close"))
                    .accessibilityIdentifier("pks-pro-close")
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(15)
        .background(
            LinearGradient(
                colors: [Color.accentColor.opacity(0.10), Color.accentColor.opacity(0.03)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        )
    }

    private var trustStrip: some View {
        HStack(spacing: 8) {
            ForEach(LeafspanProAccess.trustHighlights) { item in
                HStack(spacing: 5) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(item.title(language: studyLanguage))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var benefitsSection: some View {
        let orderedBenefits = LeafspanProAccess.orderedBenefits(highlighting: highlightedFeature)
        return VStack(alignment: .leading, spacing: 10) {
            Text(language.localized(en: "Everything Included in Pro", zh: "Pro 专属工作流", ja: "Pro に含まれるすべての機能"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(orderedBenefits) { benefit in
                    let isHighlighted = benefit.feature == highlightedFeature
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: benefit.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Color.accentColor.opacity(isHighlighted ? 0.20 : 0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(benefit.title(language: studyLanguage))
                                    .font(.subheadline.weight(.semibold))
                                if let badge = benefit.badge(language: studyLanguage) {
                                    Text(badge)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                            }
                            Text(benefit.detail(language: studyLanguage))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(isHighlighted ? 8 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isHighlighted ? Color.accentColor.opacity(0.07) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
        }
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(language.localized(en: "Free Forever vs. Leafspan Pro", zh: "免费版 vs. Pro 能力对比", ja: "無料版 vs. Leafspan Pro 機能比較"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                HStack {
                    Text(language.localized(en: "Capability", zh: "能力项", ja: "機能")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(language.localized(en: "Free", zh: "免费版", ja: "無料")).frame(width: 78, alignment: .center)
                    Text("Pro").frame(width: 78, alignment: .center).foregroundStyle(Color.accentColor)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.04))

                ForEach(LeafspanProAccess.tierComparisonRows) { row in
                    Divider()
                    HStack(spacing: 8) {
                        Text(row.capability(language: studyLanguage))
                            .font(.system(size: 11.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(row.freeTier(language: studyLanguage))
                            .font(.system(size: 11, weight: row.includedInFree ? .medium : .regular))
                            .foregroundStyle(row.includedInFree ? Color.primary : Color.secondary)
                            .frame(width: 78, alignment: .center)
                        Text(row.proTier(language: studyLanguage))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 78, alignment: .center)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75))
        }
    }

    private var purchaseFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                switch purchases.ctaState {
                case .localQA:
                    Label(language.text("QA preview — purchases disabled"), systemImage: "hammer.circle")
                        .foregroundStyle(.secondary)
                        .font(.headline)
                case .unlocked:
                    Label(language.text("Pro unlocked"), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .font(.headline)
                case .busy:
                    Button {} label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(language.localized(en: "Processing…", zh: "正在处理…", ja: "処理中…"))
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(true)
                    .accessibilityIdentifier("pks-purchase-pro")
                case .loadingPrice:
                    Button {} label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(language.localized(en: "Loading App Store price…", zh: "正在加载 App Store 价格…", ja: "App Store 価格を読み込み中…"))
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(true)
                    .accessibilityIdentifier("pks-purchase-pro")
                case .ready(let displayPrice):
                    Button {
                        Task { await purchases.purchase() }
                    } label: {
                        Text("\(language.text("Unlock Pro")) · \(displayPrice)")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("pks-purchase-pro")
                case .unavailable:
                    Button {} label: {
                        Text(language.text("Pro not currently available"))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(true)
                    .accessibilityIdentifier("pks-purchase-pro")

                    Button(language.text("Retry Loading Pro")) {
                        Task { await purchases.loadProduct() }
                    }
                    .disabled(purchases.busy)
                }

                Spacer(minLength: 0)

                if !ProAccess.isLocalQA {
                    Button(LeafspanProAccess.refreshEntitlementTitle(language: studyLanguage)) {
                        Task { await purchases.verifyEntitlementStatus() }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .disabled(purchases.busy)
                    .accessibilityIdentifier("pks-refresh-pro-status")

                    Button(language.text("Restore Purchases")) {
                        Task { await purchases.restore() }
                    }
                    .disabled(purchases.busy)
                    .accessibilityIdentifier("pks-restore-purchases")
                }
            }

            if !ProAccess.isLocalQA {
                if purchases.unlocked {
                    Text(language.localized(en: "One-time purchase · No subscription", zh: "一次买断 · 无订阅", ja: "買い切り · サブスクなし"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(LeafspanProAccess.pricingReassurance(language: studyLanguage))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Text(LeafspanProAccess.purchaseDisclosure(language: studyLanguage))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Link(
                    LeafspanProAccess.privacyLinkTitle(language: studyLanguage),
                    destination: LeafspanProAccess.privacyPolicyURL
                )
                .font(.caption2)
                .accessibilityIdentifier("pks-pro-privacy-link")
                Link(
                    LeafspanProAccess.supportLinkTitle(language: studyLanguage),
                    destination: LeafspanProAccess.supportURL
                )
                .font(.caption2)
                .accessibilityIdentifier("pks-pro-support-link")
            }

            if let localizedMessage = purchases.localizedMessage(language: studyLanguage) {
                Text(localizedMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
