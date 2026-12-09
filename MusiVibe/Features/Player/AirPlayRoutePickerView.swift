import AVKit
import SwiftUI
import UIKit

/// Accessible AirPlay and audio output route picker backed by `AVRoutePickerView`
/// with a guaranteed >=44x44 pt hit target and localized VoiceOver label.
struct AirPlayRoutePickerView: View {
    let tintColor: UIColor
    let activeTintColor: UIColor

    init(
        tintColor: UIColor = .white,
        activeTintColor: UIColor = UIColor(named: "BrandAccent", in: .main, compatibleWith: nil) ?? .systemPink
    ) {
        self.tintColor = tintColor
        self.activeTintColor = activeTintColor
    }

    var body: some View {
        RoutePickerRepresentable(
            tintColor: tintColor,
            activeTintColor: activeTintColor
        )
        .frame(width: AppMetrics.minTouchTarget, height: AppMetrics.minTouchTarget)
        .contentShape(Rectangle())
        .accessibilityLabel(LocalizedStringKey("player.airplay"))
    }
}

private struct RoutePickerRepresentable: UIViewRepresentable {
    let tintColor: UIColor
    let activeTintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.backgroundColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}
