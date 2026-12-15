import SwiftUI

/// An album or YouTube Music playlist (`/browse/<id>`).
struct CollectionDetailView: View {
    let item: MediaCollection

    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState

    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            CollectionHeader(imageURL: item.largeThumbnailURL,
                             title: item.title,
                             subtitle: headerSubtitle) {
                GlassIconButton(systemImage: "plus") {
                    Task {
                        if await library.create(item.title, tracks: tracks) {
                            ui.show("Uloženo do knihovny")
                        }
                    }
                }
                .disabled(tracks.isEmpty)
                Spacer()
                ShuffleButton { player.play(tracks, shuffled: true, context: item.title) }
                PlayCircleButton { player.play(tracks, context: item.title) }
            }
            .driftRow()

            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }.driftRow()
            } else if let error {
                Text(error).foregroundStyle(Theme.secondaryText).driftRow()
            }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track,
                         number: item.isAlbum ? i + 1 : nil,
                         showCover: !item.isAlbum,
                         onTap: { player.play(tracks, startAt: i, context: item.title) })
                    .driftRow()
            }
        }
        .driftList()
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var headerSubtitle: String {
        let kind = item.isAlbum ? "Album" : "Playlist"
        var parts = [kind]
        if !item.subtitle.isEmpty { parts.append(item.subtitle) }
        if !tracks.isEmpty { parts.append(songCount(tracks.count)) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard tracks.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            tracks = try await api.browse(item)
            error = nil
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
    }
}

/// Artist page: top songs (`/artist/<name>/top`) and albums found by name.
struct ArtistView: View {
    let item: MediaCollection

    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var player: PlayerService

    @State private var top: [Track] = []
    @State private var albums: [MediaCollection] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            CollectionHeader(imageURL: item.largeThumbnailURL,
                             circle: true,
                             title: item.title,
                             subtitle: item.subtitle) {
                Button {
                    if let first = top.first { player.startRadio(from: first) }
                } label: {
                    Label("RÁDIO", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.heavy))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(top.isEmpty)
                Spacer()
                ShuffleButton { player.play(top, shuffled: true, context: item.title) }
                PlayCircleButton { player.play(top, context: item.title) }
            }
            .driftRow()

            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }.driftRow()
            } else if let error {
                Text(error).foregroundStyle(Theme.secondaryText).driftRow()
            }

            if !top.isEmpty {
                PosterHeading("Populární").padding(.top, 8).driftRow()
                ForEach(Array(top.enumerated()), id: \.element.id) { i, track in
                    TrackRow(track: track, onTap: {
                        player.play(top, startAt: i, context: item.title)
                    })
                    .driftRow()
                }
            }

            if !albums.isEmpty {
                PosterHeading("Alba").padding(.top, 16).driftRow()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums) { album in
                            NavigationLink(value: Route.collection(album)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    RemoteImage(url: album.largeThumbnailURL, cornerRadius: 3)
                                        .frame(width: 150, height: 150)
                                    Text(album.title)
                                        .font(.footnote.weight(.bold))
                                        .lineLimit(1)
                                    Text(album.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                        .lineLimit(1)
                                }
                                .frame(width: 150)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .driftRow()
            }
        }
        .driftList()
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard top.isEmpty else { return }
        loading = true
        defer { loading = false }
        async let topSongs = api.artistTop(item.title)
        async let found = api.search(item.title, kind: .albums)
        do {
            top = try await topSongs
            error = top.isEmpty ? "U tohoto interpreta se nenašly žádné skladby." : nil
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
        let wanted = item.title.lowercased()
        albums = ((try? await found)?.items ?? []).filter { $0.artist.lowercased() == wanted }
    }
}
