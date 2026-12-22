import LeafspanShared
import StoreKit
import SwiftUI

struct IPadProPaywallView: View {
    var highlightedFeature: LeafspanProFeature? = nil

    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var chinese: Bool {
        locale.identifier.lowercased().hasPrefix("zh")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let highlightedFeature,
                       let benefit = LeafspanProAccess.benefits.first(where: { $0.feature == highlightedFeature }) {
                        HStack(spacing: 10) {
                            Image(systemName: benefit.symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.accent)
                            Text(benefit.title(chinese: chinese))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                            Spacer()
                            LeafspanProBadge()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appearance.theme.accent.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.28), lineWidth: 1))
                    }
                    heroCard
                    trustStrip
                    benefitsCard
                    comparisonCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            .background(appearance.theme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                purchaseFooter
            }
            .navigationTitle(String(localized: "Leafspan Pro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) { dismiss() }
                }
            }
            .task { await purchases.start() }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .frame(width: 36, height: 36)
                    .background(appearance.theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(String(localized: "Leafspan Pro"))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(appearance.theme.ink)
                        LeafspanProBadge()
                    }
                    Text(chinese ? "一次买断，三端永久解锁" : "One-time purchase across all Apple devices")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.accent)
                }
            }

            Text(chinese
                 ? "一次买断，无任何订阅。同时解锁 Mac、iPad 与 iPhone 全套高级知识工作流，你的原始 Markdown、PDF 与手写文件始终自由读写。"
                 : "One-time purchase with zero subscriptions. Unlock advanced workflows across Mac, iPad & iPhone while your original Markdown, PDF, and handwritten files always stay free.")
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [appearance.theme.accent.opacity(0.12), appearance.theme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(appearance.theme.accent.opacity(0.22), lineWidth: 1)
        )
    }

    private var trustStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LeafspanProAccess.trustHighlights) { item in
                    HStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.theme.accent)
                        Text(item.title(chinese: chinese))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appearance.theme.ink)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(appearance.theme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                }
            }
        }
    }

    private var benefitsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(chinese ? "Pro 专属工作流" : "Included in Leafspan Pro")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            ForEach(LeafspanProAccess.benefits) { benefit in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: benefit.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(appearance.theme.accent)
                        .frame(width: 30, height: 30)
                        .background(
                            appearance.theme.accent.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(benefit.title(chinese: chinese))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                            if let badge = benefit.badge(chinese: chinese) {
                                Text(badge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(appearance.theme.accent.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(benefit.detail(chinese: chinese))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 1))
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(chinese ? "免费版 vs. Pro 能力对比" : "Free Forever vs. Leafspan Pro")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            VStack(spacing: 0) {
                HStack {
                    Text(chinese ? "能力项" : "Capability").frame(maxWidth: .infinity, alignment: .leading)
                    Text(chinese ? "免费版" : "Free").frame(width: horizontalSizeClass == .compact ? 54 : 64, alignment: .center)
                    Text("Pro").frame(width: horizontalSizeClass == .compact ? 58 : 68, alignment: .center).foregroundStyle(appearance.theme.accent)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(appearance.theme.canvas.opacity(0.5))

                ForEach(LeafspanProAccess.tierComparisonRows) { row in
                    Divider().overlay(appearance.theme.hairline)
                    HStack(spacing: 6) {
                        Text(row.capability(chinese: chinese))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(row.freeTier(chinese: chinese))
                            .font(.caption2.weight(row.includedInFree ? .medium : .regular))
                            .foregroundStyle(row.includedInFree ? appearance.theme.ink : appearance.theme.mutedInk)
                            .frame(width: horizontalSizeClass == .compact ? 54 : 64, alignment: .center)
                        Text(row.proTier(chinese: chinese))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(width: horizontalSizeClass == .compact ? 58 : 68, alignment: .center)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
            }
            .background(appearance.theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 1))
        }
    }

    private var purchaseFooter: some View {
        VStack(spacing: 8) {
            if purchases.isLocalQA {
                Label(String(localized: "QA Preview — Purchases Disabled"), systemImage: "hammer.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.theme.secondaryInk)
            } else if purchases.unlocked {
                Label(String(localized: "Pro Unlocked"), systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
            } else {
                Button {
                    Task { await purchases.purchase() }
                } label: {
                    HStack {
                        Spacer()
                        if purchases.busy {
                            ProgressView().tint(.white)
                        } else if let product = purchases.product {
                            Text("\(String(localized: "Unlock Pro")) · \(product.displayPrice)")
                                .fontWeight(.semibold)
                        } else {
                            Text(String(localized: "Pro Not Currently Available"))
                                .fontWeight(.semibold)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(purchases.busy || purchases.product == nil)
                .accessibilityIdentifier("leafspan.ipad.pro.purchase")

                if purchases.product == nil {
                    Button(String(localized: "Retry Loading Pro")) {
                        Task { await purchases.loadProduct() }
                    }
                    .font(.footnote)
                    .disabled(purchases.busy)
                }
            }

            if !purchases.isLocalQA {
                Button(String(localized: "Restore Purchases")) {
                    Task { await purchases.restore() }
                }
                .font(.footnote)
                .disabled(purchases.busy)
                .accessibilityIdentifier("leafspan.ipad.pro.restore")
            }

            if let message = purchases.localizedMessage(chinese: chinese) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(appearance.theme.sidebarCanvas.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
        }
    }
}


struct IPadFeatureGuideView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let onCreateStarterGuide: () -> Void
    let onShowProPaywall: () -> Void

    private var chinese: Bool {
        locale.identifier.lowercased().hasPrefix("zh")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(LeafspanFeatureGuideCatalog.cards) { card in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: card.icon)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(appearance.theme.accent)
                                .frame(width: 30, height: 30)
                                .background(
                                    appearance.theme.accent.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(card.title(chinese: chinese))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                    if let badge = card.badge(chinese: chinese) {
                                        Text(badge)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(appearance.theme.accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(appearance.theme.accent.opacity(0.14), in: Capsule())
                                    }
                                    if card.isPro && !purchases.unlocked && !purchases.isLocalQA {
                                        LeafspanProBadge(compact: true)
                                    }
                                }
                                Text(card.summary(chinese: chinese))
                                    .font(.caption)
                                    .foregroundStyle(appearance.theme.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appearance.theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                    }
                }
                .padding(20)
            }
            .background(appearance.theme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                        onCreateStarterGuide()
                    } label: {
                        Label(String(localized: "Create Starter Guide"), systemImage: "book.pages")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button {
                        dismiss()
                        onShowProPaywall()
                    } label: {
                        Label(
                            purchases.unlocked ? String(localized: "Pro Unlocked") : String(localized: "Leafspan Pro"),
                            systemImage: purchases.unlocked ? "checkmark.seal.fill" : "sparkles"
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.theme.accent)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(appearance.theme.sidebarCanvas.ignoresSafeArea(edges: .bottom))
                .overlay(alignment: .top) {
                    Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                }
            }
            .navigationTitle(String(localized: "Feature Guide"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) { dismiss() }
                }
            }
        }
    }
}
