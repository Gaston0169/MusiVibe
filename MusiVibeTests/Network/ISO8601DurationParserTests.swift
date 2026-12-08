import Foundation
import Testing
@testable import MusiVibe

@Suite("ISO8601DurationParserTests")
struct ISO8601DurationParserTests {
    @Test func parsesValidDayAndTimeDurations() {
        #expect(ISO8601DurationParser.parse("PT3M42S") == 222)
        #expect(ISO8601DurationParser.parse("PT1H02M05S") == 3_725)
        #expect(ISO8601DurationParser.parse("PT45S") == 45)
        #expect(ISO8601DurationParser.parse("PT2H") == 7_200)
        #expect(ISO8601DurationParser.parse("P1DT2H3M4S") == 93_784)
        #expect(ISO8601DurationParser.parse("P1D") == 86_400)
        #expect(ISO8601DurationParser.parse("PT0S") == 0)
        #expect(ISO8601DurationParser.parse("PT0M0S") == 0)
        #expect(ISO8601DurationParser.parse("P0DT10S") == 10)
    }

    @Test func returnsNilForLivestreamSentinelP0D() {
        #expect(ISO8601DurationParser.parse("P0D") == nil)
        #expect(ISO8601DurationParser.parse("P00D") == nil)
    }

    @Test func returnsNilForMalformedOutOfOrderDuplicateAndOverflowInputs() {
        let invalidInputs = [
            "",
            "3:42",
            "P",
            "PT",
            "P1DT",
            "PT-3M",
            "PT+3M",
            "PT3.5S",
            "PTM",
            "PT10",
            "P10",
            "P1Y",
            "P1W",
            "P1M",
            "P1H",
            "P1S",
            "PT1D",
            "P1D2H",
            "PT1M2M",
            "PT1S2M",
            "PT1M2H",
            "P1DT2D",
            "pt3m42s",
            " PT3M42S ",
            "PT٣M",
            "PT99999999999999999999S",
            "PT99999999999999999H",
            "P999999999999999D"
        ]

        for input in invalidInputs {
            #expect(ISO8601DurationParser.parse(input) == nil, "Expected nil for \(input)")
        }
    }
}
