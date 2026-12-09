import SwiftUI

/// Accessible section header with Dynamic Type AX5 vertical stacking and an optional trailing action.
struct SectionHeaderView: View {
    let titleKey: LocalizedStringKey
    let actionTitleKey: LocalizedStringKey?
    let action: (@MainActor () -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ titleKey: LocalizedStringKey,
        actionTitleKey: LocalizedStringKey? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        self.titleKey = titleKey
        self.actionTitleKey = actionTitleKey
        self.action = action
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    titleView
                    actionButton(alignment: .leading)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: AppMetrics.bezelControlPadding) {
                    titleView
                    if actionTitleKey != nil, action != nil {
                        Spacer(minLength: AppMetrics.bezelControlPadding)
                        actionButton(alignment: .trailing)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
    }

    private var titleView: some View {
        Text(titleKey)
            .font(AppTypography.sectionTitle)
            .foregroundStyle(AppColors.labelPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func actionButton(alignment: Alignment) -> some View {
        if let actionTitleKey, let action {
            Button {
                action()
            } label: {
                Text(actionTitleKey)
                    .font(AppTypography.rowSubtitle.weight(.semibold))
                    .foregroundStyle(AppColors.brandAccent)
                    .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        minWidth: AppMetrics.minTouchTarget,
                        minHeight: AppMetrics.minTouchTarget,
                        alignment: alignment
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
