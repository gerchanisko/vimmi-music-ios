import AVKit
import CoreText
import SwiftUI

/// Vimmi's "Plakát" look: black, white and a signal colour, Archivo Black
/// headlines, hard offset shadows, with iOS liquid glass on top. The signal
/// colour and the dark grounds come from the palette picked in Settings.
enum Theme {
    /// Set by `ThemeStore`; the root view is rebuilt when it changes.
    static var current = Palette.saved

    static var accent: Color { current.accent }
    static var accentDeep: Color { current.accentDeep }
    static var accentDark: Color { current.accentDark }
    /// Text and icons drawn on the accent colour.
    static var onAccent: Color { current.onAccent }
    static var background: Color { current.background }
    static var surface: Color { current.surface }
    static var elevated: Color { current.elevated }
    static let secondaryText = Color(red: 0.66, green: 0.66, blue: 0.66)

    static let displayFont = "ArchivoBlack-Regular"

    /// Archivo Black, scaled with Dynamic Type.
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(displayFont, size: size, relativeTo: style)
    }

    /// Registers the bundled fonts once at launch.
    static func registerFonts() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let urls = (bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
            + (bundle.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        // big navigation titles in the poster face too
        if let large = UIFont(name: displayFont, size: 34), let small = UIFont(name: displayFont, size: 17) {
            let nav = UINavigationBar.appearance()
            nav.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large),
                                            .kern: -0.8]
            nav.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: small)]
        }
    }
}

/// Uppercase poster headline with a red block in front, like vimmi.space.
struct PosterHeading: View {
    let text: String
    var size: CGFloat = 22

    init(_ text: String, size: CGFloat = 22) {
        self.text = text
        self.size = size
    }

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: size * 0.42, height: size * 0.42)
            Text(text.uppercased())
                .font(Theme.display(size))
                .tracking(-0.4)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

extension View {
    /// The hard red offset shadow from the Vimmi website.
    func posterShadow(_ offset: CGFloat = 10, color: Color = Theme.accent) -> some View {
        background(color.offset(x: offset, y: offset))
    }

    /// A soft red light from the top so the glass has something to bend.
    func ambientBackground(_ color: Color = Theme.accent) -> some View {
        background {
            ZStack(alignment: .top) {
                Theme.background
                RadialGradient(colors: [color.opacity(0.32), color.opacity(0.08), .clear],
                               center: .topLeading, startRadius: 10, endRadius: 520)
                    .frame(height: 620)
            }
            .ignoresSafeArea()
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - app-wide UI state

struct TrackBatch: Identifiable {
    let id = UUID()
    let tracks: [Track]
}

@MainActor
final class UIState: ObservableObject {
    @Published var showNowPlaying = false
    @Published var showSettings = false
    @Published var showRecap = false
    @Published var addToPlaylist: TrackBatch?
    @Published private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    func show(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.3)) { toast = message }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { toast = nil }
        }
    }
}

/// Lets a screen that is itself a sheet (Now Playing) show "Add to playlist"
/// on top of itself instead of on the root view.
struct AddToPlaylistAction {
    let run: ([Track]) -> Void
    func callAsFunction(_ tracks: [Track]) { run(tracks) }
}

private struct AddToPlaylistKey: EnvironmentKey {
    static let defaultValue = AddToPlaylistAction { _ in }
}

extension EnvironmentValues {
    var addToPlaylist: AddToPlaylistAction {
        get { self[AddToPlaylistKey.self] }
        set { self[AddToPlaylistKey.self] = newValue }
    }
}

// MARK: - routes

enum Route: Hashable {
    case collection(MediaCollection)
    case artist(MediaCollection)
    case libraryPlaylist(String)
}

extension View {
    func withRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .collection(let item): CollectionDetailView(item: item)
            case .artist(let item): ArtistView(item: item)
            case .libraryPlaylist(let name): LibraryPlaylistView(name: name)
            }
        }
    }

    /// Dark list look used on every screen.
    func driftList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .ambientBackground()
    }

    func driftRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: - images

struct RemoteImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 4
    var placeholderSymbol = "music.note"
    @State private var image: UIImage?

    init(url: URL?, cornerRadius: CGFloat = 4, placeholderSymbol: String = "music.note") {
        self.url = url
        self.cornerRadius = cornerRadius
        self.placeholderSymbol = placeholderSymbol
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cached($0) })
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.elevated
                        Image(systemName: placeholderSymbol)
                            .font(.title3)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                if let hit = ImagePipeline.shared.cached(url) {
                    image = hit
                    return
                }
                let loaded = await ImagePipeline.shared.image(for: url)
                if !Task.isCancelled { image = loaded }
            }
    }
}

/// Cover for a library playlist: the Liked Songs gradient or its first song.
struct PlaylistCover: View {
    let summary: PlaylistSummary?

    var body: some View {
        if summary?.isLiked == true {
            LikedSongsCover()
        } else {
            RemoteImage(url: summary?.cover.flatMap { Covers.url($0, size: 300) },
                        placeholderSymbol: "music.note.list")
        }
    }
}

struct LikedSongsCover: View {
    var body: some View {
        GeometryReader { geo in
            LinearGradient(colors: [Theme.accent, Theme.accentDeep, Theme.accentDark],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay {
                    Image(systemName: "heart.fill")
                        .font(.system(size: geo.size.width * 0.38, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Little red bars that move while the song plays.
struct NowPlayingBars: View {
    let playing: Bool
    var body: some View {
        Image(systemName: "waveform")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.accent)
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: playing)
    }
}

// MARK: - tracks

struct TrackRow: View {
    let track: Track
    var number: Int?
    var showCover = true
    var onTap: () -> Void = {}
    var onRemove: (() -> Void)?

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore

    private var isCurrent: Bool { player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                if showCover {
                    RemoteImage(url: Covers.url(track.id, size: 120))
                        .frame(width: 50, height: 50)
                        .overlay {
                            if isCurrent {
                                ZStack {
                                    Color.black.opacity(0.55)
                                    NowPlayingBars(playing: player.isPlaying)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                } else if let number {
                    Group {
                        if isCurrent {
                            NowPlayingBars(playing: player.isPlaying)
                        } else {
                            Text("\(number)")
                                .font(Theme.display(15, relativeTo: .subheadline))
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .frame(width: 28)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(isCurrent ? Theme.accent : .white)
                    HStack(spacing: 4) {
                        if library.isLiked(track.id) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.accent)
                        }
                        Text(showCover ? track.subtitle : track.artist)
                            .lineLimit(1)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            Menu {
                TrackMenuItems(track: track, onRemove: onRemove)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .contextMenu {
            TrackMenuItems(track: track, onRemove: onRemove)
        }
    }
}

struct TrackMenuItems: View {
    let track: Track
    var onRemove: (() -> Void)?

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.addToPlaylist) private var addToPlaylist

    var body: some View {
        Button {
            player.playNext(track)
            ui.show("Hraje jako další")
        } label: {
            Label("Přehrát jako další", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button {
            player.addToQueue(track)
            ui.show("Přidáno do fronty")
        } label: {
            Label("Přidat do fronty", systemImage: "text.append")
        }
        Button {
            player.startRadio(from: track)
        } label: {
            Label("Spustit rádio", systemImage: "dot.radiowaves.left.and.right")
        }
        Divider()
        Button {
            Task { await library.toggleLike(track) }
        } label: {
            if library.isLiked(track.id) {
                Label("Odebrat z oblíbených", systemImage: "heart.slash")
            } else {
                Label("Přidat do oblíbených", systemImage: "heart")
            }
        }
        Button {
            addToPlaylist([track])
        } label: {
            Label("Přidat do playlistu…", systemImage: "text.badge.plus")
        }
        if let onRemove {
            Button(role: .destructive, action: onRemove) {
                Label("Odebrat z playlistu", systemImage: "trash")
            }
        }
    }
}

struct LikeButton: View {
    let track: Track
    var size: Font = .title3
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        let liked = library.isLiked(track.id)
        Button {
            Task { await library.toggleLike(track) }
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(size)
                .foregroundStyle(liked ? Theme.accent : .white)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
    }
}

/// Big red glass play button used in collection headers.
struct PlayCircleButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .glassEffect(.regular.tint(Theme.accent).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }
}

struct ShuffleButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "shuffle")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }
}

/// Small round glass button for secondary actions (save, radio, …).
struct GlassIconButton: View {
    let systemImage: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .glassEffect(tint.map { Glass.regular.tint($0).interactive() } ?? .regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }
}

/// Header of album / playlist / artist screens: poster cover with the red
/// offset shadow, a big Archivo title and glass actions.
struct CollectionHeader<Actions: View>: View {
    let imageURL: URL?
    var circle = false
    let title: String
    let subtitle: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Spacer()
                Group {
                    if circle {
                        RemoteImage(url: imageURL, cornerRadius: 120, placeholderSymbol: "person.fill")
                            .frame(width: 230, height: 230)
                            .background(Circle().fill(Theme.accent).offset(x: 10, y: 10))
                    } else {
                        RemoteImage(url: imageURL, cornerRadius: 2, placeholderSymbol: "music.note.list")
                            .frame(width: 230, height: 230)
                            .posterShadow(12)
                    }
                }
                .padding(.trailing, 12)
                Spacer()
            }
            .padding(.top, 12)
            .padding(.bottom, 8)
            Text(title)
                .font(Theme.display(30, relativeTo: .largeTitle))
                .tracking(-0.6)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
            if !subtitle.isEmpty {
                Text(subtitle.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
            GlassEffectContainer(spacing: 16) {
                HStack(spacing: 14) {
                    actions
                }
            }
        }
        .padding(.bottom, 10)
    }
}

struct ToastView: View {
    let message: String
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.accent).frame(width: 8, height: 8)
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.top, 8)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
