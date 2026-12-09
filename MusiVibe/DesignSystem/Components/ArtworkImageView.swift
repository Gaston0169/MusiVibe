import Foundation
import SwiftUI

/// Pure URL filter ensuring artwork thumbnails only load from validated HTTPS media CDNs.
enum ArtworkURLResolver: Sendable {
    static func validatedURL(from url: URL?) -> URL? {
        guard let url else { return nil }
        return try? URLValidator.validate(url, policy: .mediaImage)
    }
}

/// Square rounded artwork thumbnail with strict URL validation and an opaque placeholder fallback.
struct ArtworkImageView: View {
    let url: URL?
    let size: CGFloat
    let cornerRadius: CGFloat
    let placeholderSymbol: String

    init(
        url: URL?,
        size: CGFloat = 56,
        cornerRadius: CGFloat = 8,
        placeholderSymbol: String = "music.note"
    ) {
        self.url = url
        self.size = size
        self.cornerRadius = cornerRadius
        self.placeholderSymbol = placeholderSymbol
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Group {
            if let validatedURL = ArtworkURLResolver.validatedURL(from: url) {
                AsyncImage(url: validatedURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .empty, .failure:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .contentShape(shape)
        .overlay {
            shape
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            AppColors.backgroundSecondary
            Image(systemName: placeholderSymbol)
                .font(.system(size: max(12, size * 0.36), weight: .medium))
                .foregroundStyle(AppColors.labelSecondary)
        }
    }
}
