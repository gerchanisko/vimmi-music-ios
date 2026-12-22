import SwiftUI

@main
struct DriftPlayerApp: App {
    @StateObject private var api: APIClient
    @StateObject private var recents: RecentsStore
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerService
    @StateObject private var stats: ListeningStats
    @StateObject private var ui = UIState()
    @StateObject private var updates = UpdateChecker()
    @StateObject private var theme = ThemeStore()
    @StateObject private var admin = AdminStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Theme.registerFonts()
        let api = APIClient()
        let recents = RecentsStore()
        let stats = ListeningStats()
        _api = StateObject(wrappedValue: api)
        _recents = StateObject(wrappedValue: recents)
        _stats = StateObject(wrappedValue: stats)
        _library = StateObject(wrappedValue: LibraryStore(api: api))
        _player = StateObject(wrappedValue: PlayerService(api: api, recents: recents, stats: stats))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // Theme colours are read while drawing, so a new palette
                // rebuilds the screens (Settings stays open above them).
                .id(theme.palette.id)
                .sheet(isPresented: $ui.showSettings) {
                    NavigationStack { SettingsView() }
                        .tint(theme.palette.accent)
                }
                .environmentObject(api)
                .environmentObject(recents)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(stats)
                .environmentObject(ui)
                .environmentObject(updates)
                .environmentObject(theme)
                .environmentObject(admin)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { Task { await updates.checkQuietly() } }
                    if phase != .active { stats.save() }
                }
                .preferredColorScheme(.dark)
                // xtool builds skip the asset catalog, so set the accent here too
                .tint(theme.palette.accent)
        }
    }
}
