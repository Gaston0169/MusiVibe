# MusiVibe — Milestone 2 Implementation Plan (Réseau, YouTube Data API v3 & Cache Anti-Quota)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Construire la couche réseau générique Swift 6 (`HTTPClient`, `RateLimiter`, `APICache` 2 niveaux mémoire/disque) et le client officiel **YouTube Data API v3** (`YouTubeAPIService`) économe en quota (tendances 1 unité, fiche artiste 3 unités, recherche Submit avec enrichissement batch, coalescing en vol, filtrage `isEmbeddable`), intégralement testés sans appel réseau réel et câblés dans `AppContainer`.

**Architecture:** Couche `Core/Network/` 100 % `Sendable` et actor-isolated (`URLSessionHTTPClient`, `RateLimiter`, `APICache`, `YouTubeAPIService`), zéro dépendance tierce (uniquement `Foundation`, `CryptoKit`, `Synchronization`). Toutes les requêtes sortantes passent par `URLValidator(.api)` et `APIRequestAuthorizer` (`SecretsConfigAuthorizer`) ; toutes les URLs d'images entrantes sont filtrées via `URLValidator(.mediaImage)` ; les horloges et transports sont injectables pour des tests déterministes en < 10 ms sans `Task.sleep` ni accès réseau.

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, `Foundation`, `CryptoKit`, `Synchronization` (`Mutex`), Swift Testing (`import Testing`), XcodeGen, GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0 minimum.
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, **zéro `@unchecked Sendable`** (y compris dans les tests — utiliser `actor` ou `Synchronization.Mutex`), zéro warning compilateur.
- Dépendances : **zéro package SPM externe** (frameworks Apple uniquement : `Foundation`, `CryptoKit`, `Synchronization`, `Testing`).
- Sécurité : aucune clé API réelle dans le dépôt ou les tests ; toute requête YouTube passe par `APIRequestAuthorizer.authorize(_:)` ; toute entrée utilisateur passe par `InputSanitizer` ; toute URL d'image DTO passe par `URLValidator(.mediaImage)` ; `URLSession` configurée avec `timeoutIntervalForRequest = 15`, `waitsForConnectivity = false`.
- Quota YouTube Data API v3 (`10 000 u/jour`) :
  - `fetchTrendingTracks`: `videos.list?part=snippet,contentDetails,status&chart=mostPopular&videoCategoryId=10&maxResults=30` (**1 unité**), filtrage `isEmbeddable == true` en priorité, cache **6 h**.
  - `fetchMoodTracks`: `search.list?type=video&videoCategoryId=10&videoEmbeddable=true` + batch `videos.list`, cache **12 h**.
  - `search(query:scope:pageToken:)`:
    - Scope `.tracks` → `type=video&videoCategoryId=10&videoEmbeddable=true` + batch `videos.list`.
    - Scope `.all` → `type=video,channel,playlist&maxResults=25` (**sans** `videoCategoryId` ni `videoEmbeddable` pour éviter HTTP 400 YouTube) + batch `videos.list` pour les vidéos retournées.
    - Scope `.artists` → `type=channel` ; Scope `.playlists` → `type=playlist` (**sans** `videoCategoryId` ni `videoEmbeddable`).
    - Cache **30 min**.
  - `fetchArtistDetail(channelID:)`: `channels.list` (`snippet,brandingSettings,statistics,contentDetails`, 1 u) → `playlistItems.list` sur `uploadsPlaylistID` (1 u) → batch `videos.list` (`snippet,contentDetails,status,statistics`, 1 u) trié localement par `viewCount` décroissant + `playlists.list` (1 u) = **3 à 4 unités** (jamais `search.list` 100 u), cache **24 h**.
  - `fetchPlaylistTracks(playlistID:)`: `playlistItems.list` (1 u) → batch `videos.list` (1 u), cache **24 h**.
- LF-only UTF-8 (sans BOM) sur tous les fichiers. Zéro code mort : `YouTubeAPIService` est câblé dans `AppContainer`.

## Review Focus

1. **Requête YouTube HTTP 400 sur recherche multi-types :** Envoyer `videoCategoryId=10` ou `videoEmbeddable=true` quand `scope` vaut `.all`, `.artists` ou `.playlists` provoque un HTTP 400 immédiat de Google. `YouTubeEndpoint.search` doit les inclure **strictement** quand `scope == .tracks`. → Couvert dans **Task 3 (`YouTubeEndpointAndDTOTests`)**.
2. **Distinction `403 quotaExceeded` vs `403 forbidden` & `429 Retry-After` :** L'API YouTube renvoie `403` aussi bien pour un quota épuisé (`error.errors[].reason == "quotaExceeded"` ou `"dailyLimitExceeded"`) que pour une clé invalide/restreinte (`"keyInvalid"`, `"accessNotConfigured"`). `URLSessionHTTPClient` doit parser le corps JSON d'erreur Google pour mapper `.quotaExceeded` séparément de `.httpStatus(403, ...)`. → Couvert dans **Task 2 (`HTTPClientTests`)**.
3. **Corruption disque & éviction LRU dans `APICache` :** Un fichier JSON tronqué ou illisible dans `Caches/MusiVibeAPICache/` ne doit jamais faire crasher `APICache.value(forKey:)` — il doit être supprimé silencieusement et traité comme un cache miss ; l'éviction LRU à 100 entrées doit expulser la moins récemment lue, pas la plus ancienne insérée. → Couvert dans **Task 1 (`APICacheTests`)**.
4. **Entités HTML & URLs d'images non sûres dans les DTOs YouTube :** `search.list` retourne fréquemment `Rock &amp; Roll` ou `Don&#39;t Stop` dans `snippet.title` et peut renvoyer des URLs `http://` ou de domaines inattendus ; le mapping DTO doit décoder les entités HTML et passer chaque URL par `URLValidator(.mediaImage)` (tombant proprement à `nil` si invalide). → Couvert dans **Task 3 (`YouTubeEndpointAndDTOTests`)**.
5. **Coalescing en vol & nettoyage après échec dans `YouTubeAPIService` :** Deux appels concurrents identiques doivent produire exactement **1** requête HTTP, et si un appel en vol échoue (ex. hors-ligne ou `403 quotaExceeded`), l'entrée `inFlightTasks` doit être purgée immédiatement afin que le retry suivant reparte sur le réseau (jamais de cache d'erreur permanent). → Couvert dans **Task 4 (`YouTubeAPIServiceTests`)**.

---

## File Structure (Milestone 2)

```text
MusiVibe/
├── App/
│   └── AppContainer.swift                         # Modify: inject `catalogService: any MusicCatalogService`
├── Core/
│   ├── Models/
│   │   ├── YouTubeSearchPage.swift                # Create: Sendable paginated search results
│   │   ├── ArtistDetail.swift                     # Create: Sendable artist + topTracks + playlists
│   │   └── MoodCategory.swift                     # Create: Sendable curated Discover moods
│   └── Network/
│       ├── NetworkError.swift                     # Create: typed Sendable errors
│       ├── RateLimiter.swift                      # Create: actor token-bucket + testable clock
│       ├── APICache.swift                         # Create: actor 2-tier LRU memory + SHA-256 disk TTL cache
│       ├── HTTPClient.swift                       # Create: protocol + URLSessionHTTPClient actor
│       └── YouTube/
│           ├── ISO8601DurationParser.swift        # Create: PT#H#M#S parser
│           ├── YouTubeEndpoint.swift              # Create: safe URLRequest builder
│           ├── YouTubeDTOs.swift                  # Create: Codable DTOs + HTML unescaper + domain mapping
│           └── YouTubeAPIService.swift            # Create: MusicCatalogService protocol + actor implementation
MusiVibeTests/
├── App/
│   └── AppContainerTests.swift                    # Modify: verify catalogService injection
└── Network/
    ├── RateLimiterTests.swift                     # Create
    ├── APICacheTests.swift                        # Create
    ├── HTTPClientTests.swift                      # Create
    ├── ISO8601DurationParserTests.swift           # Create
    ├── YouTubeEndpointAndDTOTests.swift           # Create
    └── YouTubeAPIServiceTests.swift               # Create
```

---

### Task 1: `NetworkError`, `RateLimiter` (Token-Bucket) & `APICache` (LRU + Disque SHA-256)

**Files:**
- Create: `MusiVibe/Core/Network/NetworkError.swift`
- Create: `MusiVibe/Core/Network/RateLimiter.swift`
- Create: `MusiVibe/Core/Network/APICache.swift`
- Test: `MusiVibeTests/Network/RateLimiterTests.swift`
- Test: `MusiVibeTests/Network/APICacheTests.swift`

**Interfaces:**
- Consumes: `MusiVibe/Core/Security/SecurityError.swift`, `Foundation`, `CryptoKit`.
- Produces:
  - `enum NetworkError: Error, Equatable, Sendable`:
    - `case security(SecurityError)`
    - `case offline`
    - `case timeout`
    - `case cancelled`
    - `case quotaExceeded`
    - `case rateLimited(retryAfterSeconds: TimeInterval?)`
    - `case httpStatus(code: Int, message: String?)`
    - `case invalidResponse`
    - `case decodingFailed`
  - `protocol TimeProviding: Sendable { func now() -> Date }` + `struct SystemTimeProvider: TimeProviding`
  - `actor RateLimiter`:
    - `init(capacity: Double = 5, refillPerSecond: Double = 2, timeProvider: any TimeProviding = SystemTimeProvider())`
    - `func tryAcquire(tokens: Double = 1) -> Bool`
    - `func acquire(tokens: Double = 1) async throws(NetworkError)` (attend si besoin via `Task.sleep`, relaye `.cancelled` si annulé, ou rejette si `tokens > capacity`)
    - `func availableTokens() -> Double`
  - `actor APICache`:
    - `init(directoryURL: URL? = nil, maxMemoryEntries: Int = 100, timeProvider: any TimeProviding = SystemTimeProvider())` (défaut `Caches/MusiVibeAPICache/`, protège les fichiers avec `.completeFileProtectionUntilFirstUserAuthentication` si applicable)
    - `func value<Value: Codable & Sendable>(forKey key: String, as type: Value.Type = Value.self) -> Value?`
    - `func insert<Value: Codable & Sendable>(_ value: Value, forKey key: String, ttl: TimeInterval)`
    - `func removeValue(forKey key: String)`
    - `func purgeExpired()`
    - `func removeAll()`

- [ ] **Step 1: Écrire `RateLimiterTests.swift` et `APICacheTests.swift`**

Utiliser une horloge factice déterministe (`final class TestClock: TimeProviding` protégée par `Mutex<Date>` — zéro `@unchecked Sendable`, zéro `Task.sleep` flaky) :
- `RateLimiterTests` :
  - Consomme jusqu'à `capacity` (5) jetons immédiatement (`tryAcquire() == true`), le 6e retourne `false`.
  - Avancer l'horloge de `0.5s` (à `2 tokens/s`) recharge exactement `1.0` jeton → le prochain `tryAcquire()` réussit.
  - Avancer l'horloge de `60s` plafonne `availableTokens()` à `capacity` (jamais au-delà).
  - Un saut d'horloge négatif (horloge reculée) ne produit jamais de jetons négatifs ni NaN.
  - `acquire()` sur une tâche annulée lève `NetworkError.cancelled`.
- `APICacheTests` (avec dossier temporaire unique par test dans `FileManager.default.temporaryDirectory`, nettoyé en `defer`) :
  - Round-trip mémoire puis relecture depuis le disque via une **nouvelle instance** `APICache(directoryURL: tempDir)` (preuve de persistance disque hashée SHA-256).
  - Expiration TTL exacte : présent à `ttl - 1s`, `nil` à `ttl + 1s` (et supprimé du disque par `purgeExpired()`).
  - Éviction LRU mémoire : `maxMemoryEntries = 2` → insérer A, B, lire A (rafraîchit A), insérer C → B évincé de la mémoire (tandis que A et C restent).
  - Fichier disque JSON corrompu → `value(forKey:)` retourne `nil` sans planter et nettoie le fichier corrompu.
  - `ttl <= 0` → n'insère rien (`value(forKey:) == nil`).

- [ ] **Step 2: Implémenter `NetworkError.swift`, `RateLimiter.swift` et `APICache.swift`**

Notes d'implémentation clés :
- `APICache` stocke un wrapper privé `CacheEnvelope: Codable { let storedAt: Date; let expiresAt: Date; let payload: Data }` afin de lire/écrire des `Data` génériques sans perdre les types.
- Nom de fichier disque : `SHA256.hash(data: Data(key.utf8))` encodé en hexadécimal + `".json"` (zéro risque de path traversal via la clé de cache).
- Écritures atomiques (`.atomic`) avec option `.completeFileProtectionUntilFirstUserAuthentication` (fallback `.atomic` sur plateformes/répertoires où la protection n'est pas requise).

- [ ] **Step 3: Vérification statique & Commit**

Auditer LF-only, zéro `@unchecked Sendable`, imports (`Foundation`, `CryptoKit`, `Synchronization` dans tests), syntaxe Swift 6 typed throws.
```bash
git add MusiVibe/Core/Network/NetworkError.swift MusiVibe/Core/Network/RateLimiter.swift MusiVibe/Core/Network/APICache.swift MusiVibeTests/Network/RateLimiterTests.swift MusiVibeTests/Network/APICacheTests.swift
git commit -m "feat(network): add NetworkError, token-bucket RateLimiter, and 2-tier SHA-256 APICache"
```

---

### Task 2: `HTTPClient` (`HTTPClientProtocol` + `URLSessionHTTPClient` + Erreurs Google)

**Files:**
- Create: `MusiVibe/Core/Network/HTTPClient.swift`
- Test: `MusiVibeTests/Network/HTTPClientTests.swift`

**Interfaces:**
- Consumes: `MusiVibe/Core/Network/NetworkError.swift`, `MusiVibe/Core/Network/RateLimiter.swift`, `MusiVibe/Core/Security/AppSecretsProvider.swift` (`APIRequestAuthorizer`).
- Produces:
  - `struct HTTPResponse: Equatable, Sendable { let data: Data; let statusCode: Int }`
  - `protocol HTTPClientProtocol: Sendable { func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse }`
  - `actor URLSessionHTTPClient: HTTPClientProtocol`:
    - `init(session: URLSession? = nil, authorizer: any APIRequestAuthorizer, rateLimiter: RateLimiter = RateLimiter())`
    - Configuration par défaut de `session` : `URLSessionConfiguration.ephemeral` (pas de fuite du cache URLSession natif ni cookies), `timeoutIntervalForRequest = 15`, `timeoutIntervalForResource = 30`, `waitsForConnectivity = false`, `httpAdditionalHeaders = ["Accept": "application/json"]`.
    - `func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse`

- [ ] **Step 1: Écrire `MusiVibeTests/Network/HTTPClientTests.swift`**

Utiliser un `final class StubURLProtocol: URLProtocol` avec registre de handlers protégé par `Synchronization.Mutex<[String: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)]>` indexé par un en-tête unique `X-MusiVibe-Test-ID` (ou session dédiée) — **zéro `@unchecked Sendable`**, 100 % sûr en parallèle !
Cas à couvrir :
1. `200 OK` : vérifie que `authorizer.authorize` a bien ajouté `key=...` et `X-Ios-Bundle-Identifier`, retourne `HTTPResponse(data:, statusCode: 200)`.
2. `403` avec corps JSON YouTube `{"error":{"code":403,"message":"Quota exceeded","errors":[{"reason":"quotaExceeded"}]}}` (et variante `"dailyLimitExceeded"`) → lève `NetworkError.quotaExceeded`.
3. `403` avec `"reason": "keyInvalid"` → lève `NetworkError.httpStatus(code: 403, message: "API key not valid.")` (et NON `.quotaExceeded`).
4. `429` avec en-tête `Retry-After: 45` → lève `NetworkError.rateLimited(retryAfterSeconds: 45)`.
5. `500` → lève `NetworkError.httpStatus(code: 500, message: ...)`.
6. `URLError(.notConnectedToInternet)` / `URLError(.networkConnectionLost)` → `.offline` ; `URLError(.timedOut)` → `.timeout` ; `URLError(.cancelled)` → `.cancelled`.
7. Clé API absente ou hôte non-Google (`https://evil.example.com`) → lève `NetworkError.security(.missingAPIKey)` / `NetworkError.security(.disallowedHost(...))` **sans jamais déclencher d'appel réseau** (compteur stub = 0).

- [ ] **Step 2: Implémenter `MusiVibe/Core/Network/HTTPClient.swift`**

Ordre strict dans `send(_ request:)`:
1. `try Task.checkCancellation()` (convertir `CancellationError` → `NetworkError.cancelled`).
2. `var authorizedRequest = request`; `do { try authorizer.authorize(&authorizedRequest) } catch { throw .security(error) }` (valide `.api` + attache clé + Bundle ID avant même de toucher au rate limiter ou au réseau !).
3. `try await rateLimiter.acquire()`.
4. `session.data(for: authorizedRequest)` en mappant `URLError` (`.notConnectedToInternet`, `.networkConnectionLost`, `.dataNotAllowed` → `.offline`; `.timedOut` → `.timeout`; `.cancelled` → `.cancelled`) et `CancellationError` → `.cancelled`.
5. Vérifier `HTTPURLResponse` (sinon `.invalidResponse`), puis dispatcher `statusCode`:
   - `200...299` → retourner `HTTPResponse(data: data, statusCode: httpResponse.statusCode)`.
   - `403` → inspecter le JSON d'erreur Google (`GoogleAPIErrorEnvelope`); si un `reason` est dans `["quotaExceeded", "dailyLimitExceeded", "userRateLimitExceeded"]` → throw `.quotaExceeded`, sinon `.httpStatus(code: 403, message: parsedMessage)`.
   - `429` → parser `Retry-After` numérique (`TimeInterval`) → throw `.rateLimited(retryAfterSeconds:)`.
   - Autre → throw `.httpStatus(code: statusCode, message: parsedMessage)`.

- [ ] **Step 3: Vérification statique & Commit**

Auditer LF-only, zéro `@unchecked Sendable`, Swift 6 typed throws `throws(NetworkError)` sans fuite d'erreur non typée.
```bash
git add MusiVibe/Core/Network/HTTPClient.swift MusiVibeTests/Network/HTTPClientTests.swift
git commit -m "feat(network): add URLSessionHTTPClient with Google quotaExceeded parsing and typed errors"
```

---

### Task 3: `ISO8601DurationParser`, `YouTubeEndpoint`, `YouTubeDTOs` & Modèles Résultats

**Files:**
- Modify: `MusiVibe/Resources/Localizable.xcstrings` (ajouter les 6 clés `mood.focus`, `mood.chill`, `mood.energy`, `mood.electro`, `mood.hiphop`, `mood.acoustic` FR/EN)
- Create: `MusiVibe/Core/Models/YouTubeSearchPage.swift`
- Create: `MusiVibe/Core/Models/ArtistDetail.swift`
- Create: `MusiVibe/Core/Models/MoodCategory.swift`
- Create: `MusiVibe/Core/Network/YouTube/ISO8601DurationParser.swift`
- Create: `MusiVibe/Core/Network/YouTube/YouTubeEndpoint.swift`
- Create: `MusiVibe/Core/Network/YouTube/YouTubeDTOs.swift`
- Test: `MusiVibeTests/Network/ISO8601DurationParserTests.swift`
- Test: `MusiVibeTests/Network/YouTubeEndpointAndDTOTests.swift`

**Interfaces:**
- Consumes: `Core/Models/{Track,Artist,MusicPlaylist,SearchScope}.swift`, `Core/Security/{InputSanitizer,URLValidator,SecurityError}.swift`, `Core/Network/NetworkError.swift`.
- Produces:
  - `struct YouTubeSearchPage: Equatable, Codable, Sendable { let tracks: [Track]; let artists: [Artist]; let playlists: [MusicPlaylist]; let nextPageToken: String? }`
  - `struct ArtistDetail: Equatable, Codable, Sendable { let artist: Artist; let topTracks: [Track]; let playlists: [MusicPlaylist] }`
  - `struct MoodCategory: Identifiable, Hashable, Codable, Sendable { let id: String; let titleKey: String; let symbolName: String; let searchQuery: String; static let defaults: [MoodCategory] }` (6 ambiances prédéfinies : Focus, Chill, Énergie, Électro, Hip-Hop, Acoustique)
  - `enum ISO8601DurationParser: Sendable { static func parse(_ raw: String) -> TimeInterval? }`
  - `enum YouTubeEndpoint: Sendable`:
    - `static func trendingMusicVideos(regionCode: String, maxResults: Int = 30) throws(NetworkError) -> URLRequest`
    - `static func search(query: String, scope: SearchScope, maxResults: Int = 25, pageToken: String? = nil) throws(NetworkError) -> URLRequest`
    - `static func videosDetails(ids: [String]) throws(NetworkError) -> URLRequest` (demande `part=snippet,contentDetails,status,statistics` — toujours 1 unité — déduplique et limite à 50 IDs uniques selon la limite YouTube Data API v3)
    - `static func channelDetails(channelID: String) throws(NetworkError) -> URLRequest`
    - `static func channelPlaylists(channelID: String, maxResults: Int = 15) throws(NetworkError) -> URLRequest`
    - `static func playlistItems(playlistID: String, maxResults: Int = 25, pageToken: String? = nil) throws(NetworkError) -> URLRequest`
  - `enum HTMLEntityDecoder: Sendable { static func decode(_ raw: String) -> String }`
  - DTOs `Codable & Sendable` dans `YouTubeDTOs.swift` : `YouTubeVideoListResponse`, `YouTubeSearchListResponse`, `YouTubeChannelListResponse`, `YouTubePlaylistListResponse`, `YouTubePlaylistItemListResponse` + méthodes `toTrack()`, `toArtist()`, `toMusicPlaylist()` validant chaque URL média via `URLValidator.validate(..., policy: .mediaImage)` et décodant les entités HTML.

- [ ] **Step 1: Écrire `ISO8601DurationParserTests.swift` et `YouTubeEndpointAndDTOTests.swift`**

Cas critiques à couvrir :
- `ISO8601DurationParserTests` :
  - `"PT3M42S"` → `222`, `"PT1H02M05S"` → `3725`, `"PT45S"` → `45`, `"PT2H"` → `7200`, `"P1DT2H3M4S"` → `93784`, `"PT0S"` → `0`, `"P0D"` → `nil` ou `0` (livestream YouTube renvoie `"P0D"` → retourner `nil` pour indiquer durée live inconnue !).
  - Malformés : `""`, `"3:42"`, `"PT"`, `"PT-3M"`, `"PT99999999999999999999S"`, `"P1Y"` → `nil` sans crash ni overflow.
- `YouTubeEndpointAndDTOTests` :
  - `trendingMusicVideos(regionCode: "FR")` → URL `https://www.googleapis.com/youtube/v3/videos`, `part=snippet,contentDetails,status`, `chart=mostPopular`, `videoCategoryId=10`, `regionCode=FR`, `maxResults=30`.
  - `search(query: "Daft Punk", scope: .tracks)` → `type=video`, `videoCategoryId=10`, `videoEmbeddable=true`.
  - `search(query: "Daft Punk", scope: .all)` → `type=video,channel,playlist`, **AUCUN** `videoCategoryId` ni `videoEmbeddable` (règle Review Focus #1!).
  - `search(query: "Daft Punk", scope: .artists)` → `type=channel`, **AUCUN** `videoCategoryId` ni `videoEmbeddable`.
  - `search(query: "Daft Punk", scope: .playlists)` → `type=playlist`, **AUCUN** `videoCategoryId` ni `videoEmbeddable`.
  - `search(query: "a", scope: .all)` → lève `NetworkError.security(.inputTooShort(minimum: 2))` via `InputSanitizer`.
  - `videosDetails(ids: [])` → lève `NetworkError.security(.emptyInput)` ; avec > 50 IDs → plafonné à 50 IDs uniques.
  - `HTMLEntityDecoder.decode("Rock &amp; Roll &#39;89 &quot;Live&quot; &#x27;OK&#x27;")` → `"Rock & Roll '89 \"Live\" 'OK'"`.
  - Mapping DTO `YouTubeVideoDTO.toTrack()` : sélectionne la meilleure miniature valide (`high` > `medium` > `default` ou `maxres` > `standard` > `high` > `medium` > `default`), rejette `http://evil.com/x.jpg` → `artworkURL == nil`, parse `status.embeddable == false` → `track.isEmbeddable == false`, parse `statistics.viewCount`.

- [ ] **Step 2: Implémenter les 3 modèles résultats et les 3 fichiers `Core/Network/YouTube/`**

Détails clés :
- `YouTubeEndpoint` valide toute URL produite via `URLValidator.validate(..., policy: .api)` avant de retourner `URLRequest` et sanitize `regionCode` (2 lettres ASCII majuscules, défaut `"FR"`), `channelID` / `playlistID` (non vides, caractères alphanumériques/`-`/`_`), et `query` via `InputSanitizer.sanitizeSearchQuery`.
- `YouTubeThumbnailSetDTO` choisit la meilleure URL passant `URLValidator.validate(urlString, policy: .mediaImage)` dans l'ordre `maxres` → `standard` → `high` → `medium` → `default`.

- [ ] **Step 3: Vérification statique & Commit**

```bash
git add MusiVibe/Resources/Localizable.xcstrings MusiVibe/Core/Models/YouTubeSearchPage.swift MusiVibe/Core/Models/ArtistDetail.swift MusiVibe/Core/Models/MoodCategory.swift MusiVibe/Core/Network/YouTube/ISO8601DurationParser.swift MusiVibe/Core/Network/YouTube/YouTubeEndpoint.swift MusiVibe/Core/Network/YouTube/YouTubeDTOs.swift MusiVibeTests/Network/ISO8601DurationParserTests.swift MusiVibeTests/Network/YouTubeEndpointAndDTOTests.swift
git commit -m "feat(youtube): add YouTube endpoints, Codable DTOs, HTML entity decoder, and ISO-8601 duration parser"
```

---

### Task 4: `YouTubeAPIService` (Cache TTL, Coalescing, Quota Budget) & Câblage `AppContainer`

**Files:**
- Create: `MusiVibe/Core/Network/YouTube/YouTubeAPIService.swift`
- Modify: `MusiVibe/App/AppContainer.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`
- Test: `MusiVibeTests/Network/YouTubeAPIServiceTests.swift`

**Interfaces:**
- Consumes: `Core/Models/*`, `Core/Network/{NetworkError,APICache,HTTPClient}.swift`, `Core/Network/YouTube/{YouTubeEndpoint,YouTubeDTOs}.swift`, `Core/Security/{InputSanitizer,AppSecretsProvider}.swift`.
- Produces:
  - `protocol MusicCatalogService: Sendable`:
    - `func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track]`
    - `func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track]`
    - `func search(query: String, scope: SearchScope, pageToken: String?) async throws(NetworkError) -> YouTubeSearchPage`
    - `func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail`
    - `func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track]`
  - `actor YouTubeAPIService: MusicCatalogService`:
    - Constantes TTL : `trendingTTL = 6 * 3600`, `moodTTL = 12 * 3600`, `searchTTL = 30 * 60`, `artistDetailTTL = 24 * 3600`, `playlistTTL = 24 * 3600`.
    - `init(httpClient: any HTTPClientProtocol, cache: APICache = APICache())`
    - Coalescing en vol (`inFlightTasks: [String: Task<Data, NetworkError>]` ou par clé générique) : deux appels simultanés pour la même clé cache ne lancent qu'une seule exécution réseau, et la clé est retirée en `defer` dès terminaison (succès ou erreur) pour ne jamais mettre une erreur en cache.
  - Mise à jour `AppContainer` :
    - `let catalogService: any MusicCatalogService`
    - `init(authorizer: any APIRequestAuthorizer, catalogService: (any MusicCatalogService)? = nil)` (crée `YouTubeAPIService` branché sur `URLSessionHTTPClient(authorizer: authorizer)` par défaut — rétrocompatible avec tous les appels existants `AppContainer(authorizer:)` !).

- [ ] **Step 1: Écrire `MusiVibeTests/Network/YouTubeAPIServiceTests.swift` et mettre à jour `AppContainerTests.swift`**

Utiliser un `actor MockHTTPClient: HTTPClientProtocol` (zéro état global, compteur d'appels + réponses programmables par path/query + barrière async pour prouver le coalescing en vol) :
1. `fetchTrendingTracksFiltersNonEmbeddableFirstAndCaches6Hours`: retourne 3 vidéos dont 1 `embeddable: false` → retourne les 2 vidéos embeddables, **1 seul appel HTTP** (`videos.list`), un 2e appel dans la fenêtre 6 h fait **0 appel HTTP** (cache hit), un appel après `6h + 1s` refait un appel HTTP.
2. `searchAllDoesNotSendVideoCategoryAndEnrichesTracksInSingleBatchCall`: `search(query: "Daft Punk", scope: .all, pageToken: nil)` fait exactement **2 appels** (`search.list` sans `videoCategoryId`/`videoEmbeddable` + 1 batch `videos.list` pour enrichir durées & `isEmbeddable`), décode les entités HTML, et met en cache 30 min.
3. `fetchArtistDetailUsesThreeToFourUnitUploadsFlowSortedByViewCount`: vérifie la séquence `channels.list` (1 u) → `playlistItems.list` sur `uploadsPlaylistID` (1 u) → batch `videos.list` (1 u) trié par `viewCount` décroissant + `playlists.list` (1 u) — **jamais `search.list`** ! Vérifie le cache 24 h.
4. `concurrentIdenticalCallsCoalesceToSingleHTTPRequest`: lance 2 tâches `async let` simultanées sur `fetchTrendingTracks(regionCode: "FR")` avec une continuation suspendue dans `MockHTTPClient` → vérifie `requestCount == 1` et résultats identiques.
5. `failedRequestIsNotCachedAndSubsequentRetrySucceeds`: premier appel échoue avec `.quotaExceeded` (ou `.offline`) → propager `.quotaExceeded`, purger `inFlightTasks`, et le 2e appel atteint bien `MockHTTPClient` et réussit.
6. `fetchPlaylistTracksEnrichesDurationsAndEmbeddability`: `playlistItems.list` → batch `videos.list`, conserve l'ordre de la playlist et enrichit `durationSeconds` / `isEmbeddable`.
7. `AppContainerTests` : vérifie que `AppContainer.live()` et `AppContainer(authorizer:)` exposent un `catalogService` non-nil injectable.

- [ ] **Step 2: Implémenter `YouTubeAPIService.swift` et câbler `AppContainer.swift`**

Détails clés :
- **Coalescing sûr en Swift 6 :** encapsuler le résultat encodé JSON en `Data` dans `inFlight: [String: Task<Data, any Error>]` (car un `actor` ne peut pas stocker une map générique hétérogène directement, tandis que `Data` est `Sendable` et unifié pour tous les endpoints !). À l'issue de la tâche (`defer { inFlight[cacheKey] = nil }`), l'entrée en vol est nettoyée même en cas d'erreur ; si la tâche réussit, la valeur décodée est stockée dans `APICache` avant retour.
- Pour `fetchArtistDetail`: si `uploadsPlaylistID` est absent, `topTracks = []` proprement sans erreur ; si `playlists.list` échoue par absence de playlists publiques (liste vide), retourne `playlists = []`.
- Pour `fetchTrendingTracks`: si toutes les vidéos étaient `isEmbeddable == false` (cas extrême), fallback gracieux sur la liste complète marquée `isEmbeddable == false` plutôt qu'un écran vide trompeur.

- [ ] **Step 3: Vérification complète Milestone 2 & Commit**

Auditer LF-only, zéro `@unchecked Sendable`, zéro clé API, zéro code mort (`AppContainer` consomme `YouTubeAPIService`), puis commiter :
```bash
git add MusiVibe/Core/Network/YouTube/YouTubeAPIService.swift MusiVibe/App/AppContainer.swift MusiVibeTests/Network/YouTubeAPIServiceTests.swift MusiVibeTests/App/AppContainerTests.swift
git commit -m "feat(youtube): add quota-optimized YouTubeAPIService with coalescing and wire into AppContainer"
```

Porte de sortie Milestone 2 (sur Mac / GitHub Actions CI `macos-26`) :
- `xcodegen generate` + `build-for-testing` + `test-without-building` verts avec **0 warning Swift 6**.
- Toutes les suites vertes : M1 (`DomainModelsTests`, `InputSanitizerTests`, `URLValidatorTests`, `AppSecretsProviderTests`, `DesignSystemTests`, `AppContainerTests`) + M2 (`RateLimiterTests`, `APICacheTests`, `HTTPClientTests`, `ISO8601DurationParserTests`, `YouTubeEndpointAndDTOTests`, `YouTubeAPIServiceTests`).
