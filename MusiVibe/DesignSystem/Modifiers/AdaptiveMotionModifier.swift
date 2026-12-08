import SwiftUI

/// Motion specification resolved against `accessibilityReduceMotion`.
enum AppMotionSpec: Equatable, Sendable {
    case spring(duration: Double, bounce: Double)
    case reducedEase(duration: Double)
}

/// Adaptive animation and transition tokens respecting Reduce Motion.
enum AppMotion: Sendable {
    static func spec(reduceMotion: Bool) -> AppMotionSpec {
        reduceMotion ? .reducedEase(duration: 0.2) : .spring(duration: 0.38, bounce: 0.2)
    }

    static func standardSpring(reduceMotion: Bool) -> Animation {
        switch spec(reduceMotion: reduceMotion) {
        case .spring(let duration, let bounce):
            return .spring(duration: duration, bounce: bounce)
        case .reducedEase(let duration):
            return .easeInOut(duration: duration)
        }
    }

    @MainActor
    static func playerTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }
}
