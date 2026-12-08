import Foundation
import Synchronization
@testable import MusiVibe

final class TestClock: TimeProviding {
    private let currentDate: Mutex<Date>

    init(initialDate: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.currentDate = Mutex(initialDate)
    }

    func now() -> Date {
        currentDate.withLock { $0 }
    }

    func advance(by seconds: TimeInterval) {
        currentDate.withLock { $0 = $0.addingTimeInterval(seconds) }
    }

    func set(_ date: Date) {
        currentDate.withLock { $0 = date }
    }
}
