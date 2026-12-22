import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var recents: RecentsStore
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var ui: UIState

    @State private var mix: [Track] = []
    @State private var mixSeed: String?

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Dobré\nráno"
        case 12..<18: return "Dobré\nodpoledne"
        default: return "Dobrý\nvečer"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                UpdateBanner().padding(.horizontal)
                RecapBanner().padding(.horizontal)
                if !library.playlists.isEmpty {
                    shortcuts
                }
                if !recents.tracks.isEmpty {
                    carousel("Naposledy hrané", tracks: Array(recents.tracks.prefix(15)), context: "Naposledy hrané")
                }
                if !mix.isEmpty, let seed = recents.tracks.first {
                    carousel("Namícháno pro tebe", tracks: mix, context: "Rádio · \(seed.title)", big: true)
                }
                if recents.tracks.isEmpty && library.playlists.isEmpty {
                    ContentUnavailableView("Pusť si něco",
                                           systemImage: "music.note",
                                           description: Text("Vyhledej skladbu nebo si v Knihovně naimportuj playlist."))
                }
            }
            .padding(.vertical)
        }
        .ambientBackground()
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            await library.refresh()
            await loadMix(force: true)
        }
        .task(id: recents.tracks.first?.id) {
            await loadMix(force: false)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Text("VIMMI")
                        .font(Theme.display(15))
                        .tracking(0.5)
                    Circle().fill(Theme.accent).frame(width: 7, height: 7)
                    Text("MUSIC")
                        .font(.caption.weight(.heavy))
                        .tracking(2)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                GlassIconButton(systemImage: "gearshape") { ui.showSettings = true }
            }
            Text(greeting.uppercased())
                .font(Theme.display(46, relativeTo: .largeTitle))
                .tracking(-1.2)
                .lineSpacing(-6)
                .minimumScaleFactor(0.6)
            Rectangle().fill(.white).frame(height: 3)
                .appear(delay: 0.2, from: .leading)
        }
        .padding(.horizontal)
    }

    /// Two-column grid of library playlists, as glass tiles.
    private var shortcuts: some View {
        GlassEffectContainer(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(library.playlists.prefix(8)) { summary in
                    NavigationLink(value: Route.libraryPlaylist(summary.name)) {
                        HStack(spacing: 10) {
                            PlaylistCover(summary: summary)
                                .frame(width: 58, height: 58)
                            Text(playlistTitle(summary.name))
                                .font(.footnote.weight(.bold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal)
    }

    private func carousel(_ title: String, tracks: [Track], context: String, big: Bool = false) -> some View {
        let side: CGFloat = big ? 170 : 140
        return VStack(alignment: .leading, spacing: 14) {
            PosterHeading(title).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                        VStack(alignment: .leading, spacing: 8) {
                            RemoteImage(url: Covers.url(track.id, size: 360), cornerRadius: 3)
                                .frame(width: side, height: side)
                                .overlay(alignment: .bottomTrailing) {
                                    if player.current?.id == track.id {
                                        NowPlayingBars(playing: player.isPlaying)
                                            .padding(8)
                                            .glassEffect(.regular, in: .circle)
                                            .padding(8)
                                    }
                                }
                            Text(track.title)
                                .font(.footnote.weight(.bold))
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                        }
                        .frame(width: side)
                        .contentShape(Rectangle())
                        .onTapGesture { player.play(tracks, startAt: i, context: context) }
                        .contextMenu { TrackMenuItems(track: track) }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// Radio from the last song played here, as a "made for you" row.
    private func loadMix(force: Bool) async {
        guard let seed = recents.tracks.first?.id else { return }
        if !force && seed == mixSeed { return }
        do {
            let tracks = try await api.radio(seed)
            mix = Array(tracks.dropFirst().prefix(20))
            mixSeed = seed
        } catch {
            // Home stays usable without the mix row
        }
    }
}
