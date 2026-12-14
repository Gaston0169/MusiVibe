import CoreFoundation
import Foundation
import UIKit
import WebKit

/// Strict validator for YouTube video identifiers and fallback watch URLs.
enum YouTubeVideoIDValidator: Sendable {
    static let maxLength = 64

    /// Trims whitespace/newlines and validates that every scalar is ASCII `[A-Za-z0-9_-]` with length `1...64`.
    static func sanitize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let scalarCount = trimmed.unicodeScalars.count
        guard scalarCount >= 1, scalarCount <= maxLength else {
            return nil
        }
        for scalar in trimmed.unicodeScalars {
            let value = scalar.value
            let isUpper = value >= 0x41 && value <= 0x5A
            let isLower = value >= 0x61 && value <= 0x7A
            let isDigit = value >= 0x30 && value <= 0x39
            let isDashOrUnderscore = value == 0x2D || value == 0x5F
            guard isUpper || isLower || isDigit || isDashOrUnderscore else {
                return nil
            }
        }
        return trimmed
    }

    /// Builds a validated `https://www.youtube.com/watch?v=<id>` fallback URL.
    static func watchURL(for videoID: String) -> URL? {
        guard let sanitized = sanitize(videoID) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/watch"
        components.queryItems = [URLQueryItem(name: "v", value: sanitized)]
        guard let url = components.url else {
            return nil
        }
        return try? URLValidator.validate(url, policy: .webTopLevel)
    }
}

/// Pure, testable bridge helpers for the embedded YouTube IFrame Player HTML and JS messages.
enum YouTubePlayerBridge: Sendable {
    static let messageHandlerName = "musivibePlayer"
    static let defaultOrigin = "https://www.youtube-nocookie.com"

    /// Maps YouTube IFrame Player API error codes to typed `PlaybackError` values.
    static func mapIFrameErrorCode(_ code: Int, videoID: String) -> PlaybackError {
        switch code {
        case 101, 150:
            return .notEmbeddable(videoID: videoID)
        case 100:
            return .mediaUnavailable
        case 2:
            return .invalidSource
        case 5:
            return .playbackFailed("HTML5 player error")
        default:
            return .playbackFailed("YouTube player error \(code)")
        }
    }

    /// Returns `true` only for HTTPS top-level YouTube URLs permitted by `URLValidator(.webTopLevel)`.
    static func isAllowedTopLevelNavigation(_ url: URL) -> Bool {
        (try? URLValidator.validate(url, policy: .webTopLevel)) != nil
    }

    /// Detects the `"ready"` handshake message posted when `YT.Player` finishes initializing.
    static func isReadyMessage(_ body: Any) -> Bool {
        guard let dict = body as? [String: Any],
              let type = dict["type"] as? String else {
            return false
        }
        return type == "ready"
    }

    /// Parses a `WKScriptMessage.body` dictionary into a normalized `PlaybackEngineEvent`.
    static func parseMessage(_ body: Any, currentVideoID: String?) -> PlaybackEngineEvent? {
        guard let dict = body as? [String: Any],
              let type = dict["type"] as? String else {
            return nil
        }

        switch type {
        case "ready":
            return nil

        case "stateChange":
            guard let state = intValue(from: dict["state"]) else {
                return nil
            }
            switch state {
            case 0:
                return .trackEnded
            case 1:
                return .stateChanged(.playing)
            case 2:
                return .stateChanged(.paused)
            case 3:
                return .stateChanged(.loading)
            case -1, 5:
                return nil
            default:
                return nil
            }

        case "progress":
            guard let currentTime = doubleValue(from: dict["currentTime"]),
                  currentTime >= 0 else {
                return nil
            }
            let duration: TimeInterval?
            if let parsedDuration = doubleValue(from: dict["duration"]), parsedDuration > 0 {
                duration = parsedDuration
            } else {
                duration = nil
            }
            return .progress(currentTime: currentTime, duration: duration)

        case "error":
            guard let code = intValue(from: dict["code"]) else {
                return nil
            }
            let mapped = mapIFrameErrorCode(code, videoID: currentVideoID ?? "")
            return .stateChanged(.failed(mapped))

        case "pipChange":
            guard let active = boolValue(from: dict["active"]) else {
                return nil
            }
            return .pictureInPictureChanged(active)

        default:
            return nil
        }
    }

    /// Minimal, CSP-hardened HTML5 host page bootstrapping the official YouTube IFrame Player API.
    static func bootstrapHTML(origin: String = defaultOrigin) -> String {
        let safeOrigin: String
        if let validated = try? URLValidator.validate(origin, policy: .webTopLevel),
           let scheme = validated.scheme,
           let host = validated.host {
            safeOrigin = "\(scheme.lowercased())://\(host.lowercased())"
        } else {
            safeOrigin = defaultOrigin
        }

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' https://www.youtube.com https://s.ytimg.com https://*.ytimg.com; frame-src https://www.youtube.com https://www.youtube-nocookie.com; child-src https://www.youtube.com https://www.youtube-nocookie.com; style-src 'unsafe-inline'; img-src https://*.ytimg.com https://*.ggpht.com https://*.googleusercontent.com data:; media-src https://*.googlevideo.com blob: data:; connect-src https://www.youtube.com https://www.youtube-nocookie.com https://*.googlevideo.com;">
        <style>
        html, body, #player, #player iframe {
          width: 100%;
          height: 100%;
          margin: 0;
          padding: 0;
          overflow: hidden;
          background: #000;
          pointer-events: none;
          -webkit-user-select: none;
          user-select: none;
          -webkit-touch-callout: none;
        }
        </style>
        </head>
        <body>
        <div id="player"></div>
        <script>
        (function() {
          var player = null;
          var progressTimer = null;

          function post(payload) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(messageHandlerName)) {
                window.webkit.messageHandlers.\(messageHandlerName).postMessage(payload);
              }
            } catch (_) {}
          }

          function stopProgressTimer() {
            if (progressTimer !== null) {
              clearInterval(progressTimer);
              progressTimer = null;
            }
          }

          function emitProgress() {
            if (!player || typeof player.getCurrentTime !== 'function') {
              return;
            }
            var currentTime = Number(player.getCurrentTime());
            var duration = typeof player.getDuration === 'function' ? Number(player.getDuration()) : 0;
            if (Number.isFinite(currentTime) && currentTime >= 0) {
              var payload = { type: 'progress', currentTime: currentTime };
              if (Number.isFinite(duration) && duration > 0) {
                payload.duration = duration;
              }
              post(payload);
            }
          }

          function startProgressTimer() {
            stopProgressTimer();
            progressTimer = setInterval(emitProgress, 500);
          }

          document.addEventListener('enterpictureinpicture', function() {
            post({ type: 'pipChange', active: true });
          }, true);

          document.addEventListener('leavepictureinpicture', function() {
            post({ type: 'pipChange', active: false });
          }, true);

          window.onYouTubeIframeAPIReady = function() {
            player = new YT.Player('player', {
              width: '100%',
              height: '100%',
              host: '\(defaultOrigin)',
              playerVars: {
                playsinline: 1,
                controls: 0,
                disablekb: 1,
                iv_load_policy: 3,
                enablejsapi: 1,
                rel: 0,
                fs: 0,
                modestbranding: 1,
                origin: '\(safeOrigin)'
              },
              events: {
                onReady: function() {
                  post({ type: 'ready' });
                },
                onStateChange: function(event) {
                  var state = event && typeof event.data === 'number' ? event.data : null;
                  if (state === 1) {
                    startProgressTimer();
                  } else {
                    stopProgressTimer();
                  }
                  if (state !== null) {
                    post({ type: 'stateChange', state: state });
                  }
                },
                onError: function(event) {
                  stopProgressTimer();
                  var code = event && typeof event.data === 'number' ? event.data : -1;
                  post({ type: 'error', code: code });
                }
              }
            });
          };

          window.musivibeLoad = function(videoId, autoPlay) {
            stopProgressTimer();
            if (!player) { return; }
            if (autoPlay && typeof player.loadVideoById === 'function') {
              player.loadVideoById(videoId);
            } else if (typeof player.cueVideoById === 'function') {
              player.cueVideoById(videoId);
            }
          };

          window.musivibePlay = function() {
            if (player && typeof player.playVideo === 'function') {
              player.playVideo();
            }
          };

          window.musivibePause = function() {
            stopProgressTimer();
            if (player && typeof player.pauseVideo === 'function') {
              player.pauseVideo();
            }
          };

          window.musivibeSeek = function(seconds) {
            if (player && typeof player.seekTo === 'function' && Number.isFinite(seconds)) {
              player.seekTo(Math.max(0, seconds), true);
            }
          };

          window.musivibeStop = function() {
            stopProgressTimer();
            if (player && typeof player.stopVideo === 'function') {
              player.stopVideo();
            }
          };

          window.musivibeSyncState = function() {
            if (!player || typeof player.getPlayerState !== 'function') {
              return;
            }
            var state = Number(player.getPlayerState());
            if (Number.isFinite(state)) {
              if (state === 1) {
                startProgressTimer();
              } else {
                stopProgressTimer();
              }
              post({ type: 'stateChange', state: state });
            }
            emitProgress();
          };

          var tag = document.createElement('script');
          tag.src = 'https://www.youtube.com/iframe_api';
          document.head.appendChild(tag);
        })();
        </script>
        </body>
        </html>
        """
    }

    // MARK: - Darwin-Safe Value Extractors

    private static func isBoolean(_ raw: Any) -> Bool {
        if type(of: raw) == Bool.self {
            return true
        }
        if let number = raw as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID()
        }
        return false
    }

    private static func boolValue(from raw: Any?) -> Bool? {
        guard let raw else { return nil }
        if type(of: raw) == Bool.self, let value = raw as? Bool {
            return value
        }
        if let number = raw as? NSNumber,
           CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        return nil
    }

    private static func intValue(from raw: Any?) -> Int? {
        guard let raw, !isBoolean(raw) else { return nil }
        if let number = raw as? NSNumber {
            return Int(exactly: number)
        }
        if let value = raw as? Int {
            return value
        }
        return nil
    }

    private static func doubleValue(from raw: Any?) -> Double? {
        guard let raw, !isBoolean(raw) else { return nil }
        if let value = raw as? Double {
            return value.isFinite ? value : nil
        }
        if let value = raw as? Int {
            return Double(value)
        }
        if let number = raw as? NSNumber {
            let value = number.doubleValue
            return value.isFinite ? value : nil
        }
        return nil
    }
}

/// Weak-owning proxy breaking the `WKUserContentController` strong reference cycle.
@MainActor
private final class YouTubeWebViewDelegateProxy: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    weak var owner: YouTubePlayerEngine?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        owner?.handleBridgeMessage(message.body)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let targetFrame = navigationAction.targetFrame else {
            return .cancel
        }
        guard targetFrame.isMainFrame else {
            return .allow
        }
        guard let url = navigationAction.request.url else {
            return .cancel
        }
        if url.absoluteString == "about:blank" {
            return .allow
        }
        return YouTubePlayerBridge.isAllowedTopLevelNavigation(url) ? .allow : .cancel
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }
}

/// Persistent single-`WKWebView` YouTube IFrame API playback engine.
@MainActor
final class YouTubePlayerEngine: PlaybackEngine {
    let webView: WKWebView
    let events: AsyncStream<PlaybackEngineEvent>

    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation
    private let delegateProxy: YouTubeWebViewDelegateProxy

    private var isBootstrapLoaded = false
    private var isPlayerReady = false
    private(set) var currentVideoID: String?
    private var pendingLoad: (videoID: String, autoPlay: Bool)?

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
        let proxy = YouTubeWebViewDelegateProxy()

        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(proxy, name: YouTubePlayerBridge.messageHandlerName)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = proxy
        webView.uiDelegate = proxy
        webView.isOpaque = true
        webView.backgroundColor = .black
        webView.isUserInteractionEnabled = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false

        self.webView = webView
        self.events = stream
        self.continuation = continuation
        self.delegateProxy = proxy

        proxy.owner = self
    }

    deinit {
        continuation.finish()
    }

    func load(_ track: Track, autoPlay: Bool) {
        guard case .youTube(let rawVideoID) = track.source,
              let videoID = YouTubeVideoIDValidator.sanitize(rawVideoID) else {
            pendingLoad = nil
            currentVideoID = nil
            if isPlayerReady {
                evaluateJavaScript("window.musivibeStop();")
            }
            continuation.yield(.stateChanged(.failed(.invalidSource)))
            return
        }

        currentVideoID = videoID
        continuation.yield(.stateChanged(.loading))

        if !isBootstrapLoaded {
            isBootstrapLoaded = true
            pendingLoad = (videoID: videoID, autoPlay: autoPlay)
            let html = YouTubePlayerBridge.bootstrapHTML()
            let baseURL = URL(string: YouTubePlayerBridge.defaultOrigin)
            webView.loadHTMLString(html, baseURL: baseURL)
            return
        }

        guard isPlayerReady else {
            pendingLoad = (videoID: videoID, autoPlay: autoPlay)
            return
        }

        pendingLoad = nil
        dispatchLoad(videoID: videoID, autoPlay: autoPlay)
    }

    func play() {
        guard isPlayerReady else {
            if let pending = pendingLoad {
                pendingLoad = (videoID: pending.videoID, autoPlay: true)
            }
            return
        }
        evaluateJavaScript("window.musivibePlay();")
    }

    func pause() {
        if let pending = pendingLoad {
            pendingLoad = (videoID: pending.videoID, autoPlay: false)
        }
        guard isPlayerReady else { return }
        evaluateJavaScript("window.musivibePause();")
    }

    func seek(to time: TimeInterval) {
        guard isPlayerReady, time.isFinite else { return }
        let clamped = max(0, time)
        evaluateJavaScript("window.musivibeSeek(\(clamped));")
    }

    func stop() {
        pendingLoad = nil
        currentVideoID = nil
        if isPlayerReady {
            evaluateJavaScript("window.musivibeStop();")
        }
        continuation.yield(.stateChanged(.idle))
    }

    /// Queries the underlying IFrame player state so UI and Lock Screen reconcile after background transitions.
    func syncPlaybackState() {
        guard isPlayerReady, currentVideoID != nil else { return }
        evaluateJavaScript("window.musivibeSyncState();")
    }

    func handleBridgeMessage(_ body: Any) {
        if YouTubePlayerBridge.isReadyMessage(body) {
            isPlayerReady = true
            if let pending = pendingLoad {
                pendingLoad = nil
                dispatchLoad(videoID: pending.videoID, autoPlay: pending.autoPlay)
            }
            return
        }

        if let event = YouTubePlayerBridge.parseMessage(body, currentVideoID: currentVideoID) {
            continuation.yield(event)
        }
    }

    // MARK: - Private Helpers

    private func dispatchLoad(videoID: String, autoPlay: Bool) {
        let autoPlayLiteral = autoPlay ? "true" : "false"
        evaluateJavaScript("window.musivibeLoad('\(videoID)', \(autoPlayLiteral));")
    }

    private func evaluateJavaScript(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }
}
