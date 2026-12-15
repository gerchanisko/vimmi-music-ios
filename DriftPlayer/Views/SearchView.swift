import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var api: APIClient
    @EnvironmentObject private var player: PlayerService

    @State private var query = ""
    @State private var kind: SearchKind = .songs
    @State private var tracks: [Track] = []
    @State private var items: [MediaCollection] = []
    @State private var next: String?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    @AppStorage("recentSearches") private var recentStore = ""

    private struct Key: Equatable {
        let query: String
        let kind: SearchKind
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recentSearches: [String] {
        recentStore.split(separator: "\n").map(String.init)
    }

    var body: some View {
        List {
            if trimmed.isEmpty {
                recentSection
            } else {
                kindChips.driftRow()
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                results
            }
        }
        .driftList()
        .navigationTitle("HLEDAT")
        .searchable(text: $query, prompt: "Skladby, alba, interpreti")
        .autocorrectionDisabled()
        .onSubmit(of: .search) { remember(trimmed) }
        .task(id: Key(query: trimmed, kind: kind)) {
            await search()
        }
    }

    // MARK: sections

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(SearchKind.allCases) { k in
                        Button {
                            withAnimation(.spring(duration: 0.3)) { kind = k }
                        } label: {
                            Text(k.title.uppercased())
                                .font(.caption.weight(.heavy))
                                .tracking(0.8)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .foregroundStyle(.white)
                                .glassEffect(kind == k ? .regular.tint(Theme.accent).interactive() : .regular.interactive(),
                                             in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        if recentSearches.isEmpty {
            ContentUnavailableView("Najdi svou hudbu",
                                   systemImage: "magnifyingglass",
                                   description: Text("Skladby, alba, interpreti a playlisty z YouTube Music."))
                .driftRow()
        } else {
            Section {
                ForEach(recentSearches, id: \.self) { term in
                    Button {
                        query = term
                    } label: {
                        Label(term, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.white)
                    }
                    .driftRow()
                }
                Button("Vymazat historii hledání") { recentStore = "" }
                    .foregroundStyle(Theme.secondaryText)
                    .driftRow()
            } header: {
                PosterHeading("Naposledy hledané", size: 18).foregroundStyle(.white)
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if let error {
            Text(error)
                .foregroundStyle(Theme.secondaryText)
                .driftRow()
        } else if loading && tracks.isEmpty && items.isEmpty {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.top, 40)
                .driftRow()
        } else if tracks.isEmpty && items.isEmpty {
            ContentUnavailableView.search(text: trimmed).driftRow()
        } else if kind == .songs {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track, onTap: {
                    remember(trimmed)
                    player.play(tracks, startAt: i, context: "Hledání · \(trimmed)")
                })
                .driftRow()
                .onAppear {
                    if i == tracks.count - 1 { Task { await loadMore() } }
                }
            }
            if loadingMore {
                HStack { Spacer(); ProgressView(); Spacer() }.driftRow()
            }
        } else {
            ForEach(items) { item in
                NavigationLink(value: item.isArtist ? Route.artist(item) : Route.collection(item)) {
                    CollectionRow(item: item)
                }
                .simultaneousGesture(TapGesture().onEnded { remember(trimmed) })
                .driftRow()
            }
        }
    }

    // MARK: loading

    private func search() async {
        let q = trimmed
        guard !q.isEmpty else {
            tracks = []
            items = []
            next = nil
            error = nil
            return
        }
        // debounce typing: a new keystroke cancels this task
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await api.search(q, kind: kind)
            guard !Task.isCancelled else { return }
            tracks = r.tracks
            items = r.items
            next = r.next
            error = nil
        } catch {
            if !error.isCancellation {
                self.error = error.localizedDescription
                tracks = []
                items = []
            }
        }
    }

    private func loadMore() async {
        guard kind == .songs, let token = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let r = try await api.searchMore(token)
            let known = Set(tracks.map(\.id))
            tracks += r.tracks.filter { !known.contains($0.id) }
            next = r.next
        } catch {
            next = nil
        }
    }

    private func remember(_ term: String) {
        guard !term.isEmpty else { return }
        var list = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        list.insert(term, at: 0)
        recentStore = list.prefix(10).joined(separator: "\n")
    }
}

struct CollectionRow: View {
    let item: MediaCollection

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: item.thumbnailURL,
                        cornerRadius: item.isArtist ? 28 : 4,
                        placeholderSymbol: item.isArtist ? "person.fill" : "square.stack")
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(kindLabel + (item.subtitle.isEmpty ? "" : " · " + item.subtitle))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private var kindLabel: String {
        if item.isArtist { return "Interpret" }
        return item.isAlbum ? "Album" : "Playlist"
    }
}
