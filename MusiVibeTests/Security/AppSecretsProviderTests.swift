import Foundation
import Testing
@testable import MusiVibe

@Suite("AppSecretsProviderTests")
struct AppSecretsProviderTests {
    @Test func missingBlankPlaceholderOrUnexpandedAPIKeyIsUnconfiguredAndThrows() throws {
        let invalidInfoDictionaries: [[String: Any]] = [
            [:],
            ["YOUTUBE_API_KEY": 42],
            ["YOUTUBE_API_KEY": ""],
            ["YOUTUBE_API_KEY": "   \n\t  "],
            ["YOUTUBE_API_KEY": "YOUR_API_KEY_HERE"],
            ["YOUTUBE_API_KEY": "your_api_key_here"],
            ["YOUTUBE_API_KEY": "  YOUR_API_KEY_HERE  "],
            ["YOUTUBE_API_KEY": "$(YOUTUBE_API_KEY)"],
            ["YOUTUBE_API_KEY": "prefix$(SECRET_VALUE)"],
            ["YOUTUBE_API_KEY": "${YOUTUBE_API_KEY}"],
            ["YOUTUBE_API_KEY": "prefix${SECRET_VALUE}"]
        ]

        let targetURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/videos?part=snippet"))

        for info in invalidInfoDictionaries {
            let authorizer = SecretsConfigAuthorizer(
                infoDictionary: info,
                bundleIdentifier: "com.musivibe.ios"
            )
            #expect(authorizer.isConfigured == false)

            var request = URLRequest(url: targetURL)
            #expect(throws: SecurityError.missingAPIKey) {
                try authorizer.authorize(&request)
            }
            #expect(request.url == targetURL)
            #expect(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
        }
    }

    @Test func missingOrBlankBundleIdentifierIsUnconfiguredAndThrows() throws {
        let invalidBundleIDs: [String?] = [nil, "", "   \n\t  "]
        let targetURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/videos?part=snippet"))

        for bundleID in invalidBundleIDs {
            let authorizer = SecretsConfigAuthorizer(
                infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
                bundleIdentifier: bundleID
            )
            #expect(authorizer.isConfigured == false)

            var request = URLRequest(url: targetURL)
            #expect(throws: SecurityError.missingBundleIdentifier) {
                try authorizer.authorize(&request)
            }
            #expect(request.url == targetURL)
            #expect(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
        }
    }

    @Test func validConfigurationAuthorizesGoogleAPIRequestWithoutDuplicatingKey() throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "  TEST_YOUTUBE_API_KEY_VALUE  "],
            bundleIdentifier: " com.musivibe.ios "
        )
        #expect(authorizer.isConfigured == true)

        let baseURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/videos?part=snippet"))
        var request = URLRequest(url: baseURL)

        try authorizer.authorize(&request)
        try authorizer.authorize(&request)

        #expect(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == "com.musivibe.ios")

        let authorizedURL = try #require(request.url)
        let components = try #require(URLComponents(url: authorizedURL, resolvingAgainstBaseURL: false))
        let queryItems = try #require(components.queryItems)

        let partItems = queryItems.filter { $0.name == "part" }
        let keyItems = queryItems.filter { $0.name == "key" }

        #expect(partItems.count == 1)
        #expect(partItems.first?.value == "snippet")
        #expect(keyItems.count == 1)
        #expect(keyItems.first?.value == "TEST_YOUTUBE_API_KEY_VALUE")

        let noQueryURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/search"))
        var noQueryRequest = URLRequest(url: noQueryURL)
        try authorizer.authorize(&noQueryRequest)
        let noQueryAuthorizedURL = try #require(noQueryRequest.url)
        let noQueryComponents = try #require(URLComponents(url: noQueryAuthorizedURL, resolvingAgainstBaseURL: false))
        #expect(noQueryComponents.queryItems == [URLQueryItem(name: "key", value: "TEST_YOUTUBE_API_KEY_VALUE")])

        let staleKeyURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/channels?key=STALE_KEY&part=id"))
        var staleKeyRequest = URLRequest(url: staleKeyURL)
        try authorizer.authorize(&staleKeyRequest)
        let staleAuthorizedURL = try #require(staleKeyRequest.url)
        let staleComponents = try #require(URLComponents(url: staleAuthorizedURL, resolvingAgainstBaseURL: false))
        let staleItems = try #require(staleComponents.queryItems)
        #expect(staleItems.filter { $0.name == "key" }.map(\.value) == ["TEST_YOUTUBE_API_KEY_VALUE"])
        #expect(staleItems.filter { $0.name == "part" }.map(\.value) == ["id"])
    }

    @Test func rejectsNonGoogleHostWithoutModifyingRequestOrLeakingAPIKey() throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        #expect(authorizer.isConfigured == true)

        let evilURL = try #require(URL(string: "https://evil.example.com/steal?existing=1"))
        var request = URLRequest(url: evilURL)

        #expect(throws: SecurityError.disallowedHost("evil.example.com")) {
            try authorizer.authorize(&request)
        }

        #expect(request.url == evilURL)
        #expect(request.url?.absoluteString.contains("TEST_YOUTUBE_API_KEY_VALUE") == false)
        #expect(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
    }

    @Test func rejectsRequestWithNilURL() throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let dummyURL = try #require(URL(string: "https://www.googleapis.com/youtube/v3/videos"))
        var request = URLRequest(url: dummyURL)
        request.url = nil

        #expect(throws: SecurityError.invalidURL) {
            try authorizer.authorize(&request)
        }
        #expect(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
    }

    @Test func mainBundleFactoryConstructsSendableAuthorizer() {
        let authorizer: any APIRequestAuthorizer = SecretsConfigAuthorizer.mainBundle()
        _ = authorizer.isConfigured
    }

    @Test func preservesCallerPercentEncodingRedactsDebugOutputAndRejectsDollarBraceSyntax() throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_KEY+1=2&3%4"],
            bundleIdentifier: "com.musivibe.ios"
        )
        #expect(authorizer.isConfigured == true)

        let searchURL = try #require(
            URL(string: "https://www.googleapis.com/youtube/v3/search?q=A%2BB&part=snippet")
        )
        var request = URLRequest(url: searchURL)
        try authorizer.authorize(&request)

        let authorizedAbsolute = try #require(request.url?.absoluteString)
        #expect(authorizedAbsolute.contains("q=A%2BB"))
        #expect(authorizedAbsolute.contains("part=snippet"))
        #expect(authorizedAbsolute.contains("key=TEST_KEY%2B1%3D2%263%254"))

        let authorizedURL = try #require(request.url)
        let components = try #require(URLComponents(url: authorizedURL, resolvingAgainstBaseURL: false))
        #expect(components.queryItems?.first(where: { $0.name == "key" })?.value == "TEST_KEY+1=2&3%4")

        let reflected = String(reflecting: authorizer)
        #expect(!reflected.contains("TEST_KEY"))
        #expect(reflected == "SecretsConfigAuthorizer(isConfigured: true)")

        let dollarBraceAuthorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "${YOUTUBE_API_KEY}"],
            bundleIdentifier: "com.musivibe.ios"
        )
        #expect(dollarBraceAuthorizer.isConfigured == false)
        #expect(String(reflecting: dollarBraceAuthorizer) == "SecretsConfigAuthorizer(isConfigured: false)")

        var dollarBraceRequest = URLRequest(url: searchURL)
        #expect(throws: SecurityError.missingAPIKey) {
            try dollarBraceAuthorizer.authorize(&dollarBraceRequest)
        }
    }
}
