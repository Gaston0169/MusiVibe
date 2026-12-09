# MusiVibe — Milestone 5 Implementation Plan (Mini-Player Liquid Glass, Lecteur Persistant & Extraction Couleur WCAG)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Construire l'expérience lecteur signature de MusiVibe (`Features/Player/`), câblée dans `RootTabView` et `Bibliothèque` : extraction chromatique adaptative `ArtworkColorExtractor` (`actor` CoreImage `CIAreaAverage` avec contraste WCAG ≥ 4.5:1 garanti), Mini-Player natif iOS 26 (`.tabViewBottomAccessory` + `.tabBarMinimizeBehavior(.onScrollDown)` + `DragGesture`), conteneur racine persistant `PersistentPlayerOverlay` maintenant l'unique `WKWebView` YouTube vivant et visible (≥ 200×200 pt non obstrué hors PiP, zéro destruction lors des transitions), `FullScreenPlayerView` toujours sombre avec contrôles `GlassEffectContainer`, `AirPlayRoutePickerView` et `UpNextQueueSheet`.

**Architecture:** `RootTabView` héberge le `TabView` natif (doté de `.tabViewBottomAccessory(isEnabled:)` pour `MiniPlayerAccessoryView`) dans un `ZStack` racine surmonté de `PersistentPlayerOverlay`. `PersistentPlayerOverlay` monte l'unique `PersistentWebViewHost(webView:)` à identité SwiftUI stable (jamais dans une `.sheet` destructible, jamais dupliqué entre branches `if/else`) et interpole sa géométrie via `PersistentVideoLayout` entre le créneau 16:9 plein écran (≥ 200 pt) et la fenêtre vidéo flottante repositionnable (≥ 200×200 pt) lorsqu'une source YouTube joue hors PiP.

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, `SwiftUI`, `CoreImage`, `AVKit`, `WebKit`, `Observation`, Swift Testing (`import Testing`), XcodeGen, GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0+, portrait & paysage adaptatifs via `GeometryReader` / `horizontalSizeClass` / `verticalSizeClass` (**zéro `UIScreen.main.bounds`**).
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, **zéro `@unchecked Sendable`**, **zéro `nonisolated(unsafe)`**, zéro force-unwrap (`!`, `try!`, `as!`), zéro dépendance SPM externe, zéro code mort.
- **Règle Swift 6 SE-0413 :** Toujours annoter explicitement les closures multi-instructions passées à un paramètre `throws(ConcreteError)`.
- **Conformité stricte CGU YouTube & App Store :**
  - L'unique `WKWebView` de `YouTubePlayerEngine` n'est **jamais** détruit, masqué derrière une pochette, ni réduit sous `AppMetrics.floatingVideoMinSide` (`200×200 pt`) pendant une lecture YouTube active hors PiP.
  - Aucun bouton, texte ou contrôle n'est superposé par-dessus la surface vidéo YouTube (les contrôles flottants se placent au-dessus/en dessous, jamais sur la vidéo).
  - En cas d'erreur `101`/`150` (`inlineNotice`), affichage d'un bandeau inline non-bloquant avec action **« Ouvrir sur YouTube »** (`openURL` sur URL validée `URLValidator(.webTopLevel)`).
- **Apple HIG 2026 (`liquid-glass.md`, `tab-bars.md`, `playing-audio.md`, `motion.md`, `accessibility.md`, `sheets.md`) :**
  - **Zéro `.glassEffect` sur la couche contenu** (listes, rangées `UpNextQueueSheet`, pochettes, fond chromatique).
  - **Zéro double-verre :** ne jamais appliquer `.glassEffect` à l'intérieur de `MiniPlayerAccessoryView` (`.tabViewBottomAccessory` applique déjà le matériau Liquid Glass système).
  - Contrôles transport du lecteur plein écran regroupés dans `GlassEffectContainer` avec `.musivibeGlass(.interactiveClear, in: Circle())` (bascule automatiquement en surface opaque sous `Reduce Transparency` et bordure renforcée sous `Increase Contrast`).
  - Budget couleur sur verre : symboles monochromes blancs par défaut sur le lecteur sombre, `AppColors.brandAccent` réservé uniquement aux indicateurs actifs (Shuffle/Repeat actifs, Favori actif).
  - `FullScreenPlayerView` toujours sombre (`preferredColorScheme(.dark)` local uniquement sur la vue lecteur ; les 3 onglets restent adaptatifs système Clair/Sombre).
  - Cibles tactiles ≥ 44×44 pt (`AppMetrics.minTouchTarget`) à l'intérieur des `label:` de `Button`.
  - Alternative bouton explicite (≥ 44×44 pt) pour chaque geste (`DragGesture` étendre/réduire/fermer).
  - Support complet `Reduce Motion` (`AppMotion.standardSpring(reduceMotion:)`), `Reduce Transparency`, `Increase Contrast`, VoiceOver, et Dynamic Type jusqu'à AX5.
- LF-only UTF-8 (sans BOM). Localisation FR + EN complète dans `MusiVibe/Resources/Localizable.xcstrings`.

## Review Focus

1. **Garantie mathématique WCAG ≥ 4.5:1 dans `ArtworkColorExtractor` :** Même sur une pochette 100 % blanche (`#FFFFFF`) ou pastel clair, le composite `PlayerDimScrim` (`#121216` à `recommendedScrimOpacity`) sur `primary` ET `secondary` garantit un ratio ≥ 4.5:1 contre `#A1A1AA` et ≥ 7.0:1 contre `#FFFFFF`. → Couvert dans **Task 1 (`ArtworkColorExtractorTests`)**.
2. **Stabilité d'identité & plancher ≥ 200×200 pt du `WKWebView` YouTube :** `PersistentWebViewHost` reste dans une branche unique stable de `PersistentPlayerOverlay` entre mode étendu et réduit ; `PersistentVideoLayout` garantit `width >= 200 && height >= 200` en portrait et paysage, sans aucun contrôle superposé sur la vidéo. → Couvert dans **Task 3 & Task 4 (`PlayerLayoutAndViewsTests`)**.
3. **Discipline Liquid Glass & Accessibilité :** Aucun `.glassEffect` dans `MiniPlayerAccessoryView` ou `UpNextQueueSheet` ; `GlassEffectContainer` + `.musivibeGlass(.interactiveClear, ...)` uniquement sur les contrôles flottants du lecteur ; cibles ≥ 44×44 pt ; boutons explicites pour tous les gestes ; support AX5 et `Reduce Motion`. → Couvert dans **Tasks 2, 3, 4**.
4. **Câblage propre `RootTabView` & `Bibliothèque` :** `.tabViewBottomAccessory(isEnabled:)` affiché uniquement quand `hasActiveSession && !isPlayerExpanded` ; taper une piste dans Favoris, Historique ou Playlist lance la lecture dans `PlayerCoordinator` ; actions « Lire ensuite » et « Ajouter à la file » fonctionnelles dans les menus contextuels. → Couvert dans **Task 4 (`AppContainerTests` & `PlayerLayoutAndViewsTests`)**.

---

## File Structure (Milestone 5)

```text
MusiVibe/
├── App/
│   ├── AppContainer.swift                         # Modify: wire `artworkColorExtractor`
│   └── RootTabView.swift                          # Modify: attach `.tabViewBottomAccessory` + root `PersistentPlayerOverlay` + pass `playerCoordinator` to `LibraryView`
├── Features/
│   ├── Library/
│   │   ├── LibraryView.swift                      # Modify: wire track row tap -> play + "Play Next" / "Add to Queue" menu actions
│   │   └── PlaylistDetailView.swift               # Modify: wire track row tap -> play playlist queue + "Play Next" / "Add to Queue" menu actions
│   └── Player/
│       ├── ArtworkColorExtractor.swift            # Create: actor CoreImage CIAreaAverage + WCAG >=4.5:1 scrim math + URLValidator + LRU cache
│       ├── AirPlayRoutePickerView.swift           # Create: AVRoutePickerView UIViewRepresentable (>=44pt, accessible)
│       ├── MiniPlayerAccessoryView.swift          # Create: iOS 26 .tabViewBottomAccessory (.inline / .expanded) + DragGesture + >=44pt controls
│       ├── UpNextQueueSheet.swift                 # Create: medium/large sheet for Now Playing + reorderable/deletable Up Next queue
│       ├── PersistentWebViewHost.swift            # Create: zero-destruction UIViewRepresentable wrapper for persistent WKWebView
│       ├── FullScreenPlayerView.swift             # Create: always-dark immersive player, adaptive palette + scrim, scrubber, GlassEffectContainer controls, inline YouTube notice
│       └── PersistentPlayerOverlay.swift          # Create: root container + PersistentVideoLayout (>=200x200pt) + floating YouTube viewport + spring/reduced-motion transitions
└── Resources/
    └── Localizable.xcstrings                      # Modify: add FR/EN keys for Player UI, Mini-Player, Up Next, AirPlay, queue actions
MusiVibeTests/
├── App/
│   └── AppContainerTests.swift                    # Modify: verify `artworkColorExtractor` & updated `RootTabView` wiring
└── Features/
    ├── ArtworkColorExtractorTests.swift           # Create: WCAG contrast proofs on white/pastel/dark CGImages, URLValidator guard, cache hit
    └── PlayerLayoutAndViewsTests.swift            # Create: PersistentVideoLayout >=200x200pt invariants (portrait & landscape) + SwiftUI view construction tests
```

---

## Task 1: `ArtworkColorExtractor` (`actor` CoreImage + Contraste WCAG) & Tests

**Files:**
- Create: `MusiVibe/Features/Player/ArtworkColorExtractor.swift`
- Create: `MusiVibeTests/Features/ArtworkColorExtractorTests.swift`

- [ ] **Step 1: Créer `MusiVibe/Features/Player/ArtworkColorExtractor.swift`**
  - `enum ArtworkPaletteBuilder: Sendable` :
    - Constantes : `whiteText`, `secondaryText` (`#A1A1AA`), `scrimBase` (`#121216`).
    - `composite(_ foreground: RGBColor, alpha: Double, over background: RGBColor) -> RGBColor`.
    - `minimumScrimOpacity(for surface: RGBColor, floorOpacity: Double = 0.35, ceilingOpacity: Double = 0.85) -> Double` garantissant `>= 4.5:1` contre `secondaryText` ET `>= 7.0:1` contre `whiteText`.
    - `makePalette(primary:secondary:accent:) -> ArtworkPalette` calculant `isLightBackground` et `recommendedScrimOpacity = max(minimumScrimOpacity(for: primary), minimumScrimOpacity(for: secondary))`.
  - `actor ArtworkColorExtractor` :
    - `typealias ImageDataLoader = @Sendable (URL) async throws -> Data` (injectable pour les tests, défaut `URLSession.ephemeral`).
    - Validation stricte via `URLValidator.validate(url, policy: .mediaImage)` avant tout téléchargement.
    - Cache mémoire LRU borné (64 entrées) + déduplication des tâches en vol par `URL`.
    - `static func extract(from cgImage: CGImage) -> ArtworkPalette` utilisant `CoreImage` (`CIAreaAverage` sur 3 zones d'une image réduite 64×64 px, `CIContext` non-MainActor).
    - Retourne `ArtworkPalette.defaultDark` proprement si URL invalide, erreur réseau ou image corrompue.
- [ ] **Step 2: Créer `MusiVibeTests/Features/ArtworkColorExtractorTests.swift`**
  - Fixtures `CGImage` générées en mémoire (blanc `#FFFFFF`, jaune clair `#FFF4B8`, noir `#000000`, dégradé multi-zones) vérifiant le contraste WCAG `>= 4.5:1` (`#A1A1AA`) et `>= 7.0:1` (`#FFFFFF`) après composition du scrim.
  - Tests `URLValidator(.mediaImage)` (URL `http://` ou domaine externe retourne `.defaultDark` sans appel réseau), cache hit (1 seul appel réseau), et données corrompues.
- [ ] **Step 3: Vérifier LF-only UTF-8 & committer Task 1**

---

## Task 2: Localisations Player, `AirPlayRoutePickerView`, `MiniPlayerAccessoryView` & `UpNextQueueSheet`

**Files:**
- Modify: `MusiVibe/Resources/Localizable.xcstrings`
- Create: `MusiVibe/Features/Player/AirPlayRoutePickerView.swift`
- Create: `MusiVibe/Features/Player/MiniPlayerAccessoryView.swift`
- Create: `MusiVibe/Features/Player/UpNextQueueSheet.swift`

- [ ] **Step 1: Ajouter les clés FR/EN Player & File d'attente dans `MusiVibe/Resources/Localizable.xcstrings`**
  - Tri alphabétique strict conservé, JSON validé.
- [ ] **Step 2: Créer `MusiVibe/Features/Player/AirPlayRoutePickerView.swift`**
  - `UIViewRepresentable` autour de `AVRoutePickerView`, teinte blanche monochrome + `BrandAccent` actif, cible ≥ 44×44 pt, accessibilité VoiceOver.
- [ ] **Step 3: Créer `MusiVibe/Features/Player/MiniPlayerAccessoryView.swift`**
  - Adaptatif `@Environment(\.tabViewBottomAccessoryPlacement)` (`.inline` vs `.expanded`), zéro `.glassEffect` redondant (fourni par `.tabViewBottomAccessory`), cibles ≥ 44×44 pt, `DragGesture` vertical pour étendre + bouton/tap accessible.
- [ ] **Step 4: Créer `MusiVibe/Features/Player/UpNextQueueSheet.swift`**
  - Sheet `.presentationDetents([.medium, .large])` + `.presentationDragIndicator(.visible)`, section « En cours » + section « À suivre » réordonnable (`.onMove`), supprimable (`.onDelete`), cliquable (`jumpToUpNext`), bouton `EditButton()` + `ToolbarSpacer(.fixed, placement: .topBarTrailing)` + `Terminer`, état vide `StateFeedbackView`, zéro `.glassEffect` sur les rangées.
- [ ] **Step 5: Vérifier JSON, LF-only UTF-8 & committer Task 2**

---

## Task 3: `PersistentWebViewHost`, `FullScreenPlayerView` & `PersistentPlayerOverlay`

**Files:**
- Create: `MusiVibe/Features/Player/PersistentWebViewHost.swift`
- Create: `MusiVibe/Features/Player/FullScreenPlayerView.swift`
- Create: `MusiVibe/Features/Player/PersistentPlayerOverlay.swift`

- [ ] **Step 1: Créer `MusiVibe/Features/Player/PersistentWebViewHost.swift`**
  - Wrapper `UIViewRepresentable` minimal et non destructif hébergeant l'unique `WKWebView` de `YouTubePlayerEngine`.
- [ ] **Step 2: Créer `MusiVibe/Features/Player/FullScreenPlayerView.swift`**
  - Toujours sombre (`preferredColorScheme(.dark)`), fond dégradé `ArtworkPalette` + `PlayerDimScrim` adaptatif (renforcé sous `Increase Contrast` / `Reduce Transparency`).
  - Barre supérieure : bouton Réduire ≥ 44×44 pt + indicateur grabber + `AirPlayRoutePickerView` ≥ 44×44 pt.
  - Scène média : espace réservé 16:9 (hauteur ≥ 200 pt) pour YouTube (zéro superposition sur la vidéo) ou pochette HD `ArtworkImageView` pour `.directAudio` / indicateur PiP actif.
  - Bandeau `inlineNotice` non-bloquant avec action **« Ouvrir sur YouTube »** (`openURL`) et bouton fermer ≥ 44×44 pt.
  - Métadonnées titre/artiste (AX5-safe) + boutons Favori et Menu (`AddToPlaylistSheet`, `Ouvrir sur YouTube`) ≥ 44×44 pt.
  - Barre de progression interactive (`Slider`) avec timestamps monospaced (`elapsed` et `-remaining`) et retour haptique léger au scrubbing.
  - Contrôles transport dans `GlassEffectContainer` avec `.musivibeGlass(.interactiveClear, in: Circle())`, tous ≥ 44×44 pt, monochromes blancs (accent uniquement sur Shuffle/Repeat actifs).
  - Bouton `Up Next` ouvrant `UpNextQueueSheet` (une seule sheet active à la fois via enum `ActivePlayerSheet`).
- [ ] **Step 3: Créer `MusiVibe/Features/Player/PersistentPlayerOverlay.swift`**
  - Calculateur pur `enum PersistentVideoLayout: Sendable` garantissant `width >= 200 && height >= 200` en mode étendu comme en fenêtre flottante réduite, et bornant le drag dans la zone sûre sans `UIScreen.main.bounds`.
  - Monte `PersistentWebViewHost` à **une seule position d'arbre stable** (jamais détruite lors de l'ouverture/fermeture plein écran).
  - En mode réduit YouTube hors PiP : fenêtre vidéo flottante repositionnable (≥ 200×200 pt) avec barre d'en-tête **au-dessus** (hors zone vidéo) proposant les boutons Étendre et Fermer (≥ 44×44 pt).
  - Extrait automatiquement la `ArtworkPalette` via `.task(id: coordinator.currentTrack?.artworkURL)`.
- [ ] **Step 4: Vérifier LF-only UTF-8 & committer Task 3**

---

## Task 4: Câblage `RootTabView`, `AppContainer`, `Bibliothèque` & Tests Milestone 5

**Files:**
- Modify: `MusiVibe/App/AppContainer.swift`
- Modify: `MusiVibe/App/RootTabView.swift`
- Modify: `MusiVibe/Features/Library/LibraryView.swift`
- Modify: `MusiVibe/Features/Library/PlaylistDetailView.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`
- Create: `MusiVibeTests/Features/PlayerLayoutAndViewsTests.swift`

- [ ] **Step 1: Câbler `artworkColorExtractor` dans `AppContainer.swift`**
- [ ] **Step 2: Câbler `.tabViewBottomAccessory`, `PersistentPlayerOverlay` et `playerCoordinator` dans `RootTabView.swift`**
- [ ] **Step 3: Câbler la lecture & les actions de file (`Lire ensuite`, `Ajouter à la file`) dans `LibraryView.swift` et `PlaylistDetailView.swift`**
- [ ] **Step 4: Écrire `MusiVibeTests/Features/PlayerLayoutAndViewsTests.swift` & mettre à jour `MusiVibeTests/App/AppContainerTests.swift`**
  - Vérifier tous les invariants `PersistentVideoLayout` (≥ 200×200 pt en portrait & paysage, bornes drag sûres), la construction SwiftUI de toutes les vues Player, et le câblage `AppContainer`.
- [ ] **Step 5: Vérifier LF-only UTF-8, zéro code mort & committer Task 4**
