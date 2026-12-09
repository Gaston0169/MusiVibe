import Foundation
import SwiftData

/// SwiftData entity persisting normalized search history entries.
@Model
final class SearchHistoryEntity {
    @Attribute(.unique) var normalizedQuery: String
    var displayQuery: String
    var searchedAt: Date

    init(normalizedQuery: String, displayQuery: String, searchedAt: Date) {
        self.normalizedQuery = normalizedQuery
        self.displayQuery = displayQuery
        self.searchedAt = searchedAt
    }

    func toHistoryItem() -> SearchHistoryItem {
        SearchHistoryItem(
            normalizedQuery: normalizedQuery,
            displayQuery: displayQuery,
            searchedAt: searchedAt
        )
    }
}
