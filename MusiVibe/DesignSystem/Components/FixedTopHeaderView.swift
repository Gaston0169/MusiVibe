import SwiftUI

/// Fixed top-left large bold page header pinned above scrolling content on root tabs,
/// keeping the title stationary while scrolling and aligning trailing actions on the same row.
struct FixedTopHeaderView<Trailing: View>: View {
    let titleKey: LocalizedStringKey
    private let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ titleKey: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.titleKey = titleKey
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: AppMetrics.bezelControlPadding) {
                Text(titleKey)
                    .font(AppTypography.screenTitle)
                    .foregroundStyle(AppColors.labelPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)

                trailing
            }
            .padding(.horizontal, AppMetrics.screenHorizontalPadding)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(minHeight: 52)
            .background(AppColors.backgroundPrimary)

            Divider()
                .opacity(0.4)
        }
    }
}

extension FixedTopHeaderView where Trailing == EmptyView {
    init(_ titleKey: LocalizedStringKey) {
        self.titleKey = titleKey
        self.trailing = EmptyView()
    }
}

/// Accessible inline search bar placed directly below `FixedTopHeaderView` on tabs supporting filtering or search.
struct InlineSearchFieldBar: View {
    @Binding var text: String
    let promptKey: LocalizedStringKey
    let submitLabel: SubmitLabel
    let focusRequestTrigger: Int
    let onSubmit: (@MainActor () -> Void)?

    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(
        text: Binding<String>,
        promptKey: LocalizedStringKey,
        submitLabel: SubmitLabel = .search,
        focusRequestTrigger: Int = 0,
        onSubmit: (@MainActor () -> Void)? = nil
    ) {
        _text = text
        self.promptKey = promptKey
        self.submitLabel = submitLabel
        self.focusRequestTrigger = focusRequestTrigger
        self.onSubmit = onSubmit
    }

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(AppTypography.rowSubtitle.weight(.medium))
                .foregroundStyle(AppColors.labelSecondary)
                .accessibilityHidden(true)

            TextField("", text: $text, prompt: Text(promptKey))
                .font(AppTypography.rowBody)
                .foregroundStyle(AppColors.labelPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(submitLabel)
                .focused($isFocused)
                .onSubmit {
                    onSubmit?()
                }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(AppColors.labelSecondary)
                        .frame(
                            minWidth: AppMetrics.minTouchTarget,
                            minHeight: AppMetrics.minTouchTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LocalizedStringKey("action.clear"))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, text.isEmpty ? 12 : 2)
        .frame(minHeight: AppMetrics.minTouchTarget)
        .background(AppColors.backgroundSecondary, in: fieldShape)
        .overlay {
            if colorSchemeContrast == .increased {
                fieldShape
                    .strokeBorder(AppColors.labelSecondary.opacity(0.5), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
        .padding(.vertical, 8)
        .background(AppColors.backgroundPrimary)
        .onChange(of: focusRequestTrigger, initial: true) { _, newValue in
            if newValue > 0 {
                isFocused = true
            }
        }
    }
}
