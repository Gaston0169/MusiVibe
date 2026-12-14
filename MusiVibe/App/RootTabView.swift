import SwiftUI

/// Native iOS 26 3-tab Liquid Glass navigation shell over opaque content layers,
/// hosting a persistent root `PersistentPlayerOverlay` so the YouTube `WKWebView` survives navigation and transitions.
struct RootTabView: View {
    @Bindable var container: AppContainer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var isFullScreenPlayerPresented: Bool {
        container.playerCoordinator.hasActiveSession && container.playerCoordinator.isPlayerExpanded
    }

    private var isMiniPlayerAccessoryEnabled: Bool {
        container.playerCoordinator.hasActiveSession && !container.playerCoordinator.isPlayerExpanded
    }

    var body: some View {
        ZStack {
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
                        LibraryView(
                            viewModel: container.libraryViewModel,
                            playerCoordinator: container.playerCoordinator
                        )
                    }
                } label: {
                    Label(AppTab.library.localizedTitleKey, systemImage: AppTab.library.symbolName)
                }
            }
            .tint(AppColors.brandAccent)
            .tabBarMinimizeBehavior(.onScrollDown)
            .musivibeTabBarMiniPlayer(isEnabled: isMiniPlayerAccessoryEnabled) {
                MiniPlayerAccessoryView(
                    coordinator: container.playerCoordinator,
                    onExpand: {
                        expandPlayerWithMotion()
                    }
                )
            }
            .accessibilityHidden(isFullScreenPlayerPresented)

            PersistentPlayerOverlay(
                coordinator: container.playerCoordinator,
                libraryViewModel: container.libraryViewModel,
                colorExtractor: container.artworkColorExtractor
            )
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                container.playerCoordinator.handleSceneDidEnterBackground()
            case .active:
                container.playerCoordinator.handleSceneDidBecomeActive()
            case .inactive:
                container.playerCoordinator.handleSceneWillResignActive()
            @unknown default:
                break
            }
        }
    }

    @ViewBuilder
    private var discoverContent: some View {
        if !container.isAPIKeyConfigured {
            apiKeyMissingFeedback
        } else {
            DiscoverView(
                viewModel: container.discoverViewModel,
                libraryViewModel: container.libraryViewModel,
                playerCoordinator: container.playerCoordinator,
                catalogService: container.catalogService,
                onOpenSearch: { openQuickSearchWithMotion() }
            )
        }
    }

    @ViewBuilder
    private var musicContent: some View {
        if !container.isAPIKeyConfigured {
            apiKeyMissingFeedback
        } else {
            MusicSearchView(
                viewModel: container.musicSearchViewModel,
                libraryViewModel: container.libraryViewModel,
                playerCoordinator: container.playerCoordinator,
                catalogService: container.catalogService
            )
        }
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
                .background(AppColors.backgroundPrimary)
                .navigationTitle(tab.localizedTitleKey)
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func openQuickSearchWithMotion() {
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            container.openQuickSearch()
        }
    }

    private func expandPlayerWithMotion() {
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            container.playerCoordinator.isPlayerExpanded = true
        }
    }
}

private extension View {
    @MainActor
    @ViewBuilder
    func musivibeTabBarMiniPlayer<Accessory: View>(
        isEnabled: Bool,
        @ViewBuilder content: () -> Accessory
    ) -> some View {
        if #available(iOS 26.1, *) {
            self.tabViewBottomAccessory(isEnabled: isEnabled) {
                content()
            }
        } else {
            self.tabViewBottomAccessory {
                if isEnabled {
                    content()
                }
            }
        }
    }
}
