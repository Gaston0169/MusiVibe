import SwiftUI

/// Native iOS 26 3-tab Liquid Glass navigation shell over opaque content layers.
struct RootTabView: View {
    @Bindable var container: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TabView(selection: $container.selectedTab) {
            Tab(value: AppTab.discover) {
                tabNavigationStack(for: .discover) {
                    discoverContent
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    openQuickSearchWithMotion()
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.search"),
                                        systemImage: "magnifyingglass"
                                    )
                                }
                            }
                        }
                }
            } label: {
                Label(AppTab.discover.localizedTitleKey, systemImage: AppTab.discover.symbolName)
            }

            Tab(value: AppTab.music) {
                tabNavigationStack(for: .music) {
                    musicContent
                }
            } label: {
                Label(AppTab.music.localizedTitleKey, systemImage: AppTab.music.symbolName)
            }

            Tab(value: AppTab.library) {
                tabNavigationStack(for: .library) {
                    libraryContent
                }
            } label: {
                Label(AppTab.library.localizedTitleKey, systemImage: AppTab.library.symbolName)
            }
        }
        .tint(AppColors.brandAccent)
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    @ViewBuilder
    private var discoverContent: some View {
        if !container.isAPIKeyConfigured {
            apiKeyMissingFeedback
        } else {
            StateFeedbackView(
                .empty(
                    symbol: AppTab.discover.symbolName,
                    titleKey: "state.discover.empty.title",
                    messageKey: "state.discover.empty.message",
                    actionTitleKey: "action.open_search",
                    action: { openQuickSearchWithMotion() }
                )
            )
        }
    }

    @ViewBuilder
    private var musicContent: some View {
        if !container.isAPIKeyConfigured {
            apiKeyMissingFeedback
        } else {
            StateFeedbackView(
                .empty(
                    symbol: AppTab.music.symbolName,
                    titleKey: "state.music.empty.title",
                    messageKey: "state.music.empty.message"
                )
            )
        }
    }

    private var libraryContent: some View {
        StateFeedbackView(
            .empty(
                symbol: AppTab.library.symbolName,
                titleKey: "state.library.empty.title",
                messageKey: "state.library.empty.message"
            )
        )
    }

    private var apiKeyMissingFeedback: some View {
        StateFeedbackView(
            .empty(
                symbol: "key.fill",
                titleKey: "state.api_key_missing.title",
                messageKey: "state.api_key_missing.message"
            )
        )
    }

    private func tabNavigationStack<Content: View>(
        for tab: AppTab,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
                .navigationTitle(tab.localizedTitleKey)
        }
    }

    private func openQuickSearchWithMotion() {
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            container.openQuickSearch()
        }
    }
}
