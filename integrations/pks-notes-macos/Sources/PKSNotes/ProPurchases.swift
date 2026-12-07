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
    @Published private(set) var message: String?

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

    private func mirrorCoreState() {
        product = core.product
        unlocked = core.unlocked
        busy = core.busy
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
    @EnvironmentObject private var purchases: ProPurchases
    @Environment(\.notesLanguage) private var language
    @Environment(\.dismiss) private var dismiss

    private var chinese: Bool {
        language.resolved == .simplifiedChinese
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Label(language.text("Leafspan Pro"), systemImage: "sparkles")
                    .font(.title2.weight(.semibold))
                if purchases.unlocked || ProAccess.isLocalQA {
                    LeafspanProBadge()
                }
                Spacer(minLength: 8)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .help(language.text("Close"))
                .accessibilityLabel(language.text("Close"))
                .accessibilityIdentifier("pks-pro-close")
                .keyboardShortcut(.cancelAction)
            }

            Text(
                chinese
                    ? "一次性买断，无订阅。解锁 Mac 与 iPad 全部高级知识工作流，原始笔记文件始终自由读写。"
                    : "One-time purchase, no subscription. Unlocks advanced knowledge workflows across Mac & iPad while your original files always remain free to read and edit."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 11) {
                ForEach(LeafspanProAccess.benefits) { benefit in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: benefit.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 20, height: 20)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(benefit.title(chinese: chinese))
                                .font(.subheadline.weight(.medium))
                            Text(benefit.detail(chinese: chinese))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                if ProAccess.isLocalQA {
                    Label(
                        language.text("QA preview — purchases disabled"),
                        systemImage: "hammer.circle"
                    )
                    .foregroundStyle(.secondary)
                    .font(.headline)
                } else if purchases.unlocked {
                    Label(
                        language.text("Pro unlocked"),
                        systemImage: "checkmark.seal.fill"
                    )
                    .foregroundStyle(.green)
                    .font(.headline)
                } else {
                    Button {
                        Task { await purchases.purchase() }
                    } label: {
                        if purchases.busy {
                            ProgressView().controlSize(.small)
                        } else if let product = purchases.product {
                            Text("\(language.text("Unlock Pro")) · \(product.displayPrice)")
                        } else {
                            Text(language.text("Pro not currently available"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(purchases.busy || purchases.product == nil)
                    .accessibilityIdentifier("pks-purchase-pro")
                }

                if !ProAccess.isLocalQA && purchases.product == nil && !purchases.unlocked {
                    Button(language.text("Retry Loading Pro")) {
                        Task { await purchases.loadProduct() }
                    }
                    .disabled(purchases.busy)
                }

                Spacer(minLength: 0)

                if !ProAccess.isLocalQA {
                    Button(language.text("Restore Purchases")) {
                        Task { await purchases.restore() }
                    }
                    .disabled(purchases.busy)
                    .accessibilityIdentifier("pks-restore-purchases")
                }
            }

            if let message = purchases.message {
                Text(language.text(message))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 500)
        .task { await purchases.start() }
    }
}
