import SwiftUI

/// "Tvůj rok ve Vimmi": the year's listening as full-screen story pages.
/// Tap right for next, left for back, hold to pause.
struct RecapView: View {
    let year: Int
    /// Made-up numbers from Admin; nil shows the real ones.
    var demo: Recap? = nil
    @EnvironmentObject private var stats: ListeningStats
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page: Int, CaseIterable { case intro, minutes, topArtist, songs, artists, clock, summary }

    @State private var page = Page.intro
    @State private var progress: Double = 0
    @State private var holding = false
    @State private var covers: [String: UIImage] = [:]
    @State private var saved = false
    @State private var shareImage: Image?
    @State private var recap: Recap?
    @State private var loaded = false

    private let pageLength: Double = 7

    var body: some View {
        Group {
            if let recap {
                stories(recap)
            } else if loaded {
                empty
            } else {
                Theme.background.ignoresSafeArea()
            }
        }
        .onAppear {
            // worked out once: the page timer redraws this view 20 times a second
            if !loaded { recap = demo ?? stats.recap(year); loaded = true }
        }
    }

    // MARK: empty

    private var empty: some View {
        VStack(alignment: .leading, spacing: 18) {
            closeButton
            Spacer()
            Text("TVŮJ ROK \(String(year))")
                .font(Theme.display(40, relativeTo: .largeTitle))
            Text("Zatím tu nic není. Pusť si pár skladeb, Vimmi si v telefonu zapisuje, co posloucháš, a tady ti to na konci roku shrne.")
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RecapBackdrop(page: 0, reduceMotion: reduceMotion))
    }

    // MARK: stories

    private func stories(_ recap: Recap) -> some View {
        ZStack {
            RecapBackdrop(page: page.rawValue, reduceMotion: reduceMotion)

            Group {
                switch page {
                case .intro: IntroPage(recap: recap)
                case .minutes: MinutesPage(recap: recap)
                case .topArtist: TopArtistPage(recap: recap, cover: recap.artistsTop.first?.cover.flatMap { covers[$0] })
                case .songs: SongsPage(recap: recap, covers: covers)
                case .artists: ArtistsPage(recap: recap, covers: covers)
                case .clock: ClockPage(recap: recap)
                case .summary: summary(recap)
                }
            }
            .id(page)
            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.06)),
                                    removal: .opacity.combined(with: .scale(scale: 0.96))))
            .padding(.top, 70)

            // tap zones: left half back, right half next, hold pauses
            if page != .summary {
                HStack(spacing: 0) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { go(-1) }
                    Color.clear.contentShape(Rectangle()).onTapGesture { go(1) }
                }
                .onLongPressGesture(minimumDuration: 0.2, perform: {}, onPressingChanged: { holding = $0 })
            }

            VStack {
                topBar
                Spacer()
            }
        }
        .statusBarHidden()
        .task(id: page) { await tick() }
        .task { await loadCovers(recap) }
        .sensoryFeedback(.selection, trigger: page)
    }

    private var topBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(Page.allCases, id: \.self) { p in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.25))
                            Capsule().fill(.white)
                                .frame(width: geo.size.width * fill(p))
                        }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                HStack(spacing: 6) {
                    Text("VIMMI").font(Theme.display(13))
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                    Text(String(year)).font(.caption.weight(.heavy)).tracking(2)
                }
                Spacer()
                closeButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zavřít")
    }

    private func fill(_ p: Page) -> Double {
        p.rawValue < page.rawValue ? 1 : p == page ? (page == .summary ? 1 : progress) : 0
    }

    private func go(_ step: Int) {
        guard let next = Page(rawValue: page.rawValue + step) else {
            if step < 0 { progress = 0 }
            return
        }
        withAnimation(.spring(duration: 0.55, bounce: 0.2)) { page = next }
    }

    /// Fills the bar of the open page and moves on when it is full.
    private func tick() async {
        progress = 0
        guard page != .summary else { return }
        let step = 0.05
        while progress < 1 {
            try? await Task.sleep(for: .seconds(step))
            if Task.isCancelled { return }
            if !holding { progress = min(1, progress + step / pageLength) }
        }
        go(1)
    }

    private func loadCovers(_ recap: Recap) async {
        let ids = recap.songsTop.map(\.track.id) + recap.artistsTop.compactMap(\.cover)
        for id in Set(ids) {
            guard let url = Covers.url(id, size: 544) else { continue }
            if let img = await ImagePipeline.shared.image(for: url) {
                withAnimation(.easeOut(duration: 0.4)) { covers[id] = img }
            }
        }
    }

    // MARK: summary

    private func summary(_ recap: Recap) -> some View {
        ScrollView {
            VStack(spacing: 22) {
                RecapCard(recap: recap, covers: covers)
                    .padding(.trailing, 10)
                    .appear(delay: 0.05)

                VStack(spacing: 12) {
                    if let shareImage {
                        ShareLink(item: shareImage, preview: SharePreview("Můj rok \(String(recap.year)) ve Vimmi", image: shareImage)) {
                            actionLabel("Sdílet obrázek", systemImage: "square.and.arrow.up", filled: true)
                        }
                    }
                    Button {
                        player.play(recap.allTop, context: "Top \(String(recap.year))")
                        dismiss()
                    } label: {
                        actionLabel("Přehrát top skladby", systemImage: "play.fill", filled: false)
                    }
                    Button {
                        Task {
                            saved = await library.create("Moje top \(String(recap.year))", tracks: recap.allTop)
                        }
                    } label: {
                        actionLabel(saved ? "Uloženo do Knihovny" : "Uložit jako playlist",
                                    systemImage: saved ? "checkmark" : "plus", filled: false)
                    }
                    .disabled(saved)
                    Button {
                        withAnimation(.spring(duration: 0.55)) { page = .intro }
                    } label: {
                        Text("Pustit znovu od začátku")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(minHeight: 44)
                    }
                }
                .buttonStyle(.plain)
                .appear(delay: 0.35)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .task(id: covers.count) { renderShare(recap) }
    }

    private func actionLabel(_ title: String, systemImage: String, filled: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(filled ? Theme.onAccent : .white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(filled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.08)))
            .overlay(Rectangle().stroke(.white.opacity(filled ? 0 : 0.25), lineWidth: 1.5))
    }

    private func renderShare(_ recap: Recap) {
        let card = RecapCard(recap: recap, covers: covers, still: true)
            .frame(width: 360)
            .padding(24)
            .background(Theme.background)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        if let ui = renderer.uiImage { shareImage = Image(uiImage: ui) }
    }
}

// MARK: - pages

private struct IntroPage: View {
    let recap: Recap
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text("TVŮJ").font(Theme.display(64, relativeTo: .largeTitle)).appear(delay: 0.1, from: .leading)
            Text("ROK").font(Theme.display(64, relativeTo: .largeTitle)).appear(delay: 0.22, from: .leading)
            Text(String(recap.year))
                .font(Theme.display(110, relativeTo: .largeTitle))
                .foregroundStyle(Theme.accent)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .appear(delay: 0.38, from: .bottom)
            Rectangle().fill(.white).frame(height: 3).padding(.vertical, 18).appear(delay: 0.55, from: .leading)
            if recap.isDemo {
                DemoBadge().padding(.bottom, 12).appear(delay: 0.65)
            }
            Text(recap.isDemo
                 ? "Vymyšlená čísla na tvých skladbách, jen na vyzkoušení. Skutečné statistiky se nemění."
                 : "Co ti letos hrálo, kdy a kolik. Všechno spočítané jen u tebe v telefonu.")
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
                .appear(delay: 0.7)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MinutesPage: View {
    let recap: Recap
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text("LETOS TI HRÁLO").font(.headline.weight(.heavy)).tracking(1.5).appear(delay: 0.1)
            CountUp(value: recap.minutes, delay: 0.3)
                .font(Theme.display(96, relativeTo: .largeTitle))
                .foregroundStyle(Theme.accent)
                .minimumScaleFactor(0.4)
                .lineLimit(1)
            Text("\(plural(recap.minutes, "MINUTA", "MINUTY", "MINUT")) HUDBY").font(Theme.display(34)).appear(delay: 0.5, from: .leading)
            Text(hoursLine)
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
                .appear(delay: 0.9)
            HStack(spacing: 12) {
                StatChip(value: recap.plays, label: "přehrání").appear(delay: 1.1, from: .bottom)
                StatChip(value: recap.songs, label: plural(recap.songs, "skladba", "skladby", "skladeb")).appear(delay: 1.2, from: .bottom)
                StatChip(value: recap.days, label: plural(recap.days, "den", "dny", "dní")).appear(delay: 1.3, from: .bottom)
            }
            .padding(.top, 10)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hoursLine: String {
        let h = Double(recap.minutes) / 60
        if h < 1 { return "To je začátek. Do konce roku se to ještě nasčítá." }
        if h < 24 { return "To je \(String(format: "%.1f", h).replacingOccurrences(of: ".", with: ",")) hodin v kuse." }
        return "To je \(Int(h / 24)) celých dní nonstop hudby."
    }
}

private struct TopArtistPage: View {
    let recap: Recap
    let cover: UIImage?
    @State private var spin = false

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text("TVŮJ INTERPRET ROKU").font(.headline.weight(.heavy)).tracking(1.5).appear(delay: 0.1)
            ZStack {
                ForEach(0..<3) { i in
                    Circle()
                        .stroke(Theme.accent.opacity(0.5 - Double(i) * 0.15), lineWidth: 2)
                        .scaleEffect(spin ? 1.25 + CGFloat(i) * 0.18 : 0.9)
                        .opacity(spin ? 0 : 1)
                        .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.6), value: spin)
                }
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        Theme.elevated.overlay(Image(systemName: "music.mic").font(.largeTitle))
                    }
                }
                .frame(width: 230, height: 230)
                .clipShape(Circle())
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .background(Circle().fill(Theme.accent).offset(x: 12, y: 12))
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 30).repeatForever(autoreverses: false), value: spin)
            }
            .frame(width: 300, height: 300)
            .appear(delay: 0.25, from: .scale)
            if let top = recap.artistsTop.first {
                Text(top.name.uppercased())
                    .font(Theme.display(40, relativeTo: .largeTitle))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(2)
                    .appear(delay: 0.55, from: .bottom)
                Text("\(minuteCount(top.minutes)) · \(playCount(top.plays))")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                    .appear(delay: 0.75)
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 26)
        .onAppear { spin = true }
    }
}

private struct SongsPage: View {
    let recap: Recap
    let covers: [String: UIImage]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text("TOP SKLADBY").font(Theme.display(44, relativeTo: .largeTitle)).appear(delay: 0.1, from: .leading)
            ForEach(Array(recap.songsTop.enumerated()), id: \.element.id) { i, song in
                RankRow(rank: i + 1, title: song.track.title, subtitle: "\(song.track.artist) · \(playCount(song.plays))",
                        image: covers[song.track.id], round: false)
                    .appear(delay: 0.3 + Double(i) * 0.14, from: .trailing)
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 22)
    }
}

private struct ArtistsPage: View {
    let recap: Recap
    let covers: [String: UIImage]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text("TOP INTERPRETI").font(Theme.display(44, relativeTo: .largeTitle)).minimumScaleFactor(0.6)
                .lineLimit(1).appear(delay: 0.1, from: .leading)
            ForEach(Array(recap.artistsTop.enumerated()), id: \.element.id) { i, artist in
                RankRow(rank: i + 1, title: artist.name, subtitle: minuteCount(artist.minutes),
                        image: artist.cover.flatMap { covers[$0] }, round: true)
                    .appear(delay: 0.3 + Double(i) * 0.14, from: .trailing)
            }
            Text("Celkem \(recap.artistCount) \(plural(recap.artistCount, "interpret", "různí interpreti", "různých interpretů")).")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 6)
                .appear(delay: 1.1)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 22)
    }
}

private struct ClockPage: View {
    let recap: Recap
    @State private var grow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("JSI TYP").font(.headline.weight(.heavy)).tracking(1.5).appear(delay: 0.1)
            Text(recap.persona.title.uppercased())
                .font(Theme.display(46, relativeTo: .largeTitle))
                .foregroundStyle(Theme.accent)
                .minimumScaleFactor(0.5)
                .lineLimit(2)
                .appear(delay: 0.25, from: .leading)
            Text(recap.persona.line)
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .appear(delay: 0.45)

            // 24 bars, one per hour, growing from the bottom one after another
            let top = max(recap.hours.max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { h in
                    Rectangle()
                        .fill(h == recap.peakHour ? Theme.accent : .white.opacity(0.55))
                        .frame(height: grow ? max(4, 150 * recap.hours[h] / top) : 4)
                        .animation(.spring(duration: 0.7, bounce: 0.35).delay(0.6 + Double(h) * 0.03), value: grow)
                }
            }
            .frame(height: 150, alignment: .bottom)
            .padding(.top, 10)
            HStack {
                Text("0:00"); Spacer(); Text("12:00"); Spacer(); Text("23:00")
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.6))

            if let day = recap.topDay {
                Text("Nejvíc hudby ti hrálo \(day.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "cs_CZ")))): \(minuteCount(recap.topDayMinutes)).")
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 8)
                    .appear(delay: 1.4)
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 26)
        .onAppear { grow = true }
    }
}

// MARK: - pieces

/// The shareable poster at the end.
struct RecapCard: View {
    let recap: Recap
    let covers: [String: UIImage]
    var still = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("VIMMI").font(Theme.display(14))
                Circle().fill(Theme.accent).frame(width: 6, height: 6)
                Text("MŮJ ROK \(String(recap.year))").font(.caption.weight(.heavy)).tracking(2)
                if recap.isDemo { Spacer(); DemoBadge() }
                Spacer()
            }
            if let cover = recap.artistsTop.first?.cover.flatMap({ covers[$0] }) {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 170)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        Text(recap.persona.title.uppercased())
                            .font(Theme.display(16))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.accent)
                            .padding(10)
                    }
            }
            HStack(alignment: .top, spacing: 14) {
                column("INTERPRETI", recap.artistsTop.map(\.name))
                column("SKLADBY", recap.songsTop.map(\.track.title))
            }
            Rectangle().fill(.white).frame(height: 2)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MINUT").font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.secondaryText)
                    Text(recap.minutes.formatted()).font(Theme.display(34)).foregroundStyle(Theme.accent)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("PŘEHRÁNÍ").font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.secondaryText)
                    Text(recap.plays.formatted()).font(Theme.display(34))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(Theme.surface)
        .overlay(Rectangle().stroke(.white, lineWidth: 3))
        .background(Rectangle().fill(Theme.accent).offset(x: 10, y: 10))
    }

    private func column(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.secondaryText)
            ForEach(Array(items.prefix(5).enumerated()), id: \.offset) { i, name in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(i + 1)").font(Theme.display(13)).foregroundStyle(Theme.accent)
                    Text(name).font(.footnote.weight(.bold)).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RankRow: View {
    let rank: Int
    let title: String
    let subtitle: String
    let image: UIImage?
    let round: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(Theme.display(rank == 1 ? 34 : 26))
                .foregroundStyle(rank == 1 ? Theme.accent : .white)
                .frame(width: 34)
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Theme.elevated
                }
            }
            .frame(width: 58, height: 58)
            .clipShape(round ? AnyShape(Circle()) : AnyShape(Rectangle()))
            .background {
                if rank == 1 {
                    (round ? AnyShape(Circle()) : AnyShape(Rectangle())).fill(Theme.accent).offset(x: 5, y: 5)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline.weight(.bold)).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct StatChip: View {
    let value: Int
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted()).font(Theme.display(24))
            Text(label).font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 6))
    }
}

/// A number that counts up from zero.
struct CountUp: View {
    let value: Int
    var delay: Double = 0
    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CountingText(value: shown)
            .onAppear {
                if reduceMotion { shown = Double(value); return }
                withAnimation(.easeOut(duration: 1.8).delay(delay)) { shown = Double(value) }
            }
    }
}

private struct CountingText: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View {
        Text(Int(value.rounded()).formatted()).monospacedDigit()
    }
}

/// Slow drifting colour blobs in the theme's colours; each page shifts them.
struct RecapBackdrop: View {
    let page: Int
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.background))
                let colours = [Theme.accent, Theme.accentDeep, Theme.accentDark, Theme.accent]
                for i in 0..<4 {
                    let phase = Double(i) * 1.7 + Double(page) * 0.9
                    let x = size.width * (0.5 + 0.42 * sin(t * 0.21 + phase))
                    let y = size.height * (0.45 + 0.4 * cos(t * 0.17 + phase * 1.3))
                    let r = size.width * (0.55 + 0.15 * sin(t * 0.3 + phase))
                    gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                            with: .radialGradient(Gradient(colors: [colours[i].opacity(i == 0 ? 0.55 : 0.42), .clear]),
                                                  center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
                // fine grain over the colour
                var rng = SeededRandom(seed: 7)
                for _ in 0..<500 {
                    let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                    gc.fill(Path(CGRect(x: p.x, y: p.y, width: 1.2, height: 1.2)), with: .color(.white.opacity(0.06)))
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: page)
    }
}

private struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

// MARK: - entrance animation

enum AppearEdge { case none, leading, trailing, bottom, scale }

private struct Appear: ViewModifier {
    let delay: Double
    let edge: AppearEdge
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : edge == .leading ? -40 : edge == .trailing ? 60 : 0,
                    y: shown ? 0 : edge == .bottom ? 40 : edge == .none ? 12 : 0)
            .scaleEffect(shown || edge != .scale ? 1 : 0.6)
            .blur(radius: shown ? 0 : 6)
            .onAppear {
                if reduceMotion { shown = true; return }
                withAnimation(.spring(duration: 0.7, bounce: 0.32).delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// Slides and fades in once, `delay` seconds after it shows up.
    func appear(delay: Double = 0, from edge: AppearEdge = .none) -> some View {
        modifier(Appear(delay: delay, edge: edge))
    }
}

// MARK: - Home banner

/// "Tvůj rok je tu" on Home, in December and early January.
struct RecapBanner: View {
    @EnvironmentObject private var stats: ListeningStats
    @EnvironmentObject private var ui: UIState
    @EnvironmentObject private var admin: AdminStore
    @State private var shine = false

    var body: some View {
        let year = ListeningStats.recapYear
        if ListeningStats.recapSeason || admin.bannerAlways, let recap = stats.recap(year) {
            Button { ui.showRecap = true } label: {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TVŮJ ROK \(String(year))")
                            .font(Theme.display(22, relativeTo: .headline))
                        Text("\(minuteCount(recap.minutes)) hudby. Podívej se, co tě letos bavilo.")
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Theme.background))
                        .foregroundStyle(Theme.accent)
                }
                .foregroundStyle(Theme.onAccent)
                .padding(16)
                .background {
                    LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            // a light sweep across the banner every few seconds
                            GeometryReader { geo in
                                LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: geo.size.width * 0.4)
                                    .rotationEffect(.degrees(20))
                                    .offset(x: shine ? geo.size.width * 1.3 : -geo.size.width * 0.6)
                            }
                            .allowsHitTesting(false)
                        }
                        .clipped()
                }
                .background(Rectangle().fill(.white).offset(x: 6, y: 6))
            }
            .buttonStyle(PressScale())
            .padding(.trailing, 6)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false).delay(1.2)) { shine = true }
            }
        }
    }
}

/// Buttons that dip under the finger and spring back.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.5), value: configuration.isPressed)
    }
}

/// Czech plural: 1 skladba, 2–4 skladby, 5+ skladeb.
func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    switch n {
    case 1: return one
    case 2...4: return few
    default: return many
    }
}

/// "UKÁZKA" on made-up numbers, so a demo never passes for real stats.
struct DemoBadge: View {
    var body: some View {
        Text("UKÁZKA")
            .font(.caption.weight(.heavy))
            .tracking(2)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.accent)
    }
}
