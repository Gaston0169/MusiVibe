# MusiVibe — Milestone 6 Implementation Plan (Recherche Unifiée `Musique` & Fiches Artistes)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implémenter l'onglet **`Musique`** complet (`Features/MusicSearch/`) : recherche unifiée YouTube Data API v3 respectant strictement le budget quota (appel `search.list` uniquement sur Submit, debounce local 250 ms sur l'historique `SearchHistoryEntity`, filtrage de scope à 0 unité après `.all` avec recherche ciblée à la demande, pagination `nextPageToken`, gestion `403 quotaExceeded` / hors-ligne), fiches artistes riches (`ArtistDetailView` avec `.backgroundExtensionEffect()` et top morceaux en 3–4 unités via `uploads`), vue détail de playlist YouTube (`YouTubePlaylistDetailView`), et câblage complet dans `AppContainer` et `RootTabView`.

**Architecture:** `MusicSearchViewModel` (`@MainActor @Observable`) coordonne `MusicCatalogService` (quota-discipliné, cache-friendly) et `LibraryRepositoryProtocol` (historique de recherche local effaçable). `ArtistDetailViewModel` et `YouTubePlaylistDetailViewModel` isolent le chargement des fiches détaillées. Toute piste affichée dans la recherche, une fiche artiste ou une playlist YouTube est immédiatement jouable dans `PlayerCoordinator` (tap, Lecture / Aléatoire, Lire ensuite, Ajouter à la file, Favori, Ajouter à une playlist locale).

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, `SwiftUI`, `Observation`, Swift Testing (`import Testing`), XcodeGen, GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0+, portrait & paysage adaptatifs (**zéro `UIScreen.main.bounds`**).
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, **zéro `@unchecked Sendable`**, **zéro `nonisolated(unsafe)`**, **zéro force-unwrap** (`!`, `try!`, `as!`), **zéro dépendance SPM externe**, **zéro code mort**.
- **Règle Swift 6 SE-0413 :** Toujours annoter explicitement les closures multi-instructions passées à un paramètre `throws(ConcreteError)`.
- **Budget Quota YouTube Data API v3 (10 000 unités/jour — NON NÉGOCIABLE) :**
  - `search.list` (100 u) n'est déclenché **QUE** sur Submit explicite (`.onSubmit(of: .search)`), sélection d'une suggestion d'historique, pagination (`loadMore`), ou bouton explicite de recherche ciblée si un scope filtré localement est vide. **Jamais à la frappe clavier.**
  - Le debounce local (`250 ms`) filtre **uniquement** `SearchHistoryEntity` en local (0 unité).
  - Le basculement de scope (`.all` → `.tracks` / `.artists` / `.playlists`) filtre localement les résultats déjà chargés à **0 unité** (sans nouvel appel réseau automatique).
  - `ArtistDetailViewModel` utilise uniquement `catalogService.fetchArtistDetail(channelID:)` (3–4 u, zéro `search.list`).
  - `YouTubePlaylistDetailViewModel` utilise uniquement `catalogService.fetchPlaylistTracks(playlistID:)` (2 u, zéro `search.list`).
- **Apple HIG 2026 (`searching.md`, `search-fields.md`, `liquid-glass.md`, `accessibility.md`, `alerts.md`) :**
  - `.searchable(text:isPresented:prompt:)` + `.searchScopes` + `.onSubmit(of: .search)`, scope par défaut `.all`.
  - Historique de recherche privé et effaçable (swipe-to-delete individuel + confirmation destructive `.confirmationDialog` pour tout effacer).
  - `.backgroundExtensionEffect()` (iOS 26.0+) sur le bandeau héros de `ArtistDetailView`.
  - **Zéro `.glassEffect` / `.musivibeGlass` sur les rangées, listes, cartes de recherche ou cartes playlists/artistes.**
  - Cibles tactiles ≥ 44×44 pt (`AppMetrics.minTouchTarget`), empilement vertical AX1–AX5, support `Reduce Motion` et `VoiceOver`.
- LF-only UTF-8 (sans BOM). Localisation FR + EN complète dans `MusiVibe/Resources/Localizable.xcstrings`.

## Review Focus

1. **Discipline quota stricte dans `MusicSearchViewModel` :** Taper au clavier (même 10 caractères d'affilée) doit produire exactement `0` appel réseau ; soumettre un terme en `.all` puis basculer sur `.tracks` / `.artists` / `.playlists` doit rester à `1` seul appel réseau ; la recherche ciblée à la demande ne part que sur appel explicite ; les soumissions rapides annulent la tâche précédente sans race condition. → Couvert dans **Task 1 (`MusicSearchViewModelTests`)**.
2. **Gestion d'erreurs & résilience quota (`403 quotaExceeded`, hors-ligne, saisie trop courte) :** Aucun crash, messages localisés FR/EN clairs, bouton Réessayer sur erreurs récupérables. → Couvert dans **Task 1 & Task 2**.
3. **Fiche Artiste & Playlist YouTube (`ArtistDetailView` / `YouTubePlaylistDetailView`) :** `.backgroundExtensionEffect()` sur le héros artiste, zéro `search.list`, lecture complète/aléatoire + `TrackRowView` complet (tap, Lire ensuite, Ajouter à la file, Favori, Ajouter à une playlist). → Couvert dans **Task 2 & Task 3**.
4. **Câblage `AppContainer` & `RootTabView` :** `openQuickSearch()` bascule vers `.music` et active le focus recherche ; zéro code mort (ancien placeholder `musicContent` supprimé quand API configurée, `apiKeyMissingFeedback` conservé si clé absente). → Couvert dans **Task 4**.

---

## File Structure (Milestone 6)

```text
MusiVibe/
├── App/
│   ├── AppContainer.swift                                      # Modify: wire `musicSearchViewModel` & focus search on `openQuickSearch()`
│   └── RootTabView.swift                                       # Modify: replace `musicContent` placeholder with `MusicSearchView`
├── Features/
│   └── MusicSearch/
│       ├── NetworkErrorPresentation.swift                      # Create: pure NetworkError -> localized title/message/retryable mapper
│       ├── MusicSearchViewModel.swift                          # Create: @MainActor @Observable submit-only search, 250ms local history debounce, 0-unit scope filtering, pagination
│       ├── ArtistDetailViewModel.swift                         # Create: @MainActor @Observable 3-4 unit artist profile & subscriber formatting
│       ├── YouTubePlaylistDetailViewModel.swift                # Create: @MainActor @Observable remote YouTube playlist track loader
│       ├── MusicSearchView.swift                               # Create: native .searchable + .searchScopes + recent searches + results + navigation
│       ├── ArtistDetailView.swift                              # Create: hero with .backgroundExtensionEffect(), Play/Shuffle, Top Tracks, Playlists
│       └── YouTubePlaylistDetailView.swift                     # Create: remote playlist tracks, Play/Shuffle, TrackRowView actions
└── Resources/
    └── Localizable.xcstrings                                   # Modify: add FR/EN keys for Search, Errors, ArtistDetail, YouTubePlaylistDetail
MusiVibeTests/
├── App/
│   └── AppContainerTests.swift                                 # Modify: verify `musicSearchViewModel` & `openQuickSearch()` focus
└── Features/
    ├── MusicSearchViewModelTests.swift                         # Create: submit-only quota discipline, local debounce, 0-unit scope switch, pagination, error mapping, cancellation
    ├── ArtistAndPlaylistDetailViewModelTests.swift             # Create: ArtistDetail & YouTubePlaylistDetail loading, subscriber formatting, error/retry
    └── MusicSearchViewsTests.swift                             # Create: @MainActor SwiftUI construction tests for Search, Artist, and YouTube Playlist views
```

---

## Task 1: `NetworkErrorPresentation`, `MusicSearchViewModel` & Tests

**Files:**
- Create: `MusiVibe/Features/MusicSearch/NetworkErrorPresentation.swift`
- Create: `MusiVibe/Features/MusicSearch/MusicSearchViewModel.swift`
- Create: `MusiVibeTests/Features/MusicSearchViewModelTests.swift`

- [ ] **Step 1: Créer `MusiVibe/Features/MusicSearch/NetworkErrorPresentation.swift`**
  - `struct ErrorPresentation: Equatable, Sendable` (`titleKey: String`, `messageKey: String`, `isRetryable: Bool`).
  - `enum NetworkErrorMessageResolver: Sendable` mappant chaque cas de `NetworkError` (`.offline`, `.timeout`, `.quotaExceeded`, `.rateLimited`, `.security(.missingAPIKey/.missingBundleIdentifier)`, `.security(.inputTooShort/.emptyInput)`, `.httpStatus`, `.invalidResponse`, `.decodingFailed`, `.cancelled`).
- [ ] **Step 2: Créer `MusiVibe/Features/MusicSearch/MusicSearchViewModel.swift`**
  - `@MainActor @Observable final class MusicSearchViewModel` :
    - Dépendances : `catalogService: any MusicCatalogService`, `libraryRepository: any LibraryRepositoryProtocol`, `debounceDuration: Duration = .milliseconds(250)`.
    - État : `queryText: String`, `selectedScope: SearchScope = .all`, `isSearchPresented: Bool`, `submittedQuery: String?`, `recentSearches: [SearchHistoryItem]`, `filteredSuggestions: [SearchHistoryItem]`, `phase: SearchPhase` (`.idle`, `.loading`, `.loaded`, `.failed(ErrorPresentation)`), `isLoadingMore: Bool`, `inlineErrorKey: String?`.
    - Stockage par scope pour la requête active (`resultsByScope: [SearchScope: YouTubeSearchPage]`) + filtrage local à 0 unité lorsque `.all` est chargé et l'utilisateur bascule vers `.tracks` / `.artists` / `.playlists`.
    - `displayedTracks`, `displayedArtists`, `displayedPlaylists`, `topResult` (meilleur artiste ou premier morceau en `.all`), `canLoadMore`, `canRunTargetedScopeSearch`.
    - `onQueryTextChanged()` : lance uniquement le debounce local 250 ms sur `recentSearches` (**jamais d'appel `catalogService`**) ; si le texte est vidé, revient proprement à `.idle`.
    - `submitSearch()` / `selectSuggestion(_:)` / `searchCurrentScopeTargeted()` / `loadMore()` / `retry()` / `removeSearchHistoryItem(_:)` / `clearSearchHistory()` / `requestSearchFocus()`.
    - Garde d'annulation + `searchGeneration: UInt64` pour ignorer toute réponse obsolète ; `CancellableTaskBag` / `tearDown()` propre sans cycle mémoire.
- [ ] **Step 3: Créer `MusiVibeTests/Features/MusicSearchViewModelTests.swift`**
  - Couvrir : frappe clavier = 0 appel API, debounce local 250 ms filtre l'historique localement, submit enregistre dans `SearchHistoryEntity` (SwiftData in-memory) et charge les résultats, bascule de scope après `.all` = 0 appel API, recherche ciblée sur scope vide, pagination `loadMore` avec déduplication, mapping `quotaExceeded`/`offline`/`inputTooShort`, annulation des requêtes concurrentes obsolètes, suppression et effacement de l'historique.
- [ ] **Step 4: Vérifier LF-only UTF-8 & committer Task 1**

---

## Task 2: Localisations FR/EN, `ArtistDetailViewModel`, `YouTubePlaylistDetailViewModel` & Tests

**Files:**
- Modify: `MusiVibe/Resources/Localizable.xcstrings`
- Create: `MusiVibe/Features/MusicSearch/ArtistDetailViewModel.swift`
- Create: `MusiVibe/Features/MusicSearch/YouTubePlaylistDetailViewModel.swift`
- Create: `MusiVibeTests/Features/ArtistAndPlaylistDetailViewModelTests.swift`

- [ ] **Step 1: Ajouter toutes les clés FR/EN Recherche, Erreurs réseau, Artiste et Playlist YouTube dans `MusiVibe/Resources/Localizable.xcstrings`** (tri alphabétique strict, JSON validé).
- [ ] **Step 2: Créer `MusiVibe/Features/MusicSearch/ArtistDetailViewModel.swift`**
  - Charge `ArtistDetail` via `catalogService.fetchArtistDetail(channelID:)` (3–4 unités, jamais `search.list`), expose `displayedArtist` (merge immédiat du stub initial + détail complet), `topTracks`, `playlists`, `phase`, `formattedSubscriberCount(_:locale:)`, `loadIfNeeded()`, `reload()`.
- [ ] **Step 3: Créer `MusiVibe/Features/MusicSearch/YouTubePlaylistDetailViewModel.swift`**
  - Charge `[Track]` via `catalogService.fetchPlaylistTracks(playlistID:)`, expose `playlist`, `tracks`, `phase`, `loadIfNeeded()`, `reload()`.
- [ ] **Step 4: Créer `MusiVibeTests/Features/ArtistAndPlaylistDetailViewModelTests.swift`**
  - Vérifie chargement, idempotence `loadIfNeeded()`, `reload()`, gestion d'erreurs `NetworkError`, formatage nombre d'abonnés, et zéro appel `search.list`.
- [ ] **Step 5: Vérifier JSON, LF-only UTF-8 & committer Task 2**

---

## Task 3: Vues `MusicSearchView`, `ArtistDetailView` & `YouTubePlaylistDetailView`

**Files:**
- Create: `MusiVibe/Features/MusicSearch/MusicSearchView.swift`
- Create: `MusiVibe/Features/MusicSearch/ArtistDetailView.swift`
- Create: `MusiVibe/Features/MusicSearch/YouTubePlaylistDetailView.swift`

- [ ] **Step 1: Créer `MusiVibe/Features/MusicSearch/YouTubePlaylistDetailView.swift`**
  - En-tête opaque (pochette, titre, sous-titre), boutons adaptatifs Lecture / Aléatoire (`>= 44 pt`, empilement AX5, zéro `.glassEffect`), liste `TrackRowView` câblée vers `PlayerCoordinator` + `LibraryViewModel` + `AddToPlaylistSheet`, états `StateFeedbackView`.
- [ ] **Step 2: Créer `MusiVibe/Features/MusicSearch/ArtistDetailView.swift`**
  - Bandeau héros avec `.backgroundExtensionEffect()` (iOS 26.0+), avatar circulaire, nom, compteur d'abonnés, bio dépliable (AX5 + `Reduce Motion`), boutons Lecture / Aléatoire des top morceaux, section Top Morceaux (`TrackRowView`), section Playlists (`NavigationLink` → `YouTubePlaylistDetailView`), zéro `.glassEffect` sur le contenu.
- [ ] **Step 3: Créer `MusiVibe/Features/MusicSearch/MusicSearchView.swift`**
  - `.searchable(text: $viewModel.queryText, isPresented: $viewModel.isSearchPresented, prompt: LocalizedStringKey("search.prompt"))` + `.searchScopes($viewModel.selectedScope)` + `.onSubmit(of: .search)`.
  - Historique récent effaçable (swipe + `.confirmationDialog`), suggestions locales filtrées pendant la saisie, résultats structurés (`Meilleur résultat`, `Morceaux`, `Artistes`, `Playlists`), bouton `Charger plus` (`>= 44 pt`), recherche ciblée à la demande si scope vide, états `StateFeedbackView`, zéro `.glassEffect` sur les listes/cartes.
- [ ] **Step 4: Vérifier clés `Localizable.xcstrings`, LF-only UTF-8 & committer Task 3**

---

## Task 4: Câblage `AppContainer`, `RootTabView` & Tests Intégration Milestone 6

**Files:**
- Modify: `MusiVibe/App/AppContainer.swift`
- Modify: `MusiVibe/App/RootTabView.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`
- Create: `MusiVibeTests/Features/MusicSearchViewsTests.swift`

- [ ] **Step 1: Câbler `musicSearchViewModel` dans `AppContainer.swift` et activer `musicSearchViewModel.requestSearchFocus()` dans `openQuickSearch()`**
- [ ] **Step 2: Remplacer le placeholder `musicContent` par `MusicSearchView` dans `RootTabView.swift`** (en conservant `apiKeyMissingFeedback` si `!container.isAPIKeyConfigured`)
- [ ] **Step 3: Mettre à jour `AppContainerTests.swift` et créer `MusiVibeTests/Features/MusicSearchViewsTests.swift`**
- [ ] **Step 4: Vérifier LF-only UTF-8, zéro code mort & committer Task 4**
