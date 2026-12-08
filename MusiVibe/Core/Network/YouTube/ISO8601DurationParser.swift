import Foundation

/// Overflow-safe parser for YouTube Data API v3 ISO-8601 day/time duration strings (e.g. `"PT3M42S"`).
enum ISO8601DurationParser: Sendable {
    private static let secondsPerMinute = 60
    private static let secondsPerHour = 3_600
    private static let secondsPerDay = 86_400

    /// Parses an ISO-8601 duration (`P[nD][T[nH][nM][nS]]`) into seconds, returning `nil` for `"P0D"` or invalid input.
    static func parse(_ raw: String) -> TimeInterval? {
        let bytes = Array(raw.utf8)
        guard bytes.first == UInt8(ascii: "P"), bytes.count > 1 else {
            return nil
        }

        var index = 1
        var totalSeconds = 0
        var sawTimeSection = false

        if bytes[index] != UInt8(ascii: "T") {
            guard let days = parseASCIIDigits(bytes, index: &index),
                  index < bytes.count,
                  bytes[index] == UInt8(ascii: "D")
            else {
                return nil
            }
            index += 1

            guard let updated = multiplyAndAdd(days, by: secondsPerDay, to: totalSeconds) else {
                return nil
            }
            totalSeconds = updated
        }

        if index < bytes.count {
            guard bytes[index] == UInt8(ascii: "T") else {
                return nil
            }
            index += 1
            sawTimeSection = true

            guard index < bytes.count else {
                return nil
            }

            var minAllowedRank = 0
            while index < bytes.count {
                guard let value = parseASCIIDigits(bytes, index: &index),
                      index < bytes.count
                else {
                    return nil
                }

                let unit = bytes[index]
                index += 1

                let rank: Int
                let multiplier: Int
                switch unit {
                case UInt8(ascii: "H"):
                    rank = 0
                    multiplier = secondsPerHour
                case UInt8(ascii: "M"):
                    rank = 1
                    multiplier = secondsPerMinute
                case UInt8(ascii: "S"):
                    rank = 2
                    multiplier = 1
                default:
                    return nil
                }

                guard rank >= minAllowedRank else {
                    return nil
                }
                minAllowedRank = rank + 1

                guard let updated = multiplyAndAdd(value, by: multiplier, to: totalSeconds) else {
                    return nil
                }
                totalSeconds = updated
            }
        }

        // YouTube returns "P0D" as a sentinel for livestreams with unknown duration.
        if !sawTimeSection && totalSeconds == 0 {
            return nil
        }

        return TimeInterval(totalSeconds)
    }

    private static func parseASCIIDigits(_ bytes: [UInt8], index: inout Int) -> Int? {
        var value = 0
        var digitCount = 0

        while index < bytes.count {
            let byte = bytes[index]
            guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else {
                break
            }
            let digit = Int(byte - UInt8(ascii: "0"))
            let (multiplied, mulOverflow) = value.multipliedReportingOverflow(by: 10)
            let (added, addOverflow) = multiplied.addingReportingOverflow(digit)
            guard !mulOverflow, !addOverflow else {
                return nil
            }
            value = added
            digitCount += 1
            index += 1
        }

        return digitCount > 0 ? value : nil
    }

    private static func multiplyAndAdd(_ value: Int, by multiplier: Int, to total: Int) -> Int? {
        let (product, mulOverflow) = value.multipliedReportingOverflow(by: multiplier)
        guard !mulOverflow else {
            return nil
        }
        let (sum, addOverflow) = total.addingReportingOverflow(product)
        guard !addOverflow else {
            return nil
        }
        return sum
    }
}
