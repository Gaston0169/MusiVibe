import Foundation
import Testing
@testable import MusiVibe

@Suite("YouTubeEndpointAndDTOTests")
struct YouTubeEndpointAndDTOTests {
    private static func queryMap(for request: URLRequest) throws -> [String: String] {
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    @Test func trendingMusicVideosBuildsExpectedRequestAndClampsParameters() throws {
        let defaultRequest = try YouTubeEndpoint.trendingMusicVideos()
        #expect(defaultRequest.httpMethod == "GET")
        #expect(defaultRequest.url?.scheme == "https")
        #expect(defaultRequest.url?.host(percentEncoded: false) == "www.googleapis.com")
        #expect(defaultRequest.url?.path(percentEncoded: false) == "/youtube/v3/videos")

        let defaultParams = try Self.queryMap(for: defaultRequest)
        #expect(defaultParams["part"] == "snippet,contentDetails,status")
        #expect(defaultParams["chart"] == "mostPopular")
        #expect(defaultParams["videoCategoryId"] == "10")
        #expect(defaultParams["regionCode"] == "FR")
        #expect(defaultParams["maxResults"] == "30")

        let normalizedRequest = try YouTubeEndpoint.trendingMusicVideos(regionCode: " us ", maxResults: 99)
        let normalizedParams = try Self.queryMap(for: normalizedRequest)
        #expect(normalizedParams["regionCode"] == "US")
        #expect(normalizedParams["maxResults"] == "50")

        let fallbackRequest = try YouTubeEndpoint.trendingMusicVideos(regionCode: "FRA", maxResults: 0)
        let fallbackParams = try Self.queryMap(for: fallbackRequest)
        #expect(fallbackParams["regionCode"] == "FR")
        #expect(fallbackParams["maxResults"] == "1")

        let numericRegionRequest = try YouTubeEndpoint.trendingMusicVideos(regionCode: "12", maxResults: -10)
        let numericRegionParams = try Self.queryMap(for: numericRegionRequest)
        #expect(numericRegionParams["regionCode"] == "FR")
        #expect(numericRegionParams["maxResults"] == "1")
    }

    @Test func searchEnforcesAntiHTTP400ScopeRulesAndSanitization() throws {
        let tracksRequest = try YouTubeEndpoint.search(
            query: "  Daft\nPunk  ",
            scope: .tracks,
            maxResults: 80,
            pageToken: " CAUQAA "
        )
        #expect(tracksRequest.httpMethod == "GET")
        #expect(tracksRequest.url?.path(percentEncoded: false) == "/youtube/v3/search")
        let tracksParams = try Self.queryMap(for: tracksRequest)
        #expect(tracksParams["part"] == "snippet")
        #expect(tracksParams["q"] == "Daft Punk")
        #expect(tracksParams["type"] == "video")
        #expect(tracksParams["videoCategoryId"] == "10")
        #expect(tracksParams["videoEmbeddable"] == "true")
        #expect(tracksParams["maxResults"] == "50")
        #expect(tracksParams["pageToken"] == "CAUQAA")

        let allRequest = try YouTubeEndpoint.search(query: "Daft Punk", scope: .all, pageToken: "   ")
        let allParams = try Self.queryMap(for: allRequest)
        #expect(allParams["type"] == "video,channel,playlist")
        #expect(allParams["videoCategoryId"] == nil)
        #expect(allParams["videoEmbeddable"] == nil)
        #expect(allParams["pageToken"] == nil)
        #expect(allParams["maxResults"] == "25")

        let artistsRequest = try YouTubeEndpoint.search(query: "Daft Punk", scope: .artists)
        let artistsParams = try Self.queryMap(for: artistsRequest)
        #expect(artistsParams["type"] == "channel")
        #expect(artistsParams["videoCategoryId"] == nil)
        #expect(artistsParams["videoEmbeddable"] == nil)

        let playlistsRequest = try YouTubeEndpoint.search(query: "Daft Punk", scope: .playlists)
        let playlistsParams = try Self.queryMap(for: playlistsRequest)
        #expect(playlistsParams["type"] == "playlist")
        #expect(playlistsParams["videoCategoryId"] == nil)
        #expect(playlistsParams["videoEmbeddable"] == nil)

        let plusQueryRequest = try YouTubeEndpoint.search(query: "AC+DC & Friends", scope: .tracks)
        let plusURL = try #require(plusQueryRequest.url)
        #expect(plusURL.absoluteString.contains("AC%2BDC"))
        let plusParams = try Self.queryMap(for: plusQueryRequest)
        #expect(plusParams["q"] == "AC+DC & Friends")

        #expect(throws: NetworkError.security(.inputTooShort(minimum: 2))) {
            _ = try YouTubeEndpoint.search(query: "a", scope: .all)
        }
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try YouTubeEndpoint.search(query: "   \n ", scope: .tracks)
        }
    }

    @Test func videosDetailsDeduplicatesCapsAt50AndRejectsEmptyOrInvalid() throws {
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try YouTubeEndpoint.videosDetails(ids: [])
        }
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try YouTubeEndpoint.videosDetails(ids: ["", "   ", "bad/id", "has space"])
        }

        let sixtyUnique = (1...60).map { "vid_\($0)" }
        let input = ["  vid_1  ", "invalid/id", "vid_2", "vid_1"] + sixtyUnique
        let request = try YouTubeEndpoint.videosDetails(ids: input)
        #expect(request.url?.path(percentEncoded: false) == "/youtube/v3/videos")

        let params = try Self.queryMap(for: request)
        #expect(params["part"] == "snippet,contentDetails,status,statistics")
        let returnedIDs = try #require(params["id"]?.split(separator: ",").map(String.init))
        #expect(returnedIDs.count == 50)
        #expect(returnedIDs.first == "vid_1")
        #expect(returnedIDs[1] == "vid_2")
        #expect(returnedIDs.last == "vid_50")
    }

    @Test func channelAndPlaylistEndpointsValidateIDsAndBuildQueryParams() throws {
        let channelRequest = try YouTubeEndpoint.channelDetails(channelID: " UCuAXFkgsw1L7xaCfnd5JJOw ")
        #expect(channelRequest.url?.path(percentEncoded: false) == "/youtube/v3/channels")
        let channelParams = try Self.queryMap(for: channelRequest)
        #expect(channelParams["part"] == "snippet,brandingSettings,statistics,contentDetails")
        #expect(channelParams["id"] == "UCuAXFkgsw1L7xaCfnd5JJOw")

        let playlistsRequest = try YouTubeEndpoint.channelPlaylists(channelID: "UC123", maxResults: 99)
        #expect(playlistsRequest.url?.path(percentEncoded: false) == "/youtube/v3/playlists")
        let playlistsParams = try Self.queryMap(for: playlistsRequest)
        #expect(playlistsParams["part"] == "snippet,contentDetails")
        #expect(playlistsParams["channelId"] == "UC123")
        #expect(playlistsParams["maxResults"] == "50")

        let itemsRequest = try YouTubeEndpoint.playlistItems(
            playlistID: "PL_abc-123",
            maxResults: 0,
            pageToken: " NEXT_1 "
        )
        #expect(itemsRequest.url?.path(percentEncoded: false) == "/youtube/v3/playlistItems")
        let itemsParams = try Self.queryMap(for: itemsRequest)
        #expect(itemsParams["part"] == "snippet,contentDetails")
        #expect(itemsParams["playlistId"] == "PL_abc-123")
        #expect(itemsParams["maxResults"] == "1")
        #expect(itemsParams["pageToken"] == "NEXT_1")

        for badID in ["", "   ", "UC123/../../x", "UC123&part=all", String(repeating: "a", count: 101)] {
            #expect(throws: NetworkError.security(.emptyInput)) {
                _ = try YouTubeEndpoint.channelDetails(channelID: badID)
            }
            #expect(throws: NetworkError.security(.emptyInput)) {
                _ = try YouTubeEndpoint.channelPlaylists(channelID: badID)
            }
            #expect(throws: NetworkError.security(.emptyInput)) {
                _ = try YouTubeEndpoint.playlistItems(playlistID: badID)
            }
        }
    }

    @Test func htmlEntityDecoderDecodesSinglePassWithoutDoubleDecoding() {
        let sample = "Rock &amp; Roll &#39;89 &quot;Live&quot; &#x27;OK&#x27;"
        #expect(HTMLEntityDecoder.decode(sample) == "Rock & Roll '89 \"Live\" 'OK'")

        #expect(HTMLEntityDecoder.decode("&lt;tag&gt;&nbsp;&apos;hi&apos;&#X27;") == "<tag> 'hi''")
        #expect(HTMLEntityDecoder.decode("&amp;quot;") == "&quot;")
        #expect(HTMLEntityDecoder.decode("&amp;amp;") == "&amp;")
        #expect(HTMLEntityDecoder.decode("Tom & Jerry &amp; Friends") == "Tom & Jerry & Friends")
        #expect(HTMLEntityDecoder.decode("&unknown; &#; &#x; &#99999999999999; &#xD800; &#0; &#+39; &") ==
            "&unknown; &#; &#x; &#99999999999999; &#xD800; &#0; &#+39; &")
    }

    @Test func videoListResponseDecodesThumbnailPriorityEmbeddabilityAndViewCount() throws {
        let json = #"""
        {
          "items": [
            {
              "id": "vid-1",
              "snippet": {
                "title": "Rock &amp; Roll &#39;89",
                "channelTitle": "Band &amp; Co",
                "channelId": "UC123",
                "thumbnails": {
                  "maxres": { "url": "http://evil.com/maxres.jpg" },
                  "standard": { "url": "https://evil.example/standard.jpg" },
                  "high": { "url": "https://i.ytimg.com/vi/vid-1/hqdefault.jpg" },
                  "medium": { "url": "https://i.ytimg.com/vi/vid-1/mqdefault.jpg" },
                  "default": { "url": "https://i.ytimg.com/vi/vid-1/default.jpg" }
                }
              },
              "contentDetails": { "duration": "PT3M42S" },
              "status": { "embeddable": false },
              "statistics": { "viewCount": "4200100" }
            },
            {
              "id": "vid-live",
              "snippet": {
                "title": "Live Stream",
                "channelTitle": "Radio",
                "thumbnails": {
                  "default": { "url": "http://evil.com/x.jpg" }
                }
              },
              "contentDetails": { "duration": "P0D" },
              "statistics": { "viewCount": "invalid" }
            },
            {
              "id": "   ",
              "snippet": { "title": "Blank ID" }
            }
          ],
          "nextPageToken": "PAGE_2"
        }
        """#

        let decoded = try JSONDecoder().decode(YouTubeVideoListResponse.self, from: Data(json.utf8))
        #expect(decoded.nextPageToken == "PAGE_2")
        let items = try #require(decoded.items)
        #expect(items.count == 3)

        let firstDTO = items[0]
        #expect(firstDTO.parsedViewCount == 4_200_100)
        let firstTrack = try #require(firstDTO.toTrack())
        #expect(firstTrack.id == "vid-1")
        #expect(firstTrack.title == "Rock & Roll '89")
        #expect(firstTrack.artistName == "Band & Co")
        #expect(firstTrack.artistChannelID == "UC123")
        #expect(firstTrack.artworkURL?.absoluteString == "https://i.ytimg.com/vi/vid-1/hqdefault.jpg")
        #expect(firstTrack.durationSeconds == 222)
        #expect(firstTrack.isEmbeddable == false)
        #expect(firstTrack.source == .youTube(videoID: "vid-1"))

        let liveDTO = items[1]
        #expect(liveDTO.parsedViewCount == nil)
        let liveTrack = try #require(liveDTO.toTrack())
        #expect(liveTrack.artworkURL == nil)
        #expect(liveTrack.durationSeconds == nil)
        #expect(liveTrack.isEmbeddable == true)

        #expect(items[2].toTrack() == nil)
    }

    @Test func searchListResponseMapsTracksArtistsAndPlaylistsWithSecurityValidation() throws {
        let json = #"""
        {
          "items": [
            {
              "id": { "kind": "youtube#video", "videoId": "v1" },
              "snippet": {
                "title": "Don&#39;t Stop &amp; Dance",
                "channelId": "UC_art",
                "channelTitle": "Artist &amp; Friends",
                "thumbnails": {
                  "high": { "url": "https://i.ytimg.com/vi/v1/hqdefault.jpg" }
                }
              }
            },
            {
              "id": { "kind": "youtube#channel", "channelId": "UC_art" },
              "snippet": {
                "title": "Daft &amp; Punk",
                "description": "Electronic &quot;Legends&quot;",
                "thumbnails": {
                  "medium": { "url": "https://yt3.ggpht.com/avatar.jpg" }
                }
              }
            },
            {
              "id": { "kind": "youtube#playlist", "playlistId": "PL_99" },
              "snippet": {
                "title": "Chill &amp; Focus",
                "channelTitle": "Curator &apos;One&apos;",
                "thumbnails": {
                  "default": { "url": "http://i.ytimg.com/insecure.jpg" }
                }
              }
            }
          ],
          "nextPageToken": "NEXT_SEARCH"
        }
        """#

        let decoded = try JSONDecoder().decode(YouTubeSearchListResponse.self, from: Data(json.utf8))
        #expect(decoded.nextPageToken == "NEXT_SEARCH")
        let items = try #require(decoded.items)
        #expect(items.count == 3)

        let track = try #require(items[0].toTrack())
        #expect(track.id == "v1")
        #expect(track.title == "Don't Stop & Dance")
        #expect(track.artistName == "Artist & Friends")
        #expect(track.artworkURL?.absoluteString == "https://i.ytimg.com/vi/v1/hqdefault.jpg")
        #expect(items[0].toArtist() == nil)
        #expect(items[0].toMusicPlaylist() == nil)

        let artist = try #require(items[1].toArtist())
        #expect(artist.id == "UC_art")
        #expect(artist.name == "Daft & Punk")
        #expect(artist.description == "Electronic \"Legends\"")
        #expect(artist.avatarURL?.absoluteString == "https://yt3.ggpht.com/avatar.jpg")
        #expect(items[1].toTrack() == nil)
        #expect(items[1].toMusicPlaylist() == nil)

        let playlist = try #require(items[2].toMusicPlaylist())
        #expect(playlist.id == "PL_99")
        #expect(playlist.title == "Chill & Focus")
        #expect(playlist.subtitle == "Curator 'One'")
        #expect(playlist.artworkURL == nil)
        #expect(playlist.origin == .youTube(playlistID: "PL_99"))
        #expect(items[2].toTrack() == nil)
        #expect(items[2].toArtist() == nil)
    }

    @Test func channelPlaylistAndPlaylistItemDTOsMapAndValidateAllFields() throws {
        let channelJSON = #"""
        {
          "items": [
            {
              "id": "UC_main",
              "snippet": {
                "title": "Electro &amp; Chill",
                "description": "Official &#39;Channel&#39;",
                "thumbnails": {
                  "high": { "url": "https://yt3.googleusercontent.com/avatar.jpg" }
                }
              },
              "statistics": { "subscriberCount": "1250000" },
              "contentDetails": {
                "relatedPlaylists": { "uploads": "  UU_main  " }
              },
              "brandingSettings": {
                "image": { "bannerExternalUrl": "https://lh3.googleusercontent.com/banner.jpg" }
              }
            },
            {
              "id": "UC_bad_banner",
              "snippet": {
                "title": "Unsafe Banner",
                "thumbnails": {
                  "default": { "url": "http://evil.com/avatar.jpg" }
                }
              },
              "brandingSettings": {
                "image": { "bannerExternalUrl": "http://evil.com/banner.jpg" }
              }
            }
          ]
        }
        """#

        let channels = try JSONDecoder().decode(YouTubeChannelListResponse.self, from: Data(channelJSON.utf8))
        let firstArtist = try #require(channels.items?.first?.toArtist())
        #expect(firstArtist.id == "UC_main")
        #expect(firstArtist.name == "Electro & Chill")
        #expect(firstArtist.description == "Official 'Channel'")
        #expect(firstArtist.avatarURL?.absoluteString == "https://yt3.googleusercontent.com/avatar.jpg")
        #expect(firstArtist.bannerURL?.absoluteString == "https://lh3.googleusercontent.com/banner.jpg")
        #expect(firstArtist.subscriberCount == 1_250_000)
        #expect(firstArtist.uploadsPlaylistID == "UU_main")

        let unsafeArtist = try #require(channels.items?[1].toArtist())
        #expect(unsafeArtist.avatarURL == nil)
        #expect(unsafeArtist.bannerURL == nil)
        #expect(unsafeArtist.uploadsPlaylistID == nil)

        let playlistJSON = #"""
        {
          "items": [
            {
              "id": "PL_42",
              "snippet": {
                "title": "Late &amp; Night",
                "channelTitle": "MusiVibe",
                "thumbnails": {
                  "medium": { "url": "https://i.ytimg.com/vi/abc/mqdefault.jpg" }
                }
              },
              "contentDetails": { "itemCount": 18 }
            }
          ],
          "nextPageToken": "PL_NEXT"
        }
        """#

        let playlistResp = try JSONDecoder().decode(YouTubePlaylistListResponse.self, from: Data(playlistJSON.utf8))
        #expect(playlistResp.nextPageToken == "PL_NEXT")
        let mappedPlaylist = try #require(playlistResp.items?.first?.toMusicPlaylist())
        #expect(mappedPlaylist.id == "PL_42")
        #expect(mappedPlaylist.title == "Late & Night")
        #expect(mappedPlaylist.subtitle == "MusiVibe")
        #expect(mappedPlaylist.trackCount == 18)
        #expect(mappedPlaylist.artworkURL?.absoluteString == "https://i.ytimg.com/vi/abc/mqdefault.jpg")
        #expect(mappedPlaylist.origin == .youTube(playlistID: "PL_42"))

        let playlistItemsJSON = #"""
        {
          "items": [
            {
              "snippet": {
                "title": "Track &amp; One",
                "channelTitle": "Playlist Owner",
                "channelId": "UC_owner",
                "videoOwnerChannelTitle": "True &amp; Artist",
                "videoOwnerChannelId": "UC_true",
                "thumbnails": {
                  "standard": { "url": "https://i.ytimg.com/vi/t1/sddefault.jpg" }
                },
                "resourceId": { "kind": "youtube#video", "videoId": "fallback_id" }
              },
              "contentDetails": { "videoId": "primary_id" }
            },
            {
              "snippet": {
                "title": "Fallback ID Track",
                "channelTitle": "Fallback Channel",
                "channelId": "UC_fallback",
                "resourceId": { "kind": "youtube#video", "videoId": "from_resource" }
              }
            },
            {
              "snippet": {
                "title": "   ",
                "resourceId": { "kind": "youtube#video", "videoId": "ignored_blank_title" }
              }
            },
            {
              "snippet": {
                "title": "Missing Video ID"
              }
            }
          ],
          "nextPageToken": "ITEMS_NEXT"
        }
        """#

        let itemsResp = try JSONDecoder().decode(
            YouTubePlaylistItemListResponse.self,
            from: Data(playlistItemsJSON.utf8)
        )
        #expect(itemsResp.nextPageToken == "ITEMS_NEXT")
        let playlistItems = try #require(itemsResp.items)
        #expect(playlistItems[0].videoID == "primary_id")
        #expect(playlistItems[1].videoID == "from_resource")
        #expect(playlistItems[3].videoID == nil)

        let itemTrack0 = try #require(playlistItems[0].toTrack())
        #expect(itemTrack0.id == "primary_id")
        #expect(itemTrack0.title == "Track & One")
        #expect(itemTrack0.artistName == "True & Artist")
        #expect(itemTrack0.artistChannelID == "UC_true")
        #expect(itemTrack0.artworkURL?.absoluteString == "https://i.ytimg.com/vi/t1/sddefault.jpg")

        let itemTrack1 = try #require(playlistItems[1].toTrack())
        #expect(itemTrack1.id == "from_resource")
        #expect(itemTrack1.artistName == "Fallback Channel")
        #expect(itemTrack1.artistChannelID == "UC_fallback")

        #expect(playlistItems[2].toTrack() == nil)
        #expect(playlistItems[3].toTrack() == nil)
    }

    @Test func moodCategoriesAndResultModelsExposeExpectedDefaultsAndCodableRoundTrip() throws {
        #expect(MoodCategory.defaults.count == 6)
        #expect(MoodCategory.defaults.map(\.id) == ["focus", "chill", "energy", "electro", "hiphop", "acoustic"])
        #expect(MoodCategory.defaults.map(\.titleKey) == [
            "mood.focus",
            "mood.chill",
            "mood.energy",
            "mood.electro",
            "mood.hiphop",
            "mood.acoustic"
        ])
        for mood in MoodCategory.defaults {
            #expect(!mood.symbolName.isEmpty)
            #expect(mood.searchQuery.count >= InputSanitizer.minSearchLength)
        }

        let track = Track(id: "t1", title: "Song", artistName: "Artist", source: .youTube(videoID: "t1"))
        let artist = Artist(id: "a1", name: "Artist")
        let playlist = MusicPlaylist(id: "p1", title: "Mix", origin: .youTube(playlistID: "p1"))

        let page = YouTubeSearchPage(
            tracks: [track],
            artists: [artist],
            playlists: [playlist],
            nextPageToken: "TOK"
        )
        let detail = ArtistDetail(artist: artist, topTracks: [track], playlists: [playlist])

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        #expect(try decoder.decode(YouTubeSearchPage.self, from: encoder.encode(page)) == page)
        #expect(try decoder.decode(ArtistDetail.self, from: encoder.encode(detail)) == detail)
        #expect(try decoder.decode([MoodCategory].self, from: encoder.encode(MoodCategory.defaults)) == MoodCategory.defaults)
    }
}
