import SwiftUI
import WebKit

/// Zero-destruction `UIViewRepresentable` host for the single persistent `WKWebView`
/// owned by `YouTubePlayerEngine`. Keeps playback uninterrupted across expand/collapse
/// transitions and tab navigation.
struct PersistentWebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
