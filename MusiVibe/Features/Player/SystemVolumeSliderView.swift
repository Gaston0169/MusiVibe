import MediaPlayer
import SwiftUI
import UIKit

/// Accessible hardware volume control backed by Apple's `MPVolumeView` flanked by low/high speaker icons.
struct SystemVolumeSliderView: View {
    private static let iconColor = Color.white.opacity(0.55)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Self.iconColor)
                .accessibilityHidden(true)

            VolumeSliderRepresentable()
                .frame(height: 28)
                .accessibilityLabel(LocalizedStringKey("player.volume.label"))

            Image(systemName: "speaker.wave.3.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Self.iconColor)
                .accessibilityHidden(true)
        }
        .frame(minHeight: AppMetrics.minTouchTarget)
    }
}

private struct VolumeSliderRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: .zero)
        volumeView.tintColor = .white
        volumeView.backgroundColor = .clear
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.tintColor = .white
    }
}
