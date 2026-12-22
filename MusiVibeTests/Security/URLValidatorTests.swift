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

    @Test func directAudioPublicHTTPSAcceptsPublicHTTPSAndLocalFilesWhileBlockingSSRF() throws {
        let validPublicStream = try URLValidator.validate(
            "https://cdn.example.org/music/track.mp3",
            policy: .directAudioPublicHTTPS
        )
        #expect(validPublicStream.host(percentEncoded: false) == "cdn.example.org")

        let validHLSStream = try URLValidator.validate(
            "https://radio.example.com:443/live/stream.m3u8",
            policy: .directAudioPublicHTTPS
        )
        #expect(validHLSStream.host(percentEncoded: false) == "radio.example.com")

        let localAudio = try URLValidator.validate(
            "file:///tmp/song.m4a",
            policy: .directAudioPublicHTTPS
        )
        #expect(localAudio.isFileURL)

        let blockedHosts = [
            "https://localhost/audio.mp3",
            "https://sub.localhost/audio.mp3",
            "https://speaker.local/audio.mp3",
            "https://service.internal/audio.mp3",
            "https://router.home.arpa/audio.mp3",
            "https://intranet/audio.mp3",
            "https://127.0.0.1/audio.mp3",
            "https://10.0.0.5/audio.mp3",
            "https://172.16.0.10/audio.mp3",
            "https://192.168.1.42/audio.mp3",
            "https://169.254.169.254/latest/meta-data",
            "https://100.64.0.1/audio.mp3",
            "https://0.0.0.0/audio.mp3",
            "https://0177.0.0.1/audio.mp3",
            "https://012.0.0.1/audio.mp3",
            "https://192.0250.0.1/audio.mp3",
            "https://172.037.0.1/audio.mp3",
            "https://0144.0100.0.1/audio.mp3",
            "https://0x7f.0x0.0x0.0x1/audio.mp3",
            "https://127.0x1/audio.mp3",
            "https://0x7f.0.0.0x1/audio.mp3",
            "https://0xa9.0xfe.0xa9.0xfe/latest/meta-data",
            "https://0xc0.0xa8.0x01.0x01/audio.mp3",
            "https://[::1]/audio.mp3",
            "https://[fe80::1]/audio.mp3",
            "https://example.com./audio.mp3"
        ]
        for urlString in blockedHosts {
            #expect(throws: SecurityError.self) {
                _ = try URLValidator.validate(urlString, policy: .directAudioPublicHTTPS)
            }
        }

        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://cdn.example.org/track.mp3", policy: .directAudioPublicHTTPS)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://user:pass@cdn.example.org/track.mp3", policy: .directAudioPublicHTTPS)
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate("https://cdn.example.org:8443/track.mp3", policy: .directAudioPublicHTTPS)
        }
    }

    @Test func localArtworkFilePolicyAcceptsOnlySandboxedImportedArtworkImages() throws {
        let validJPG = try URLValidator.validate(
            "file:///var/mobile/Library/Application%20Support/MusiVibe/ImportedArtwork/abc.jpg",
            policy: .localArtworkFile
        )
        #expect(validJPG.isFileURL)

        let validPNG = try URLValidator.validate(
            "file:///tmp/ImportedArtwork/cover.png",
            policy: .localArtworkFile
        )
        #expect(validPNG.pathExtension == "png")

        #expect(throws: SecurityError.insecureScheme("https")) {
            _ = try URLValidator.validate("https://i.ytimg.com/vi/abc/hqdefault.jpg", policy: .localArtworkFile)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/ImportedAudio/song.mp3", policy: .localArtworkFile)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/ImportedArtwork/script.html", policy: .localArtworkFile)
        }
        #expect(throws: SecurityError.invalidURL) {
            _ = try URLValidator.validate("file:///tmp/ImportedArtwork/../etc/passwd", policy: .localArtworkFile)
        }
    }

    @Test func publicHTTPSAPIPolicyAcceptsPublicHTTPSHostsAndRejectsLocalFilesAndSSRF() throws {
        let invidiousInstance = try URLValidator.validate(
            "https://invidious.f5.si/api/v1/trending?region=FR&type=Music",
            policy: .publicHTTPSAPI
        )
        #expect(invidiousInstance.host(percentEncoded: false) == "invidious.f5.si")

        let directoryURL = try URLValidator.validate(
            "https://api.invidious.io:443/instances.json",
            policy: .publicHTTPSAPI
        )
        #expect(directoryURL.host(percentEncoded: false) == "api.invidious.io")

        #expect(throws: SecurityError.insecureScheme("file")) {
            _ = try URLValidator.validate("file:///tmp/instances.json", policy: .publicHTTPSAPI)
        }
        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate("http://invidious.f5.si/api/v1/trending", policy: .publicHTTPSAPI)
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate("https://user:pass@invidious.f5.si/api/v1/trending", policy: .publicHTTPSAPI)
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate("https://invidious.f5.si:8443/api/v1/trending", policy: .publicHTTPSAPI)
        }

        let blockedURLs = [
            "https://localhost/api/v1/trending",
            "https://127.0.0.1/api/v1/trending",
            "https://10.0.0.1/api/v1/trending",
            "https://192.168.1.10/api/v1/trending",
            "https://169.254.169.254/latest/meta-data",
            "https://service.local/api/v1/trending",
            "https://[::1]/api/v1/trending"
        ]
        for urlString in blockedURLs {
            #expect(throws: SecurityError.self) {
                _ = try URLValidator.validate(urlString, policy: .publicHTTPSAPI)
            }
        }
    }

    @Test func resolvedYouTubeAudioStreamPolicyAcceptsOnlyHTTPSGoogleVideoSubdomains() throws {
        let validAdaptive = try URLValidator.validate(
            "https://rr1---sn-4g5e6ns7.googlevideo.com/videoplayback?itag=140&expire=1700021600",
            policy: .resolvedYouTubeAudioStream
        )
        #expect(validAdaptive.host(percentEncoded: false) == "rr1---sn-4g5e6ns7.googlevideo.com")

        let validExplicitPort = try URLValidator.validate(
            "https://RR2---SN.GOOGLEVIDEO.COM:443/videoplayback?itag=141",
            policy: .resolvedYouTubeAudioStream
        )
        #expect(validExplicitPort.host(percentEncoded: false)?.lowercased() == "rr2---sn.googlevideo.com")

        #expect(throws: SecurityError.insecureScheme("http")) {
            _ = try URLValidator.validate(
                "http://rr1---sn.googlevideo.com/videoplayback?itag=140",
                policy: .resolvedYouTubeAudioStream
            )
        }
        #expect(throws: SecurityError.insecureScheme("file")) {
            _ = try URLValidator.validate(
                "file:///tmp/track.m4a",
                policy: .resolvedYouTubeAudioStream
            )
        }
        #expect(throws: SecurityError.credentialsNotAllowed) {
            _ = try URLValidator.validate(
                "https://user:pass@rr1---sn.googlevideo.com/videoplayback?itag=140",
                policy: .resolvedYouTubeAudioStream
            )
        }
        #expect(throws: SecurityError.disallowedPort(8443)) {
            _ = try URLValidator.validate(
                "https://rr1---sn.googlevideo.com:8443/videoplayback?itag=140",
                policy: .resolvedYouTubeAudioStream
            )
        }

        let blockedHosts = [
            "https://googlevideo.com/videoplayback?itag=140",
            "https://evilgooglevideo.com/videoplayback?itag=140",
            "https://rr1---sn.googlevideo.com.evil.com/videoplayback?itag=140",
            "https://cdn.example.org/music/track.m4a",
            "https://localhost/videoplayback",
            "https://127.0.0.1/videoplayback",
            "https://192.168.1.20/videoplayback",
            "https://[::1]/videoplayback",
            "https://rr1%2egooglevideo.com/videoplayback"
        ]
        for urlString in blockedHosts {
            #expect(throws: SecurityError.self) {
                _ = try URLValidator.validate(urlString, policy: .resolvedYouTubeAudioStream)
            }
        }
    }
}
