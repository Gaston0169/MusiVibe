# MusiVibe — Milestone 1 Implementation Plan (Socle, Sécurité, CI & Design System)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Initialiser un projet iOS 26 / Swift 6 reproductible via XcodeGen (`MusiVibe`), doté de la couche sécurité testée (`InputSanitizer`, `URLValidator`, `AppSecretsProvider`), des modèles de domaine `Sendable`, du Design System Liquid Glass conforme HIG 2026, de la coque `RootTabView` à 3 onglets et du workflow CI macOS — avec zéro secret en dur, zéro warning Swift 6 et zéro code mort.

**Architecture:** Projet XcodeGen mono-app (`MusiVibe`) + cible de tests unitaires Swift Testing (`MusiVibeTests`) sans dépendance SPM externe. Les modèles de domaine (`Core/Models`) et la couche sécurité (`Core/Security`) sont des types `Sendable` purs testables sans réseau ; le Design System (`DesignSystem`) encapsule les tokens couleurs WCAG (Asset Catalog 4 variantes), la typographie SF Pro Dynamic Type et les modificateurs Liquid Glass avec fallbacks accessibilité ; `App/` assemble la `TabView` flottante native iOS 26 (`Découvrir`, `Musique`, `Bibliothèque`).

**Tech Stack:** Swift 6.0 (`SWIFT_STRICT_CONCURRENCY = complete`), iOS 26.0+, SwiftUI, Swift Testing (`import Testing`), XcodeGen (`project.yml`), GitHub Actions (`macos-26`).

**Spec:** [docs/superpowers/specs/2026-12-08-musivibe-ios-design.md](../../specs/2026-12-08-musivibe-ios-design.md)

**Roadmap des plans suivants :** Ce plan couvre uniquement le **Milestone 1** (compilation & tests sur Mac avant suite). Les Milestones 2 à 7 feront chacun l'objet de leur propre plan dédié (`milestone-2-network-youtube.md`, `milestone-3-storage-library.md`, `milestone-4-audio-queue.md`, `milestone-5-player-liquid-glass.md`, `milestone-6-music-search.md`, `milestone-7-discover-audit.md`) une fois la porte de vérification du jalon précédent passée sur Xcode 26.

## Global Constraints

- Cible matérielle : **iPhone uniquement** (`TARGETED_DEVICE_FAMILY = 1`), iOS 26.0 minimum, adaptatif via `horizontalSizeClass` / `verticalSizeClass` (zéro `UIScreen.main.bounds`).
- Concurrence : Swift 6.0, `SWIFT_STRICT_CONCURRENCY = complete`, zéro `@unchecked Sendable` injustifié, zéro warning compilateur.
- Dépendances : **zéro package SPM externe** (100 % frameworks Apple + XcodeGen).
- Sécurité : aucune clé API en dur dans le dépôt ; `Config/Secrets.xcconfig` ignoré par Git ; validation URL HTTPS stricte.
- Apple HIG 2026 : Liquid Glass uniquement sur la couche fonctionnelle flottante ; jamais sur les fonds/cartes de contenu ; pas de `UIDesignRequiresCompatibility` dans `Info.plist` ; cibles tactiles ≥ 44×44 pt ; Dynamic Type jusqu'à AX5 ; prise en charge `Reduce Transparency`, `Increase Contrast`, `Reduce Motion` et `VoiceOver` ; aucun toggle interne Clair/Sombre.
- Localisation : français par défaut (`fr`) avec `Localizable.xcstrings`, ton direct sans excuses (`writing.md`).
- Zéro code mort : chaque composant créé dans M1 est soit câblé dans `RootTabView`, soit directement testé dans `MusiVibeTests`. Les composants UI spécifiques aux listes de pistes (`ArtworkImageView`, `TrackRowView`, `SectionHeaderView`) seront créés au Milestone 3 dès leur premier usage réel dans `LibraryView`.

## Review Focus

1. **Contournement de whitelist dans `URLValidator` :** Des URLs piégées (`https://www.googleapis.com.evil.com`, `https://user@www.googleapis.com`, `https://i.ytimg.com:8443/vi/a.jpg`, `http://i.ytimg.com/...`, `javascript:alert(1)`) doivent toutes être rejetées, tandis que des hôtes en majuscules (`https://WWW.GOOGLEAPIS.COM/...`) et les sous-domaines CDN légitimes (`i1.ytimg.com`..`i9.ytimg.com`, `yt3.googleusercontent.com`, `lh3.googleusercontent.com`) doivent passer. → Couvert dans **Task 3 (`URLValidatorTests`)**.
2. **Build CI / clone neuf sans `Config/Secrets.xcconfig` :** Le fichier local étant ignoré par Git, `Base.xcconfig` doit inclure `#include? "Secrets.xcconfig"` (optionnel) pour ne pas casser `xcodebuild`, et `SecretsConfigAuthorizer` doit rejeter proprement les clés manquantes, vides, placeholder (`YOUR_API_KEY_HERE`) ou non expansées (`$(YOUTUBE_API_KEY)`). → Couvert dans **Task 1 & Task 3 (`AppSecretsProviderTests`)**.
3. **Entrées Unicode / caractères de contrôle dans `InputSanitizer` :** Chaînes avec `\0`, `\r\n`, espaces multiples, emojis composés (grapheme clusters) ou > 100 caractères doivent être nettoyées sans troncature corrompue ni acceptation de requête < 2 caractères. → Couvert dans **Task 3 (`InputSanitizerTests`)**.
4. **Accessibilité Liquid Glass & Motion :** `LiquidGlassModifiers` et `AdaptiveMotionModifier` doivent exposer une logique pure testable et respecter `accessibilityReduceTransparency`, `colorSchemeContrast == .increased` et `accessibilityReduceMotion` sans jamais masquer un contrôle ni descendre sous 44×44 pt. → Couvert dans **Task 4 (`DesignSystemTests`)**.
5. **Cohérence de navigation 3 onglets & état clé manquante au démarrage :** Au lancement sans clé API, l'app ne doit jamais afficher d'alerte bloquante (`launching.md` / `feedback.md`), les 3 onglets doivent rester actifs/cliquables (`tab-bars.md`), et le raccourci recherche de `Découvrir` doit basculer vers `Musique`. → Couvert dans **Task 5 (`AppContainerTests`)**.

---

## File Structure (Milestone 1)

```text
.gitignore
project.yml
.github/workflows/ios-ci.yml
Config/
├── Base.xcconfig
└── Secrets.xcconfig.template
MusiVibe/
├── App/
│   ├── AppTab.swift
│   ├── AppContainer.swift
│   ├── RootTabView.swift
│   └── MusiVibeApp.swift
├── Core/
│   ├── Models/
│   │   ├── Track.swift
│   │   ├── Artist.swift
│   │   ├── MusicPlaylist.swift
│   │   ├── SearchScope.swift
│   │   └── ArtworkPalette.swift
│   └── Security/
│       ├── SecurityError.swift
│       ├── InputSanitizer.swift
│       ├── URLValidator.swift
│       └── AppSecretsProvider.swift
├── DesignSystem/
│   ├── Tokens/
│   │   ├── AppColors.swift
│   │   ├── AppTypography.swift
│   │   └── AppMetrics.swift
│   ├── Modifiers/
│   │   ├── LiquidGlassModifiers.swift
│   │   └── AdaptiveMotionModifier.swift
│   └── Components/
│       └── StateFeedbackView.swift
└── Resources/
    ├── Info.plist
    ├── Localizable.xcstrings
    └── Assets.xcassets/
        ├── Contents.json
        ├── AppIcon.appiconset/Contents.json
        ├── AccentColor.colorset/Contents.json
        ├── BrandAccent.colorset/Contents.json
        ├── PrimaryActionFill.colorset/Contents.json
        └── PlayerDimScrim.colorset/Contents.json
MusiVibeTests/
├── Models/
│   └── DomainModelsTests.swift
├── Security/
│   ├── InputSanitizerTests.swift
│   ├── URLValidatorTests.swift
│   └── AppSecretsProviderTests.swift
├── DesignSystem/
│   └── DesignSystemTests.swift
└── App/
    └── AppContainerTests.swift
```

---

### Task 1: Socle Git, XcodeGen, Configurations Build, Assets WCAG & CI macOS

**Files:**
- Create: `.gitignore`
- Create: `Config/Base.xcconfig`
- Create: `Config/Secrets.xcconfig.template`
- Create: `project.yml`
- Create: `.github/workflows/ios-ci.yml`
- Create: `MusiVibe/Resources/Info.plist`
- Create: `MusiVibe/Resources/Localizable.xcstrings`
- Create: `MusiVibe/Resources/Assets.xcassets/Contents.json`
- Create: `MusiVibe/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`
- Create: `MusiVibe/Resources/Assets.xcassets/AccentColor.colorset/Contents.json`
- Create: `MusiVibe/Resources/Assets.xcassets/BrandAccent.colorset/Contents.json`
- Create: `MusiVibe/Resources/Assets.xcassets/PrimaryActionFill.colorset/Contents.json`
- Create: `MusiVibe/Resources/Assets.xcassets/PlayerDimScrim.colorset/Contents.json`

**Interfaces:**
- Consumes: Aucune tâche précédente.
- Produces:
  - Cible XcodeGen `MusiVibe` (iOS 26.0, `TARGETED_DEVICE_FAMILY = 1`, Swift 6 `StrictConcurrency = complete`) et cible tests `MusiVibeTests`.
  - Clé `Info.plist` `YOUTUBE_API_KEY` mappée sur `$(YOUTUBE_API_KEY)` (défaut vide si `Secrets.xcconfig` absent).
  - Color sets Asset Catalog : `AccentColor`, `BrandAccent`, `PrimaryActionFill`, `PlayerDimScrim` (chacun avec 4 apparences : Light, Light High Contrast, Dark, Dark High Contrast).

- [ ] **Step 1: Initialiser le dépôt Git et créer `.gitignore`**

Exclure impérativement `Config/Secrets.xcconfig`, `*.xcodeproj/`, `*.xcworkspace/xcuserdata/`, `DerivedData/`, `.build/`, `.DS_Store`, `*.xcuserstate`. Initialiser Git si absent (`git init`).

- [ ] **Step 2: Créer `Config/Base.xcconfig` et `Config/Secrets.xcconfig.template`**

Dans `Config/Base.xcconfig` :
- `SWIFT_VERSION = 6.0`
- `SWIFT_STRICT_CONCURRENCY = complete`
- `IPHONEOS_DEPLOYMENT_TARGET = 26.0`
- `TARGETED_DEVICE_FAMILY = 1`
- `PRODUCT_BUNDLE_IDENTIFIER = com.musivibe.ios`
- `MARKETING_VERSION = 1.0.0`
- `CURRENT_PROJECT_VERSION = 1`
- `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor`
- `YOUTUBE_API_KEY =`
- `#include? "Secrets.xcconfig"` (en dernière ligne afin que les valeurs locales surchargent proprement sans casser les builds CI).

Dans `Config/Secrets.xcconfig.template` : documenter la copie vers `Config/Secrets.xcconfig`, le placeholder `YOUTUBE_API_KEY = YOUR_API_KEY_HERE` et l'instruction de restriction par **iOS Bundle ID** dans Google Cloud Console.

- [ ] **Step 3: Créer `MusiVibe/Resources/Info.plist` et `Localizable.xcstrings`**

`Info.plist` :
- `CFBundleDevelopmentRegion = fr`
- `YOUTUBE_API_KEY = $(YOUTUBE_API_KEY)`
- `UIApplicationSceneManifest` (support multi-scène SwiftUI standard)
- `UISupportedInterfaceOrientations` (Portrait, LandscapeLeft, LandscapeRight)
- Vérifier l'absence totale de `UIDesignRequiresCompatibility`.

`Localizable.xcstrings` : catalogue JSON Apple (`sourceLanguage: "fr"`, `version: "1.0"`) contenant toutes les clés de M1 en `fr` et `en` (noms d'onglets `Découvrir`/`Discover`, `Musique`/`Music`, `Bibliothèque`/`Library`, filtres `Tout`/`Morceaux`/`Artistes`/`Playlists`, états vides/erreurs et libellés d'accessibilité).

- [ ] **Step 4: Créer les Color Sets WCAG dans `MusiVibe/Resources/Assets.xcassets/`**

Créer les fichiers `Contents.json` avec les valeurs hex exactes de la spécification (espace `srgb`) :
- `BrandAccent` et `AccentColor` : Light `#C81E4A`, Light HC `#9E1038`, Dark `#FF5277`, Dark HC `#FF7A96`.
- `PrimaryActionFill` : Light `#C81E4A`, Light HC `#9E1038`, Dark `#D62854`, Dark HC `#C81E4A`.
- `PlayerDimScrim` : Light `#121216` (alpha `0.50`), Light HC `#000000` (alpha `0.75`), Dark `#121216` (alpha `0.50`), Dark HC `#000000` (alpha `0.75`).

- [ ] **Step 5: Créer `project.yml` et `.github/workflows/ios-ci.yml`**

`project.yml` :
- `name: MusiVibe`, `options: { bundleIdPrefix: com.musivibe, deploymentTarget: { iOS: "26.0" }, xcodeVersion: "26.0" }`.
- `configFiles` pointant sur `Config/Base.xcconfig` pour `Debug` et `Release`.
- Target `MusiVibe` (`type: application`, `platform: iOS`, `sources: [{ path: MusiVibe, excludes: ["Resources/Info.plist"] }]`, `info: { path: MusiVibe/Resources/Info.plist }`).
- Target `MusiVibeTests` (`type: bundle.unit-test`, `platform: iOS`, `sources: [MusiVibeTests]`, `dependencies: [{ target: MusiVibe }]`).
- Scheme `MusiVibe` avec `testTargets: [MusiVibeTests]`.

`.github/workflows/ios-ci.yml` :
- Déclenchement `push` / `pull_request`, runner `macos-26` (avec étape d'installation `brew install xcodegen`, `xcodegen generate`, et `xcodebuild test -project MusiVibe.xcodeproj -scheme MusiVibe -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'`).

- [ ] **Step 6: Vérification locale des JSON/YAML et commit**

Vérifier la validité syntaxique de tous les `.json` / `.xcstrings` / `Info.plist` / `project.yml` (via PowerShell `ConvertFrom-Json` / `[xml]` / vérification présence `#include? "Secrets.xcconfig"` et absence de clé réelle).

```bash
git add .gitignore project.yml .github/workflows/ios-ci.yml Config/Base.xcconfig Config/Secrets.xcconfig.template MusiVibe/Resources/
git commit -m "chore: scaffold MusiVibe XcodeGen project, WCAG assets, and macOS CI"
```

---

### Task 2: Modèles de Domaine `Sendable` (`Core/Models/`)

**Files:**
- Create: `MusiVibe/Core/Models/Track.swift`
- Create: `MusiVibe/Core/Models/Artist.swift`
- Create: `MusiVibe/Core/Models/MusicPlaylist.swift`
- Create: `MusiVibe/Core/Models/SearchScope.swift`
- Create: `MusiVibe/Core/Models/ArtworkPalette.swift`
- Test: `MusiVibeTests/Models/DomainModelsTests.swift`

**Interfaces:**
- Consumes: Aucune tâche précédente.
- Produces:
  - `enum PlaybackSource: Hashable, Codable, Sendable { case youTube(videoID: String); case directAudio(url: URL) }`
  - `struct Track: Identifiable, Hashable, Codable, Sendable` (`id: String`, `title: String`, `artistName: String`, `artistChannelID: String?`, `artworkURL: URL?`, `durationSeconds: TimeInterval?`, `isEmbeddable: Bool`, `source: PlaybackSource`, `var formattedDuration: String?`)
  - `struct Artist: Identifiable, Hashable, Codable, Sendable` (`id: String`, `name: String`, `description: String`, `avatarURL: URL?`, `bannerURL: URL?`, `subscriberCount: Int?`, `uploadsPlaylistID: String?`)
  - `enum PlaylistOrigin: Hashable, Codable, Sendable { case youTube(playlistID: String); case local(uuid: UUID) }`
  - `struct MusicPlaylist: Identifiable, Hashable, Codable, Sendable` (`id: String`, `title: String`, `subtitle: String?`, `artworkURL: URL?`, `trackCount: Int`, `origin: PlaylistOrigin`)
  - `enum SearchScope: String, CaseIterable, Identifiable, Codable, Sendable { case all, tracks, artists, playlists }` avec `var id: String` et `var localizedTitleKey: String`
  - `struct RGBColor: Hashable, Codable, Sendable` (`red: Double`, `green: Double`, `blue: Double`, `var relativeLuminance: Double`, `func contrastRatio(against other: RGBColor) -> Double`)
  - `struct ArtworkPalette: Hashable, Codable, Sendable` (`primary: RGBColor`, `secondary: RGBColor`, `accent: RGBColor`, `isLightBackground: Bool`, `recommendedScrimOpacity: Double`, `static let defaultDark: ArtworkPalette`)

- [ ] **Step 1: Écrire les tests Swift Testing dans `MusiVibeTests/Models/DomainModelsTests.swift`**

Tests à inclure (`import Testing`, `@testable import MusiVibe`) :
```swift
@Test func trackCodableRoundTripAndDurationFormatting() throws {
    let track = Track(
        id: "dQw4w9WgXcQ",
        title: "Never Gonna Give You Up",
        artistName: "Rick Astley",
        artistChannelID: "UCuAXFkgsw1L7xaCfnd5JJOw",
        artworkURL: URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"),
        durationSeconds: 213,
        isEmbeddable: true,
        source: .youTube(videoID: "dQw4w9WgXcQ")
    )
    let data = try JSONEncoder().encode(track)
    let decoded = try JSONDecoder().decode(Track.self, from: data)
    #expect(decoded == track)
    #expect(track.formattedDuration == "3:33")
}

@Test func trackDurationFormattingHandlesHoursAndZeroAndNil() {
    let longTrack = Track(id: "1", title: "Mix", artistName: "DJ", durationSeconds: 3665, source: .youTube(videoID: "1"))
    let nilTrack = Track(id: "2", title: "Live", artistName: "Band", durationSeconds: nil, source: .youTube(videoID: "2"))
    let negativeTrack = Track(id: "3", title: "Bad", artistName: "X", durationSeconds: -5, source: .youTube(videoID: "3"))
    #expect(longTrack.formattedDuration == "1:01:05")
    #expect(nilTrack.formattedDuration == nil)
    #expect(negativeTrack.formattedDuration == nil)
}

@Test func artworkPaletteWCAGContrastMathMatchesSpecification() {
    let white = RGBColor(red: 1, green: 1, blue: 1)
    let black = RGBColor(red: 0, green: 0, blue: 0)
    let accentLight = RGBColor(red: 200.0 / 255.0, green: 30.0 / 255.0, blue: 74.0 / 255.0)
    #expect(abs(white.contrastRatio(against: black) - 21.0) < 0.01)
    #expect(accentLight.contrastRatio(against: white) >= 5.5)
    #expect(ArtworkPalette.defaultDark.isLightBackground == false)
}

@Test func searchScopeCoversAllFourFiltersInOrder() {
    #expect(SearchScope.allCases == [.all, .tracks, .artists, .playlists])
}
```

- [ ] **Step 2: Implémenter les 5 fichiers de `MusiVibe/Core/Models/`**

Implémenter exactement les signatures listées dans `Interfaces` avec valeurs par défaut propres (`artistChannelID: String? = nil`, `artworkURL: URL? = nil`, `durationSeconds: TimeInterval? = nil`, `isEmbeddable: Bool = true`). `RGBColor.relativeLuminance` implémente la linéarisation sRGB WCAG 2.1 exacte (`c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)`).

- [ ] **Step 3: Vérification & Commit**

Sur Mac/Xcode 26 : `xcodegen generate && xcodebuild test -project MusiVibe.xcodeproj -scheme MusiVibe -only-testing:MusiVibeTests/DomainModelsTests` → Expected: PASS (0 warning Swift 6).

```bash
git add MusiVibe/Core/Models/ MusiVibeTests/Models/DomainModelsTests.swift
git commit -m "feat(models): add Sendable core domain models and WCAG RGB luminance math"
```

---

### Task 3: Couche Sécurité (`Core/Security/`) — TDD Strict

**Files:**
- Create: `MusiVibe/Core/Security/SecurityError.swift`
- Create: `MusiVibe/Core/Security/InputSanitizer.swift`
- Create: `MusiVibe/Core/Security/URLValidator.swift`
- Create: `MusiVibe/Core/Security/AppSecretsProvider.swift`
- Test: `MusiVibeTests/Security/InputSanitizerTests.swift`
- Test: `MusiVibeTests/Security/URLValidatorTests.swift`
- Test: `MusiVibeTests/Security/AppSecretsProviderTests.swift`

**Interfaces:**
- Consumes: `Foundation` uniquement.
- Produces:
  - `enum SecurityError: Error, Equatable, Sendable` :
    - `case emptyInput`
    - `case inputTooShort(minimum: Int)`
    - `case invalidURL`
    - `case insecureScheme(String?)`
    - `case credentialsNotAllowed`
    - `case disallowedHost(String)`
    - `case disallowedPort(Int)`
    - `case missingAPIKey`
    - `case missingBundleIdentifier`
  - `enum InputSanitizer: Sendable` :
    - `static let minSearchLength = 2`
    - `static let maxSearchLength = 100`
    - `static let maxPlaylistNameLength = 60`
    - `static func sanitizeSearchQuery(_ raw: String) throws(SecurityError) -> String`
    - `static func sanitizeLocalFilter(_ raw: String) -> String`
    - `static func sanitizePlaylistName(_ raw: String) throws(SecurityError) -> String`
  - `enum URLValidationPolicy: Equatable, Sendable` :
    - `case api`
    - `case mediaImage`
    - `case webTopLevel`
    - `case directAudio(allowedRemoteHosts: Set<String> = [])`
  - `enum URLValidator: Sendable` :
    - `static func validate(_ url: URL, policy: URLValidationPolicy) throws(SecurityError) -> URL`
    - `static func validate(_ urlString: String, policy: URLValidationPolicy) throws(SecurityError) -> URL`
  - `protocol APIRequestAuthorizer: Sendable` :
    - `func authorize(_ request: inout URLRequest) throws(SecurityError)`
    - `var isConfigured: Bool { get }`
  - `struct SecretsConfigAuthorizer: APIRequestAuthorizer` :
    - `init(infoDictionary: [String: Any], bundleIdentifier: String?)`
    - `static func mainBundle() -> SecretsConfigAuthorizer`

- [ ] **Step 1: Écrire `InputSanitizerTests.swift`, `URLValidatorTests.swift`, `AppSecretsProviderTests.swift`**

Couvrir impérativement tous les cas nominaux et les cas limites du `Review Focus` :
- `InputSanitizerTests` :
  - Rejette `""`, `"   \n\t  "` → `.emptyInput`.
  - Rejette `"a"`, `" 1 "` → `.inputTooShort(minimum: 2)`.
  - Nettoie `"  Daft\u{0000}\r\n  Punk\t\tDiscovery  "` → `"Daft Punk Discovery"`.
  - Supprime caractères de contrôle et caractères invisibles dangereux (catégories `.controlCharacters`, `\u{200B}`..`\u{200F}`, `\u{FEFF}`).
  - Tronque proprement sur les limites `Character` (grapheme clusters, y compris emojis) à `100` pour recherche et `60` pour nom de playlist.
  - `sanitizeLocalFilter` retourne `""` sur entrée vide sans lever d'erreur.
- `URLValidatorTests` :
  - `.api` : accepte `https://www.googleapis.com/youtube/v3/videos`, accepte majuscules `https://WWW.GOOGLEAPIS.COM/youtube/v3/search` ; rejette `http://www.googleapis.com/...` (`.insecureScheme`), `https://www.googleapis.com.evil.com/...` (`.disallowedHost`), `https://evil@www.googleapis.com/...` (`.credentialsNotAllowed`), `https://www.googleapis.com:8443/...` (`.disallowedPort`).
  - `.mediaImage` : accepte `i.ytimg.com`, `i1.ytimg.com`..`i9.ytimg.com`, `img.youtube.com`, `yt3.ggpht.com`, `yt3.googleusercontent.com`, `lh3.googleusercontent.com` ; rejette `i10.ytimg.com`, `evil-ytimg.com`, `http://i.ytimg.com/...`.
  - `.webTopLevel` : accepte `www.youtube.com` et `www.youtube-nocookie.com` ; rejette `javascript:alert(1)`, `file:///etc/passwd`, `https://evil.com`.
  - `.directAudio(allowedRemoteHosts:)` : accepte `file:///tmp/sample.m4a` (tests/previews), accepte HTTPS sur hôte explicitement présent dans `allowedRemoteHosts`, rejette tout hôte HTTPS non listé et tout `http://`.
- `AppSecretsProviderTests` :
  - Clé absente, vide, `"   "`, `"YOUR_API_KEY_HERE"`, `"$(YOUTUBE_API_KEY)"` → `isConfigured == false` et `authorize(&request)` lève `.missingAPIKey`.
  - `bundleIdentifier == nil` ou vide → lève `.missingBundleIdentifier`.
  - Clé valide + bundle ID valide → ajoute query item `key=<apiKey>` à l'URL de la requête ET header `X-Ios-Bundle-Identifier: <bundleID>`, sans dupliquer `key` si déjà présent.

- [ ] **Step 2: Implémenter `SecurityError.swift`, `InputSanitizer.swift`, `URLValidator.swift`, `AppSecretsProvider.swift`**

Utiliser `URLComponents(url:resolvingAgainstBaseURL: false)` dans `URLValidator` pour vérifier `scheme`, `user == nil`, `password == nil`, `port == nil || port == 443`, et `host?.lowercased()`. Dans `SecretsConfigAuthorizer`, extraire uniquement la `String` `apiKey` et `bundleIdentifier` dans l'`init` afin que la struct soit 100 % `Sendable` sans stocker `[String: Any]`.

- [ ] **Step 3: Vérification & Commit**

Sur Mac/Xcode 26 : `xcodebuild test -project MusiVibe.xcodeproj -scheme MusiVibe -only-testing:MusiVibeTests/InputSanitizerTests -only-testing:MusiVibeTests/URLValidatorTests -only-testing:MusiVibeTests/AppSecretsProviderTests` → Expected: PASS.

```bash
git add MusiVibe/Core/Security/ MusiVibeTests/Security/
git commit -m "feat(security): add InputSanitizer, multi-policy URLValidator, and SecretsConfigAuthorizer"
```

---

### Task 4: Design System Liquid Glass & Accessibilité (`DesignSystem/`)

**Files:**
- Create: `MusiVibe/DesignSystem/Tokens/AppColors.swift`
- Create: `MusiVibe/DesignSystem/Tokens/AppTypography.swift`
- Create: `MusiVibe/DesignSystem/Tokens/AppMetrics.swift`
- Create: `MusiVibe/DesignSystem/Modifiers/LiquidGlassModifiers.swift`
- Create: `MusiVibe/DesignSystem/Modifiers/AdaptiveMotionModifier.swift`
- Create: `MusiVibe/DesignSystem/Components/StateFeedbackView.swift`
- Test: `MusiVibeTests/DesignSystem/DesignSystemTests.swift`

**Interfaces:**
- Consumes: `MusiVibe/Resources/Assets.xcassets`, `SwiftUI`.
- Produces:
  - `enum AppColors`: `brandAccent`, `primaryActionFill`, `playerDimScrim`, `backgroundPrimary`, `backgroundSecondary`, `backgroundElevated`, `labelPrimary`, `labelSecondary`
  - `enum AppTypography`: `sectionTitle`, `playerTitle`, `rowTitle`, `rowSubtitle`, `metadataMonospaced` (tous basés sur styles Dynamic Type système SF Pro, jamais de poids `light`/`thin`)
  - `enum AppMetrics`: `minTouchTarget: CGFloat = 44`, `bezelControlPadding: CGFloat = 12`, `borderlessControlPadding: CGFloat = 24`, `screenHorizontalPadding: CGFloat = 16`, `cardCornerRadius: CGFloat = 16`, `floatingVideoMinSide: CGFloat = 200`
  - `enum LiquidGlassStyle: Equatable, Sendable { case regular, clear, interactiveRegular, interactiveClear }`
  - `enum LiquidGlassRenderMode: Equatable, Sendable { case nativeGlass(LiquidGlassStyle); case opaqueFallback(increasedContrast: Bool) }`
  - `enum LiquidGlassResolver: Sendable { static func resolve(style: LiquidGlassStyle, reduceTransparency: Bool, increasedContrast: Bool) -> LiquidGlassRenderMode }`
  - `extension View { func musivibeGlass<S: Shape>(_ style: LiquidGlassStyle = .regular, in shape: S = Capsule()) -> some View }`
  - `enum AppMotion`: `static func standardSpring(reduceMotion: Bool) -> Animation`, `static func playerTransition(reduceMotion: Bool) -> AnyTransition`
  - `struct StateFeedbackView: View`: états `.loading(message:)`, `.empty(symbol:title:message:actionTitle:action:)`, `.error(title:message:retryTitle:onRetry:)` — cibles CTA ≥ 44×44 pt, support Dynamic Type AX5, contraste élevé.

- [ ] **Step 1: Écrire `MusiVibeTests/DesignSystem/DesignSystemTests.swift`**

Tester la logique pure déterministe du Design System :
```swift
@Test func touchTargetAndFloatingVideoMetricsMeetHIGAndYouTubeFloors() {
    #expect(AppMetrics.minTouchTarget >= 44)
    #expect(AppMetrics.bezelControlPadding >= 12)
    #expect(AppMetrics.floatingVideoMinSide >= 200)
}

@Test func liquidGlassResolvesToOpaqueFallbackWhenReduceTransparencyEnabled() {
    let normal = LiquidGlassResolver.resolve(style: .interactiveClear, reduceTransparency: false, increasedContrast: false)
    let reduced = LiquidGlassResolver.resolve(style: .interactiveClear, reduceTransparency: true, increasedContrast: false)
    let highContrast = LiquidGlassResolver.resolve(style: .regular, reduceTransparency: true, increasedContrast: true)
    #expect(normal == .nativeGlass(.interactiveClear))
    #expect(reduced == .opaqueFallback(increasedContrast: false))
    #expect(highContrast == .opaqueFallback(increasedContrast: true))
}
```

- [ ] **Step 2: Implémenter les tokens, modificateurs et `StateFeedbackView`**

Points critiques de conformité `apple-design` :
- `AppColors` charge `Color("BrandAccent")`, `Color("PrimaryActionFill")`, `Color("PlayerDimScrim")` + `Color(.systemBackground)`, `Color(.secondarySystemBackground)`, `Color(.tertiarySystemBackground)`. Zéro couleur hex codée en dur dans Swift.
- `LiquidGlassModifiers.swift` lit `@Environment(\.accessibilityReduceTransparency)` et `@Environment(\.colorSchemeContrast)` ; en mode `.nativeGlass`, applique `.glassEffect(.regular / .clear / .regular.interactive() / .clear.interactive(), in: shape)` ; en mode `.opaqueFallback`, applique `Color(.secondarySystemBackground)` (avec bordure `.primary.opacity(increasedContrast ? 0.45 : 0.15)`).
- `AdaptiveMotionModifier.swift` retourne `.spring(duration: 0.38, bounce: 0.2)` normalement et `.easeInOut(duration: 0.2)` (sans rebond) quand `reduceMotion == true`.
- `StateFeedbackView` utilise `ContentUnavailableView` / `ProgressView` natifs ou un layout vertical centré à marges respirantes avec bouton `.buttonStyle(.glassProminent)` et `.frame(minWidth: AppMetrics.minTouchTarget, minHeight: AppMetrics.minTouchTarget)`.

- [ ] **Step 3: Vérification & Commit**

Sur Mac/Xcode 26 : `xcodebuild test -project MusiVibe.xcodeproj -scheme MusiVibe -only-testing:MusiVibeTests/DesignSystemTests` → Expected: PASS.

```bash
git add MusiVibe/DesignSystem/ MusiVibeTests/DesignSystem/DesignSystemTests.swift
git commit -m "feat(design-system): add WCAG color tokens, SF Pro typography, Liquid Glass modifiers, and StateFeedbackView"
```

---

### Task 5: Point d'Entrée App, Conteneur DI & Coque 3 Onglets (`App/`)

**Files:**
- Create: `MusiVibe/App/AppTab.swift`
- Create: `MusiVibe/App/AppContainer.swift`
- Create: `MusiVibe/App/RootTabView.swift`
- Create: `MusiVibe/App/MusiVibeApp.swift`
- Test: `MusiVibeTests/App/AppContainerTests.swift`

**Interfaces:**
- Consumes: `Core/Security/AppSecretsProvider.swift`, `DesignSystem/Tokens/*`, `DesignSystem/Components/StateFeedbackView.swift`.
- Produces:
  - `enum AppTab: Hashable, CaseIterable, Sendable { case discover, music, library }` (`localizedTitleKey: String`, `symbolName: String`)
  - `@MainActor @Observable final class AppContainer`:
    - `var selectedTab: AppTab`
    - `var isAPIKeyConfigured: Bool`
    - `let authorizer: any APIRequestAuthorizer`
    - `init(authorizer: any APIRequestAuthorizer)`
    - `func openQuickSearch()` (bascule `selectedTab = .music`)
  - `struct RootTabView: View` (TabView native iOS 26 3 onglets + `.tabBarMinimizeBehavior(.onScrollDown)` + raccourci recherche rapide depuis `Découvrir`)
  - `@main struct MusiVibeApp: App`

- [ ] **Step 1: Écrire `MusiVibeTests/App/AppContainerTests.swift`**

```swift
@MainActor
@Test func appContainerStartsOnDiscoverAndRoutesQuickSearchToMusic() {
    let authorizer = SecretsConfigAuthorizer(
        infoDictionary: ["YOUTUBE_API_KEY": "AIzaSyTestValidKey123456"],
        bundleIdentifier: "com.musivibe.ios"
    )
    let container = AppContainer(authorizer: authorizer)
    #expect(container.selectedTab == .discover)
    #expect(container.isAPIKeyConfigured == true)

    container.openQuickSearch()
    #expect(container.selectedTab == .music)
}

@MainActor
@Test func appContainerReportsUnconfiguredAPIKeyWithoutCrashing() {
    let authorizer = SecretsConfigAuthorizer(infoDictionary: [:], bundleIdentifier: "com.musivibe.ios")
    let container = AppContainer(authorizer: authorizer)
    #expect(container.isAPIKeyConfigured == false)
}

@Test func appTabUsesThreeSingleWordTabsWithFilledSymbols() {
    #expect(AppTab.allCases == [.discover, .music, .library])
    for tab in AppTab.allCases {
        #expect(!tab.symbolName.isEmpty)
    }
}
```

- [ ] **Step 2: Implémenter `AppTab.swift`, `AppContainer.swift`, `RootTabView.swift`, `MusiVibeApp.swift`**

Exigences HIG dans `RootTabView.swift` :
- `TabView(selection: $container.selectedTab)` avec 3 `Tab`s natifs (`Découvrir` / `sparkles`, `Musique` / `music.note.list`, `Bibliothèque` / `square.stack.fill`) — jamais désactivés ni masqués (`tab-bars.md › Best practices`).
- `.tint(AppColors.brandAccent)` + `.tabBarMinimizeBehavior(.onScrollDown)`.
- Chaque onglet embarque son propre `NavigationStack` avec `.navigationTitle(...)`.
- Sur `Découvrir`, bouton toolbar `Label("Rechercher", systemImage: "magnifyingglass")` appelant `container.openQuickSearch()` (taille cible ≥ 44×44 pt, `Label` avec titre + icône conforme à `code-audit.md`).
- Si `!container.isAPIKeyConfigured`, affichage d'un `StateFeedbackView` informatif inline (pas d'alerte modale au lancement, conforme à `launching.md` & `feedback.md`) expliquant comment copier `Config/Secrets.xcconfig.template` vers `Config/Secrets.xcconfig`.
- Aucun toggle d'apparence interne (suit l'apparence système Clair/Sombre).

- [ ] **Step 3: Vérification complète de la porte Milestone 1 & Commit**

Exécuter sur Mac / Xcode 26 (et/ou CI GitHub Actions) :
```bash
xcodegen generate
xcodebuild test \
  -project MusiVibe.xcodeproj \
  -scheme MusiVibe \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest'
```
Critères de sortie Milestone 1 :
- Compilation iOS 26 avec **0 erreur, 0 warning Swift 6 Strict Concurrency**.
- 100 % des tests verts : `DomainModelsTests`, `InputSanitizerTests`, `URLValidatorTests`, `AppSecretsProviderTests`, `DesignSystemTests`, `AppContainerTests`.
- Vérification grep sécurité : aucune clé API réelle dans le dépôt, `Config/Secrets.xcconfig` ignoré par Git, zéro `UIScreen.main.bounds`, zéro `UIDesignRequiresCompatibility`, zéro `.glassEffect` sur un conteneur de contenu.

```bash
git add MusiVibe/App/ MusiVibeTests/App/AppContainerTests.swift
git commit -m "feat(app): add iOS 26 3-tab Liquid Glass RootTabView shell and AppContainer"
```
