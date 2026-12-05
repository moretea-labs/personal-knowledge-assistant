import SwiftUI

enum IPadCompanionPane: Hashable {
    case primary
    case companion
}

struct IPadCompanionHost<Primary: View, Companion: View>: View {
    @Binding var activePane: IPadCompanionPane

    let primaryTitle: String
    let companionTitle: String
    var splitThreshold: CGFloat = 840
    let primary: Primary
    let companion: Companion

    init(
        activePane: Binding<IPadCompanionPane>,
        primaryTitle: String,
        companionTitle: String,
        splitThreshold: CGFloat = 840,
        @ViewBuilder primary: () -> Primary,
        @ViewBuilder companion: () -> Companion
    ) {
        _activePane = activePane
        self.primaryTitle = primaryTitle
        self.companionTitle = companionTitle
        self.splitThreshold = splitThreshold
        self.primary = primary()
        self.companion = companion()
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if geometry.size.width < splitThreshold {
                    Picker(
                        String(localized: "Companion View"),
                        selection: $activePane
                    ) {
                        Text(primaryTitle).tag(IPadCompanionPane.primary)
                        Text(companionTitle).tag(IPadCompanionPane.companion)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                if geometry.size.width >= splitThreshold {
                    HStack(spacing: 0) {
                        primary
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        Rectangle()
                            .fill(Color.primary.opacity(0.09))
                            .frame(width: 1)

                        companion
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    switch activePane {
                    case .primary:
                        primary
                    case .companion:
                        companion
                    }
                }
            }
        }
    }
}
