import Foundation
import Testing
@testable import MusiVibe

@Suite("DomainModelsTests")
struct DomainModelsTests {
    @Test func trackCodableRoundTripAndDurationFormatting() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let artworkURL = try #require(URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"))
        let youTubeTrack = Track(
            id: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up",
            artistName: "Rick Astley",
            artistChannelID: "UCuAXFkgsw1L7xaCfnd5JJOw",
            artworkURL: artworkURL,
            durationSeconds: 213,
            isEmbeddable: true,
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )

        let youTubeData = try encoder.encode(youTubeTrack)
        let decodedYouTube = try decoder.decode(Track.self, from: youTubeData)
        #expect(decodedYouTube == youTubeTrack)
        #expect(youTubeTrack.formattedDuration == "3:33")

        let audioURL = try #require(URL(string: "file:///tmp/sample.m4a"))
        let directTrack = Track(
            id: "local-1",
            title: "Demo Audio",
            artistName: "MusiVibe",
            isEmbeddable: false,
            source: .directAudio(url: audioURL)
        )

        let directData = try encoder.encode(directTrack)
        let decodedDirect = try decoder.decode(Track.self, from: directData)
        #expect(decodedDirect == directTrack)
        #expect(decodedDirect.artistChannelID == nil)
        #expect(decodedDirect.artworkURL == nil)
        #expect(decodedDirect.durationSeconds == nil)
        #expect(decodedDirect.isEmbeddable == false)
    }

    @Test func trackDurationFormattingHandlesHoursZeroNegativeAndNonFinite() {
        func makeTrack(duration: TimeInterval?) -> Track {
            Track(
                id: "track",
                title: "Test",
                artistName: "Artist",
                durationSeconds: duration,
                source: .youTube(videoID: "abc")
            )
        }

        #expect(makeTrack(duration: 3665).formattedDuration == "1:01:05")
        #expect(makeTrack(duration: 0).formattedDuration == "0:00")
        #expect(makeTrack(duration: 59).formattedDuration == "0:59")
        #expect(makeTrack(duration: 60).formattedDuration == "1:00")
        #expect(makeTrack(duration: 213.9).formattedDuration == "3:33")
        #expect(makeTrack(duration: nil).formattedDuration == nil)
        #expect(makeTrack(duration: -5).formattedDuration == nil)
        #expect(makeTrack(duration: .nan).formattedDuration == nil)
        #expect(makeTrack(duration: .infinity).formattedDuration == nil)
        #expect(makeTrack(duration: -.infinity).formattedDuration == nil)
    }

    @Test func artistAndMusicPlaylistCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let avatarURL = try #require(URL(string: "https://yt3.googleusercontent.com/avatar.jpg"))
        let bannerURL = try #require(URL(string: "https://yt3.googleusercontent.com/banner.jpg"))
        let fullArtist = Artist(
            id: "UC123",
            name: "Daft Punk",
            description: "French electronic duo",
            avatarURL: avatarURL,
            bannerURL: bannerURL,
            subscriberCount: 4_200_000,
            uploadsPlaylistID: "UU123"
        )
        let minimalArtist = Artist(id: "UC456", name: "Minimal Artist")

        let decodedFullArtist = try decoder.decode(Artist.self, from: try encoder.encode(fullArtist))
        let decodedMinimalArtist = try decoder.decode(Artist.self, from: try encoder.encode(minimalArtist))
        #expect(decodedFullArtist == fullArtist)
        #expect(decodedMinimalArtist == minimalArtist)
        #expect(decodedMinimalArtist.description == "")
        #expect(decodedMinimalArtist.avatarURL == nil)
        #expect(decodedMinimalArtist.bannerURL == nil)
        #expect(decodedMinimalArtist.subscriberCount == nil)
        #expect(decodedMinimalArtist.uploadsPlaylistID == nil)

        let playlistArtworkURL = try #require(URL(string: "https://i.ytimg.com/vi/xyz/hqdefault.jpg"))
        let youTubePlaylist = MusicPlaylist(
            id: "PL123",
            title: "Night Drive",
            subtitle: "Synthwave selection",
            artworkURL: playlistArtworkURL,
            trackCount: 24,
            origin: .youTube(playlistID: "PL123")
        )
        let localID = UUID()
        let localPlaylist = MusicPlaylist(
            id: localID.uuidString,
            title: "Favoris",
            origin: .local(uuid: localID)
        )

        let decodedYTPlaylist = try decoder.decode(MusicPlaylist.self, from: try encoder.encode(youTubePlaylist))
        let decodedLocalPlaylist = try decoder.decode(MusicPlaylist.self, from: try encoder.encode(localPlaylist))
        #expect(decodedYTPlaylist == youTubePlaylist)
        #expect(decodedLocalPlaylist == localPlaylist)
        #expect(decodedLocalPlaylist.subtitle == nil)
        #expect(decodedLocalPlaylist.artworkURL == nil)
        #expect(decodedLocalPlaylist.trackCount == 0)
    }

    @Test func artworkPaletteWCAGContrastMathMatchesSpecification() throws {
        let white = RGBColor(red: 1, green: 1, blue: 1)
        let black = RGBColor(red: 0, green: 0, blue: 0)
        let accentLight = RGBColor(red: 200.0 / 255.0, green: 30.0 / 255.0, blue: 74.0 / 255.0)

        #expect(abs(white.contrastRatio(against: black) - 21.0) < 0.01)

        let accentWhiteContrast = accentLight.contrastRatio(against: white)
        #expect(accentWhiteContrast >= 5.5)
        #expect(abs(accentWhiteContrast - 5.61) < 0.01)

        let clamped = RGBColor(red: -0.5, green: 1.5, blue: .nan)
        #expect(clamped.red == 0.0)
        #expect(clamped.green == 1.0)
        #expect(clamped.blue == 0.0)

        let defaultDark = ArtworkPalette.defaultDark
        #expect(defaultDark.isLightBackground == false)
        #expect(white.contrastRatio(against: defaultDark.primary) >= 15.0)

        let clampedLowPalette = ArtworkPalette(
            primary: black,
            secondary: black,
            accent: accentLight,
            isLightBackground: false,
            recommendedScrimOpacity: -0.25
        )
        let clampedHighPalette = ArtworkPalette(
            primary: white,
            secondary: white,
            accent: accentLight,
            isLightBackground: true,
            recommendedScrimOpacity: 1.75
        )
        let nanScrimPalette = ArtworkPalette(
            primary: black,
            secondary: black,
            accent: accentLight,
            isLightBackground: false,
            recommendedScrimOpacity: .nan
        )
        #expect(clampedLowPalette.recommendedScrimOpacity == 0.0)
        #expect(clampedHighPalette.recommendedScrimOpacity == 1.0)
        #expect(nanScrimPalette.recommendedScrimOpacity == 0.0)

        let decodedPalette = try JSONDecoder().decode(
            ArtworkPalette.self,
            from: try JSONEncoder().encode(defaultDark)
        )
        #expect(decodedPalette == defaultDark)
    }

    @Test func decodingOutOfRangeRGBColorAndArtworkPaletteClampsValues() throws {
        let decoder = JSONDecoder()

        let rgbJSON = Data(#"{"red": -0.5, "green": 1.5, "blue": 0.5}"#.utf8)
        let decodedRGB = try decoder.decode(RGBColor.self, from: rgbJSON)
        #expect(decodedRGB.red == 0.0)
        #expect(decodedRGB.green == 1.0)
        #expect(decodedRGB.blue == 0.5)
        #expect(decodedRGB.relativeLuminance >= 0.0)
        #expect(decodedRGB.relativeLuminance <= 1.0)

        let lowScrimPaletteJSON = Data(#"""
            {
              "primary": { "red": -0.5, "green": 1.5, "blue": 0.5 },
              "secondary": { "red": 2.0, "green": -1.0, "blue": 0.25 },
              "accent": { "red": 1.2, "green": -0.1, "blue": 0.8 },
              "isLightBackground": false,
              "recommendedScrimOpacity": -1.0
            }
            """#.utf8)
        let decodedLowPalette = try decoder.decode(ArtworkPalette.self, from: lowScrimPaletteJSON)
        #expect(decodedLowPalette.primary == RGBColor(red: 0.0, green: 1.0, blue: 0.5))
        #expect(decodedLowPalette.secondary == RGBColor(red: 1.0, green: 0.0, blue: 0.25))
        #expect(decodedLowPalette.accent == RGBColor(red: 1.0, green: 0.0, blue: 0.8))
        #expect(decodedLowPalette.isLightBackground == false)
        #expect(decodedLowPalette.recommendedScrimOpacity == 0.0)
        let contrast = decodedLowPalette.primary.contrastRatio(against: decodedLowPalette.secondary)
        #expect(contrast >= 1.0 && contrast <= 21.0)

        let highScrimPaletteJSON = Data(#"""
            {
              "primary": { "red": 0.0, "green": 0.0, "blue": 0.0 },
              "secondary": { "red": 1.0, "green": 1.0, "blue": 1.0 },
              "accent": { "red": 0.5, "green": 0.5, "blue": 0.5 },
              "isLightBackground": true,
              "recommendedScrimOpacity": 2.0
            }
            """#.utf8)
        let decodedHighPalette = try decoder.decode(ArtworkPalette.self, from: highScrimPaletteJSON)
        #expect(decodedHighPalette.isLightBackground == true)
        #expect(decodedHighPalette.recommendedScrimOpacity == 1.0)
    }

    @Test func searchScopeCoversAllFourFiltersInOrderAndCanonicalKeys() {
        #expect(SearchScope.allCases == [.all, .tracks, .artists, .playlists])
        #expect(SearchScope.all.id == "all")
        #expect(SearchScope.all.localizedTitleKey == "scope.all")
        #expect(SearchScope.tracks.localizedTitleKey == "scope.tracks")
        #expect(SearchScope.artists.localizedTitleKey == "scope.artists")
        #expect(SearchScope.playlists.localizedTitleKey == "scope.playlists")
    }
}
