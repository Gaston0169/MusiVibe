import SwiftUI
import UIKit

/// Semantic color tokens backed by Asset Catalog sets and dynamic UIKit system colors.
enum AppColors: Sendable {
    static let brandAccent = Color("BrandAccent", bundle: .main)
    static let primaryActionFill = Color("PrimaryActionFill", bundle: .main)
    static let playerDimScrim = Color("PlayerDimScrim", bundle: .main)

    static let backgroundPrimary = Color(uiColor: .systemBackground)
    static let backgroundSecondary = Color(uiColor: .secondarySystemBackground)
    static let backgroundElevated = Color(uiColor: .tertiarySystemBackground)

    static let labelPrimary = Color.primary
    static let labelSecondary = Color.secondary
}
