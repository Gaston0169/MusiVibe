# MusiVibe iOS — Spécification d'Architecture & Design

> **Date :** 2026-12-08  
> **Statut :** Spécification finalisée — en attente d'approbation utilisateur avant `superpowers:writing-plans`  
> **Cible :** iPhone (`TARGETED_DEVICE_FAMILY = 1`) · iOS 26.0+ · Swift 6 (`StrictConcurrency = complete`) · SwiftUI · SwiftData · XcodeGen  
> **Références HIG appliquées :** `liquid-glass.md`, `tab-bars.md`, `searching.md`, `search-fields.md`, `playing-audio.md`, `dark-mode.md`, `color.md`, `typography.md`, `layout.md`, `accessibility.md`, `motion.md`, `designing-for-ios.md`

---

## 1. Intention & Thèse Produit

**Pourquoi MusiVibe :** Offrir une application iOS de découverte et d'écoute musicale adossée au catalogue YouTube (YouTube Data API v3) et à une bibliothèque personnelle locale (favoris, playlists personnalisées, historique), avec le niveau de finition, de fluidité tactile et de sobriété d'Apple Music sous **iOS 26 Liquid Glass**, tout en restant **100 % conforme aux CGU YouTube et aux App Store Review Guidelines**.

**Thèse de design :** Une expérience musicale native, calme et centrée sur les œuvres (pochettes et clips), où les surfaces de contrôle flottent en **Liquid Glass** natif au-dessus d'un contenu éditorial net, et où l'identité chromatique naît dynamiquement du morceau en cours d'écoute.

**Élément signature :** La transition fluide par geste ressort (`DragGesture` + transition continue) entre le **Mini-Player Liquid Glass** ancré au-dessus de la barre d'onglets (`.tabViewBottomAccessory`) et le **Lecteur Plein Écran** immersif dont le fond chromatique est extrait en temps réel de la pochette avec contraste WCAG garanti — couplée à un hébergement persistant du lecteur vidéo conforme aux CGU YouTube (viewport visible ≥ 200×200 pt ou Picture-in-Picture).

---

## 2. Objectifs, Hors-Scope & Anti-Objectifs

### Objectifs (v1)
- Naviguer entre 3 sections stables sur iPhone : `Découvrir`, `Musique` (recherche unifiée + fiches artistes), `Bibliothèque` (favoris, playlists locales, historique récent).
- Rechercher des morceaux, artistes/chaînes et playlists via **YouTube Data API v3** avec filtrage instantané et économie rigoureuse du quota API (10 000 unités/jour).
- Lire les morceaux YouTube via l'IFrame Player API officielle hébergée dans un conteneur racine persistant **strictement conforme aux CGU YouTube** (viewport visible ≥ 200×200 pt non obstrué ou PiP actif), plus un moteur natif `AVPlayerAudioEngine` prêt pour les tests, Previews et flux audio directs autorisés.
- Gérer la file d'attente `Up Next`, les interruptions audio (`AVAudioSession`), AirPlay (`AVRoutePickerView`), et les contrôles système (`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`).
- Organiser une bibliothèque personnelle 100 % locale et persistante dans **SwiftData**.
- Garantir un respect strict des Apple HIG 2026 : Liquid Glass natif, Dynamic Type jusqu'à AX5, contraste WCAG AA/AAA, VoiceOver, `Reduce Motion`, `Reduce Transparency`, `Increase Contrast`.

### Non-Objectifs (hors scope v1)
- Support iPad / macOS (`TARGETED_DEVICE_FAMILY = 1`, iPhone uniquement en v1).
- Authentification Google / OAuth utilisateur ou synchronisation de playlists YouTube distantes.
- Téléchargement hors-ligne ou extraction non officielle de flux audio YouTube (contraire aux CGU YouTube & App Store Guideline 5.2.3).
- Mode « vidéo cachée derrière la pochette » ou lecture audio-seule écran verrouillé sur une source YouTube sans Picture-in-Picture.
- Paroles synchronisées, social/partage collaboratif, CarPlay, widgets écran d'accueil ou Live Activities.
- Backend proxy déployé en v1 (préparé via l'abstraction `APIRequestAuthorizer`, implémentation serveur différée post-v1).

### Anti-Objectifs (critères d'échec même si l'app compile)
- **Non-conformité YouTube / App Store :** Masquer, recouvrir ou réduire le `WKWebView` YouTube sous 200×200 pt pendant la lecture ; détruire le lecteur lors de la fermeture du lecteur plein écran.
- **Secret exposé :** Toute clé API en dur dans le code Swift, les tests ou versionnée dans Git.
- **Épuisement de quota ou HTTP 400 API :** Envoyer `videoCategoryId=10` ou `videoEmbeddable=true` sur une requête `search.list` multi-types (`video,channel,playlist`), déclencher `search.list` à chaque frappe clavier, ou planter sur `403 quotaExceeded`.
- **Contrefaçon ou abus de Liquid Glass :** Verre appliqué sur des cartes, rangées de liste ou fonds de contenu ; barre d'onglets recodée manuellement au lieu de `TabView` ; absence de fallback `Reduce Transparency`.
- **Inaccessibilité :** Contrôle inférieur à 44×44 pt, texte illisible sur pochette claire, troncature destructrice en Dynamic Type AX1–AX5, absence d'alternative bouton aux gestes.
- **Code mort ou violations Swift 6 :** Fichiers non câblés, `@unchecked Sendable` injustifiés, warnings de concurrence.

---

## 3. Contraintes Techniques & Environnement

| Contrainte | Spécification exacte |
|---|---|
| Cible matérielle & SDK | **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0 minimum, portrait & paysage adaptatifs via `horizontalSizeClass` / `verticalSizeClass` (zéro `UIScreen.main.bounds`) |
| Langage & Concurrence | Swift 6.0+, `SWIFT_STRICT_CONCURRENCY = complete`, async/await structuré, `actor` pour états partagés réseau/cache/image, `@MainActor @Observable` pour ViewModels & coordinateur UI |
| Dépendances | **Zéro dépendance SPM externe** (100 % frameworks Apple : `SwiftUI`, `SwiftData`, `AVFoundation`, `MediaPlayer`, `WebKit`, `CoreImage`, `AVKit`, `CryptoKit`, `Testing`) + `XcodeGen` pour générer `.xcodeproj` |
| Quota YouTube Data API v3 | 10 000 unités/jour (`search.list` = 100 unités ; `videos.list`, `channels.list`, `playlists.list`, `playlistItems.list` = 1 unité) |
| Conformité YouTube & App Store | Lecture YouTube via IFrame Player API officielle dans un `WKWebView` racine persistant, visible ≥ 200×200 pt non obstrué ou en Picture-in-Picture |
| Workflow Build & Tests | Édition sur Windows + **boucle de compilation Xcode 26 / Swift Testing sur Mac entre chaque jalon** + workflow GitHub Actions CI macOS prêt dès M1 |
| Localisation | Français par défaut (`fr`), prêt pour l'anglais (`en`) via `Localizable.xcstrings` |

---

## 4. Approches Étudiées & Décisions Arrêtées

### 4.1 Moteur de lecture & Conformité YouTube (`Core/Audio/` & `Features/Player/`)
- **Décision utilisateur (Option A + Choix 1 — Conformité stricte App Store / CGU YouTube) :**
  - Architecture abstraite `PlaybackEngine` avec **2 moteurs** :
    1. `YouTubePlayerEngine` (IFrame API officielle dans un `WKWebView` hissé dans un **conteneur racine persistant** au niveau de `RootTabView`, jamais monté dans une `.sheet` destructible).
    2. `AVPlayerAudioEngine` (`AVPlayer` natif pour tests unitaires, Xcode Previews et futurs flux `.directAudio(url:)` autorisés).
  - **Règle de visibilité stricte pour `.youTube` :**
    - En **Lecteur Plein Écran** : le lecteur YouTube est visible en entier (ratio 16:9, hauteur ≥ 200 pt, aucun élément superposé sur la vidéo ; contrôles Liquid Glass positionnés en dessous sur le fond chromatique adaptatif extrait de la pochette).
    - Lorsque le lecteur plein écran est réduit vers les onglets : la lecture continue sans coupure grâce au conteneur persistant, et une **fenêtre vidéo flottante repositionnable (≥ 200×200 pt)** — ou le **Picture-in-Picture système iOS** — reste visible tant qu'une source YouTube joue, en complément du Mini-Player Liquid Glass (`.tabViewBottomAccessory`) qui affiche métadonnées et contrôles rapides.
    - Pour `.directAudio` (`AVPlayerAudioEngine`) : mode Pochette HD plein écran, Mini-Player audio seul, et lecture arrière-plan + écran verrouillé complètes.
  - *Approche écartée :* `WKWebView` caché derrière une pochette ou réduit à 1×1 px (rejet App Store 5.2.3 & violation CGU YouTube), ou `WKWebView` monté dans une `.sheet` (coupe la lecture à la fermeture).

### 4.2 Sécurité de la clé YouTube Data API v3 (`Core/Security/`)
- **Décision utilisateur (Option A) :** Injection au build via `Config/Secrets.xcconfig` (hors Git) → `Info.plist` + restriction par **iOS Bundle ID** dans Google Cloud Console (`X-Ios-Bundle-Identifier`), derrière un protocole `APIRequestAuthorizer` prêt à basculer vers un proxy backend (Option B différée post-v1).

### 4.3 Apparence Clair / Sombre (`DesignSystem/`)
- **Décision utilisateur (Option A — Recommandée HIG) :** Adaptatif **Système (Clair & Sombre, sans switch interne)** sur `Découvrir`, `Musique`, `Bibliothèque`, `ArtistDetail`, et **Lecteur Plein Écran toujours sombre/immersif** teinté par la pochette (`preferredColorScheme(.dark)` local sur la vue lecteur).
- *Approche écartée :* Dark Mode forcé globalement.

### 4.4 Format Projet & Boucle de Compilation (`Config/` & `.github/`)
- **Décision utilisateur (Option A + Choix 1 + Choix 1) :** Manifeste **XcodeGen (`project.yml`)**, cible **iPhone uniquement (`TARGETED_DEVICE_FAMILY = 1`)**, validation Xcode 26 / Swift 6 / Swift Testing sur Mac entre chaque jalon + workflow CI `.github/workflows/ios-ci.yml` dès M1.

### 4.5 Décisions Architecturales Techniques *(arrêtées suite à la revue indépendante)*
- **[Décision architecturale — Quota Recherche & ArtistDetail] :**
  - `search.list` n'est déclenché **qu'à la validation explicite (Submit)** (`.onSubmit(of: .search)`). Le debounce local (250 ms) filtre uniquement l'historique récent (`SearchHistoryEntity`) et les suggestions en cache — évitant de consommer les 100 appels/jour pendant la frappe.
  - Scope `.tracks` → `search.list?type=video&videoCategoryId=10&videoEmbeddable=true` (100 u) + batch `videos.list?part=snippet,contentDetails,status` (1 u).
  - Scope `.all` → **1 appel combiné** `search.list?type=video,channel,playlist&maxResults=25` (100 u, **sans** `videoCategoryId` ni `videoEmbeddable` pour éviter le HTTP 400 YouTube) + batch `videos.list` (1 u) + filtrage local à 0 unité lors du basculement de scope (avec recherche ciblée à la demande si un scope filtré est vide).
  - `ArtistDetail` top morceaux → `channels.list` (`contentDetails.relatedPlaylists.uploads`, 1 u) → `playlistItems.list` (1 u) → batch `videos.list?part=snippet,contentDetails,status,statistics` (1 u) trié localement par `viewCount` = **3 unités au total** (au lieu de 100 u), caché 24 h.
- **[Décision architecturale — Vidéos non-embeddables & Erreurs 101/150] :**
  - `videos.list` inclut systématiquement `status` (même coût 1 u) afin de peupler `Track.isEmbeddable`.
  - `Découvrir` sur-récupère (`maxResults = 30`) et filtre `isEmbeddable == true` sur les carrousels principaux pour garantir que chaque carte mise en avant soit immédiatement lisible.
  - Dans la recherche/playlists ou lors d'une erreur IFrame runtime `101`/`150` (restriction régionale ou propriétaire), `PlayerCoordinator` affiche un bandeau inline non-bloquant avec action **« Ouvrir sur YouTube »** et saute automatiquement au prochain titre lisible de `Up Next` (avec garde anti-boucle si aucun titre n'est lisible).
- **[Décision architecturale — Politiques `URLValidator` & périmètre `.directAudio`] :**
  - `URLValidator` sépare 4 politiques strictes (HTTPS obligatoire, pas d'identifiants intégrés) :
    1. `api`: `www.googleapis.com`.
    2. `mediaImage`: `i.ytimg.com`, `i1.ytimg.com`…`i9.ytimg.com`, `img.youtube.com`, `yt3.ggpht.com`, `yt3.googleusercontent.com`, `lh3.googleusercontent.com`.
    3. `webTopLevel`: `www.youtube.com`, `www.youtube-nocookie.com` (appliqué uniquement à la navigation top-level du `WKWebView`, laissant passer les sous-ressources média internes nécessaires à l'IFrame Player telles que `*.googlevideo.com` / `*.gstatic.com`).
    4. `directAudio`: URLs locales (`file://` dans le bundle/sandbox pour tests & Previews) ou HTTPS explicitement allowlistées. En v1, aucune source distante `.directAudio` n'est câblée en production.

---

## 5. Spécification Design & Apple HIG 2026

### 5.1 Système de Tokens Couleurs (ratios WCAG vérifiés)

Les fonds et labels primaires utilisent les **couleurs sémantiques système** (`Color(.systemBackground)`, `Color(.secondarySystemBackground)`, `Color.primary`, `Color.secondary`). Les tokens marque sont définis en Asset Catalog avec 4 variantes (`Light`, `Light HC`, `Dark`, `Dark HC`) :

| Token | Rôle | Light | Light HC | Dark | Dark HC | Contraste vérifié |
|---|---|---|---|---|---|---|
| `BrandAccent` | Onglet actif, indicateurs de lecture, liens, icônes actives | `#C81E4A` | `#9E1038` | `#FF5277` | `#FF7A96` | Light/Blanc **5.61:1** (HC **8.12:1**) · Dark/Noir **6.73:1** · Dark/`#1C1C1E` **5.45:1** (HC **6.87:1**) |
| `PrimaryActionFill` | Fond `.glassProminent` / CTA primaires (label `#FFFFFF`) | `#C81E4A` | `#9E1038` | `#D62854` | `#C81E4A` | `#FFFFFF` sur Light **5.61:1** · sur Dark **4.89:1** (≥ 4.5:1 AA) · HC **5.61:1–8.12:1** |
| `PlayerDimScrim` | Assombrissement dynamique sur pochettes claires (`FullScreenPlayerView`) | `#121216` (35 %–65 %) | `#000000` (75 %) | `#121216` (35 %–65 %) | `#000000` (75 %) | Blanc sur `#121216` **18.69:1** · Secondaire `#A1A1AA` **7.29:1** |

- **Budget couleur sur Liquid Glass (`liquid-glass.md › Color on glass`) :** Symboles et textes monochromes par défaut sur barre d'onglets et toolbars ; au maximum **1 à 2 actions primaires teintées** (`.glassProminent`) par écran.

### 5.2 Typographie (SF Pro + Dynamic Type jusqu'à AX5)

| Niveau hiérarchique | Style SwiftUI | Poids | Usage |
|---|---|---|---|
| Titre d'écran | `.largeTitle` (navigation native) | Bold | `Découvrir`, `Musique`, `Bibliothèque` |
| Titre de section | `.title2` | Bold | `Tendances`, `Ambiances & Genres`, `Playlists` |
| Titre morceau (Lecteur) | `.title3` | Semibold | Titre principal dans `FullScreenPlayerView` |
| Titre morceau (Liste / Mini-Player) | `.headline` / `.body` | Semibold / Regular | Jamais < 17 pt par défaut (min 11 pt) |
| Sous-titre / Artiste | `.subheadline` | Regular | Couleur `.secondary`, max 2 lignes en AX1+ |
| Durée / Métadonnées | `.caption` (`.monospacedDigit()`) | Medium | Timestamps scrubber & durées (aucun poids `thin`/`light`) |

- **Adaptation AX1–AX5 (`typography.md › Supporting Dynamic Type`) :** `TrackRowView` bascule en empilement vertical lorsque `dynamicTypeSize.isAccessibilitySize == true` ; les grilles 2 colonnes de `DiscoverView` passent à 1 colonne.

### 5.3 Discipline Liquid Glass (2 couches strictes)

```text
┌────────────────────────────────────────────────────────────────┐
│ COUCHE FONCTIONNELLE (Liquid Glass natif UNIQUEMENT)           │
│ • TabView flottante native (iOS 26)                            │
│ • .tabViewBottomAccessory { MiniPlayerAccessoryView }          │
│   + .tabBarMinimizeBehavior(.onScrollDown)                     │
│ • Contrôles lecteur : GlassEffectContainer +                   │
│   .glassEffect(.clear.interactive()) sous le média             │
│ • Toolbars & Sheets natives                                    │
├────────────────────────────────────────────────────────────────┤
│ COUCHE CONTENU (ZÉRO Liquid Glass)                             │
│ • Fonds système opaques (systemBackground / secondary)         │
│ • Cartes éditoriales, vignettes pochettes, rangées de liste    │
│ • Viewport vidéo YouTube (≥ 200×200 pt non obstrué) ou pochette│
│ • Fond chromatique adaptatif extrait de la pochette            │
└────────────────────────────────────────────────────────────────┘
```

- **Fallbacks Accessibilité obligatoires (`LiquidGlassModifiers.swift`) :**
  - `accessibilityReduceTransparency == true` → surface opaque (`Color(.secondarySystemBackground)` ou `#1C1C1E` sur lecteur) avec bordure 1 pt.
  - `colorSchemeContrast == .increased` → bordure renforcée et opacité accrue.
  - `accessibilityReduceMotion == true` → ressorts sans rebond (`response: 0.25, dampingFraction: 1.0`), transitions en fondu (`.opacity`), désactivation de l'animation de réfraction et du zoom pochette.

### 5.4 Maquettes Filaires (Wireframes Compact iPhone)

```text
[1. DÉCOUVRIR]                   [2. MUSIQUE (RECHERCHE)]         [3. BIBLIOTHÈQUE]
┌───────────────────────────┐    ┌───────────────────────────┐    ┌───────────────────────────┐
│ Découvrir            (🔍) │    │ Musique                   │    │ Bibliothèque          (+) │
├───────────────────────────┤    │ [🔍 Artiste, titre...  ✕] │    │ [🔍 Filtrer...          ] │
│ Tendances                 │    │ [Tout|Titres|Artistes|PL] │    ├───────────────────────────┤
│ ┌─────────────┐ ┌───────┐ │    ├───────────────────────────┤    │ ♥ Favoris             12 ›│
│ │  Pochette   │ │ Poch. │ │    │ Meilleur résultat         │    │ 🕘 Historique récent  34 ›│
│ │  Titre      │ │ Titre │ │    │ [Art] Nom Artiste      ›  │    ├───────────────────────────┤
│ │  Artiste    │ │ Art.  │ │    │                           │    │ Mes Playlists             │
│ └─────────────┘ └───────┘ │    │ Morceaux                  │    │ ┌──────┐ ┌──────┐         │
│                           │    │ [Img] Titre 1   3:42 (⋯)  │    │ │ PL 1 │ │ PL 2 │         │
│ Ambiances & Genres        │    │ [Img] Titre 2   4:05 (⋯)  │    │ └──────┘ └──────┘         │
│ ┌──────────┐ ┌──────────┐ │    │ [Img] Titre 3   2:58 (⋯)  │    │                           │
│ │ Focus    │ │ Chill    │ │    │                           │    │                           │
│ └──────────┘ └──────────┘ │    │ Playlists                 │    │                           │
│           ┌─────────────┐ │    │ [Img] Mix Nocturne     ›  │    │                           │
│           │ YT Video    │ │ <- Viewport vidéo flottant ≥200×200 pt (si YouTube joue hors PiP)
│           │ ≥200×200 pt │ │    │                           │    │                           │
├ ─ ─ ─ ─ ─ └─────────────┘ ┤    ├ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┤    ├ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┤
│ ╭───────────────────────╮ │    │ ╭───────────────────────╮ │    │ ╭───────────────────────╮ │
│ │[Art] Titre     ▶  ⏭  │ │ <- Liquid Glass .tabViewBottomAccessory (mini-player)            │
│ ╰───────────────────────╯ │    │ ╰───────────────────────╯ │    │ ╰───────────────────────╯ │
│ ╭───────────────────────╮ │    │ ╭───────────────────────╮ │    │ ╭───────────────────────╮ │
│ │ ✦ Déc.  ♪ Mus.  ▤ Bib │ │ <- TabView Liquid Glass flottante (minimise au scroll)          │
│ ╰───────────────────────╯ │    │ ╰───────────────────────╯ │    │ ╰───────────────────────╯ │
└───────────────────────────┘    └───────────────────────────┘    └───────────────────────────┘

[4. LECTEUR PLEIN ÉCRAN (Overlay/Présentation sombre persistante)]
┌───────────────────────────┐
│   (⌄)              (AirP) │  <- Bouton Réduire ≥44×44 pt + AirPlayRoutePickerView + grabber
│                           │
│ ┌───────────────────────┐ │
│ │                       │ │  <- Source YouTube : WKWebView IFrame visible ≥200×200 pt (16:9)
│ │   Vidéo YouTube HD    │ │     (non obstruée, PiP disponible)
│ │   ou Pochette HD      │ │     Source DirectAudio : Pochette HD animée
│ │                       │ │     Fond global : Dégradé extrait de la pochette + PlayerDimScrim
│ └───────────────────────┘ │
│                           │
│ Titre du Morceau    (♡)(⋯)│  <- ≥ 44×44 pt, Favori + Ajouter à playlist / Ouvrir sur YouTube
│ Nom de l'Artiste          │
│                           │
│ ●━━━━━━━━━━━────────────  │  <- Scrubber interactif + haptics + temps monospaced
│ 1:14                -2:28 │
│                           │
│  (🔀)  (⏮)  [▶/⏸]  (⏭) (🔁)  <- GlassEffectContainer (.clear.interactive()), ≥ 44×44 pt
│                           │
│        (☰ Up Next)        │  <- Sheet UpNextQueueSheet (medium/large detents)
└───────────────────────────┘
```

- **Architecture de présentation du lecteur (pas de destruction du `WKWebView`) :** Au lieu de monter le `WKWebView` dans une `.sheet` qui détruirait la vue lors de la fermeture, `RootTabView` intègre un `PersistentPlayerOverlay` racine pilotant par géométrie/animation ressort (`matchedGeometryEffect` / coordonnées ancrées) la transition entre l'état **Étendu (Plein Écran)** et l'état **Réduit (Mini-Player `.tabViewBottomAccessory` + vignette vidéo flottante repositionnable ≥ 200×200 pt si YouTube actif hors PiP)**. La fermeture du lecteur est accessible à la fois par `DragGesture` vers le bas et par bouton explicite « Réduire le lecteur » ≥ 44×44 pt (VoiceOver / Switch Control).

---

## 6. Architecture Technique & Contrats des Modules

### 6.1 Modèles de Domaine (`Core/Models/` — 100 % `Sendable`, immuables)

- `Track`: `id: String`, `title: String`, `artistName: String`, `artistChannelID: String?`, `artworkURL: URL?`, `durationSeconds: TimeInterval?`, `isEmbeddable: Bool`, `source: PlaybackSource` (`.youTube(videoID: String)` | `.directAudio(url: URL)`).
- `Artist`: `id: String`, `name: String`, `description: String`, `avatarURL: URL?`, `bannerURL: URL?`, `subscriberCount: Int?`, `uploadsPlaylistID: String?`.
- `MusicPlaylist`: `id: String`, `title: String`, `subtitle: String?`, `artworkURL: URL?`, `trackCount: Int`, `origin: PlaylistOrigin` (`.youTube(playlistID: String)` | `.local(uuid: UUID)`).
- `SearchScope`: `enum SearchScope: String, CaseIterable, Sendable { case all, tracks, artists, playlists }`.
- `ArtworkPalette`: `primary`, `secondary`, `accent` (composantes RGB `Sendable`), `isLightBackground: Bool`, `recommendedScrimOpacity: Double`.

### 6.2 Sécurité (`Core/Security/`)

- **`AppSecretsProvider` (`protocol APIRequestAuthorizer: Sendable`) :**
  - `SecretsConfigAuthorizer` lit `YOUTUBE_API_KEY` via `Bundle.main.object(forInfoDictionaryKey:)` (injecté depuis `Config/Secrets.xcconfig`).
  - Rejette valeurs vides ou placeholder (`YOUR_API_KEY_HERE`) avec `SecurityError.missingAPIKey` gérée proprement en UI.
  - Ajoute l'en-tête `X-Ios-Bundle-Identifier` pour l'application de la restriction Google Cloud Console.
- **`InputSanitizer` :** supprime caractères de contrôle/newlines, normalise les espaces, plafonne à 100 caractères, refuse les chaînes vides ou < 2 caractères pour `search.list`.
- **`URLValidator` :** 4 politiques dédiées (`api`, `mediaImage`, `webTopLevel`, `directAudio`) détaillées en section 4.5.

### 6.3 Réseau & YouTube Data API v3 (`Core/Network/`)

- **`HTTPClient` (`actor`) :** `URLSession` configurée (`timeoutIntervalForRequest = 15s`, `waitsForConnectivity = false`), détection explicite `403` (`quotaExceeded`), `429`, `5xx`, annulation structurée `Task.checkCancellation()`.
- **`RateLimiter` (`actor`) :** Token-Bucket (capacité 5 jetons, recharge 2 jetons/s).
- **`APICache` (`actor`) :** Cache 2 niveaux (mémoire LRU 100 entrées + disque JSON hashé SHA-256 dans `Caches/MusiVibeAPICache/`) avec TTL par catégorie (Tendances 6 h, Artistes/Playlists 24 h, Recherche 30 min).
- **`YouTubeAPIService` (`actor`) :** Déduplication des requêtes en vol (`inFlightTasks`), parser durée ISO-8601 (`PT#H#M#S`), gestion des 4 opérations métier (`fetchTrendingTracks`, `fetchMoodTracks`, `search`, `fetchArtistDetail`, `fetchPlaylistTracks`) dans le strict budget quota défini en section 4.5.

### 6.4 Persistance SwiftData (`Core/Storage/`)

- **Schéma local (`@Model`) :**
  - `FavoriteTrackEntity` (`@Attribute(.unique) var trackID: String`, métadonnées `Track`, `addedAt: Date`).
  - `LocalPlaylistEntity` (`@Attribute(.unique) var id: UUID`, `name: String`, `createdAt: Date`, `updatedAt: Date`, `@Relationship(deleteRule: .cascade, inverse: \PlaylistEntryEntity.playlist) var entries: [PlaylistEntryEntity]`).
  - `PlaylistEntryEntity` (`id: UUID`, `sortOrder: Int`, `addedAt: Date`, métadonnées `Track`, `playlist: LocalPlaylistEntity?`).
  - `ListeningHistoryEntity` (`@Attribute(.unique) var trackID: String`, métadonnées `Track`, `lastPlayedAt: Date`, `playCount: Int` — plafonné aux 100 plus récents).
  - `SearchHistoryEntity` (`@Attribute(.unique) var normalizedQuery: String`, `displayQuery: String`, `searchedAt: Date` — plafonné à 20 entrées, effaçable).
- **Protection des données :** `ModelContainerFactory` applique `FileProtectionType.completeUntilFirstUserAuthentication` au store persisté et fournit un conteneur `isStoredInMemoryOnly: true` pour les tests.
- **`LibraryRepository` (`@MainActor` protocol + implémentation SwiftData) :** Expose uniquement des snapshots `Sendable` aux couches supérieures.

### 6.5 Audio Unifié & Contrôles Système (`Core/Audio/`)

- **`AudioSessionManager` (`@MainActor`) :** Catégorie `.playback` activée à la demande, désactivation avec `.notifyOthersOnDeactivation`, gestion `interruptionNotification` (`began` / `ended` + `.shouldResume`) et `routeChangeNotification` (`oldDeviceUnavailable` → pause immédiate).
- **`NowPlayingController` (`@MainActor`) :** Synchronise `MPNowPlayingInfoCenter` et `MPRemoteCommandCenter` (Play/Pause, Suivant/Précédent, Scrubbing). Pour `AVPlayerAudioEngine`, contrôle total ; pour `YouTubePlayerEngine`, synchronisation coordonnée durant la lecture active/PiP sans écraser les événements WebKit.
- **`PlaybackQueueManager` :** File `Up Next` pure et testable (`play(tracks:startingAt:)`, `insertNext`, `append`, `move`, `remove`, `next`, `previous` avec seuil 3 s, `repeatMode`, `isShuffled` non destructif).
- **`PlaybackEngine` (`@MainActor protocol`) :** `load(_:autoPlay:)`, `play()`, `pause()`, `seek(to:)`, `stop()`, `events: AsyncStream<PlaybackEngineEvent>`.
  - `YouTubePlayerEngine` : `WKWebView` unique géré par un contrôleur persistant (`allowsInlineMediaPlayback = true`, `allowsPictureInPictureMediaPlayback = true`, `mediaTypesRequiringUserActionForPlayback = []`), CSP stricte, remontée des erreurs IFrame (`101`/`150` → `PlaybackError.notEmbeddable`).
  - `AVPlayerAudioEngine` : `AVPlayer` natif + observation périodique `0.5s` + fin de piste.
- **`PlayerCoordinator` (`@MainActor @Observable`) :** Source unique de vérité UI (piste courante, état `idle / loading / playing / paused / failed`, temps écoulé/durée, file `Up Next`, mode étendu/réduit, gestion auto-skip sur `notEmbeddable`, enregistrement automatique dans `ListeningHistoryEntity`).

### 6.6 Extraction de Couleur Adaptative (`Features/Player/ArtworkColorExtractor.swift`)

- `actor ArtworkColorExtractor` utilisant `CoreImage` (`CIAreaAverage` sur 3 zones d'une vignette 64×64 px, < 5 ms hors MainActor) + cache mémoire par `URL`.
- Calcule la luminance relative WCAG et ajuste teinte + opacité du `PlayerDimScrim` pour garantir en permanence ≥ 4.5:1 sous le texte blanc et secondaire.

---

## 7. Découpage en Jalons (Milestones) & Portes de Vérification

Chaque jalon est vérifié par compilation Xcode 26 (`Swift 6 Strict Concurrency`), exécution de la suite Swift Testing correspondante sur Mac et contrôle « zéro code mort » avant de passer au suivant.

| Milestone | Scope | Porte de vérification |
|---|---|---|
| **M1 — Socle, Sécurité, CI & Design System** | `project.yml`, `.github/workflows/ios-ci.yml`, `Config/`, `Core/Security/`, `Core/Models/`, `DesignSystem/`, `App/` shell 3 onglets | `xcodegen generate` + build iOS 26 0 warning Swift 6 · `InputSanitizerTests` & `URLValidatorTests` (4 politiques) verts · 0 secret en dur · AX5 vérifié |
| **M2 — Réseau, YouTube API v3 & Cache** | `Core/Network/`, `Core/Network/YouTube/` | `RateLimiterTests`, `APICacheTests`, `YouTubeAPIServiceTests` (URLProtocol stubbé) verts · vérification `403 quotaExceeded`, ISO-8601, non-envoi de `videoCategoryId` en recherche `.all`, `status.embeddable` |
| **M3 — SwiftData & `Bibliothèque`** | `Core/Storage/`, `Features/Library/` | `LibraryRepositoryTests` (in-memory) verts · CRUD playlists/favoris/historique + réordonnancement + persistance vérifiée |
| **M4 — Couche Audio & Queue `Up Next`** | `Core/Audio/` | `PlaybackQueueManagerTests` & `PlayerCoordinatorTests` (mock engine, interruptions, déconnexion casque, auto-skip `Error 101/150`) verts |
| **M5 — Mini-Player Liquid Glass & Lecteur Persistant** | `Features/Player/`, câblage `RootTabView` (`PersistentPlayerOverlay` + `.tabViewBottomAccessory`) | `ArtworkColorExtractorTests` (contraste WCAG) verts · conformité YouTube (viewport ≥ 200×200 pt non obstrué & survie à la navigation) · checklist `liquid-glass.md` & `accessibility.md` |
| **M6 — Recherche Unifiée (`Musique`) & Fiches Artistes** | `Features/MusicSearch/` | `MusicSearchViewModelTests` verts (Submit-only API, debounce local suggestions, cache hit sur scope switch, 3-unit ArtistDetail) · parcours complet vers lecture |
| **M7 — `Découvrir`, Finition & Audit HIG Final** | `Features/Discover/`, `MusiVibeUITests/` | `DiscoverViewModelTests` + UI tests verts · audit 5 lentilles `@apple-design` · audit sécurité & zéro code mort |

---

## 8. Éléments Laissés à l'Exécutant (Builder Discretion)

- Catalogue des genres/ambiances prédéfinis dans `Découvrir` (*Focus*, *Chill*, *Énergie*, *Électro*, *Hip-Hop*, *Acoustique* — cachés 12 h).
- Rayons de coins et espacements internes alignés sur les guides iOS 26 (marges 16–20 pt).
- Hash SHA-256 (`CryptoKit`) pour nommer les fichiers du cache disque `APICache`.
- Bundle ID par défaut `com.musivibe.ios` dans `Base.xcconfig` (surchargeable dans `Secrets.xcconfig`).
- Formulation exacte des micro-copies françaises (états vides, erreurs quota/réseau) selon `writing.md`.
