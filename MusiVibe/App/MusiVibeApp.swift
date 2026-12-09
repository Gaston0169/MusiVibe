import SwiftData
import SwiftUI

/// Entry point of the MusiVibe iOS 26 application.
@main
struct MusiVibeApp: App {
    @State private var container = AppContainer.live()

    var body: some Scene {
        WindowGroup {
            RootTabView(container: container)
                .modelContainer(container.modelContainer)
        }
    }
}
