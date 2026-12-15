import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState

    @State private var showNew = false
    @State private var newName = ""
    @State private var showImport = false
    @State private var pendingDelete: PlaylistSummary?

    private var liked: PlaylistSummary? { library.playlists.first(where: \.isLiked) }

    var body: some View {
        List {
            NavigationLink(value: Route.libraryPlaylist(likedSongsName)) {
                LibraryRow(summary: liked, name: likedSongsName)
            }
            .driftRow()

            ForEach(library.userPlaylists) { summary in
                NavigationLink(value: Route.libraryPlaylist(summary.name)) {
                    LibraryRow(summary: summary, name: summary.name)
                }
                .driftRow()
                .swipeActions {
                    Button(role: .destructive) { pendingDelete = summary } label: {
                        Label("Smazat", systemImage: "trash")
                    }
                }
            }
        }
        .driftList()
        .navigationTitle("KNIHOVNA")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = ""; showNew = true } label: {
                        Label("Nový playlist", systemImage: "music.note.list")
                    }
                    Button { showImport = true } label: {
                        Label("Importovat z odkazu", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { ui.showSettings = true } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .refreshable { await library.refresh() }
        .alert("Nový playlist", isPresented: $showNew) {
            TextField("Název", text: $newName)
            Button("Vytvořit") {
                let name = newName
                Task { if await library.create(name) { ui.show("Vytvořeno: \(name)") } }
            }
            Button("Zrušit", role: .cancel) {}
        }
        .confirmationDialog("Smazat „\(pendingDelete?.name ?? "")“?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Smazat playlist", role: .destructive) {
                if let name = pendingDelete?.name {
                    Task { await library.delete(name) }
                }
                pendingDelete = nil
            }
        }
        .sheet(isPresented: $showImport) { ImportView() }
    }
}

private struct LibraryRow: View {
    let summary: PlaylistSummary?
    let name: String

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if name == likedSongsName {
                    LikedSongsCover()
                } else {
                    PlaylistCover(summary: summary)
                }
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlistTitle(name))
                    .font(Theme.display(17, relativeTo: .headline))
                    .lineLimit(1)
                Text("PLAYLIST · \(songCount(summary?.count ?? 0))".uppercased())
                    .font(.caption2.weight(.heavy))
                    .tracking(0.8)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

/// One of the user's own playlists (or Liked Songs), editable.
struct LibraryPlaylistView: View {
    @State private var name: String

    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var error: String?
    @State private var showRename = false
    @State private var renameText = ""

    init(name: String) {
        _name = State(initialValue: name)
    }

    private var isLiked: Bool { name == likedSongsName }

    var body: some View {
        List {
            CollectionHeader(imageURL: tracks.first.flatMap { Covers.url($0.id, size: 600) },
                             title: playlistTitle(name),
                             subtitle: songCount(tracks.count)) {
                Spacer()
                ShuffleButton { player.play(tracks, shuffled: true, context: playlistTitle(name)) }
                PlayCircleButton { player.play(tracks, context: playlistTitle(name)) }
            }
            .driftRow()
            .moveDisabled(true)
            .deleteDisabled(true)

            if loading && tracks.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.driftRow()
            } else if let error {
                Text(error).foregroundStyle(Theme.secondaryText).driftRow()
            } else if tracks.isEmpty {
                Text(isLiked ? "Tady se objeví skladby, které si dáš do oblíbených." : "Skladby přidáš přes nabídku … u kterékoli skladby.")
                    .foregroundStyle(Theme.secondaryText)
                    .driftRow()
            }

            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track,
                         onTap: { player.play(tracks, startAt: i, context: playlistTitle(name)) },
                         onRemove: { Task { await remove([track]) } })
                    .driftRow()
            }
            .onDelete { offsets in
                let doomed = offsets.map { tracks[$0] }
                Task { await remove(doomed) }
            }
            .onMove { source, destination in
                tracks.move(fromOffsets: source, toOffset: destination)
                Task { await saveOrder() }
            }
        }
        .driftList()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            if !isLiked {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { renameText = name; showRename = true } label: {
                            Label("Přejmenovat", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            Task {
                                await library.delete(name)
                                dismiss()
                            }
                        } label: {
                            Label("Smazat playlist", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .alert("Přejmenovat playlist", isPresented: $showRename) {
            TextField("Název", text: $renameText)
            Button("Uložit") { Task { await rename(to: renameText) } }
            Button("Zrušit", role: .cancel) {}
        }
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: library.version) { _, _ in
            Task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            tracks = try await api.playlist(name).tracks
            error = nil
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
    }

    private func remove(_ doomed: [Track]) async {
        let ids = Set(doomed.map(\.id))
        tracks.removeAll { ids.contains($0.id) }
        do {
            for track in doomed {
                if isLiked {
                    try await api.unlike(track.id)
                } else {
                    try await api.removeTrack(track.id, from: name)
                }
            }
        } catch {
            ui.show(error.localizedDescription)
        }
        await library.changed()
    }

    private func saveOrder() async {
        do {
            try await api.updatePlaylist(name, tracks: tracks)
        } catch {
            ui.show(error.localizedDescription)
            await load()
        }
    }

    private func rename(to newName: String) async {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName != name else { return }
        do {
            let updated = try await api.updatePlaylist(name, rename: trimmedName)
            name = updated.name
            await library.changed()
        } catch {
            ui.show(error.localizedDescription)
        }
    }
}

struct AddToPlaylistSheet: View {
    let batch: TrackBatch

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button { newName = ""; showNew = true } label: {
                    Label("Nový playlist", systemImage: "plus")
                        .foregroundStyle(.white)
                }
                .driftRow()

                ForEach(library.playlists) { summary in
                    Button {
                        Task {
                            if await library.add(batch.tracks, to: summary.name) {
                                ui.show("Přidáno do: \(playlistTitle(summary.name))")
                                dismiss()
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistCover(summary: summary).frame(width: 48, height: 48)
                            VStack(alignment: .leading) {
                                Text(playlistTitle(summary.name)).foregroundStyle(.white)
                                Text(songCount(summary.count))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .driftRow()
                }
            }
            .driftList()
            .navigationTitle("Přidat do playlistu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Zrušit") { dismiss() } }
            }
            .alert("Nový playlist", isPresented: $showNew) {
                TextField("Název", text: $newName)
                Button("Vytvořit") {
                    let name = newName
                    Task {
                        if await library.create(name, tracks: batch.tracks) {
                            ui.show("Přidáno do: \(name)")
                            dismiss()
                        }
                    }
                }
                Button("Zrušit", role: .cancel) {}
            }
            .task { await library.refresh() }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Paste a YouTube / YouTube Music link, then play it or keep it as a playlist.
struct ImportView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var url = ""
    @State private var name = "Importováno"
    @State private var tracks: [Track] = []
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://music.youtube.com/playlist?list=…", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await runImport() }
                    } label: {
                        HStack {
                            Text("Načíst skladby")
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || working)
                } footer: {
                    Text("Odkaz na playlist, album nebo video z YouTube či YouTube Music.")
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }

                if !tracks.isEmpty {
                    Section("Nalezeno: \(songCount(tracks.count))") {
                        Button("Přehrát hned") {
                            player.play(tracks, context: playlistTitle(name))
                            dismiss()
                        }
                        TextField("Název playlistu", text: $name)
                        Button("Uložit do knihovny") {
                            Task {
                                if await library.create(name, tracks: tracks) {
                                    ui.show("Uloženo: \(name)")
                                    dismiss()
                                }
                            }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Zavřít") { dismiss() } }
            }
        }
    }

    private func runImport() async {
        working = true
        defer { working = false }
        error = nil
        do {
            tracks = try await api.importURL(url.trimmingCharacters(in: .whitespacesAndNewlines))
            if tracks.isEmpty { error = "V odkazu se nenašlo nic k přehrání." }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
