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

    private var language: LeafspanStudyLanguage {
        LeafspanStudyLanguage.resolve(locale: locale)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let highlightedFeature {
                        contextualSpotlightCard(for: highlightedFeature)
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
                        .accessibilityIdentifier("leafspan.ipad.pro.close")
                }
            }
            .task { await purchases.start() }
        }
    }

    private func contextualSpotlightCard(for feature: LeafspanProFeature) -> some View {
        let pitch = LeafspanProAccess.contextualPitch(for: feature)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: pitch.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(appearance.theme.accent)
                .frame(width: 34, height: 34)
                .background(appearance.theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(pitch.headline(language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(appearance.theme.ink)
                    LeafspanProBadge(compact: true)
                }
                Text(pitch.body(language: language))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.28), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.ipad.pro.contextualSpotlight")
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                    Text(LeafspanProAccess.heroHeadline(language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(LeafspanProAccess.heroSubheadline(language: language))
                .font(.caption)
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
        HStack(spacing: 8) {
            ForEach(LeafspanProAccess.trustHighlights) { item in
                VStack(spacing: 4) {
                    Image(systemName: item.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.accent)
                    Text(item.title(language: language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(appearance.theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
            }
        }
    }

    private var benefitsCard: some View {
        let orderedBenefits = LeafspanProAccess.orderedBenefits(highlighting: highlightedFeature)
        return VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Everything Included in Pro"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            ForEach(orderedBenefits) { benefit in
                let isHighlighted = benefit.feature == highlightedFeature
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: benefit.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(appearance.theme.accent)
                        .frame(width: 30, height: 30)
                        .background(
                            appearance.theme.accent.opacity(isHighlighted ? 0.20 : 0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .top, spacing: 6) {
                            Text(benefit.title(language: language))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if let badge = benefit.badge(language: language) {
                                Text(badge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(appearance.theme.accent.opacity(0.14), in: Capsule())
                                    .fixedSize()
                            }
                        }
                        Text(benefit.detail(language: language))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(isHighlighted ? 10 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isHighlighted ? appearance.theme.accent.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 1))
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Free Forever vs. Leafspan Pro"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            VStack(spacing: 0) {
                HStack {
                    Text(String(localized: "Capability")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(localized: "Free")).frame(width: horizontalSizeClass == .compact ? 54 : 64, alignment: .center)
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
                        Text(row.capability(language: language))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(row.freeTier(language: language))
                            .font(.caption2.weight(row.includedInFree ? .medium : .regular))
                            .foregroundStyle(row.includedInFree ? appearance.theme.ink : appearance.theme.mutedInk)
                            .frame(width: horizontalSizeClass == .compact ? 54 : 64, alignment: .center)
                        Text(row.proTier(language: language))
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
            switch purchases.ctaState {
            case .localQA:
                Label(String(localized: "QA Preview — Purchases Disabled"), systemImage: "hammer.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.theme.secondaryInk)
            case .unlocked:
                Label(String(localized: "Pro Unlocked"), systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
            case .busy:
                Button {} label: {
                    HStack(spacing: 8) {
                        Spacer()
                        ProgressView().tint(.white)
                        Text(String(localized: "Processing…"))
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(true)
                .accessibilityIdentifier("leafspan.ipad.pro.purchase")
            case .loadingPrice:
                Button {} label: {
                    HStack(spacing: 8) {
                        Spacer()
                        ProgressView().tint(.white)
                        Text(String(localized: "Loading App Store price…"))
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(true)
                .accessibilityIdentifier("leafspan.ipad.pro.purchase")
            case .ready(let displayPrice):
                Button {
                    Task { await purchases.purchase() }
                } label: {
                    HStack {
                        Spacer()
                        Text("\(String(localized: "Unlock Pro")) · \(displayPrice)")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .accessibilityIdentifier("leafspan.ipad.pro.purchase")
            case .unavailable:
                Button {} label: {
                    HStack {
                        Spacer()
                        Text(String(localized: "Pro Not Currently Available"))
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(true)
                .accessibilityIdentifier("leafspan.ipad.pro.purchase")

                Button(String(localized: "Retry Loading Pro")) {
                    Task { await purchases.loadProduct() }
                }
                .font(.footnote)
                .disabled(purchases.busy)
            }

            if !purchases.isLocalQA && !purchases.unlocked {
                Text(LeafspanProAccess.pricingReassurance(language: language))
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .multilineTextAlignment(.center)
            }

            if !purchases.isLocalQA {
                HStack(spacing: 16) {
                    Button(String(localized: "Restore Purchases")) {
                        Task { await purchases.restore() }
                    }
                    .font(.footnote)
                    .disabled(purchases.busy)
                    .accessibilityIdentifier("leafspan.ipad.pro.restore")

                    Button(LeafspanProAccess.refreshEntitlementTitle(language: language)) {
                        Task { await purchases.verifyEntitlementStatus() }
                    }
                    .font(.footnote)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .disabled(purchases.busy)
                    .accessibilityIdentifier("leafspan.ipad.pro.refreshStatus")
                }
            }

            VStack(spacing: 4) {
                Text(LeafspanProAccess.purchaseDisclosure(language: language))
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .multilineTextAlignment(.center)
                HStack(spacing: 14) {
                    Link(
                        LeafspanProAccess.privacyLinkTitle(language: language),
                        destination: LeafspanProAccess.privacyPolicyURL
                    )
                    .font(.caption2)
                    .accessibilityIdentifier("leafspan.ipad.pro.privacyLink")
                    Link(
                        LeafspanProAccess.supportLinkTitle(language: language),
                        destination: LeafspanProAccess.supportURL
                    )
                    .font(.caption2)
                    .accessibilityIdentifier("leafspan.ipad.pro.supportLink")
                }
            }

            if let message = purchases.localizedMessage(language: language) {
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

    private var language: LeafspanStudyLanguage {
        LeafspanStudyLanguage.resolve(locale: locale)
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
                                    Text(card.title(language: language))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                    if let badge = card.badge(language: language) {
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
                                Text(card.summary(language: language))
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
                    .accessibilityIdentifier("leafspan.featureGuide.createStarterGuide")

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
                    .accessibilityIdentifier("leafspan.featureGuide.proCTA")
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
                        .accessibilityIdentifier("leafspan.featureGuide.close")
                }
            }
        }
    }
}
