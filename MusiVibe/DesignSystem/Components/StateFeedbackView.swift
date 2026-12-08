import SwiftUI

/// Semantic state variants rendered on the opaque content layer by `StateFeedbackView`.
enum StateFeedbackKind {
    case loading(messageKey: LocalizedStringKey)
    case empty(
        symbol: String,
        titleKey: LocalizedStringKey,
        messageKey: LocalizedStringKey,
        actionTitleKey: LocalizedStringKey? = nil,
        action: (@MainActor () -> Void)? = nil
    )
    case error(
        titleKey: LocalizedStringKey,
        messageKey: LocalizedStringKey,
        retryTitleKey: LocalizedStringKey? = nil,
        onRetry: (@MainActor () -> Void)? = nil
    )
}

/// Accessible, Dynamic Type AX5-safe feedback view for loading, empty, and error states.
struct StateFeedbackView: View {
    let kind: StateFeedbackKind

    init(_ kind: StateFeedbackKind) {
        self.kind = kind
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            feedbackBody
            ScrollView {
                feedbackBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var feedbackBody: some View {
        Group {
            switch kind {
            case .loading(let messageKey):
                ProgressView {
                    Text(messageKey)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppColors.labelSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .empty(let symbol, let titleKey, let messageKey, let actionTitleKey, let action):
                statusContent(
                    symbol: symbol,
                    isSymbolDecorative: true,
                    titleKey: titleKey,
                    messageKey: messageKey,
                    actionTitleKey: actionTitleKey,
                    action: action
                )
            case .error(let titleKey, let messageKey, let retryTitleKey, let onRetry):
                statusContent(
                    symbol: "exclamationmark.triangle.fill",
                    isSymbolDecorative: false,
                    titleKey: titleKey,
                    messageKey: messageKey,
                    actionTitleKey: retryTitleKey,
                    action: onRetry
                )
            }
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
        .padding(.vertical, AppMetrics.borderlessControlPadding)
    }

    private func statusContent(
        symbol: String,
        isSymbolDecorative: Bool,
        titleKey: LocalizedStringKey,
        messageKey: LocalizedStringKey,
        actionTitleKey: LocalizedStringKey?,
        action: (@MainActor () -> Void)?
    ) -> some View {
        VStack(spacing: AppMetrics.bezelControlPadding) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(AppColors.brandAccent)
                .accessibilityHidden(isSymbolDecorative)

            Text(titleKey)
                .font(AppTypography.sectionTitle)
                .foregroundStyle(AppColors.labelPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text(messageKey)
                .font(AppTypography.rowBody)
                .foregroundStyle(AppColors.labelSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitleKey, let action {
                Button {
                    action()
                } label: {
                    Text(actionTitleKey)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(
                            minWidth: AppMetrics.minTouchTarget,
                            minHeight: AppMetrics.minTouchTarget
                        )
                }
                .buttonStyle(.glassProminent)
                .tint(AppColors.primaryActionFill)
                .padding(.top, AppMetrics.bezelControlPadding)
            }
        }
    }
}
