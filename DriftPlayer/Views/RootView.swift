import SwiftUI

struct RootView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState

    private enum TabID: Hashable { case home, library, search }
    @State private var tab = TabID.home

    var body: some View {
        TabView(selection: $tab) {
            Tab("Domů", systemImage: "house.fill", value: TabID.home) {
                stack { HomeView() }
            }
            Tab("Knihovna", systemImage: "square.stack.fill", value: TabID.library) {
                stack { LibraryView() }
            }
            Tab(value: TabID.search, role: .search) {
                stack { SearchView() }
            }
        }
        .tint(Theme.accent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: player.current != nil) {
            MiniPlayerView()
        }
        .environment(\.addToPlaylist, AddToPlaylistAction { ui.addToPlaylist = TrackBatch(tracks: $0) })
        .sheet(isPresented: $ui.showNowPlaying) {
            NowPlayingView()
        }
        .fullScreenCover(isPresented: $ui.showRecap) {
            RecapView(year: ListeningStats.recapYear)
        }
        .sheet(item: $ui.addToPlaylist) { batch in
            AddToPlaylistSheet(batch: batch)
        }
        .overlay(alignment: .top) {
            if let toast = ui.toast { ToastView(message: toast) }
        }
        .task {
            await library.refresh()
        }
        .onChange(of: player.errorMessage) { _, message in
            if let message { ui.show(message) }
        }
        .onChange(of: library.lastError) { _, message in
            if let message {
                ui.show(message)
                library.lastError = nil
            }
        }
    }

    private func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content().withRoutes()
        }
    }
}

/// The glass bar above the tabs (iOS 26 bottom accessory). It shrinks into
/// the tab bar row when the bar minimizes on scroll.
struct MiniPlayerView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var ui: UIState
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        if let track = player.current {
            HStack(spacing: 10) {
                RemoteImage(url: Covers.url(track.id, size: 120), cornerRadius: 6)
                    .frame(width: 34, height: 34)
                    .overlay(alignment: .bottom) {
                        // thin progress line on the cover's bottom edge
                        GeometryReader { geo in
                            Rectangle()
                                .fill(Theme.accent)
                                .frame(width: geo.size.width * progress, height: 2.5)
                        }
                        .frame(height: 2.5)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if placement != .inline {
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        if player.isBuffering {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                if placement != .inline {
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
            .onTapGesture { ui.showNowPlaying = true }
        }
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(max(player.currentTime / player.duration, 0), 1))
    }
}
