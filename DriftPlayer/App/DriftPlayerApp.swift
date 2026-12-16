import SwiftUI

@main
struct DriftPlayerApp: App {
    @StateObject private var api: APIClient
    @StateObject private var recents: RecentsStore
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerService
    @StateObject private var ui = UIState()
    @StateObject private var updates = UpdateChecker()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Theme.registerFonts()
        let api = APIClient()
        let recents = RecentsStore()
        _api = StateObject(wrappedValue: api)
        _recents = StateObject(wrappedValue: recents)
        _library = StateObject(wrappedValue: LibraryStore(api: api))
        _player = StateObject(wrappedValue: PlayerService(api: api, recents: recents))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(api)
                .environmentObject(recents)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(ui)
                .environmentObject(updates)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { Task { await updates.checkQuietly() } }
                }
                .preferredColorScheme(.dark)
                // xtool builds skip the asset catalog, so set the accent here too
                .tint(Theme.accent)
        }
    }
}
