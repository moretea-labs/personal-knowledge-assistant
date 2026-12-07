import LeafspanShared
import StoreKit
import SwiftUI

struct IPadProPaywallView: View {
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var chinese: Bool {
        locale.identifier.lowercased().hasPrefix("zh")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(appearance.theme.accent)
                            Text(String(localized: "Leafspan Pro"))
                                .font(.title2.weight(.bold))
                                .foregroundStyle(appearance.theme.ink)
                            LeafspanProBadge()
                        }

                        Text(String(localized: "One-time purchase across Mac & iPad. Your original Markdown, PDF, and handwritten files always stay free to read and edit."))
                            .font(.subheadline)
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 14) {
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

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(benefit.title(chinese: chinese))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                    Text(benefit.detail(chinese: chinese))
                                        .font(.caption)
                                        .foregroundStyle(appearance.theme.secondaryInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(appearance.theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                    )

                    VStack(spacing: 10) {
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
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(purchases.busy || purchases.product == nil)
                            .accessibilityIdentifier("leafspan.ipad.pro.purchase")

                            if purchases.product == nil {
                                Button(String(localized: "Retry Loading Pro")) {
                                    Task { await purchases.loadProduct() }
                                }
                                .font(.subheadline)
                                .disabled(purchases.busy)
                            }
                        }

                        if !purchases.isLocalQA {
                            Button(String(localized: "Restore Purchases")) {
                                Task { await purchases.restore() }
                            }
                            .font(.subheadline)
                            .disabled(purchases.busy)
                            .accessibilityIdentifier("leafspan.ipad.pro.restore")
                        }

                        if let message = purchases.message {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(appearance.theme.secondaryInk)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(24)
            }
            .background(appearance.theme.canvas.ignoresSafeArea())
            .navigationTitle(String(localized: "Leafspan Pro"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) {
                        dismiss()
                    }
                }
            }
            .task {
                await purchases.start()
            }
        }
    }
}
