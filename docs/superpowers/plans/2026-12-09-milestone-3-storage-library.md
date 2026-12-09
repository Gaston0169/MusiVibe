# MusiVibe — Milestone 3 Implementation Plan (Persistance SwiftData & Onglet `Bibliothèque`)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implémenter la persistance locale sécurisée **SwiftData** (`Core/Storage/` : favoris, playlists locales ordonnées, historique d'écoute plafonné à 100, historique de recherche plafonné à 20), les composants UI réutilisables conformes HIG 2026 (`ArtworkImageView`, `SectionHeaderView`, `TrackRowView` adaptatif AX5), et l'onglet complet **`Bibliothèque`** (`Features/Library/`) câblé dans `AppContainer` et `RootTabView` — avec zéro fuite `@Model` dans les couches supérieures, zéro warning Swift 6 et zéro code mort.

**Architecture:** Les 5 entités `@Model` SwiftData stockent uniquement des types primitifs (`String`, `Double?`, `Int`, `Bool`, `Date`, `UUID`) afin d'éviter toute instabilité `#Predicate` sur enums à valeurs associées, et restent isolées derrière `@MainActor protocol LibraryRepositoryProtocol` qui n'expose que des snapshots `Sendable` (`Track`, `LocalPlaylistSummary`, `LocalPlaylistDetail`, `ListeningHistoryItem`, `SearchHistoryItem`). `LibraryViewModel` (`@MainActor @Observable`) pilote `LibraryView`, `PlaylistDetailView`, `FavoritesListView`, `ListeningHistoryView` et `AddToPlaylistSheet` dans l'onglet `Bibliothèque` de `RootTabView`.

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, `SwiftUI`, `SwiftData`, `Observation`, Swift Testing (`import Testing`), XcodeGen, GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0 minimum, adaptatif portrait/paysage et Dynamic Type jusqu'à AX5 (zéro `UIScreen.main.bounds`).
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, **zéro `@unchecked Sendable`**, **zéro `nonisolated(unsafe)`**, zéro warning compilateur, zéro force-unwrap (`!`) sur les requêtes SwiftData.
- Dépendances : frameworks Apple uniquement (`SwiftUI`, `SwiftData`, `Observation`, `Foundation`, `Testing`).
- Sécurité & Persistance :
  - Store persisté sous `Application Support/MusiVibe/MusiVibeLibrary.store` avec `FileProtectionType.completeUntilFirstUserAuthentication`.
  - Noms de playlists sanitisés via `InputSanitizer.sanitizePlaylistName(_:)` (plafond 60 chars, rejet vide).
  - Requêtes d'historique de recherche sanitisées via `InputSanitizer.sanitizeSearchQuery(_:)`.
  - Filtre inline local sanitisé via `InputSanitizer.sanitizeLocalFilter(_:)`.
  - URLs d'images validées via `URLValidator.validate(..., policy: .mediaImage)` avant affichage dans `ArtworkImageView`.
- Apple HIG 2026 :
  - **Zéro `.glassEffect` sur les listes, rangées, cartes ou fonds** (`liquid-glass.md › The two layers`).
  - Cibles tactiles ≥ 44×44 pt (`AppMetrics.minTouchTarget`), empilement vertical AX1–AX5 dans `TrackRowView` (`typography.md › Supporting Dynamic Type`).
  - Sheets (`AddToPlaylistSheet`, création/renommage playlist) : bouton **Annuler** en leading, action primaire `.glassProminent` en trailing, `.presentationDetents([.medium, .large])` + `.presentationDragIndicator(.visible)` sur `AddToPlaylistSheet` (`sheets.md › Mobile (iOS, iPadOS)`), une seule sheet à la fois.
  - Suppression destructive irréversible (supprimer une playlist, effacer l'historique) confirmée par `.confirmationDialog` avec verbe d'action explicite (`Supprimer` / `Effacer`, rôle `.destructive`) + `Annuler` (`alerts.md › Buttons`).
  - Localisation FR par défaut + EN complète dans `MusiVibe/Resources/Localizable.xcstrings`.
- LF-only UTF-8 (sans BOM). Zéro code mort.

## Review Focus

1. **Intégrité référentielle & réindexation `sortOrder` lors des mutations de playlists :** Supprimer une playlist doit supprimer en cascade ses `PlaylistEntryEntity` sans laisser d'orphelins ; réordonner (`moveTracks`) ou supprimer une piste doit re-compacter `sortOrder` en `0..<count` de façon déterministe, même après relecture depuis SwiftData. → Couvert dans **Task 2 (`LibraryRepositoryTests`)**.
2. **Plafonds stricts d'historique & upsert idempotent :** Insérer 105 écoutes distinctes doit conserver exactement les **100 plus récentes** (les 5 plus anciennes supprimées) ; rejouer un morceau existant incrémente `playCount` et met à jour `lastPlayedAt` sans dupliquer la ligne. Même invariant pour `SearchHistoryEntity` (plafond **20**, normalisation insensible à la casse/espaces). → Couvert dans **Task 2 (`LibraryRepositoryTests`)**.
3. **Validation `URLValidator(.mediaImage)` dans `ArtworkImageView` & snapshots SwiftData :** Une `artworkURL` `http://` ou de domaine non-YouTube ne doit jamais être passée à `AsyncImage` ; elle doit tomber proprement sur le placeholder accessible. → Couvert dans **Task 1 (`ModelContainerFactoryTests`) & Task 3 (`DesignSystemTests`)**.
4. **Démarrage résilient de `AppContainer.live()` sans `fatalError` :** Si la création du `ModelContainer` persistant échoue (ex. espace disque insuffisant), l'app doit basculer proprement sur un conteneur en mémoire au lieu de crasher au lancement. → Couvert dans **Task 1 (`ModelContainerFactory`) & Task 4 (`AppContainerTests`)**.
5. **Accessibilité AX5 & conformité Sheets/Alerts HIG dans `Features/Library/` :** `TrackRowView` doit passer en empilement vertical à `dynamicTypeSize.isAccessibilitySize`, ne jamais utiliser `.glassEffect` sur les rangées, exposer des cibles ≥ 44×44 pt et protéger les suppressions de playlist / effacement d'historique par confirmation destructive explicite. → Couvert dans **Task 3 (`DesignSystemTests`) & Task 4 (`LibraryViewModelTests`)**.

---

## File Structure (Milestone 3)

```text
MusiVibe/
├── App/
│   ├── AppContainer.swift                         # Modify: wire `modelContainer`, `libraryRepository`, `libraryViewModel`
│   ├── MusiVibeApp.swift                          # Modify: attach `.modelContainer(container.modelContainer)`
│   └── RootTabView.swift                          # Modify: replace Library placeholder with real `LibraryView`
├── Core/
│   └── Storage/
│       ├── LibraryModels.swift                    # Create: Sendable snapshots & LibraryError
│       ├── Schema/
│       │   ├── FavoriteTrackEntity.swift          # Create: @Model SwiftData
│       │   ├── LocalPlaylistEntity.swift          # Create: @Model SwiftData + cascade relationship
│       │   ├── PlaylistEntryEntity.swift          # Create: @Model SwiftData (ordered join)
│       │   ├── ListeningHistoryEntity.swift       # Create: @Model SwiftData (capped 100)
│       │   └── SearchHistoryEntity.swift          # Create: @Model SwiftData (capped 20)
│       ├── ModelContainerFactory.swift            # Create: persistent (Data Protection) & in-memory factory
│       └── LibraryRepository.swift                # Create: @MainActor protocol + SwiftData implementation
├── DesignSystem/
│   └── Components/
│       ├── ArtworkImageView.swift                 # Create: URLValidator(.mediaImage) + AsyncImage + placeholder
│       ├── SectionHeaderView.swift                # Create: accessible header + optional >=44pt trailing action
│       └── TrackRowView.swift                     # Create: adaptive AX5 row + favorite/duration + >=44pt menu
├── Features/
│   └── Library/
│       ├── LibraryViewModel.swift                 # Create: @MainActor @Observable MVVM state & actions
│       ├── LibraryView.swift                      # Create: Bibliothèque root (inline filter, Favoris, Historique, Playlists, +)
│       ├── PlaylistDetailView.swift               # Create: ordered tracks, Edit/move/delete, rename/delete playlist
│       └── AddToPlaylistSheet.swift               # Create: medium/large sheet to add a Track to existing/new playlist
└── Resources/
    └── Localizable.xcstrings                      # Modify: add FR/EN keys for Library, playlists, sheets, confirmations
MusiVibeTests/
├── App/
│   └── AppContainerTests.swift                    # Modify: verify in-memory container & libraryViewModel wiring
├── DesignSystem/
│   └── DesignSystemTests.swift                    # Modify: verify ArtworkImageView URL filtering, SectionHeaderView, TrackRowView
├── Storage/
│   ├── ModelContainerFactoryTests.swift           # Create: schema integrity, round-trip mapping, URL filtering
│   └── LibraryRepositoryTests.swift               # Create: full in-memory SwiftData CRUD, reorder, caps, cascade
└── Features/
    └── LibraryViewModelTests.swift                # Create: ViewModel tests with MockLibraryRepository
```

---

### Task 1: Schéma SwiftData (`@Model`), Snapshots `Sendable` & `ModelContainerFactory`

**Files:**
- Create: `MusiVibe/Core/Storage/LibraryModels.swift`
- Create: `MusiVibe/Core/Storage/Schema/FavoriteTrackEntity.swift`
- Create: `MusiVibe/Core/Storage/Schema/LocalPlaylistEntity.swift`
- Create: `MusiVibe/Core/Storage/Schema/PlaylistEntryEntity.swift`
- Create: `MusiVibe/Core/Storage/Schema/ListeningHistoryEntity.swift`
- Create: `MusiVibe/Core/Storage/Schema/SearchHistoryEntity.swift`
- Create: `MusiVibe/Core/Storage/ModelContainerFactory.swift`
- Test: `MusiVibeTests/Storage/ModelContainerFactoryTests.swift`

**Interfaces:**
- Consumes: `Core/Models/Track.swift`, `Core/Security/{SecurityError,URLValidator}.swift`, `SwiftData`, `Foundation`.
- Produces:
  - `enum LibraryError: Error, Equatable, Sendable`:
    - `case invalidPlaylistName(SecurityError)`
    - `case invalidSearchQuery(SecurityError)`
    - `case playlistNotFound(UUID)`
    - `case persistenceFailed(String)`
  - `struct LocalPlaylistSummary: Identifiable, Hashable, Sendable`: `id: UUID`, `name: String`, `trackCount: Int`, `coverArtworkURL: URL?`, `createdAt: Date`, `updatedAt: Date`
  - `struct LocalPlaylistDetail: Identifiable, Hashable, Sendable`: `id: UUID`, `name: String`, `tracks: [Track]`, `createdAt: Date`, `updatedAt: Date`
  - `struct ListeningHistoryItem: Identifiable, Hashable, Sendable`: `id: String` (`track.id`), `track: Track`, `lastPlayedAt: Date`, `playCount: Int`
  - `struct SearchHistoryItem: Identifiable, Hashable, Sendable`: `id: String` (`normalizedQuery`), `normalizedQuery: String`, `displayQuery: String`, `searchedAt: Date`
  - 5 entités `@Model final class`: `FavoriteTrackEntity`, `LocalPlaylistEntity`, `PlaylistEntryEntity`, `ListeningHistoryEntity`, `SearchHistoryEntity` (colonnes primitives uniquement + conversion `toTrack() -> Track?` validant `artworkURL` via `URLValidator(.mediaImage)` et `directAudio` via `URLValidator(.directAudio())`).
  - `enum ModelContainerFactory`:
    - `static var schema: Schema` (les 5 entités)
    - `static func makePersistent(directoryURL: URL? = nil) throws -> ModelContainer` (crée le répertoire parent, applique `FileProtectionType.completeUntilFirstUserAuthentication`, ouvre `MusiVibeLibrary.store`)
    - `static func makeInMemory() throws -> ModelContainer`
    - `static func makeLiveWithFallback() -> ModelContainer` (essaie `makePersistent()`, retombe sur `makeInMemory()` si erreur disque — aucun `fatalError` si le disque est plein).

- [ ] **Step 1: Écrire `MusiVibeTests/Storage/ModelContainerFactoryTests.swift`**

Tests (`@Suite("ModelContainerFactoryTests")`, `@MainActor`):
1. `inMemoryContainerRegistersAllFiveSchemaEntities`: crée `try ModelContainerFactory.makeInMemory()`, vérifie que le conteneur s'initialise et que le schéma contient 5 entités.
2. `trackEntityMappingRoundTripsYouTubeAndDirectAudioSources`: vérifie le round-trip `Track` → `FavoriteTrackEntity` / `PlaylistEntryEntity` / `ListeningHistoryEntity` → `toTrack()` pour `.youTube(videoID:)` et `.directAudio(url: file:///tmp/sample.m4a)`.
3. `entityMappingDropsDisallowedArtworkURLs`: crée une entité avec `artworkURLString = "http://evil.example.com/a.jpg"` → `toTrack()?.artworkURL == nil`, tandis que `"https://i.ytimg.com/vi/abc/hqdefault.jpg"` est conservée.
4. `persistentContainerCreatesStoreInCustomTempDirectory`: utilise un répertoire temporaire unique nettoyé en `defer`, vérifie que `ModelContainerFactory.makePersistent(directoryURL: tempDir)` crée bien le store et persiste un `FavoriteTrackEntity` relu par une seconde instance.

- [ ] **Step 2: Implémenter `LibraryModels.swift`, les 5 `@Model` et `ModelContainerFactory.swift`**

Points critiques SwiftData + Swift 6 :
- Tous les `@Model final class` stockent `sourceKind: String` (`"youtube"` | `"directAudio"`) et `sourcePayload: String` (`videoID` | `url.absoluteString`), plus `artworkURLString: String?`.
- `LocalPlaylistEntity`: `@Relationship(deleteRule: .cascade, inverse: \PlaylistEntryEntity.playlist) var entries: [PlaylistEntryEntity] = []`.
- Helper interne `enum StoredTrackCodec` (dans `LibraryModels.swift`) mutualisant l'encodage/décodage `Track` ↔ colonnes primitives (DRY, zéro duplication entre `FavoriteTrackEntity`, `PlaylistEntryEntity`, `ListeningHistoryEntity`).
- `makePersistent(directoryURL:)` applique `[.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]` via `FileManager.default.setAttributes` (en ignorant proprement une erreur sur simulateur/macOS si non supporté par le volume temporaire).

- [ ] **Step 3: Vérification statique & Commit**

```bash
git add MusiVibe/Core/Storage/LibraryModels.swift MusiVibe/Core/Storage/Schema/ MusiVibe/Core/Storage/ModelContainerFactory.swift MusiVibeTests/Storage/ModelContainerFactoryTests.swift
git commit -m "feat(storage): add SwiftData schema entities, Sendable snapshots, and ModelContainerFactory"
```

---

### Task 2: `LibraryRepository` (CRUD SwiftData, Réordonnancement, Plafonds 100/20)

**Files:**
- Create: `MusiVibe/Core/Storage/LibraryRepository.swift`
- Test: `MusiVibeTests/Storage/LibraryRepositoryTests.swift`

**Interfaces:**
- Consumes: `Core/Models/Track.swift`, `Core/Security/InputSanitizer.swift`, `Core/Storage/{LibraryModels,ModelContainerFactory}.swift`, `Core/Storage/Schema/*`, `MusiVibe/Core/Network/RateLimiter.swift` (`TimeProviding`, `SystemTimeProvider`).
- Produces:
  - `@MainActor protocol LibraryRepositoryProtocol`:
    - **Favoris :**
      - `func fetchFavorites() throws(LibraryError) -> [Track]` (triés par `addedAt` décroissant)
      - `func isFavorite(trackID: String) throws(LibraryError) -> Bool`
      - `@discardableResult func toggleFavorite(_ track: Track) throws(LibraryError) -> Bool` (retourne le nouvel état `true` = favori / `false` = retiré)
    - **Playlists locales :**
      - `func fetchPlaylists() throws(LibraryError) -> [LocalPlaylistSummary]` (triées par `updatedAt` décroissant, `coverArtworkURL` = première piste avec pochette valide)
      - `func fetchPlaylistDetail(id: UUID) throws(LibraryError) -> LocalPlaylistDetail` (pistes triées par `sortOrder` croissant)
      - `@discardableResult func createPlaylist(name: String) throws(LibraryError) -> LocalPlaylistSummary`
      - `func renamePlaylist(id: UUID, newName: String) throws(LibraryError)`
      - `func deletePlaylist(id: UUID) throws(LibraryError)`
      - `@discardableResult func addTrack(_ track: Track, toPlaylist playlistID: UUID) throws(LibraryError) -> Bool` (`false` si déjà présent — pas de doublon involontaire)
      - `func removeTrack(trackID: String, fromPlaylist playlistID: UUID) throws(LibraryError)` (re-compacte `sortOrder`)
      - `func moveTracks(inPlaylist playlistID: UUID, fromOffsets: IndexSet, toOffset: Int) throws(LibraryError)` (re-compacte `sortOrder = 0..<count`)
    - **Historique d'écoute (plafond 100) :**
      - `func fetchListeningHistory() throws(LibraryError) -> [ListeningHistoryItem]` (triés par `lastPlayedAt` décroissant)
      - `func recordPlay(_ track: Track) throws(LibraryError)` (upsert + `playCount += 1` + purge au-delà de `maxListeningHistory = 100`)
      - `func clearListeningHistory() throws(LibraryError)`
    - **Historique de recherche (plafond 20) :**
      - `func fetchSearchHistory() throws(LibraryError) -> [SearchHistoryItem]` (triés par `searchedAt` décroissant)
      - `func recordSearch(query: String) throws(LibraryError)` (sanitise via `InputSanitizer.sanitizeSearchQuery`, upsert sur `normalizedQuery = sanitized.lowercased()`, purge au-delà de `maxSearchHistory = 20`)
      - `func removeSearchHistoryItem(normalizedQuery: String) throws(LibraryError)`
      - `func clearSearchHistory() throws(LibraryError)`
  - `@MainActor final class SwiftDataLibraryRepository: LibraryRepositoryProtocol`:
    - `static let maxListeningHistory = 100`
    - `static let maxSearchHistory = 20`
    - `init(modelContext: ModelContext, timeProvider: any TimeProviding = SystemTimeProvider())`

- [ ] **Step 1: Écrire `MusiVibeTests/Storage/LibraryRepositoryTests.swift`**

Utiliser `ModelContainerFactory.makeInMemory()` + `TestClock` dans chaque `@MainActor @Test` :
1. `toggleFavoriteIsIdempotentAndOrderedMostRecentFirst`: ajout A puis B → `[B, A]`, `isFavorite` vrai, second toggle sur B retire B → `[A]`.
2. `createRenameAndDeletePlaylistCascadesEntries`: création avec sanitisation (`"  Mix   Nuit  "` → `"Mix Nuit"`), rejet nom vide (`.invalidPlaylistName(.emptyInput)`), renommage met à jour `name` et `updatedAt`, suppression efface la playlist et ses `PlaylistEntryEntity` en cascade (`FetchDescriptor<PlaylistEntryEntity>()` retourne 0 ligne !).
3. `addRemoveAndMoveTracksMaintainsDeterministicSortOrderAndDeduplicates`: ajoute A, B, C ; ré-ajouter B retourne `false` (pas de doublon) ; `moveTracks(fromOffsets: IndexSet(integer: 2), toOffset: 0)` → `[C, A, B]` avec `sortOrder` `0, 1, 2` ; `removeTrack(trackID: "A")` → `[C, B]` ; erreur `.playlistNotFound` sur UUID inexistant.
4. `recordPlayUpsertsPlayCountAndEnforces100ItemCap`: rejouer T1 incrémente `playCount` à 2 sans doublon ; insérer 105 pistes distinctes en avançant `TestClock` → exactement 100 entrées conservées (les 5 plus anciennes purgées) ; `clearListeningHistory()` vide tout.
5. `recordSearchNormalizesCaseDeduplicatesAndEnforces20ItemCap`: `"  Daft   Punk  "` puis `"daft punk"` ne créent qu'1 entrée avec `displayQuery == "daft punk"` ; insérer 25 requêtes distinctes → exactement 20 conservées ; `removeSearchHistoryItem` et `clearSearchHistory` fonctionnent ; requête < 2 chars lève `.invalidSearchQuery(.inputTooShort(minimum: 2))`.

- [ ] **Step 2: Implémenter `MusiVibe/Core/Storage/LibraryRepository.swift`**

Points critiques :
- Zéro force-unwrap ; chaque `modelContext.fetch` / `modelContext.save` enveloppé dans un helper `catch { throw .persistenceFailed(error.localizedDescription) }` pour respecter `throws(LibraryError)` en Swift 6 !
- Utiliser des variables locales `let targetID = id` dans `#Predicate<LocalPlaylistEntity> { $0.id == targetID }` (capture directe de propriété ou paramètre parfois rejetée par la macro `#Predicate` SwiftData).

- [ ] **Step 3: Vérification statique & Commit**

```bash
git add MusiVibe/Core/Storage/LibraryRepository.swift MusiVibeTests/Storage/LibraryRepositoryTests.swift
git commit -m "feat(storage): add SwiftDataLibraryRepository with playlist ordering and history caps"
```

---

### Task 3: Composants Design System Partagés (`ArtworkImageView`, `SectionHeaderView`, `TrackRowView`) & Clés `Localizable.xcstrings`

**Files:**
- Modify: `MusiVibe/Resources/Localizable.xcstrings` (ajouter toutes les clés FR/EN de Bibliothèque, playlists, sheets et confirmations)
- Create: `MusiVibe/DesignSystem/Components/ArtworkImageView.swift`
- Create: `MusiVibe/DesignSystem/Components/SectionHeaderView.swift`
- Create: `MusiVibe/DesignSystem/Components/TrackRowView.swift`
- Modify: `MusiVibeTests/DesignSystem/DesignSystemTests.swift`

**Interfaces:**
- Consumes: `Core/Models/Track.swift`, `Core/Security/URLValidator.swift`, `DesignSystem/Tokens/{AppColors,AppTypography,AppMetrics}.swift`.
- Produces:
  - `enum ArtworkURLResolver: Sendable { static func validatedURL(from url: URL?) -> URL? }` (teste `URLValidator.validate(url, policy: .mediaImage)`, retourne `nil` sinon).
  - `struct ArtworkImageView: View`: `init(url: URL?, size: CGFloat = 56, cornerRadius: CGFloat = 8, placeholderSymbol: String = "music.note")` — utilise `AsyncImage(url: ArtworkURLResolver.validatedURL(from: url))`, placeholder sur `AppColors.backgroundSecondary`, `.accessibilityHidden(true)`.
  - `struct SectionHeaderView: View`: `init(_ titleKey: LocalizedStringKey, actionTitleKey: LocalizedStringKey? = nil, action: (@MainActor () -> Void)? = nil)` — `AppTypography.sectionTitle` + `.accessibilityAddTraits(.isHeader)`, bouton optionnel ≥ 44×44 pt.
  - `struct TrackRowView<MenuContent: View>: View`:
    - `init(track: Track, isFavorite: Bool = false, onTap: (@MainActor () -> Void)? = nil, @ViewBuilder menuContent: () -> MenuContent)` (avec surcharge sans menu lorsque `MenuContent == EmptyView`).
    - Lit `@Environment(\.dynamicTypeSize)`:
      - Normal : `HStack` (`ArtworkImageView` 56×56, `VStack` titre + artiste, indicateur favori `heart.fill` + durée `AppTypography.metadataMonospaced`, bouton `Menu` `ellipsis` ≥ 44×44 pt avec `Label("action.more", systemImage: "ellipsis")`).
      - `dynamicTypeSize.isAccessibilitySize == true` (AX1–AX5) : empilement vertical (`VStack(alignment: .leading)`) sans troncature destructrice (`lineLimit(nil)` ou `fixedSize(horizontal: false, vertical: true)`), métadonnées et bouton menu ≥ 44×44 pt alignés proprement sous le texte (`typography.md › Supporting Dynamic Type`).
    - **Zéro `.glassEffect`** sur la rangée (`liquid-glass.md › The two layers`).

- [ ] **Step 1: Mettre à jour `MusiVibe/Resources/Localizable.xcstrings` et étendre `DesignSystemTests.swift`**

Ajouter les clés canoniques FR/EN (`library.*`, `playlist.*`, `action.cancel`, `action.create`, `action.save`, `action.delete`, `action.rename`, `action.clear`, `action.more`, `action.favorite`, `action.unfavorite`, `action.add_to_playlist`, `action.remove_from_playlist`) dans `Localizable.xcstrings` en conservant intactes les 24 clés existantes.
Ajouter dans `DesignSystemTests.swift` :
- `artworkURLResolverAcceptsYouTubeCDNsAndRejectsUntrustedHosts`: accepte `https://i.ytimg.com/...`, rejette `http://i.ytimg.com/...` et `https://evil.com/a.jpg` → `nil`.
- `sharedLibraryDesignComponentsConstructCleanly`: instancie `ArtworkImageView`, `SectionHeaderView`, `TrackRowView` (avec et sans menu) sous `@MainActor`.

- [ ] **Step 2: Implémenter `ArtworkImageView.swift`, `SectionHeaderView.swift` et `TrackRowView.swift`**

Vérifier les règles HIG : cibles ≥ 44×44 pt dans le `label:` des boutons/menus, zéro `.glassEffect`, zéro poids `thin`/`light`, couleurs sémantiques uniquement.

- [ ] **Step 3: Vérification statique & Commit**

```bash
git add MusiVibe/Resources/Localizable.xcstrings MusiVibe/DesignSystem/Components/ArtworkImageView.swift MusiVibe/DesignSystem/Components/SectionHeaderView.swift MusiVibe/DesignSystem/Components/TrackRowView.swift MusiVibeTests/DesignSystem/DesignSystemTests.swift
git commit -m "feat(design-system): add ArtworkImageView, SectionHeaderView, TrackRowView, and Library localization keys"
```

---

### Task 4: Onglet `Bibliothèque` (`Features/Library/`) & Câblage `AppContainer` / `RootTabView`

**Files:**
- Create: `MusiVibe/Features/Library/LibraryViewModel.swift`
- Create: `MusiVibe/Features/Library/LibraryView.swift`
- Create: `MusiVibe/Features/Library/PlaylistDetailView.swift`
- Create: `MusiVibe/Features/Library/AddToPlaylistSheet.swift`
- Modify: `MusiVibe/App/AppContainer.swift`
- Modify: `MusiVibe/App/MusiVibeApp.swift`
- Modify: `MusiVibe/App/RootTabView.swift`
- Test: `MusiVibeTests/Features/LibraryViewModelTests.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`

**Interfaces:**
- Consumes: `Core/Storage/{LibraryModels,ModelContainerFactory,LibraryRepository}.swift`, `Core/Security/InputSanitizer.swift`, `DesignSystem/{Tokens/*,Components/*}`, `App/{AppTab,AppContainer,RootTabView,MusiVibeApp}.swift`.
- Produces:
  - `@MainActor @Observable final class LibraryViewModel`:
    - État : `favorites: [Track]`, `playlists: [LocalPlaylistSummary]`, `listeningHistory: [ListeningHistoryItem]`, `filterText: String`, `errorMessageKey: String?`
    - Calculés filtrés (via `InputSanitizer.sanitizeLocalFilter(filterText)` insensible à la casse/diacritiques) : `filteredPlaylists`, `filteredFavorites`, `filteredHistory`, `favoriteTrackIDs: Set<String>`
    - Actions : `load()`, `createPlaylist(name:) -> LocalPlaylistSummary?`, `renamePlaylist(id:newName:) -> Bool`, `deletePlaylist(id:)`, `toggleFavorite(_:)`, `addTrack(_:toPlaylist:) -> Bool`, `removeTrack(trackID:fromPlaylist:)`, `moveTracks(inPlaylist:fromOffsets:toOffset:)`, `playlistDetail(id:) -> LocalPlaylistDetail?`, `clearListeningHistory()`, `dismissError()`
  - `struct LibraryView: View` (inclut `FavoritesListView` et `ListeningHistoryView` privés ou internes dans le même module, recherche inline `.searchable`, raccourcis Favoris & Historique, liste Playlists avec swipe-to-delete confirmé & création/renommage via sheet HIG leading-Cancel / trailing-`.glassProminent`).
  - `struct PlaylistDetailView: View` (`EditButton()`, `.onMove`, `.onDelete`, renommage & suppression confirmée, menu par piste : Favori, Ajouter à une autre playlist, Retirer).
  - `struct AddToPlaylistSheet: View` (`.presentationDetents([.medium, .large])`, `.presentationDragIndicator(.visible)`, création rapide inline de playlist + ajout direct en un tap, indicateur checkmark si déjà présent).
  - Mise à jour `AppContainer` : porte `let modelContainer: ModelContainer`, `let libraryRepository: any LibraryRepositoryProtocol`, `let libraryViewModel: LibraryViewModel` :
    - `AppContainer.live()` utilise `ModelContainerFactory.makeLiveWithFallback()` (store persistant `Application Support/MusiVibe/MusiVibeLibrary.store` avec fallback mémoire sans `fatalError`).
    - `AppContainer.init(authorizer:catalogService:modelContainer:libraryRepository:)` utilise par défaut un conteneur **in-memory** (`ModelContainerFactory.makeInMemory()`) afin que tous les tests existants (`AppContainer(authorizer:)`) restent rapides et isolés sans jamais écrire sur disque !
  - Mise à jour `MusiVibeApp` : attache `.modelContainer(container.modelContainer)`.
  - Mise à jour `RootTabView` : remplace `libraryContent` placeholder par `LibraryView(viewModel: container.libraryViewModel)` !

- [ ] **Step 1: Écrire `MusiVibeTests/Features/LibraryViewModelTests.swift` et mettre à jour `AppContainerTests.swift`**

Tester `LibraryViewModel` avec un `SwiftDataLibraryRepository` en mémoire (`ModelContainerFactory.makeInMemory()` + `TestClock`) — teste le comportement réel de bout en bout sans mock factice :
1. `loadPopulatesFavoritesPlaylistsAndHistory`
2. `filterTextFiltersPlaylistsFavoritesAndHistoryCaseAndDiacriticInsensitively` (ex. `"ener"` matche `"Énergie"`)
3. `createRenameAndDeletePlaylistUpdatesStateAndRejectsBlankNames` (nom vide positionne `errorMessageKey` sans crasher)
4. `toggleFavoriteUpdatesFavoritesListAndFavoriteTrackIDsSet`
5. `addMoveAndRemoveTrackInPlaylistUpdatesSummaryCountAndDetailOrder`
6. `clearListeningHistoryEmptiesHistoryList`
7. `AppContainerTests`: vérifie que `AppContainer` crée un `modelContainer` en mémoire injectable pour tests et expose `libraryRepository` + `libraryViewModel` fonctionnels.

- [ ] **Step 2: Implémenter `LibraryViewModel.swift`, `LibraryView.swift`, `PlaylistDetailView.swift`, `AddToPlaylistSheet.swift` et câbler `AppContainer`, `MusiVibeApp`, `RootTabView`**

Règles HIG strictes à vérifier dans chaque vue :
- **Une seule sheet à la fois** (`enum ActiveSheet: Identifiable { case createPlaylist; case renamePlaylist(LocalPlaylistSummary); case addToPlaylist(Track) }`) — jamais deux `.sheet(...)` concurrentes sur la même vue (`sheets.md › Best practices`) !
- **Confirmations destructives explicites** via `.confirmationDialog` (titre clair, bouton `.destructive` `"action.delete"` / `"action.clear"`, bouton `.cancel` `"action.cancel"`).
- **Zéro `.glassEffect`** sur les listes, cellules, ou fonds (`liquid-glass.md › The two layers`).
- **Boutons toolbar avec `Label`** complet (icône + texte, jamais `Image(systemName:)` seul).
- **Navigation `RootTabView` :** dans `RootTabView`, `LibraryView` vit dans le `NavigationStack` de l'onglet `Bibliothèque` (zéro `NavigationStack` imbriqué dans `LibraryView` !).

- [ ] **Step 3: Vérification complète Milestone 3 & Commit**

Auditer LF-only UTF-8 sans BOM, zéro `@unchecked Sendable`, zéro `UIScreen`, zéro `.glassEffect` dans `Features/Library/`, zéro `NavigationStack` imbriqué, toutes les clés `Localizable.xcstrings` présentes en FR et EN, `git diff --check` propre.
```bash
git add MusiVibe/Features/Library/ MusiVibe/App/AppContainer.swift MusiVibe/App/MusiVibeApp.swift MusiVibe/App/RootTabView.swift MusiVibeTests/Features/LibraryViewModelTests.swift MusiVibeTests/App/AppContainerTests.swift
git commit -m "feat(library): add Library MVVM views, playlist CRUD sheets, and wire SwiftData into AppContainer"
```

Porte de sortie Milestone 3 (sur GitHub Actions CI `macos-26` / Mac Xcode 26) :
- `xcodegen generate` + `build-for-testing` + `test-without-building` verts avec **0 warning Swift 6**.
- Toutes les 14 suites Swift Testing vertes (M1 + M2 + M3).
- Nouveau build IPA (`Build Unsigned IPA`) installable sur iPhone avec onglet **Bibliothèque** pleinement interactif (création/édition/suppression playlists locales, favoris, historique, persistance entre relances).
