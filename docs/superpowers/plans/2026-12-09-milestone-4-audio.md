# MusiVibe — Milestone 4 Implementation Plan (Couche Audio, Moteurs de Lecture & Queue `Up Next`)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implémenter toute la couche audio unifiée (`Core/Audio/`) de MusiVibe — modèles de lecture, file d'attente `Up Next` (`PlaybackQueueManager`), gestionnaire de session audio (`AudioSessionManager` : `.playback`, interruptions, déconnexion casque), contrôles écran verrouillé / AirPods (`NowPlayingController`), moteurs de lecture abstraits (`AVPlayerAudioEngine` & `YouTubePlayerEngine` persistant avec `WKWebView` IFrame API conforme CGU YouTube), et `PlayerCoordinator` (`@MainActor @Observable`) câblé dans `AppContainer` avec auto-skip anti-boucle sur erreur `101`/`150` et enregistrement automatique dans `ListeningHistoryEntity`.

**Architecture:** `PlayerCoordinator` (`@MainActor @Observable`) est la source unique de vérité pour l'état de lecture. Il orchestre `PlaybackQueueManager` (struct pur et déterministe), route chaque morceau vers le moteur adapté (`YouTubePlayerEngine` pour `.youTube`, `AVPlayerAudioEngine` pour `.directAudio`) via `@MainActor protocol PlaybackEngine`, coordonne `AudioSessionManager` et `NowPlayingController` derrière des protocoles testables, et enregistre les écoutes dans `LibraryRepositoryProtocol`. `YouTubePlayerEngine` possède un unique `WKWebView` persistant (prêt à être monté dans `PersistentPlayerOverlay` au Milestone 5 sans jamais être détruit).

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, `AVFoundation`, `MediaPlayer`, `WebKit`, `Observation`, `Foundation`, Swift Testing (`import Testing`), XcodeGen, GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0 minimum.
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, **zéro `@unchecked Sendable`**, **zéro `nonisolated(unsafe)`**, zéro warning compilateur.
- **Règle Swift 6 SE-0413 (Typed Throws) :** Si une closure multi-instructions est passée à un paramètre `throws(ConcreteError)`, toujours annoter explicitement la signature `(params) [async] throws(ConcreteError) -> ReturnType in` (Swift 6 n'infère pas les typed throws sur les closures multi-instructions).
- **Règle Swift 6 `deinit` :** Ne jamais accéder à des propriétés `@MainActor` mutables depuis un `nonisolated deinit`. Utiliser des proxies `NSObject, Sendable` (stockant uniquement `AsyncStream.Continuation` / `NotificationCenter`) ou `stop()` explicite.
- Dépendances : **zéro dépendance SPM externe** (frameworks Apple uniquement).
- Sécurité & Conformité YouTube :
  - `YouTubePlayerEngine` valide strictement chaque `videoID` (ASCII `[A-Za-z0-9_-]`, longueur `1...64`, zéro caractère d'échappement JS/HTML) avant injection dans l'IFrame API.
  - CSP stricte dans l'HTML embarqué et `WKNavigationDelegate` filtrant les navigations top-level via `URLValidator.validate(..., policy: .webTopLevel)` (autorisant les sous-ressources média internes).
  - `allowsInlineMediaPlayback = true`, `allowsPictureInPictureMediaPlayback = true`, `mediaTypesRequiringUserActionForPlayback = []`.
  - Erreurs IFrame `101`/`150` → `PlaybackError.notEmbeddable(videoID:)` → bandeau inline avec URL YouTube validée (`https://www.youtube.com/watch?v=...`) + auto-skip avec garde anti-boucle.
  - `AVPlayerAudioEngine` valide systématiquement toute URL `.directAudio` via `URLValidator.validate(url, policy: .directAudio())` avant de créer l'`AVPlayerItem`.
- Apple HIG (`playing-audio.md` & `playing-video.md`) :
  - `AVAudioSession` catégorie `.playback` (ignore Ring/Silent, ne mixe pas avec les autres apps musicales), désactivation avec `.notifyOthersOnDeactivation`.
  - Déconnexion casque (`oldDeviceUnavailable`) → pause immédiate.
  - Fin d'interruption → reprise uniquement si `.shouldResume` ET lecture était active avant l'interruption.
  - `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter` nettoyés (`nowPlayingInfo = nil`, commandes désactivées) dès que la lecture est arrêtée (`stop()`), afin de ne jamais capturer les commandes média des autres apps.
  - `Info.plist` inclut `UIBackgroundModes` → `audio` (requis pour `.playback` et PiP).
- LF-only UTF-8 (sans BOM). Localisation FR + EN complète dans `MusiVibe/Resources/Localizable.xcstrings`. Zéro code mort.

## Review Focus

1. **Conformité Swift 6 Strict Concurrency & gestion de cycles mémoire :** Zéro `@unchecked Sendable`, zéro `nonisolated(unsafe)`, aucun retain cycle sur `WKUserContentController` (weak script message handler proxy), aucune fuite d'observer `NotificationCenter` ou `AVPlayer` time observer. → Couvert dans **Tasks 2, 3, 4**.
2. **Sémantique complète de `PlaybackQueueManager` :** Seuil `previous` à `3.0 s` (`> 3.0 s` redémarre le morceau courant, `<= 3.0 s` recule), shuffle non destructif (conserve le morceau courant en position 0 et restaure `originalTracks` + index exact à la désactivation), `repeatMode` (`.off`, `.all`, `.one`), `insertNext`, `append`, `moveUpNext`, `removeFromUpNext`, `jumpToUpNext`. → Couvert dans **Task 1 (`PlaybackQueueManagerTests`)**.
3. **Sécurité `YouTubePlayerEngine` & `AVPlayerAudioEngine` :** Rejet de tout `videoID` contenant injection JS/HTML ou caractères hors `[A-Za-z0-9_-]`, filtrage navigation top-level via `URLValidator(.webTopLevel)`, mapping exact des codes erreur IFrame (`101`/`150` → `.notEmbeddable`, `100` → `.mediaUnavailable`, `2` → `.invalidSource`), validation `URLValidator(.directAudio())` avant création `AVPlayerItem`. → Couvert dans **Task 3 (`PlaybackEnginesTests`)**.
4. **Interruptions, déconnexion casque & garde anti-boucle `Error 101/150` dans `PlayerCoordinator` :** Pause immédiate sur `oldDeviceUnavailable`, reprise conditionnelle sur `interruptionEnded(shouldResume:)`, auto-skip jusqu'au premier morceau lisible et arrêt propre sans boucle infinie lorsque tous les morceaux de la file échouent (y compris sous `repeatMode == .all` ou `.one`). → Couvert dans **Task 4 (`PlayerCoordinatorTests`)**.
5. **Enregistrement `ListeningHistoryEntity` & câblage `AppContainer` :** Entrée en `.playing` appelle `libraryRepository.recordPlay(_:)` une seule fois par lecture (pas à chaque pause/reprise ni tick de progression) et rafraîchit `LibraryViewModel` via le callback câblé dans `AppContainer`. → Couvert dans **Task 4 (`PlayerCoordinatorTests` & `AppContainerTests`)**.

---

## File Structure (Milestone 4)

```text
MusiVibe/
├── App/
│   └── AppContainer.swift                         # Modify: wire `playerCoordinator` & refresh callback to `libraryViewModel`
├── Core/
│   └── Audio/
│       ├── PlaybackModels.swift                   # Create: PlaybackError, PlaybackState, RepeatMode, PlaybackEngine, events & snapshots
│       ├── PlaybackQueueManager.swift             # Create: pure Sendable Up Next queue engine (shuffle, repeat, 3s threshold, reorder)
│       ├── AudioSessionManager.swift              # Create: AVAudioSession (.playback, notifyOthersOnDeactivation, interruptions, route changes)
│       ├── NowPlayingController.swift             # Create: MPNowPlayingInfoCenter & MPRemoteCommandCenter + testable platform adapter
│       ├── AVPlayerAudioEngine.swift              # Create: native AVPlayer engine for .directAudio (URLValidator guarded)
│       ├── YouTubePlayerEngine.swift              # Create: persistent WKWebView IFrame API engine (CSP, URLValidator, PiP, 101/150 mapping)
│       └── PlayerCoordinator.swift                # Create: @MainActor @Observable playback coordinator + anti-loop auto-skip + history recording
└── Resources/
    ├── Info.plist                                 # Modify: add UIBackgroundModes = ["audio"]
    └── Localizable.xcstrings                      # Modify: add FR/EN keys for player errors & "Open on YouTube"
MusiVibeTests/
├── App/
│   └── AppContainerTests.swift                    # Modify: verify `playerCoordinator` wiring & history sync
└── Audio/
    ├── PlaybackQueueManagerTests.swift            # Create: exhaustive Up Next queue, shuffle, repeat, and 3s previous threshold tests
    ├── AudioSessionAndNowPlayingTests.swift       # Create: interruption/route parsing, NowPlaying snapshot & remote command tests
    ├── PlaybackEnginesTests.swift                 # Create: YouTube videoID validation, IFrame error/message parsing, nav policy, AVPlayer validation
    └── PlayerCoordinatorTests.swift               # Create: dual-engine routing, interruptions, headphones unplug, 101/150 auto-skip & anti-loop, history recording
```

---

## Task 1: Modèles de Lecture, `PlaybackQueueManager` & `Info.plist`

**Files:**
- Modify: `MusiVibe/Resources/Info.plist`
- Create: `MusiVibe/Core/Audio/PlaybackModels.swift`
- Create: `MusiVibe/Core/Audio/PlaybackQueueManager.swift`
- Create: `MusiVibeTests/Audio/PlaybackQueueManagerTests.swift`

- [ ] **Step 1: Mettre à jour `MusiVibe/Resources/Info.plist`**
  - Ajouter `UIBackgroundModes` contenant `<string>audio</string>` (conserver toutes les clés existantes intactes, sans `UIDesignRequiresCompatibility`).
- [ ] **Step 2: Créer `MusiVibe/Core/Audio/PlaybackModels.swift`**
  - Définir :
    - `PlaybackError: Error, Equatable, Sendable` (`.notEmbeddable(videoID: String)`, `.mediaUnavailable`, `.invalidSource`, `.networkUnavailable`, `.playbackFailed(String)`) + `var messageKey: String`.
    - `PlaybackState: Equatable, Sendable` (`.idle`, `.loading`, `.playing`, `.paused`, `.failed(PlaybackError)`).
    - `RepeatMode: String, CaseIterable, Equatable, Sendable` (`.off`, `.all`, `.one`) + `func next() -> RepeatMode`.
    - `PlaybackEngineEvent: Equatable, Sendable` (`.stateChanged(PlaybackState)`, `.progress(currentTime: TimeInterval, duration: TimeInterval?)`, `.trackEnded`, `.pictureInPictureChanged(Bool)`).
    - `@MainActor protocol PlaybackEngine: AnyObject` (`events`, `load(_:autoPlay:)`, `play()`, `pause()`, `seek(to:)`, `stop()`).
    - `PlaybackRouteReason: Equatable, Sendable`, `AudioSessionEvent: Equatable, Sendable`.
    - `NowPlayingMode: Equatable, Sendable` (`.fullControl`, `.coordinatedWebView`), `NowPlayingSnapshot: Equatable, Sendable`, `RemotePlaybackCommand: Equatable, Sendable`.
    - `PlaybackNotice: Equatable, Sendable` (`messageKey: String`, `fallbackYouTubeURL: URL?`, `failedTrackTitle: String?`).
- [ ] **Step 3: Créer `MusiVibe/Core/Audio/PlaybackQueueManager.swift`**
  - `struct PlaybackQueueManager: Equatable, Sendable` avec :
    - `static let previousTrackRestartThreshold: TimeInterval = 3.0`
    - `enum PreviousAction: Equatable, Sendable { case restartCurrent; case playTrack(Track); case none }`
    - `play(tracks:startingAt:shuffler:)`, `insertNext(_:)`, `append(_:)`, `moveUpNext(fromOffsets:toOffset:)`, `removeFromUpNext(at:)`, `jumpToUpNext(at:)`, `advance(userInitiated:)`, `previous(currentTime:)`, `toggleShuffle(using:)`, `cycleRepeatMode()`, `clear()`.
    - Shuffle non destructif : conserve la piste courante à l'index `0`, mélange le reste avec `shuffler` (par défaut `Array.shuffled()`), et restaure `originalTracks` en repositionnant `currentIndex` sur la piste courante exacte lorsqu'on désactive le mode aléatoire.
    - Réordonnancement pur `moveUpNext` (reprise exacte des sémantiques `moveElements` sans importer `SwiftUI`).
- [ ] **Step 4: Écrire `MusiVibeTests/Audio/PlaybackQueueManagerTests.swift`**
  - Couvrir : initialisation / clamp d'index / liste vide, `insertNext` & `append`, `moveUpNext` & `removeFromUpNext` & `jumpToUpNext` (avec bornes invalides), `advance` sous `.off`/`.all`/`.one` (`userInitiated` true & false), `previous` avec seuil `3.0 s` (`<= 3.0` recule, `> 3.0` redémarre, premier morceau à `0 s` redémarre ou boucle sous `.all`), `toggleShuffle` non destructif avec `shuffler` déterministe, `clear()`.
- [ ] **Step 5: Vérifier encodage LF UTF-8 & committer Task 1**

---

## Task 2: Session Audio (`AudioSessionManager`) & Contrôles Système (`NowPlayingController`)

**Files:**
- Create: `MusiVibe/Core/Audio/AudioSessionManager.swift`
- Create: `MusiVibe/Core/Audio/NowPlayingController.swift`
- Create: `MusiVibeTests/Audio/AudioSessionAndNowPlayingTests.swift`

- [ ] **Step 1: Créer `MusiVibe/Core/Audio/AudioSessionManager.swift`**
  - `@MainActor protocol AudioSessionManaging: AnyObject` (`events`, `isActive`, `activateForPlayback() throws`, `deactivate()`).
  - `@MainActor final class AudioSessionManager: AudioSessionManaging` :
    - Injecte `notificationCenter: NotificationCenter = .default` et un petit adaptateur `@MainActor protocol AudioSessionActivating` (implémentation par défaut `SystemAudioSessionAdapter` utilisant `AVAudioSession.sharedInstance()` avec `.setCategory(.playback, mode: .default, options: [])`, `.setActive(true)`, et `.setActive(false, options: [.notifyOthersOnDeactivation])`).
    - Observe `AVAudioSession.interruptionNotification` et `AVAudioSession.routeChangeNotification` via un `private final class AudioSessionNotificationProxy: NSObject, Sendable` (stockant uniquement `let continuation: AsyncStream<AudioSessionEvent>.Continuation` et `let notificationCenter: NotificationCenter` — zéro `@unchecked Sendable`, zéro `nonisolated(unsafe)`).
    - Méthodes pures `static func parseInterruption(_ userInfo: [AnyHashable: Any]?) -> AudioSessionEvent?` et `static func parseRouteChange(_ userInfo: [AnyHashable: Any]?) -> AudioSessionEvent?`.
- [ ] **Step 2: Créer `MusiVibe/Core/Audio/NowPlayingController.swift`**
  - `@MainActor protocol NowPlayingControlling: AnyObject` (`commands`, `setActive(_:mode:)`, `update(with:)`, `updateQueueAvailability(hasNext:hasPrevious:)`, `clear()`).
  - `@MainActor protocol NowPlayingPlatformAdapter: AnyObject` + `SystemNowPlayingPlatformAdapter` pilotant `MPNowPlayingInfoCenter.default()` et `MPRemoteCommandCenter.shared()` (`playCommand`, `pauseCommand`, `togglePlayPauseCommand`, `nextTrackCommand`, `previousTrackCommand`, `changePlaybackPositionCommand`).
  - `NowPlayingController` :
    - Met à jour le dictionnaire `MPNowPlayingInfoCenter` (`title`, `artist`, `playbackDuration`, `elapsedPlaybackTime`, `playbackRate`).
    - En mode `.coordinatedWebView` (YouTube actif), évite de forcer `changePlaybackPositionCommand` si WebKit gère sa propre session PiP tout en exposant Play/Pause/Next/Previous de manière coordonnée ; en mode `.fullControl` (`AVPlayerAudioEngine`), active l'ensemble des commandes y compris `changePlaybackPositionCommand`.
    - `clear()` vide `nowPlayingInfo` et désactive toutes les commandes afin de respecter `playing-audio.md`.
- [ ] **Step 3: Écrire `MusiVibeTests/Audio/AudioSessionAndNowPlayingTests.swift`**
  - Tester le parsing d'interruptions (`began`, `ended` + `shouldResume` true/false, payload malformé), le parsing de changement de route (`oldDeviceUnavailable`, `newDeviceAvailable`, autres raisons), l'activation/désactivation `.notifyOthersOnDeactivation` sur `AudioSessionManager` avec un `NotificationCenter()` isolé, et le cycle complet `NowPlayingController` (activation, mise à jour snapshot, disponibilité Next/Previous, émission des 6 commandes distantes, `clear()`).
- [ ] **Step 4: Vérifier encodage LF UTF-8 & committer Task 2**

---

## Task 3: Moteurs de Lecture (`AVPlayerAudioEngine` & `YouTubePlayerEngine`)

**Files:**
- Create: `MusiVibe/Core/Audio/AVPlayerAudioEngine.swift`
- Create: `MusiVibe/Core/Audio/YouTubePlayerEngine.swift`
- Create: `MusiVibeTests/Audio/PlaybackEnginesTests.swift`

- [ ] **Step 1: Créer `MusiVibe/Core/Audio/AVPlayerAudioEngine.swift`**
  - `@MainActor final class AVPlayerAudioEngine: PlaybackEngine` :
    - Valide que `track.source` est `.directAudio(let url)` et que `URLValidator.validate(url, policy: .directAudio())` réussit ; sinon émet `.stateChanged(.failed(.invalidSource))` sans créer d'`AVPlayerItem`.
    - Observe `AVPlayerItem.status` (`.readyToPlay` → lance lecture si `autoPlay`, `.failed` → `.stateChanged(.failed(.playbackFailed(...)))`), `AVPlayer.timeControlStatus` (`.playing` / `.paused` / `.waitingToPlayAtSpecifiedRate`), la progression toutes les `0.5 s` via `addPeriodicTimeObserver`, et `AVPlayerItemDidPlayToEndTime` via proxy `Sendable` → `.trackEnded`.
    - `seek(to:)` borne `time >= 0` (et `<= duration` si connue), `stop()` retire les observers, remplace l'item par `nil` et émet `.stateChanged(.idle)`.
    - Zéro `@unchecked Sendable`, zéro `nonisolated(unsafe)`.
- [ ] **Step 2: Créer `MusiVibe/Core/Audio/YouTubePlayerEngine.swift`**
  - `@MainActor final class YouTubePlayerEngine: PlaybackEngine` :
    - Expose `let webView: WKWebView` (créé une seule fois, jamais recréé pendant la durée de vie de l'app).
    - Configure `WKWebViewConfiguration` : `allowsInlineMediaPlayback = true`, `allowsPictureInPictureMediaPlayback = true`, `mediaTypesRequiringUserActionForPlayback = []`, `defaultWebpagePreferences.allowsContentJavaScript = true`, `userContentController` avec proxy faible (`WeakScriptMessageHandler`) sur `"musivibePlayer"`.
    - `enum YouTubeVideoIDValidator: Sendable` : `static func sanitize(_ raw: String) -> String?` (caractères ASCII `[A-Za-z0-9_-]`, `1...64` chars, trim) et `static func watchURL(for videoID: String) -> URL?` (construit `https://www.youtube.com/watch?v=<id>` et valide via `URLValidator.validate(..., policy: .webTopLevel)`).
    - `enum YouTubePlayerBridge: Sendable` :
      - `static func mapIFrameErrorCode(_ code: Int, videoID: String) -> PlaybackError` (`101`/`150` → `.notEmbeddable(videoID:)`, `100` → `.mediaUnavailable`, `2` → `.invalidSource`, `5` → `.playbackFailed("HTML5 player error")`, autres → `.playbackFailed(...)`).
      - `static func parseMessage(_ body: Any, currentVideoID: String?) -> PlaybackEngineEvent?` (gère `stateChange`, `progress`, `error`, `pipChange`).
      - `static func isAllowedTopLevelNavigation(_ url: URL) -> Bool` (s'appuie sur `URLValidator.validate(url, policy: .webTopLevel)`).
      - `static func bootstrapHTML(origin: String) -> String` (HTML minimal avec CSP stricte, IFrame Player API, `playsinline: 1`, polling progression `500 ms` pendant la lecture, listeners PiP `enterpictureinpicture` / `leavepictureinpicture`, zéro interpolation non sanitisée).
    - Gère la file d'attente `pendingLoad: (videoID: String, autoPlay: Bool)?` tant que `isPlayerReady == false` et charge le bootstrap HTML à la première utilisation (`load(_:autoPlay:)`).
    - `play()`, `pause()`, `seek(to:)`, `stop()` appellent les fonctions JS sécurisées (`musivibePlay()`, `musivibePause()`, `musivibeSeek(<finite double>)`, `musivibeStop()`).
- [ ] **Step 3: Écrire `MusiVibeTests/Audio/PlaybackEnginesTests.swift`**
  - Couvrir : `YouTubeVideoIDValidator` (IDs valides, tentatives d'injection JS/HTML/URL rejetées, construction `watchURL`), `YouTubePlayerBridge.mapIFrameErrorCode` (`2`, `5`, `100`, `101`, `150`, inconnus), `YouTubePlayerBridge.parseMessage` (tous états IFrame `-1/0/1/2/3/5`, `progress`, `pipChange`, `error`, payloads invalides), `YouTubePlayerBridge.isAllowedTopLevelNavigation` (`youtube.com` / `youtube-nocookie.com` autorisés, `http://`, `evil.com`, `javascript:` bloqués), `YouTubePlayerBridge.bootstrapHTML` (contient CSP, `playsinline`, `iframe_api`), `AVPlayerAudioEngine` (rejet `.youTube` et URL distante non autorisée avec `.failed(.invalidSource)`, `stop()` → `.idle`).
- [ ] **Step 4: Vérifier encodage LF UTF-8 & committer Task 3**

---

## Task 4: `PlayerCoordinator`, Localisations, Câblage `AppContainer` & Tests Intégration

**Files:**
- Modify: `MusiVibe/Resources/Localizable.xcstrings`
- Create: `MusiVibe/Core/Audio/PlayerCoordinator.swift`
- Modify: `MusiVibe/App/AppContainer.swift`
- Create: `MusiVibeTests/Audio/PlayerCoordinatorTests.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`

- [ ] **Step 1: Ajouter les clés FR/EN dans `MusiVibe/Resources/Localizable.xcstrings`**
  - Clés (tri alphabétique conservé) :
    - `action.open_on_youtube` (`"Ouvrir sur YouTube"` / `"Open on YouTube"`)
    - `player.error.invalid_source` (`"Cette source audio n'est pas prise en charge."` / `"This audio source is not supported."`)
    - `player.error.media_unavailable` (`"Ce morceau n'est plus disponible sur YouTube."` / `"This track is no longer available on YouTube."`)
    - `player.error.network_unavailable` (`"Connexion réseau indisponible pour la lecture."` / `"Network connection unavailable for playback."`)
    - `player.error.not_embeddable` (`"Ce morceau ne peut pas être lu dans l'app. Passage au morceau suivant."` / `"This track cannot be played in the app. Skipping to the next track."`)
    - `player.error.playback_failed` (`"Impossible de lire ce morceau pour le moment."` / `"Unable to play this track right now."`)
- [ ] **Step 2: Créer `MusiVibe/Core/Audio/PlayerCoordinator.swift`**
  - `@MainActor @Observable final class PlayerCoordinator` :
    - Dépendances injectées : `youTubeEngine`, `directAudioEngine`, `audioSessionManager`, `nowPlayingController`, `libraryRepository`, `onListeningHistoryUpdated: (@MainActor () -> Void)?`.
    - État observable : `currentTrack`, `playbackState`, `currentTime`, `duration`, `queue`, `isPictureInPictureActive`, `isPlayerExpanded`, `inlineNotice`.
    - Propriétés calculées : `isPlaying`, `isLoading`, `upNextTracks`, `repeatMode`, `isShuffled`, `hasActiveSession`, `youTubeWebView: WKWebView?`.
    - Routage strict des deux moteurs (stoppe le moteur inactif, ignore tout événement émis par un moteur inactif).
    - Gestion complète des événements `AudioSessionEvent` (`interruptionBegan`, `interruptionEnded(shouldResume:)`, `routeChanged(.oldDeviceUnavailable)`) et `RemotePlaybackCommand` (`play`, `pause`, `togglePlayPause`, `nextTrack`, `previousTrack`, `changePlaybackPosition`).
    - Gestion `.notEmbeddable(videoID:)` : affiche `inlineNotice` avec `YouTubeVideoIDValidator.watchURL(for: videoID)`, enregistre `track.id` dans `skippedUnplayableIDs`, tente d'avancer au prochain morceau non encore échoué ; garde anti-boucle si fin de file ou boucle vers un ID déjà échoué (arrête l'auto-skip proprement et passe en `.failed(.notEmbeddable(videoID:))`). Réinitialise `skippedUnplayableIDs` dès qu'un morceau entre en `.playing` ou sur nouvelle action utilisateur `play(...)`.
    - Enregistre `try? libraryRepository.recordPlay(track)` + `onListeningHistoryUpdated?()` exactement une fois par session de lecture du morceau courant (quand l'état passe à `.playing` pour ce chargement).
    - Méthode `tearDown()` (et `deinit` propre sur les `Task` `Sendable` stockés) pour annuler proprement les boucles d'écoute d'événements.
- [ ] **Step 3: Câbler `playerCoordinator` dans `MusiVibe/App/AppContainer.swift`**
  - Ajouter `let playerCoordinator: PlayerCoordinator` avec paramètre optionnel `playerCoordinator: PlayerCoordinator? = nil` dans `AppContainer.init(...)` (construit par défaut avec `YouTubePlayerEngine()`, `AVPlayerAudioEngine()`, `AudioSessionManager()`, `NowPlayingController()`, `resolvedRepository`, et `onListeningHistoryUpdated: { [weak resolvedLibraryViewModel] in resolvedLibraryViewModel?.load() }`).
- [ ] **Step 4: Écrire `MusiVibeTests/Audio/PlayerCoordinatorTests.swift` & mettre à jour `MusiVibeTests/App/AppContainerTests.swift`**
  - Couvrir tous les scénarios critiques : routage dual-engine (`.youTube` vs `.directAudio`), pause sur déconnexion casque, interruptions (reprise si `shouldResume == true` et était en lecture, pas de reprise si `shouldResume == false` ou déjà en pause), commandes distantes, `trackEnded` avec `.off`/`.one`/`.all`, auto-skip sur `.notEmbeddable` (`Error 101/150`) vers morceau lisible + `inlineNotice` avec URL YouTube validée, garde anti-boucle quand tous les morceaux sont non-embeddables (sous `.off`, `.all`, `.one`), enregistrement unique dans `ListeningHistoryEntity` + rafraîchissement `LibraryViewModel` via `AppContainer`.
- [ ] **Step 5: Vérifier encodage LF UTF-8, JSON `Localizable.xcstrings`, zéro code mort, et committer Task 4**
