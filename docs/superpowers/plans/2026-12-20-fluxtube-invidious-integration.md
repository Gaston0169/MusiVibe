# FluxTube / Invidious Hybrid Integration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Integrate a clean-room Swift 6 Invidious REST API v1 catalog backend (inspired by FluxTube's multi-backend architecture) behind `MusicCatalogService` as an automatic fallback to `YouTubeAPIService`, plus an M4A/AAC audio stream resolver routing YouTube tracks to native `AVPlayerAudioEngine` with seamless fallback to `YouTubePlayerEngine`.

**Architecture:** `FallbackMusicCatalogService` prioritizes `YouTubeAPIService` whenever `YOUTUBE_API_KEY` is configured and transparently falls back to `InvidiousCatalogService` (with instance failover and `APICache` single-flight coalescing) when the key is absent (`missingAPIKey` / `missingBundleIdentifier`) or quota is exhausted (`quotaExceeded`). For playback, `PlayerCoordinator` resolves an `AVPlayer`-compatible `audio/mp4` (M4A/AAC) URL via `InvidiousAudioStreamResolver` (5-minute cache) when video is hidden, unlocking native Lock Screen / background audio playback via `AVPlayerAudioEngine` (`.fullControl`), and automatically falls back to `YouTubePlayerEngine` (`WKWebView`) on failure, mid-stream errors (403/expiry), or when the user enables video mode (`isVideoVisible`).

**Tech Stack:** Swift 6 (`SWIFT_STRICT_CONCURRENCY = complete`), SwiftUI (iOS 26+), Foundation (`URLSession`), AVFoundation (`AVPlayer`), MediaPlayer (`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`), Swift Testing (`@Test`, `#expect`). Zero third-party dependencies.

## Global Constraints

- `SWIFT_STRICT_CONCURRENCY = complete`: zero `@unchecked Sendable`, zero `nonisolated(unsafe)`, zero force-unwraps (`!`).
- Security isolation: `YOUTUBE_API_KEY` and `X-Ios-Bundle-Identifier` MUST NEVER be sent to any non-Google host; `InvidiousHTTPClient` uses no `APIRequestAuthorizer` and validates all URLs via `URLValidator(..., policy: .publicHTTPSAPI)`.
- Thumbnails from Invidious `/vi/<id>/<name>` are rewritten to `https://i.ytimg.com/vi/<id>/<name>` and validated against `URLValidator(..., policy: .mediaImage)`.
- Audio stream selection MUST filter strictly for `AVPlayer`-native `audio/mp4` (M4A/AAC) first, then muxed `video/mp4`, explicitly excluding `audio/webm` / Opus / Vorbis.
- Clean-room Swift implementation of the public Invidious REST API v1 (no GPL v3 source copied from FluxTube).
- Unit tests use `Swift Testing` with 100% local JSON fixtures and mocked `HTTPClientProtocol` / `PlaybackEngine` — zero live network calls.

## Review Focus

- **Secret isolation across backends:** Verify `InvidiousHTTPClient` never attaches `key` query items or `X-Ios-Bundle-Identifier` headers and rejects private/loopback/HTTP/non-443 URLs via `.publicHTTPSAPI`.
- **Codec compatibility for iOS `AVPlayer`:** Verify `audio/webm` (Opus) streams are rejected even if higher bitrate than `audio/mp4` (M4A/AAC), and that WebM-only videos return `nil` so `PlayerCoordinator` falls back to `YouTubePlayerEngine`.
- **Stale async resolution race on rapid track skip:** Verify an older in-flight `resolveAudioStreamURL` finishing after a subsequent `play(...)` or `stop()` is discarded via `currentPlaySessionID` without loading the wrong audio.
- **Mid-stream 403 / expiry fallback:** Verify a failure emitted by `AVPlayerAudioEngine` while playing a resolved YouTube track invalidates the cached URL and falls back to `YouTubePlayerEngine` once (no infinite loop), seeking to the last known playback position.
- **Video toggle handoff:** Verify enabling `isVideoVisible` or `isFloatingVideoEnabled` while playing resolved M4A on `AVPlayerAudioEngine` hands off smoothly to `YouTubePlayerEngine` without losing playback state.

---

### Task 1: Add `.publicHTTPSAPI` Policy to `URLValidator`

**Files:**
- Modify: `MusiVibe/Core/Security/URLValidator.swift`
- Modify: `MusiVibeTests/Security/URLValidatorTests.swift`

**Interfaces:**
- Produces: `URLValidationPolicy.publicHTTPSAPI` enforcing HTTPS-only, port 443, zero userinfo credentials, and `isPublicHTTPSHost(_:)` anti-SSRF checks.

- [ ] **Step 1:** Add `case publicHTTPSAPI` to `URLValidationPolicy` and enforce HTTPS-only + `isPublicHTTPSHost(host)` in `URLValidator.validate(_:policy:)` without changing `.api` (`www.googleapis.com` allowlist).
- [ ] **Step 2:** Add unit tests in `URLValidatorTests.swift` verifying `.publicHTTPSAPI` accepts public HTTPS hosts (e.g. `invidious.f5.si`, `api.invidious.io`) and rejects `http://`, `file://`, loopback, RFC1918, `.local`, credentials, and non-443 ports.

---

### Task 2: Implement Invidious Networking, Endpoints, DTOs, Registry, and Catalog Service

**Files:**
- Create: `MusiVibe/Core/Network/Invidious/InvidiousHTTPClient.swift`
- Create: `MusiVibe/Core/Network/Invidious/InvidiousEndpoint.swift`
- Create: `MusiVibe/Core/Network/Invidious/InvidiousDTOs.swift`
- Create: `MusiVibe/Core/Network/Invidious/InvidiousInstanceRegistry.swift`
- Create: `MusiVibe/Core/Network/Invidious/InvidiousCatalogService.swift`
- Create: `MusiVibe/Core/Network/YouTube/FallbackMusicCatalogService.swift`

**Interfaces:**
- Consumes: `URLValidator`, `InputSanitizer`, `HTTPClientProtocol`, `RateLimiter`, `APICache`, `MusicCatalogService`, `YouTubeVideoIDValidator`, `YouTubeEndpoint.normalizeRegionCode`.
- Produces:
  - `actor InvidiousHTTPClient: HTTPClientProtocol`
  - `enum InvidiousEndpoint: Sendable`
  - `InvidiousWatchDTO.bestAVPlayerAudioURL(instanceBaseURL: URL) -> URL?`
  - `actor InvidiousInstanceRegistry`
  - `actor InvidiousCatalogService: MusicCatalogService`
  - `actor FallbackMusicCatalogService: MusicCatalogService`

- [ ] **Step 1:** Implement `InvidiousHTTPClient` with `.publicHTTPSAPI` pre-validation, zero auth header/key injection, ephemeral `URLSession` (15s/30s timeouts), `RateLimiter`, and typed `NetworkError` mapping.
- [ ] **Step 2:** Implement `InvidiousEndpoint` covering `/api/v1/trending`, `/api/v1/search`, `/api/v1/videos/{id}`, `/api/v1/channels/{id}`, `/api/v1/channels/{id}/playlists`, `/api/v1/playlists/{id}`, health check, and `instances.json`.
- [ ] **Step 3:** Implement `InvidiousDTOs` with flexible JSON decoding, `InvidiousThumbnailResolver` rewriting `/vi/...` to `https://i.ytimg.com/vi/...`, domain mappers (`Track`, `Artist`, `MusicPlaylist`), and `AVPlayer`-compatible M4A/AAC stream selection.
- [ ] **Step 4:** Implement `InvidiousInstanceRegistry` with validated HTTPS seed instances, failure cooldowns, directory parsing (`api.invidious.io/instances.json`), and failover rotation.
- [ ] **Step 5:** Implement `InvidiousCatalogService` with `APICache`, single-flight coalescing, and automatic instance failover.
- [ ] **Step 6:** Implement `FallbackMusicCatalogService` prioritizing `YouTubeAPIService` when configured and falling back to `InvidiousCatalogService` on missing API key or `quotaExceeded`.

---

### Task 3: Implement M4A Stream Resolver & `PlayerCoordinator` Fallback Routing

**Files:**
- Create: `MusiVibe/Core/Audio/YouTubeAudioStreamResolving.swift`
- Modify: `MusiVibe/Core/Audio/PlayerCoordinator.swift`

**Interfaces:**
- Produces:
  - `protocol YouTubeAudioStreamResolving: Sendable`
  - `actor InvidiousAudioStreamResolver: YouTubeAudioStreamResolving`
  - `PlayerCoordinator.init(..., streamResolver: (any YouTubeAudioStreamResolving)? = nil, ...)`

- [ ] **Step 1:** Implement `YouTubeAudioStreamResolving` and `InvidiousAudioStreamResolver` with 5-minute TTL caching, LRU bounding, instance failover, and `invalidateCachedStream(for:)`.
- [ ] **Step 2:** Update `PlayerCoordinator` to resolve YouTube tracks to direct M4A streams on `AVPlayerAudioEngine` when `streamResolver != nil && !isVideoVisible`, with cancellation safety, mid-stream failure fallback to `YouTubePlayerEngine` (with position resume & cache invalidation), and smooth video-toggle handoff.

---

### Task 4: Wire Hybrid Catalog & Stream Resolver in `AppContainer` and `RootTabView`

**Files:**
- Modify: `MusiVibe/App/AppContainer.swift`
- Modify: `MusiVibe/App/RootTabView.swift`

**Interfaces:**
- Produces: `AppContainer.isCatalogAvailable` and default `FallbackMusicCatalogService` + `InvidiousAudioStreamResolver` wiring while keeping `isAPIKeyConfigured` accurate.

- [ ] **Step 1:** Wire `FallbackMusicCatalogService` and `InvidiousAudioStreamResolver` in `AppContainer.init`, keeping dependency injection overloads intact.
- [ ] **Step 2:** Update `RootTabView` and `AppContainer.openQuickSearch` / `openSearch` to gate on `isCatalogAvailable` instead of blocking Discover/Music when `YOUTUBE_API_KEY` is absent.

---

### Task 5: Unit Tests with Local Fixtures & Verification

**Files:**
- Create: `MusiVibeTests/Network/InvidiousEndpointAndDTOTests.swift`
- Create: `MusiVibeTests/Network/InvidiousCatalogServiceTests.swift`
- Create: `MusiVibeTests/Audio/PlayerCoordinatorStreamResolutionTests.swift`
- Modify: `MusiVibeTests/App/AppContainerTests.swift`

- [ ] **Step 1:** Add `InvidiousEndpointAndDTOTests` covering sanitization, thumbnail rewriting to `i.ytimg.com`, M4A vs WebM/Opus selection, muxed MP4 fallback, relative URL resolution, and `instances.json` parsing.
- [ ] **Step 2:** Add `InvidiousCatalogServiceTests` covering trending/mood/search/pagination/artist/playlist fixtures, TTL caching, instance failover on 5xx/timeout/403, and `FallbackMusicCatalogService` routing (configured priority, missing key fallback, quotaExceeded fallback, non-fallback on input/offline errors).
- [ ] **Step 3:** Add `PlayerCoordinatorStreamResolutionTests` covering M4A -> `AVPlayerAudioEngine` routing + `NowPlayingMode.fullControl`, resolution failure fallback to `YouTubePlayerEngine`, stale async resolution cancellation on rapid skip, mid-stream failure fallback with cache invalidation & seek resume, and video toggle handoff.
- [ ] **Step 4:** Update `AppContainerTests` for `FallbackMusicCatalogService` and `isCatalogAvailable` behavior.
- [ ] **Step 5:** Audit every created/modified file for Swift 6 strict concurrency (`complete`), zero `!`, zero `@unchecked Sendable`, zero `nonisolated(unsafe)`, and verify `git status` / `git diff`.
