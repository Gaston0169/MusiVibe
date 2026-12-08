import CoreGraphics

/// Layout, touch-target, and floating-player floor metrics aligned with Apple HIG and YouTube constraints.
enum AppMetrics: Sendable {
    static let minTouchTarget: CGFloat = 44
    static let bezelControlPadding: CGFloat = 12
    static let borderlessControlPadding: CGFloat = 24
    static let screenHorizontalPadding: CGFloat = 16
    static let cardCornerRadius: CGFloat = 16
    static let floatingVideoMinSide: CGFloat = 200
}
