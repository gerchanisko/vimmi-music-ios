import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var ui: UIState
    @Environment(\.dismiss) private var dismiss

    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showQueue = false
    @State private var addBatch: TrackBatch?

    var body: some View {
        Group {
            if let track = player.current {
                content(track)
            } else {
                ContentUnavailableView("Nic nehraje", systemImage: "music.note")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // a background never affects layout; as a ZStack sibling the square
        // cover was wider than the screen and pushed the controls off it
        .background { backdrop }
        // this view is itself a sheet, so its own sheets present from here
        .environment(\.addToPlaylist, AddToPlaylistAction { addBatch = TrackBatch(tracks: $0) })
        .sheet(isPresented: $showQueue) {
            QueueView()
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $addBatch) { batch in
            AddToPlaylistSheet(batch: batch)
        }
        .overlay(alignment: .top) {
            if let toast = ui.toast { ToastView(message: toast) }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
    }

    /// The cover itself, blown up and blurred, under a dark wash.
    private var backdrop: some View {
        ZStack {
            Theme.background
            if let art = player.artwork {
                Color.clear
                    .overlay {
                        Image(uiImage: art)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 70)
                            .scaleEffect(1.4)
                    }
                    .clipped()
                    .opacity(0.75)
                    .transition(.opacity)
            }
            LinearGradient(colors: [player.backdrop.opacity(0.35), .black.opacity(0.35), .black.opacity(0.9)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.6), value: player.artwork)
        .ignoresSafeArea()
    }

    private func content(_ track: Track) -> some View {
        VStack(spacing: 0) {
            header(track)
            Spacer(minLength: 14)
            RemoteImage(url: Covers.url(track.id), cornerRadius: 2)
                .aspectRatio(1, contentMode: .fit)
                .posterShadow(14)
                .padding(.trailing, 14)
                .padding(.bottom, 14)
                .scaleEffect(player.isPlaying ? 1 : 0.86)
                .animation(.spring(duration: 0.5, bounce: 0.3), value: player.isPlaying)
            Spacer(minLength: 22)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(track.title)
                        .font(Theme.display(24, relativeTo: .title2))
                        .tracking(-0.4)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer()
                LikeButton(track: track, size: .title2)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
            }

            scrubber.padding(.top, 22)
            controls.padding(.top, 18)

            GlassEffectContainer(spacing: 12) {
                HStack {
                    AirPlayButton()
                        .frame(width: 26, height: 26)
                        .frame(width: 48, height: 48)
                        .glassEffect(.regular.interactive(), in: .circle)
                    Spacer()
                    Button { showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.title3.weight(.semibold))
                            .frame(width: 48, height: 48)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white)
            .padding(.top, 20)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private func header(_ track: Track) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                Spacer()
                VStack(spacing: 3) {
                    Text("HRAJE Z")
                        .font(.caption2.weight(.heavy))
                        .tracking(1.2)
                        .foregroundStyle(Theme.accent)
                    Text(player.context.isEmpty ? (track.album ?? track.artist) : player.context)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                Spacer()
                Menu {
                    TrackMenuItems(track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.top, 14)
    }

    private var shownTime: Double { scrubbing ? scrubValue : player.currentTime }

    /// Thick red bar that grows while you drag it.
    private var scrubber: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let total = max(player.duration, 1)
                let fraction = CGFloat(min(max(shownTime / total, 0), 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(geo.size.width * fraction, scrubbing ? 10 : 6))
                }
                .frame(height: scrubbing ? 12 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !scrubbing { scrubbing = true }
                            let f = min(max(value.location.x / geo.size.width, 0), 1)
                            scrubValue = Double(f) * total
                        }
                        .onEnded { _ in
                            player.seek(to: scrubValue)
                            scrubbing = false
                        }
                )
                .animation(.spring(duration: 0.25), value: scrubbing)
            }
            .frame(height: 22)
            HStack {
                Text(formatTime(shownTime))
                Spacer()
                Text("-" + formatTime(max(player.duration - shownTime, 0)))
            }
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(scrubbing ? 1 : 0.6))
        }
    }

    private var controls: some View {
        HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(player.shuffle ? Theme.accent : .white.opacity(0.75))
                    .frame(width: 44, height: 44)
            }
            Spacer()
            GlassEffectContainer(spacing: 18) {
                HStack(spacing: 18) {
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill")
                            .font(.title2)
                            .frame(width: 62, height: 62)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    Button { player.togglePlayPause() } label: {
                        ZStack {
                            if player.isBuffering {
                                ProgressView().tint(.white).controlSize(.large)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 34, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .frame(width: 84, height: 84)
                        .glassEffect(.regular.tint(Theme.accent).interactive(), in: .circle)
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                            .frame(width: 62, height: 62)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                }
            }
            Spacer()
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.75) : Theme.accent)
                    .frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}

struct QueueView: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let track = player.current {
                    Section {
                        TrackRow(track: track)
                            .driftRow()
                    } header: {
                        PosterHeading("Právě hraje", size: 17).foregroundStyle(.white)
                    }
                }
                Section {
                    ForEach(Array(player.upNext.enumerated()), id: \.element.id) { offset, item in
                        TrackRow(track: item.track, onTap: {
                            if let index = player.index { player.jump(to: index + 1 + offset) }
                        })
                        .driftRow()
                    }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    .onDelete { player.removeUpcoming(at: $0) }
                } header: {
                    PosterHeading(player.context.isEmpty ? "Další na řadě" : "Další · \(player.context)", size: 17)
                        .foregroundStyle(.white)
                }
            }
            .driftList()
            .navigationTitle("Fronta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Hotovo") { dismiss() } }
            }
        }
    }
}
