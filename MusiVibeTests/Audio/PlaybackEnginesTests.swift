import AVFoundation
import Foundation
import Testing
import WebKit
@testable import MusiVibe

@Suite("PlaybackEnginesTests")
@MainActor
struct PlaybackEnginesTests {
    // MARK: - YouTubeVideoIDValidator

    @Test func videoIDValidatorAcceptsValidIDsAndRejectsInjectionAttempts() {
        #expect(YouTubeVideoIDValidator.sanitize("dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(YouTubeVideoIDValidator.sanitize("  abc_123-XYZ  ") == "abc_123-XYZ")
        #expect(YouTubeVideoIDValidator.sanitize("\nA0_-z9\t") == "A0_-z9")

        let maxLenID = String(repeating: "a", count: YouTubeVideoIDValidator.maxLength)
        #expect(YouTubeVideoIDValidator.sanitize(maxLenID) == maxLenID)

        let tooLongID = String(repeating: "a", count: YouTubeVideoIDValidator.maxLength + 1)
        let invalidIDs = [
            "",
            "   ",
            "abc');alert(1)//",
            "<script>alert(1)</script>",
            "a/b",
            "id with space",
            "dQw4w9WgXcQ&list=PL123",
            "dQw4w9WgXcQ?t=10",
            "café_123",
            tooLongID
        ]

        for invalid in invalidIDs {
            #expect(YouTubeVideoIDValidator.sanitize(invalid) == nil)
        }
    }

    @Test func watchURLBuildsValidatedYouTubeWatchLinkOnlyForValidIDs() throws {
        let validURL = try #require(YouTubeVideoIDValidator.watchURL(for: "  dQw4w9WgXcQ  "))
        #expect(validURL.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

        #expect(YouTubeVideoIDValidator.watchURL(for: "") == nil)
        #expect(YouTubeVideoIDValidator.watchURL(for: "bad');alert(1)//") == nil)
        #expect(YouTubeVideoIDValidator.watchURL(for: "../evil") == nil)
    }

    // MARK: - YouTubePlayerBridge

    @Test func mapIFrameErrorCodeCoversKnownAndUnknownCodes() {
        #expect(
            YouTubePlayerBridge.mapIFrameErrorCode(101, videoID: "vid101")
                == .notEmbeddable(videoID: "vid101")
        )
        #expect(
            YouTubePlayerBridge.mapIFrameErrorCode(150, videoID: "vid150")
                == .notEmbeddable(videoID: "vid150")
        )
        #expect(YouTubePlayerBridge.mapIFrameErrorCode(100, videoID: "vid100") == .mediaUnavailable)
        #expect(YouTubePlayerBridge.mapIFrameErrorCode(2, videoID: "vid2") == .invalidSource)
        #expect(
            YouTubePlayerBridge.mapIFrameErrorCode(5, videoID: "vid5")
                == .playbackFailed("HTML5 player error")
        )
        #expect(
            YouTubePlayerBridge.mapIFrameErrorCode(999, videoID: "vid999")
                == .playbackFailed("YouTube player error 999")
        )
    }

    @Test func parseMessageHandlesStateChangesAndRejectsNonIntegerPayloads() {
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": 0], currentVideoID: "abc")
                == .trackEnded
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": 1], currentVideoID: "abc")
                == .stateChanged(.playing)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": NSNumber(value: 1)], currentVideoID: "abc")
                == .stateChanged(.playing)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": 2], currentVideoID: "abc")
                == .stateChanged(.paused)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": 3], currentVideoID: "abc")
                == .stateChanged(.loading)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": -1], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": 5], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": true], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": NSNumber(value: true)], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": "1"], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "stateChange", "state": NSNumber(value: 1.5)], currentVideoID: "abc")
                == nil
        )
    }

    @Test func parseMessageHandlesProgressErrorPipReadyAndMalformedPayloads() {
        // Ready handshake
        #expect(YouTubePlayerBridge.isReadyMessage(["type": "ready"]) == true)
        #expect(YouTubePlayerBridge.parseMessage(["type": "ready"], currentVideoID: "abc") == nil)
        #expect(YouTubePlayerBridge.isReadyMessage(["type": "stateChange"]) == false)
        #expect(YouTubePlayerBridge.isReadyMessage("ready") == false)

        // Progress with and without positive finite duration
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": 42.5, "duration": 210.0],
                currentVideoID: "abc"
            ) == .progress(currentTime: 42.5, duration: 210.0)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": NSNumber(value: 15.25), "duration": NSNumber(value: 0)],
                currentVideoID: "abc"
            ) == .progress(currentTime: 15.25, duration: nil)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": 10.0, "duration": -5.0],
                currentVideoID: "abc"
            ) == .progress(currentTime: 10.0, duration: nil)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": -1.0, "duration": 100.0],
                currentVideoID: "abc"
            ) == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": Double.nan, "duration": 100.0],
                currentVideoID: "abc"
            ) == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(
                ["type": "progress", "currentTime": true],
                currentVideoID: "abc"
            ) == nil
        )

        // Error messages
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "error", "code": 101], currentVideoID: "vidA")
                == .stateChanged(.failed(.notEmbeddable(videoID: "vidA")))
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "error", "code": NSNumber(value: 150)], currentVideoID: "vidB")
                == .stateChanged(.failed(.notEmbeddable(videoID: "vidB")))
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "error", "code": 100], currentVideoID: nil)
                == .stateChanged(.failed(.mediaUnavailable))
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "error", "code": NSNumber(value: true)], currentVideoID: "vidA")
                == nil
        )

        // Picture-in-Picture (must accept real booleans and reject numeric 0/1 on Darwin)
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": true], currentVideoID: "abc")
                == .pictureInPictureChanged(true)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": false], currentVideoID: "abc")
                == .pictureInPictureChanged(false)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": NSNumber(value: true)], currentVideoID: "abc")
                == .pictureInPictureChanged(true)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": NSNumber(value: false)], currentVideoID: "abc")
                == .pictureInPictureChanged(false)
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": 1], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": 0], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": NSNumber(value: 1)], currentVideoID: "abc")
                == nil
        )
        #expect(
            YouTubePlayerBridge.parseMessage(["type": "pipChange", "active": NSNumber(value: 0)], currentVideoID: "abc")
                == nil
        )

        // Malformed payloads
        #expect(YouTubePlayerBridge.parseMessage("malformed", currentVideoID: "abc") == nil)
        #expect(YouTubePlayerBridge.parseMessage([:], currentVideoID: "abc") == nil)
        #expect(YouTubePlayerBridge.parseMessage(["type": "unknown"], currentVideoID: "abc") == nil)
    }

    @Test func isAllowedTopLevelNavigationEnforcesWebTopLevelPolicy() throws {
        let allowed = [
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ"
        ]
        for raw in allowed {
            let url = try #require(URL(string: raw))
            #expect(YouTubePlayerBridge.isAllowedTopLevelNavigation(url) == true)
        }

        let blocked = [
            "http://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://evil.example.com/watch?v=dQw4w9WgXcQ",
            "javascript:alert(1)",
            "https://user:pass@www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://www.youtube.com:8443/watch?v=dQw4w9WgXcQ"
        ]
        for raw in blocked {
            let url = try #require(URL(string: raw))
            #expect(YouTubePlayerBridge.isAllowedTopLevelNavigation(url) == false)
        }
    }

    @Test func bootstrapHTMLIncludesCSPInlinePlaybackAndSanitizesUntrustedOrigin() {
        let html = YouTubePlayerBridge.bootstrapHTML()
        #expect(html.contains("Content-Security-Policy"))
        #expect(html.contains("<meta name=\"referrer\" content=\"strict-origin-when-cross-origin\">"))
        #expect(html.contains("child-src https://www.youtube.com https://www.youtube-nocookie.com;"))
        #expect(html.contains("https://www.youtube.com/iframe_api"))
        #expect(html.contains("playsinline: 1"))
        #expect(html.contains("controls: 0"))
        #expect(html.contains("disablekb: 1"))
        #expect(html.contains("iv_load_policy: 3"))
        #expect(html.contains("pointer-events: none;"))
        #expect(html.contains("youtube-nocookie.com"))
        #expect(html.contains(YouTubePlayerBridge.messageHandlerName))
        #expect(html.contains("musivibeLoad"))
        #expect(html.contains("musivibeStop"))
        #expect(html.contains("musivibeSyncState"))

        let normalizedOriginHTML = YouTubePlayerBridge.bootstrapHTML(origin: "HTTPS://WWW.YOUTUBE.COM/watch?v=abc")
        #expect(normalizedOriginHTML.contains("origin: 'https://www.youtube.com'"))

        let untrustedOriginHTML = YouTubePlayerBridge.bootstrapHTML(origin: "https://evil.example.com/'><script>")
        #expect(!untrustedOriginHTML.contains("evil.example.com"))
        #expect(untrustedOriginHTML.contains("origin: 'https://www.youtube-nocookie.com'"))
    }

    // MARK: - YouTubePlayerEngine

    @Test func youTubePlayerEngineConfiguresWebViewForInlineAndPiPPlayback() {
        let engine = YouTubePlayerEngine()
        let config = engine.webView.configuration

        #expect(config.allowsInlineMediaPlayback == true)
        #expect(config.allowsPictureInPictureMediaPlayback == true)
        #expect(config.allowsAirPlayForMediaPlayback == true)
        #expect(config.mediaTypesRequiringUserActionForPlayback == [])
        #expect(config.defaultWebpagePreferences.allowsContentJavaScript == true)
        #expect(engine.webView.isUserInteractionEnabled == false)
    }

    @Test func youTubePlayerEngineRejectsDirectAudioAndMaliciousVideoIDsAndEmitsIdleOnStop() async throws {
        let directAudioURL = try #require(URL(string: "file:///tmp/sample.mp3"))
        let directTrack = Track(
            id: "direct-1",
            title: "Local Track",
            artistName: "Artist",
            source: .directAudio(url: directAudioURL)
        )
        let maliciousTrack = Track(
            id: "yt-bad",
            title: "Malicious",
            artistName: "Attacker",
            source: .youTube(videoID: "bad');alert(1)//")
        )

        weak var weakEngine: YouTubePlayerEngine?
        let stream: AsyncStream<PlaybackEngineEvent> = autoreleasepool {
            let engine = YouTubePlayerEngine()
            weakEngine = engine
            engine.load(directTrack, autoPlay: true)
            engine.load(maliciousTrack, autoPlay: true)
            engine.stop()
            #expect(engine.currentVideoID == nil)
            return engine.events
        }

        #expect(weakEngine == nil)

        let received = await collectEvents(from: stream, maxCount: 3)
        #expect(received == [
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.idle)
        ])
        if weakEngine == nil {
            let trailing = await collectEvents(from: stream, maxCount: 1)
            #expect(trailing.isEmpty)
        }
    }

    @Test func youTubePlayerEngineForwardsBridgeMessagesToEventStream() async {
        weak var weakEngine: YouTubePlayerEngine?
        let stream: AsyncStream<PlaybackEngineEvent> = autoreleasepool {
            let engine = YouTubePlayerEngine()
            weakEngine = engine
            engine.handleBridgeMessage(["type": "ready"])
            engine.handleBridgeMessage(["type": "stateChange", "state": 1])
            engine.handleBridgeMessage(["type": "progress", "currentTime": 12.0, "duration": 180.0])
            engine.handleBridgeMessage(["type": "pipChange", "active": true])
            engine.handleBridgeMessage(["type": "error", "code": 100])
            engine.stop()
            return engine.events
        }

        #expect(weakEngine == nil)

        let received = await collectEvents(from: stream, maxCount: 5)
        #expect(received == [
            .stateChanged(.playing),
            .progress(currentTime: 12.0, duration: 180.0),
            .pictureInPictureChanged(true),
            .stateChanged(.failed(.mediaUnavailable)),
            .stateChanged(.idle)
        ])
        if weakEngine == nil {
            let trailing = await collectEvents(from: stream, maxCount: 1)
            #expect(trailing.isEmpty)
        }
    }

    // MARK: - AVPlayerAudioEngine

    @Test func avPlayerAudioEngineConfiguresBackgroundAudioAndAirPlayPolicies() {
        let player = AVPlayer()
        _ = AVPlayerAudioEngine(player: player, notificationCenter: NotificationCenter())

        #expect(player.automaticallyWaitsToMinimizeStalling == true)
        #expect(player.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible)
        #expect(player.allowsExternalPlayback == true)
    }

    @Test func avPlayerClampedSeekTimeHandlesEdgeCases() {
        #expect(AVPlayerAudioEngine.clampedSeekTime(-10, duration: 120) == 0)
        #expect(AVPlayerAudioEngine.clampedSeekTime(.nan, duration: 120) == 0)
        #expect(AVPlayerAudioEngine.clampedSeekTime(.infinity, duration: 120) == 0)
        #expect(AVPlayerAudioEngine.clampedSeekTime(150, duration: 120) == 120)
        #expect(AVPlayerAudioEngine.clampedSeekTime(45, duration: 120) == 45)
        #expect(AVPlayerAudioEngine.clampedSeekTime(45, duration: nil) == 45)
        #expect(AVPlayerAudioEngine.clampedSeekTime(-5, duration: nil) == 0)
        #expect(AVPlayerAudioEngine.clampedSeekTime(45, duration: 0) == 45)
        #expect(AVPlayerAudioEngine.clampedSeekTime(45, duration: .nan) == 45)
    }

    @Test func avPlayerAudioEngineRejectsYouTubePrivateAndInsecureURLsAndEmitsIdleOnStop() async throws {
        let youTubeTrack = Track(
            id: "yt-1",
            title: "YouTube Track",
            artistName: "Artist",
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )
        let privateHostURL = try #require(URL(string: "https://192.168.1.25/a.mp3"))
        let privateHostTrack = Track(
            id: "remote-private-1",
            title: "Disallowed Private Host",
            artistName: "Artist",
            source: .directAudio(url: privateHostURL)
        )
        let localhostURL = try #require(URL(string: "https://localhost/a.mp3"))
        let localhostTrack = Track(
            id: "remote-localhost-1",
            title: "Disallowed Localhost",
            artistName: "Artist",
            source: .directAudio(url: localhostURL)
        )
        let insecureURL = try #require(URL(string: "http://example.com/a.mp3"))
        let insecureTrack = Track(
            id: "insecure-1",
            title: "Insecure",
            artistName: "Artist",
            source: .directAudio(url: insecureURL)
        )

        weak var weakEngine: AVPlayerAudioEngine?
        let stream: AsyncStream<PlaybackEngineEvent> = autoreleasepool {
            let engine = AVPlayerAudioEngine(notificationCenter: NotificationCenter())
            weakEngine = engine
            engine.load(youTubeTrack, autoPlay: true)
            engine.load(privateHostTrack, autoPlay: true)
            engine.load(localhostTrack, autoPlay: true)
            engine.load(insecureTrack, autoPlay: true)
            engine.stop()
            #expect(engine.currentTrackID == nil)
            return engine.events
        }

        #expect(weakEngine == nil)

        let received = await collectEvents(from: stream, maxCount: 5)
        #expect(received == [
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.failed(.invalidSource)),
            .stateChanged(.idle)
        ])
        if weakEngine == nil {
            let trailing = await collectEvents(from: stream, maxCount: 1)
            #expect(trailing.isEmpty)
        }
    }

    @Test func avPlayerAudioEngineReportsMediaUnavailableForMissingLocalFile() async throws {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("musivibe-missing-\(UUID().uuidString).m4a")
        let missingTrack = Track(
            id: "missing-local-1",
            title: "Missing File",
            artistName: "Local Audio",
            source: .directAudio(url: missingURL)
        )

        weak var weakEngine: AVPlayerAudioEngine?
        let stream: AsyncStream<PlaybackEngineEvent> = autoreleasepool {
            let engine = AVPlayerAudioEngine(notificationCenter: NotificationCenter())
            weakEngine = engine
            engine.load(missingTrack, autoPlay: true)
            engine.stop()
            return engine.events
        }

        #expect(weakEngine == nil)

        let received = await collectEvents(from: stream, maxCount: 2)
        #expect(received == [
            .stateChanged(.failed(.mediaUnavailable)),
            .stateChanged(.idle)
        ])
    }

    // MARK: - Helpers

    private func collectEvents(
        from stream: AsyncStream<PlaybackEngineEvent>,
        maxCount: Int
    ) async -> [PlaybackEngineEvent] {
        guard maxCount > 0 else { return [] }
        var received: [PlaybackEngineEvent] = []
        received.reserveCapacity(maxCount)
        for await event in stream {
            received.append(event)
            if received.count >= maxCount {
                break
            }
        }
        return received
    }
}
