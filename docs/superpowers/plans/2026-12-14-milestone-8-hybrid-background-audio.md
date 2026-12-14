# Milestone 8 — Audio Hybride Arrière-plan (Audius API v1 + Fichiers Locaux)

> **Date :** 2026-12-14  
> **Branche :** `feat/milestone-7-discover-polish` (suite de `ca63cd7`)  
> **Objectif :** Offrir une lecture **100 % continue en arrière-plan et écran verrouillé** via `AVPlayerAudioEngine` (`.directAudio`) en ajoutant :
> 1. Le catalogue gratuit **Audius Public API v1** (tendances + recherche + streaming HTTPS officiel, zéro clé API, zéro compte Apple payant).
> 2. L'**import de fichiers audio locaux** depuis l'app *Fichiers* / iCloud Drive (MP3, M4A, WAV, FLAC, AAC) persistés dans le sandbox avec chemin relatif résistant aux réinstallations Sideloadly.
> 3. Tout en conservant l'intégration **YouTube** existante intacte.

---

## Architecture & Sécurité

1. **`URLValidator` (`Core/Security/URLValidator.swift`) :**
   - Rétrocompatible 100 % avec tous les tests existants.
   - Ajoute `"api.audius.co"` à `apiAllowedHosts`, autorise `api.audius.co` et suffixe `.audius.co` dans `mediaImage`, et expose `static let defaultDirectAudioHosts: Set<String> = ["api.audius.co"]` + `static let trustedDirectAudioPolicy: URLValidationPolicy`.
   - `AVPlayerAudioEngine` et `StoredTrackCodec` valident les sources `.directAudio` avec `URLValidator.trustedDirectAudioPolicy` (fichiers locaux `file://` + `https://api.audius.co/...`).

2. **Service Audius (`Core/Network/Audius/`) :**
   - `AudiusEndpoint.swift` : endpoints `trending`, `search`, et `streamURL(trackID:)` avec validation stricte des IDs et `InputSanitizer`.
   - `AudiusDTOs.swift` : décodage tolérant JSON (`data: [AudiusTrackDTO]`) → `Track(id: "audius:<id>", ..., source: .directAudio(url: streamURL))`.
   - `AudiusAPIService.swift` : protocole `AudiusCatalogService: Sendable` + `actor AudiusAPIService` (cache `APICache` 6 h / 30 min, `RateLimiter`, coalescing, `do throws(NetworkError)`).

3. **Stockage & Import Audio Local (`Core/Storage/`) :**
   - `Schema/ImportedTrackEntity.swift` : `@Model` avec colonnes primitives + `relativeFileName: String` (résiste aux changements d'UUID de container Sideloadly).
   - `LocalAudioStore.swift` : copie sécurisée dans `Application Support/MusiVibe/ImportedAudio/` (`FileProtectionType.completeUntilFirstUserAuthentication`), extraction asynchrone Swift 6 `AVURLAsset` (titre, artiste, durée), résolution de `URL` dynamique et suppression disque propre.
   - `ModelContainerFactory.swift` + `LibraryRepository.swift` + `LibraryViewModel.swift` : intégration CRUD complète (`fetchImportedTracks`, `importLocalTracks`, `deleteImportedTrack`).

4. **UI Apple HIG 2026 (`Discover`, `MusicSearch`, `Library`) :**
   - `DiscoverView` : section **Audio arrière-plan (Audius)** avec lecture native `AVPlayerAudioEngine` + conservation des sections YouTube existantes.
   - `MusicSearchView` : sélecteur segmenté **YouTube / Audio (Audius)** permettant de rechercher directement des flux audio arrière-plan (0 unité de quota YouTube).
   - `LibraryView` + `LocalAudioListView` : nouvelle collection **Mes fichiers audio** + import multi-fichiers `.fileImporter(allowedContentTypes: [.audio])` + lecture ordonnée/aléatoire + suppression avec confirmation.

5. **Tests Swift Testing :**
   - `URLValidatorTests.swift`, `AudiusAPIServiceTests.swift`, `LocalAudioStoreTests.swift`, mises à jour `DiscoverViewModelTests`, `MusicSearchViewModelTests`, `LibraryRepositoryTests`, `LibraryViewModelTests`.
