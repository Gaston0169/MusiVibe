# Milestone 7 — Onglet `Découvrir`, Finition & Audit HIG Final

> **Date :** 2026-12-13  
> **Branche :** `feat/milestone-7-discover-polish` (depuis `feat/milestone-6-music-search` @ `ebe5154`)  
> **Objectif :** Livrer l'onglet `Découvrir` complet (Tendances en carrousel éditorial + Top du moment + grille adaptative des 6 Ambiances & Genres + écran détail d'ambiance à la demande), le câbler dans `AppContainer` et `RootTabView`, et exécuter l'audit final 5 lentilles `@apple-design`, Swift 6, sécurité et zéro code mort sur l'ensemble de l'application MusiVibe.

---

## Principes Architecturaux & Contraintes Non Négociables

1. **Discipline Quota YouTube Data API v3 :**
   - Ouverture de `Découvrir` = **1 seule unité** via `catalogService.fetchTrendingTracks(regionCode:)` (cachée 6 h, sur-récupération `maxResults=30` avec priorité `isEmbeddable == true`).
   - **Zéro appel anticipé** à `fetchMoodTracks` ou `search` au chargement de `Découvrir`.
   - `fetchMoodTracks(mood:)` (101 unités, cachée 12 h) n'est déclenchée **qu'à la demande** lorsque l'utilisateur ouvre une tuile dans `MoodGenreGridView`.
2. **Swift 6 (`SWIFT_STRICT_CONCURRENCY = complete`) :**
   - Tous les blocs `do ... catch` appelant `MusicCatalogService` utilisent **`do throws(NetworkError)`** (SE-0413).
   - **Zéro closure optionnelle en ternaire** (`cond ? { ... } : nil`) dans les `@ViewBuilder` : toujours utiliser des helpers `if / else` explicites.
   - Zéro `@unchecked Sendable`, zéro `nonisolated(unsafe)`, zéro force-unwrap (`!`), zéro `UIScreen.main.bounds`, LF-only UTF-8 sans BOM.
3. **Apple HIG 2026 & Liquid Glass :**
   - **Zéro `.glassEffect`** sur les cartes éditoriales, tuiles d'ambiance ou rangées de liste (couche contenu opaque : `AppColors.backgroundPrimary` / `AppColors.backgroundSecondary`).
   - Grille `MoodGenreGridView` : 2 colonnes par défaut → **1 colonne** lorsque `dynamicTypeSize.isAccessibilitySize == true` (AX1–AX5).
   - Contraste WCAG ≥ 4.5:1 (≥ 7:1 HC) en Light, Dark, Light HC et Dark HC ; cibles tactiles ≥ 44×44 pt ; VoiceOver ; `Reduce Motion` ; `Increase Contrast`.
4. **Localisation :** Parité stricte FR/EN dans `MusiVibe/Resources/Localizable.xcstrings`, clés triées par ordre alphabétique strict.

---

## Découpage en Tâches

### Tâche 1 — ViewModels & Tests Unitaires (`DiscoverViewModel`, `MoodTracksDetailViewModel`)
- **Créer :**
  - `MusiVibe/Features/Discover/DiscoverViewModel.swift`
    - `@MainActor @Observable final class DiscoverViewModel`
    - Dépendances : `catalogService: any MusicCatalogService`, `regionCode: String` (normalisé via `YouTubeEndpoint.normalizeRegionCode`, défaut issu de `Locale.current.region?.identifier ?? "FR"`).
    - État : `moods: [MoodCategory]` (`MoodCategory.defaults`), `trendingTracks: [Track]`, `phase: DetailLoadPhase`, `isRefreshing: Bool`, `refreshErrorKey: String?`.
    - Projections calculées : `featuredTracks` (jusqu'à 6 premiers titres pour `HeroFeaturedCarousel`), `remainingTrendingTracks` (titres suivants pour la liste « Top du moment »).
    - Actions : `loadIfNeeded()`, `reload()`, `refresh() async`, `dismissRefreshError()`, `tearDown()`, avec annulation RAII (`DiscoverTaskCanceller`) et garde anti-race (`loadGeneration`).
    - Pull-to-refresh résilient : si des titres sont déjà chargés et que le rafraîchissement échoue, les titres existants sont conservés et `refreshErrorKey` est exposé (sans effacer l'écran).
  - `MusiVibe/Features/Discover/MoodTracksDetailViewModel.swift`
    - `@MainActor @Observable final class MoodTracksDetailViewModel`
    - Charge `catalogService.fetchMoodTracks(mood:)` à la demande avec `DetailLoadPhase`, RAII `MoodTaskCanceller`, `loadGeneration`, `do throws(NetworkError)`, sortie propre de `.loading` sur `.cancelled`, `loadIfNeeded()`, `reload()`, `tearDown()`.
  - `MusiVibeTests/Features/DiscoverViewModelTests.swift`
    - Couvre normalisation région, discipline quota (1 appel trending, 0 appel mood/search), `loadIfNeeded()` idempotent, découpage `featuredTracks` / `remainingTrendingTracks`, `refresh()` (succès + préservation sur erreur + dismiss), erreurs `.offline` / `.quotaExceeded` / `.cancelled`, annulation des réponses périmées, `tearDown()`, et cycle de vie complet de `MoodTracksDetailViewModel`.
- **Critère de vérification :** Revue indépendante (Swift 6 SE-0413, isolation acteurs, zéro fuite de tâche, couverture tests exhaustive).

### Tâche 2 — Vues `Découvrir`, Détail Ambiance, Câblage `AppContainer`/`RootTabView` & Localisation
- **Créer :**
  - `MusiVibe/Features/Discover/HeroFeaturedCarousel.swift`
    - Carrousel horizontal `.scrollTargetBehavior(.viewAligned)` de cartes éditoriales opaques (zéro `.glassEffect`) affichant pochette HD, titre, artiste, durée monospaced, lecture dans la file complète `trendingTracks` et menu contextuel complet (Lire ensuite, Ajouter à la file, Favori, Ajouter à une playlist).
    - Adaptation AX1–AX5, bordure renforcée en `colorSchemeContrast == .increased`, VoiceOver combiné.
  - `MusiVibe/Features/Discover/MoodGenreGridView.swift`
    - `LazyVGrid` 2 colonnes → 1 colonne en AX1–AX5 pour les 6 `MoodCategory.defaults`.
    - Tuiles opaques `AppColors.backgroundSecondary` avec badge SF Symbol teinté `AppColors.brandAccent`, texte `AppColors.labelPrimary` (WCAG ≥ 7:1 Light/Dark/HC), `NavigationLink` vers `MoodTracksDetailView`.
  - `MusiVibe/Features/Discover/MoodTracksDetailView.swift`
    - En-tête d'ambiance (symbole + titre + boutons adaptatifs Lire / Aléatoire), états chargement / erreur (helper `errorFeedbackView` sans ternaire) / vide / liste `TrackRowView` câblée à `PlayerCoordinator`, `LibraryViewModel` et `AddToPlaylistSheet`.
  - `MusiVibe/Features/Discover/DiscoverView.swift`
    - Vue principale de l'onglet `Découvrir` avec `.refreshable { await viewModel.refresh() }`, bandeau d'erreur refresh résilient (`LibraryErrorBannerRow`), section **Tendances** (`HeroFeaturedCarousel` + action « Tout lire »), section **Ambiances & Genres** (`MoodGenreGridView`, toujours accessible), section **Top du moment** (`TrackRowView`), et action recherche rapide sur état vide.
  - `MusiVibeTests/Features/DiscoverViewsTests.swift`
    - Vérifie la construction propre de `DiscoverView`, `HeroFeaturedCarousel`, `MoodGenreGridView`, `MoodTracksDetailView`, et `RootTabView` dans tous les états (idle, loading, loaded, failed, unconfigured).
- **Modifier :**
  - `MusiVibe/App/AppContainer.swift` : expose `let discoverViewModel: DiscoverViewModel` (injectable pour tests/previews).
  - `MusiVibe/App/RootTabView.swift` : remplace le placeholder `discoverContent` par `DiscoverView` tout en conservant `apiKeyMissingFeedback` si clé absente et le bouton recherche rapide en barre de navigation.
  - `MusiVibe/Resources/Localizable.xcstrings` : ajout des nouvelles clés FR/EN en ordre alphabétique strict.
  - `MusiVibeTests/App/AppContainerTests.swift` : ajout de la vérification du câblage `discoverViewModel`.
- **Critère de vérification :** Revue indépendante (HIG 2026, zéro `.glassEffect` sur contenu, zéro ternaire `@MainActor`, parité FR/EN).

### Tâche 3 — Audit Final Global (5 Lentilles `@apple-design`, Swift 6, Sécurité, CGU YouTube, Zéro Code Mort) & Push CI
- Audit global indépendant sur l'ensemble du projet `MusiVibe/` et `MusiVibeTests/` :
  1. **Swift 6 & Concurrence :** `do throws(NetworkError)`, zéro `@unchecked Sendable`, zéro `nonisolated(unsafe)`, zéro force-unwrap (`!`), zéro `UIScreen.main.bounds`, zéro closure ternaire `@MainActor`.
  2. **Apple HIG 2026 (5 lentilles `@apple-design`) :** hiérarchie visuelle, Liquid Glass 2 couches, contraste WCAG, Dynamic Type AX5, VoiceOver / Reduce Motion / Reduce Transparency / Increase Contrast.
  3. **Sécurité & Conformité YouTube / App Store :** zéro secret en dur, 4 politiques `URLValidator`, `WKWebView` racine persistant ≥ 200×200 pt non obstrué, discipline quota.
  4. **Zéro Code Mort & Localisation :** toutes les clés `Localizable.xcstrings` utilisées et traduites FR/EN ; aucun type/méthode orphelin.
- Correction de tout écart détecté, vérification d'encodage (LF UTF-8 sans BOM), push sur `origin/feat/milestone-7-discover-polish` pour validation `iOS CI` (`macos-26` / `Xcode 26.6`).
