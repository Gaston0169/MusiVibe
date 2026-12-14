import Foundation
import Testing
@testable import MusiVibe

@Suite("URLValidatorTests")
struct URLValidatorTests {
    @Test func apiPolicyAcceptsValidGoogleAPIsAndRejectsInsecureOrSpoofedURLs() throws {
        let validURL = try URLValidator.validate(
            "https://www.googleapis.com/youtube/v3/videos?part=snippet",
            policy: .api
        )
        #expect(validURL.host(percentEncoded: false) == "www.googleapis.com")

        let uppercaseURL = try URLValidator.validate(
            "https://WWW.GOOGLEAPIS.COM/youtube/v3/search?q=daft",
            policy: .api
        )
        #expect(uppercaseURL.host(percentEncoded: false)?.lowercased() == "www.googleapis.com")

        let explicitPortURL = try URLValidator.validate(
            "https://www.googleapis.com:443/youtube/v3/videos",
            policy: .api
        )
        #expect(explicitPortURL.port == 443)

        let directURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/channels"))
        #expect(try URLValidator.validate(directURL, policy: .api) == directURL)

        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.insecureScheme(nil)) {
            _ = try URLValidator.validate("www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.disallowedHost("www.googleapis.com.evil.com")) {
            _ = try URLValidator.validate("https://www.googleapis.com.evil.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.disallowedHost("www.googleapis.com.")) {
            _ = try URLValidator.validate("https://www.googleapis.com./youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://evil@www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://user:secret@www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://@www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate("https://www.googleapis.com:8443/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.disallowedPort(0)) {
            _ = try URLValidator.validate("https://www.googleapis.com:0/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate(" https://www.googleapis.com/youtube/v3/videos", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("https://www.googleapis.com/youtube/v3/videos with space", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("https://www.googleapis.com/youtube/v3/videos\n", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("https://www.googleapis.com/youtube/v3/videos\u{0000}", policy: .api)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("https:///youtube/v3/videos", policy: .api)
        }
    }

    @Test func mediaImagePolicyAcceptsAllowlistedHostsAndRejectsOthers() throws {
        let allowedHosts = [
            "i.ytimg.com",
            "i1.ytimg.com",
            "i2.ytimg.com",
            "i3.ytimg.com",
            "i4.ytimg.com",
            "i5.ytimg.com",
            "i6.ytimg.com",
            "i7.ytimg.com",
            "i8.ytimg.com",
            "i9.ytimg.com",
            "img.youtube.com",
            "yt3.ggpht.com",
            "yt3.googleusercontent.com",
            "lh3.googleusercontent.com"
        ]

        for host in allowedHosts {
            let validated = try URLValidator.validate("https://\(host)/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
            #expect(validated.host(percentEncoded: false)?.lowercased() == host)
        }

        let uppercaseValidated = try URLValidator.validate(
            "https://I.YTIMG.COM/vi/dQw4w9WgXcQ/hqdefault.jpg",
            policy: .mediaImage
        )
        #expect(uppercaseValidated.host(percentEncoded: false)?.lowercased() == "i.ytimg.com")

        #expect(throws: SecurityError.disallowedHost("i10.ytimg.com")) {
            _ = try URLValidator.validate("https://i10.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("evil-ytimg.com")) {
            _ = try URLValidator.validate("https://evil-ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
        }
    }

    @Test func webTopLevelPolicyAcceptsYouTubeAndRejectsUnsafeSchemesOrHosts() throws {
        let watchURL = try URLValidator.validate("https://www.youtube.com/watch?v=dQw4w9WgXcQ", policy: .webTopLevel)
        #expect(watchURL.host(percentEncoded: false) == "www.youtube.com")

        let noCookieURL = try URLValidator.validate(
            "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
            policy: .webTopLevel
        )
        #expect(noCookieURL.host(percentEncoded: false) == "www.youtube-nocookie.com")

        #expect(throws: SecurityError.insecureScheme("javascript")) {
            _ = try URLValidator.validate("javascript:alert(1)", policy: .webTopLevel)
        }
        #expect(throws: SecurityError.insecureScheme("file")) {
            _ = try URLValidator.validate("file:///etc/passwd", policy: .webTopLevel)
        }
        #expect(throws: SecurityError.disallowedHost("evil.com")) {
            _ = try URLValidator.validate("https://evil.com/phish", policy: .webTopLevel)
        }
        #expect(throws: SecurityError.disallowedHost("www.googleapis.com")) {
            _ = try URLValidator.validate("https://www.googleapis.com/youtube/v3/videos", policy: .webTopLevel)
        }
    }

    @Test func directAudioPolicyHandlesLocalFilesTraversalAndRemoteAllowlist() throws {
        let localFileURL = try URLValidator.validate("file:///tmp/preview.m4a", policy: .directAudio())
        #expect(localFileURL.isFileURL)
        #expect(localFileURL.path(percentEncoded: false) == "/tmp/preview.m4a")

        let localhostFileURL = try URLValidator.validate("file://localhost/tmp/preview.m4a", policy: .directAudio())
        #expect(localhostFileURL.path(percentEncoded: false) == "/tmp/preview.m4a")

        let dottedFilenameURL = try URLValidator.validate("file:///tmp/my..preview.m4a", policy: .directAudio())
        #expect(dottedFilenameURL.path(percentEncoded: false) == "/tmp/my..preview.m4a")

        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/../etc/passwd", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/%2e%2e/etc/passwd", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/%2e%2e%2fetc/passwd", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/..%00/etc/passwd", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/audio%00.m4a", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file://localhost", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:relative.m4a", policy: .directAudio())
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///", policy: .directAudio())
        }
        #expect(throws: SecurityError.disallowedPort(8080)) {
            _ = try URLValidator.validate("file://localhost:8080/tmp/preview.m4a", policy: .directAudio())
        }
        #expect(throws: SecurityError.disallowedHost("evil.com")) {
            _ = try URLValidator.validate("file://evil.com/tmp/preview.m4a", policy: .directAudio())
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("file://user@localhost/tmp/preview.m4a", policy: .directAudio())
        }

        let remotePolicy = URLValidationPolicy.directAudio(allowedRemoteHosts: ["Audio.CDN.Example"])
        let remoteURL = try URLValidator.validate("https://audio.cdn.example/tracks/sample.m4a", policy: remotePolicy)
        #expect(remoteURL.host(percentEncoded: false) == "audio.cdn.example")

        let uppercaseRemoteURL = try URLValidator.validate(
            "https://AUDIO.CDN.EXAMPLE/tracks/sample.m4a",
            policy: remotePolicy
        )
        #expect(uppercaseRemoteURL.host(percentEncoded: false)?.lowercased() == "audio.cdn.example")

        #expect(throws: SecurityError.disallowedHost("unlisted.example.com")) {
            _ = try URLValidator.validate("https://unlisted.example.com/tracks/sample.m4a", policy: remotePolicy)
        }
        #expect(throws: SecurityError.disallowedHost("audio.cdn.example")) {
            _ = try URLValidator.validate("https://audio.cdn.example/tracks/sample.m4a", policy: .directAudio())
        }
        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://audio.cdn.example/tracks/sample.m4a", policy: remotePolicy)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://user@audio.cdn.example/tracks/sample.m4a", policy: remotePolicy)
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate("https://audio.cdn.example:8443/tracks/sample.m4a", policy: remotePolicy)
        }
    }

    @Test func rejectsPercentEncodedHTTPSHostnamesWhileAllowingUppercaseAllowlistedHosts() throws {
        let uppercaseURL = try URLValidator.validate(
            "https://WWW.GOOGLEAPIS.COM/youtube/v3/search",
            policy: .api
        )
        #expect(uppercaseURL.host(percentEncoded: false)?.lowercased() == "www.googleapis.com")

        #expect {
            _ = try URLValidator.validate("https://www%2egoogleapis%2ecom/youtube/v3/videos", policy: .api)
        } throws: { error in
            guard let securityError = error as? SecurityError,
                  case .disallowedHost(let host) = securityError else {
                return false
            }
            return host.contains("%")
        }

        #expect {
            _ = try URLValidator.validate("https://%77%77%77.googleapis.com/youtube/v3/videos", policy: .api)
        } throws: { error in
            guard let securityError = error as? SecurityError,
                  case .disallowedHost(let host) = securityError else {
                return false
            }
            return host.contains("%")
        }
    }

    @Test func audiusAPIAndMediaImagePoliciesAllowTrustedAudiusHostsAndRejectSpoofedHosts() throws {
        let audiusAPIURL = try URLValidator.validate(
            "https://api.audius.co/v1/tracks/trending?app_name=MusiVibe",
            policy: .api
        )
        #expect(audiusAPIURL.host(percentEncoded: false) == "api.audius.co")

        let uppercaseAPIURL = try URLValidator.validate(
            "https://API.AUDIUS.CO:443/v1/tracks/search?query=lofi&app_name=MusiVibe",
            policy: .api
        )
        #expect(uppercaseAPIURL.host(percentEncoded: false)?.lowercased() == "api.audius.co")

        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://api.audius.co/v1/tracks/trending", policy: .api)
        }
        #expect(throws: SecurityError.disallowedHost("creatornode.audius.co")) {
            _ = try URLValidator.validate("https://creatornode.audius.co/v1/tracks/trending", policy: .api)
        }
        #expect(throws: SecurityError.disallowedHost("evil-audius.co")) {
            _ = try URLValidator.validate("https://evil-audius.co/v1/tracks/trending", policy: .api)
        }
        #expect(throws: SecurityError.disallowedHost("api.audius.co.evil.com")) {
            _ = try URLValidator.validate("https://api.audius.co.evil.com/v1/tracks/trending", policy: .api)
        }

        let audiusRootImage = try URLValidator.validate(
            "https://api.audius.co/artwork/480x480.jpg",
            policy: .mediaImage
        )
        #expect(audiusRootImage.host(percentEncoded: false) == "api.audius.co")

        let creatorNodeImage = try URLValidator.validate(
            "https://creatornode.audius.co/content/QmHash/480x480.jpg",
            policy: .mediaImage
        )
        #expect(creatorNodeImage.host(percentEncoded: false) == "creatornode.audius.co")

        let uppercaseCreatorNodeImage = try URLValidator.validate(
            "https://CREATORNODE2.AUDIUS.CO/content/QmHash/1000x1000.jpg",
            policy: .mediaImage
        )
        #expect(uppercaseCreatorNodeImage.host(percentEncoded: false)?.lowercased() == "creatornode2.audius.co")

        #expect(throws: SecurityError.disallowedHost("evil-audius.co")) {
            _ = try URLValidator.validate("https://evil-audius.co/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("audius.co")) {
            _ = try URLValidator.validate("https://audius.co/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost(".audius.co")) {
            _ = try URLValidator.validate("https://.audius.co/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("sub..audius.co")) {
            _ = try URLValidator.validate("https://sub..audius.co/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("creatornode.audius.co.evil.com")) {
            _ = try URLValidator.validate("https://creatornode.audius.co.evil.com/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://creatornode.audius.co/480x480.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("i10.ytimg.com")) {
            _ = try URLValidator.validate("https://i10.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
        }
        #expect(throws: SecurityError.disallowedHost("evil-ytimg.com")) {
            _ = try URLValidator.validate("https://evil-ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", policy: .mediaImage)
        }
    }

    @Test func trustedDirectAudioPolicyAllowsAudiusStreamsAndLocalFilesWhileKeepingDefaultStrict() throws {
        #expect(URLValidator.defaultDirectAudioHosts == ["api.audius.co"])

        let streamURL = try URLValidator.validate(
            "https://api.audius.co/v1/tracks/abc/stream?app_name=MusiVibe",
            policy: URLValidator.trustedDirectAudioPolicy
        )
        #expect(streamURL.host(percentEncoded: false) == "api.audius.co")

        let localFileURL = try URLValidator.validate(
            "file:///tmp/imported-track.m4a",
            policy: URLValidator.trustedDirectAudioPolicy
        )
        #expect(localFileURL.isFileURL)

        #expect(throws: SecurityError.disallowedHost("evil.example.com")) {
            _ = try URLValidator.validate(
                "https://evil.example.com/stream.mp3",
                policy: URLValidator.trustedDirectAudioPolicy
            )
        }
        #expect(throws: SecurityError.disallowedHost("creatornode.audius.co")) {
            _ = try URLValidator.validate(
                "https://creatornode.audius.co/v1/tracks/abc/stream",
                policy: URLValidator.trustedDirectAudioPolicy
            )
        }
        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate(
                "http://api.audius.co/v1/tracks/abc/stream?app_name=MusiVibe",
                policy: URLValidator.trustedDirectAudioPolicy
            )
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate(
                "https://user@api.audius.co/v1/tracks/abc/stream?app_name=MusiVibe",
                policy: URLValidator.trustedDirectAudioPolicy
            )
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate(
                "https://api.audius.co:8443/v1/tracks/abc/stream?app_name=MusiVibe",
                policy: URLValidator.trustedDirectAudioPolicy
            )
        }

        // Default `.directAudio()` keeps `allowedRemoteHosts == []` and rejects remote hosts.
        #expect(throws: SecurityError.disallowedHost("api.audius.co")) {
            _ = try URLValidator.validate(
                "https://api.audius.co/v1/tracks/abc/stream?app_name=MusiVibe",
                policy: .directAudio()
            )
        }
    }
}
