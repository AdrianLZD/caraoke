import SwiftUI

@main
struct LetrasCarApp: App {
    @Environment(\.scenePhase) private var phase

    init() { Connection.start() }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onOpenURL { SpotifyEvents.shared.handle($0) }
        }
        .onChange(of: phase) { _, new in
            if new == .active { SyncEngine.shared.restoreActivityIfNeeded() }
        }
    }
}
