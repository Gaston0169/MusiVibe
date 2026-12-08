import Foundation
import Testing
@testable import MusiVibe

@Suite("InputSanitizerTests")
struct InputSanitizerTests {
    @Test func emptyWhitespaceAndInvisibleOnlyInputsThrowOrReturnEmpty() {
        let emptySamples = [
            "",
            " ",
            "   \n\t\r  ",
            "\u{0000}\u{0007}\u{001F}",
            "\u{00A0}\u{200B}\u{200C}\u{200E}\u{200F}\u{FEFF}"
        ]

        for sample in emptySamples {
            #expect(throws: SecurityError.emptyInput) {
                _ = try InputSanitizer.sanitizeSearchQuery(sample)
            }
            #expect(throws: SecurityError.emptyInput) {
                _ = try InputSanitizer.sanitizePlaylistName(sample)
            }
            #expect(InputSanitizer.sanitizeLocalFilter(sample) == "")
        }
    }

    @Test func searchQueryEnforcesMinimumLengthWhilePlaylistAllowsSingleCharacter() throws {
        let shortSamples = ["a", " 1 ", "\u{200B}x\u{0000}", "\nZ\t"]
        for sample in shortSamples {
            #expect(throws: SecurityError.inputTooShort(minimum: 2)) {
                _ = try InputSanitizer.sanitizeSearchQuery(sample)
            }
        }

        #expect(try InputSanitizer.sanitizeSearchQuery("U2") == "U2")
        #expect(try InputSanitizer.sanitizeSearchQuery("  42  ") == "42")

        #expect(try InputSanitizer.sanitizePlaylistName("A") == "A")
        #expect(try InputSanitizer.sanitizePlaylistName(" 1 ") == "1")
        #expect(InputSanitizer.sanitizeLocalFilter("a") == "a")
    }

    @Test func cleansControlCharsNewlinesWhitespaceAndInvisibleBidiScalars() throws {
        let messy = "  Daft\u{0000}\r\n  Punk\t\tDiscovery\u{200B}  "
        #expect(try InputSanitizer.sanitizeSearchQuery(messy) == "Daft Punk Discovery")
        #expect(try InputSanitizer.sanitizePlaylistName(messy) == "Daft Punk Discovery")
        #expect(InputSanitizer.sanitizeLocalFilter(messy) == "Daft Punk Discovery")

        #expect(try InputSanitizer.sanitizeSearchQuery("Daft\r\nPunk") == "Daft Punk")
        #expect(try InputSanitizer.sanitizeSearchQuery("Daft\u{00A0}\u{3000}Punk") == "Daft Punk")

        let bidiAndInvisible = "\u{200B}A\u{200C}B\u{200E}C\u{200F}D\u{202A}E\u{202B}F\u{202C}G\u{202D}H\u{202E}I\u{2060}J\u{2066}K\u{206F}L\u{FEFF}M"
        #expect(try InputSanitizer.sanitizeSearchQuery(bidiAndInvisible) == "ABCDEFGHIJKLM")
    }

    @Test func preservesZWJEmojiClustersAndTruncatesOnCharacterBoundariesWithoutTrailingSpace() throws {
        let familyMix = "👨‍👩‍👧‍👦 Mix"
        #expect(try InputSanitizer.sanitizeSearchQuery("  \(familyMix)\u{200B}  ") == familyMix)
        #expect(try InputSanitizer.sanitizePlaylistName("  \(familyMix)\u{200B}  ") == familyMix)
        #expect(InputSanitizer.sanitizeLocalFilter("  \(familyMix)\u{200B}  ") == familyMix)
        #expect(familyMix.count == 5)
        let hasZWJ = familyMix.unicodeScalars.contains { $0.value == 0x200D }
        #expect(hasZWJ)

        let emoji105 = String(repeating: "👨‍👩‍👧‍👦", count: 105)
        let truncatedSearch = try InputSanitizer.sanitizeSearchQuery(emoji105)
        #expect(truncatedSearch.count == InputSanitizer.maxSearchLength)
        #expect(truncatedSearch == String(repeating: "👨‍👩‍👧‍👦", count: 100))

        let truncatedFilter = InputSanitizer.sanitizeLocalFilter(emoji105)
        #expect(truncatedFilter.count == InputSanitizer.maxSearchLength)
        #expect(truncatedFilter == String(repeating: "👨‍👩‍👧‍👦", count: 100))

        let emoji65 = String(repeating: "👨‍👩‍👧‍👦", count: 65)
        let truncatedPlaylist = try InputSanitizer.sanitizePlaylistName(emoji65)
        #expect(truncatedPlaylist.count == InputSanitizer.maxPlaylistNameLength)
        #expect(truncatedPlaylist == String(repeating: "👨‍👩‍👧‍👦", count: 60))

        let searchWithSpaceAtBoundary = String(repeating: "a", count: 99) + " bbbbb"
        let trimmedSearch = try InputSanitizer.sanitizeSearchQuery(searchWithSpaceAtBoundary)
        #expect(trimmedSearch == String(repeating: "a", count: 99))
        #expect(!trimmedSearch.hasSuffix(" "))

        let trimmedFilter = InputSanitizer.sanitizeLocalFilter(searchWithSpaceAtBoundary)
        #expect(trimmedFilter == String(repeating: "a", count: 99))
        #expect(!trimmedFilter.hasSuffix(" "))

        let playlistWithSpaceAtBoundary = String(repeating: "a", count: 59) + " bbbbb"
        let trimmedPlaylist = try InputSanitizer.sanitizePlaylistName(playlistWithSpaceAtBoundary)
        #expect(trimmedPlaylist == String(repeating: "a", count: 59))
        #expect(!trimmedPlaylist.hasSuffix(" "))
    }

    @Test func stripsStandaloneAndNonJoiningZWJWhilePreservingEmojiSequences() throws {
        #expect(throws: SecurityError.emptyInput) {
            _ = try InputSanitizer.sanitizePlaylistName("\u{200D}")
        }
        #expect(throws: SecurityError.emptyInput) {
            _ = try InputSanitizer.sanitizeSearchQuery("\u{200D}")
        }
        #expect(throws: SecurityError.emptyInput) {
            _ = try InputSanitizer.sanitizePlaylistName("\u{200D}\u{200D}")
        }
        #expect(throws: SecurityError.emptyInput) {
            _ = try InputSanitizer.sanitizeSearchQuery("\u{200D} \u{200D}")
        }
        #expect(InputSanitizer.sanitizeLocalFilter("\u{200D}") == "")
        #expect(InputSanitizer.sanitizeLocalFilter("\u{200D} \u{200D}") == "")

        #expect(throws: SecurityError.inputTooShort(minimum: 2)) {
            _ = try InputSanitizer.sanitizeSearchQuery("\u{200D}a")
        }
        #expect(try InputSanitizer.sanitizePlaylistName("\u{200D}a") == "a")
        #expect(try InputSanitizer.sanitizeSearchQuery("a\u{200D}b") == "ab")
        #expect(try InputSanitizer.sanitizePlaylistName("a\u{200D}b") == "ab")

        let familyMix = "👨‍👩‍👧‍👦 Mix"
        let sanitizedFamilySearch = try InputSanitizer.sanitizeSearchQuery(familyMix)
        #expect(sanitizedFamilySearch == familyMix)
        #expect(sanitizedFamilySearch.unicodeScalars.contains { $0.value == 0x200D })

        let coupleLove = "👩‍❤️‍👩 Love"
        let sanitizedCoupleSearch = try InputSanitizer.sanitizeSearchQuery(coupleLove)
        let sanitizedCouplePlaylist = try InputSanitizer.sanitizePlaylistName(coupleLove)
        let sanitizedCoupleFilter = InputSanitizer.sanitizeLocalFilter(coupleLove)
        #expect(sanitizedCoupleSearch == coupleLove)
        #expect(sanitizedCouplePlaylist == coupleLove)
        #expect(sanitizedCoupleFilter == coupleLove)
        #expect(sanitizedCoupleSearch.count == 6)
        #expect(sanitizedCoupleSearch.unicodeScalars.contains { $0.value == 0x200D })
    }
}
